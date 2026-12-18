#define _GNU_SOURCE
#include "disu_proto.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#ifndef SO_PEERCRED
#define SO_PEERCRED 17
#endif

#define DEFAULT_SOCKET "/data/local/tmp/disu/su.sock"
#define DEFAULT_AUDIT  "/data/local/tmp/disu/phase1-audit.log"

static volatile sig_atomic_t stopping;
static int listener = -1;

static void on_signal(int sig) {
    (void)sig;
    stopping = 1;
    if (listener >= 0) close(listener);
    listener = -1;
}

static int read_full(int fd, void *buf, size_t len) {
    unsigned char *p = (unsigned char *)buf;
    size_t done = 0;
    while (done < len) {
        ssize_t n = read(fd, p + done, len - done);
        if (n == 0) return done == 0 ? 0 : -1;
        if (n < 0) { if (errno == EINTR) continue; return -1; }
        done += (size_t)n;
    }
    return 1;
}

static int write_full(int fd, const void *buf, size_t len) {
    const unsigned char *p = (const unsigned char *)buf;
    size_t done = 0;
    while (done < len) {
        ssize_t n = write(fd, p + done, len - done);
        if (n < 0) { if (errno == EINTR) continue; return -1; }
        if (n == 0) return -1;
        done += (size_t)n;
    }
    return 0;
}

static void audit_peer(FILE *audit, const struct ucred *cred,
                       const char *event, uint32_t magic, uint16_t version,
                       uint16_t type, uint32_t length, const char *result) {
    time_t now = time(NULL);
    fprintf(audit,
        "{\"ts\":%lld,\"event\":\"%s\",\"uid\":%u,"
        "\"gid\":%u,\"pid\":%u,\"magic\":\"%08x\","
        "\"version\":%u,\"type\":%u,\"length\":%u,"
        "\"result\":\"%s\"}\n",
        (long long)now, event, (unsigned)cred->uid, (unsigned)cred->gid,
        (unsigned)cred->pid, magic, version, type, length, result);
    fflush(audit);
}

static int handle_client(int fd, FILE *audit) {
    struct ucred cred;
    socklen_t cred_len = sizeof(cred);
    if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cred, &cred_len) < 0 ||
        cred_len != sizeof(cred)) return -1;

    uint8_t hdr[DISU_HEADER_SIZE];
    int rr = read_full(fd, hdr, sizeof(hdr));
    if (rr <= 0) return rr;

    uint32_t magic = disu_get_le32(hdr);
    uint16_t version = disu_get_le16(hdr + 4);
    uint16_t type = disu_get_le16(hdr + 6);
    uint32_t length = disu_get_le32(hdr + 8);
    if (magic != DISU_MAGIC || version != DISU_VERSION ||
        length > DISU_MAX_PAYLOAD || type < DISU_EXEC_REQ || type > DISU_CTL_RESP) {
        audit_peer(audit, &cred, "frame_rejected", magic, version, type,
                   length, "EPROTO");
        return -1;
    }

    uint8_t *payload = NULL;
    if (length) {
        payload = (uint8_t *)malloc(length);
        if (!payload) return -1;
        rr = read_full(fd, payload, length);
        if (rr != 1) { free(payload); return -1; }
    }

    audit_peer(audit, &cred, "frame_received", magic, version, type,
               length, "phase1_no_exec");

    /* Phase 1 is intentionally an echo/credential-validation daemon only.
     * No EXEC_REQ is forwarded to dirtyinit and no root command is run. */
    uint8_t response[DISU_HEADER_SIZE + 4];
    disu_put_le32(response, DISU_MAGIC);
    disu_put_le16(response + 4, DISU_VERSION);
    disu_put_le16(response + 6, DISU_EXEC_ACK);
    disu_put_le32(response + 8, 4);
    uint32_t status = (uint32_t)EOPNOTSUPP;
    disu_put_le32(response + DISU_HEADER_SIZE, status);
    int wr = write_full(fd, response, sizeof(response));
    free(payload);
    return wr;
}

int main(int argc, char **argv) {
    const char *sock_path = argc > 1 ? argv[1] : DEFAULT_SOCKET;
    const char *audit_path = argc > 2 ? argv[2] : DEFAULT_AUDIT;
    if (argc > 3) {
        fprintf(stderr, "usage: %s [socket-path [audit-path]]\n", argv[0]);
        return 64;
    }

    char parent[sizeof(((struct sockaddr_un *)0)->sun_path)];
    if (strlen(sock_path) >= sizeof(((struct sockaddr_un *)0)->sun_path)) {
        fprintf(stderr, "socket path too long\n"); return 64;
    }
    snprintf(parent, sizeof(parent), "%s", sock_path);
    char *slash = strrchr(parent, '/');
    if (slash && slash != parent) {
        *slash = '\0';
        if (mkdir(parent, 0700) < 0 && errno != EEXIST) {
            perror("mkdir socket parent"); return 1;
        }
    }

    umask(0077);
    FILE *audit = fopen(audit_path, "a");
    if (!audit) { perror("open audit log"); return 1; }
    if (chmod(audit_path, 0600) < 0) { perror("chmod audit"); fclose(audit); return 1; }
    setvbuf(audit, NULL, _IOLBF, 0);

    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_signal;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGTERM, &sa, NULL);

    unlink(sock_path);
    listener = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (listener < 0) { perror("socket"); fclose(audit); return 1; }

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    snprintf(addr.sun_path, sizeof(addr.sun_path), "%s", sock_path);
    if (bind(listener, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        perror("bind"); close(listener); fclose(audit); return 1;
    }
    if (chmod(sock_path, 0666) < 0 || listen(listener, 16) < 0) {
        perror("chmod/listen"); close(listener); unlink(sock_path);
        fclose(audit); return 1;
    }

    fprintf(stderr, "dirtyinit-sud phase1 listening socket=%s audit=%s\n",
            sock_path, audit_path);
    while (!stopping && listener >= 0) {
        int client = accept(listener, NULL, NULL);
        if (client < 0) {
            if (errno == EINTR) continue;
            if (stopping || errno == EBADF) break;
            perror("accept"); continue;
        }
        (void)handle_client(client, audit);
        close(client);
    }

    if (listener >= 0) close(listener);
    unlink(sock_path);
    fclose(audit);
    return 0;
}
