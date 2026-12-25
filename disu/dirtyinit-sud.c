#define _GNU_SOURCE
#include "disu_proto.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pty.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#define DEFAULT_DIR "/data/local/tmp/disu"
#define DEFAULT_SOCKET DEFAULT_DIR "/su.sock"
#define DEFAULT_POLICY DEFAULT_DIR "/policy.json"
#define DEFAULT_AUDIT DEFAULT_DIR "/audit.log"
#define DEFAULT_PID DEFAULT_DIR "/dirtyinit-sud.pid"
#define MAX_GRANTS 256
#define MAX_ARGS 128
#define MAX_ARG_BYTES 32768
#define IO_CHUNK 8192

struct grant { uint32_t uid; int64_t expires_at; };
struct policy {
    uint32_t admin_uid;
    uint32_t manager_uid;
    int allow_all_cli;
    size_t count;
    struct grant grants[MAX_GRANTS];
};

static volatile sig_atomic_t stopping;
static int listener = -1;
static char g_socket[sizeof(((struct sockaddr_un *)0)->sun_path)] = DEFAULT_SOCKET;
static char g_policy[PATH_MAX] = DEFAULT_POLICY;
static char g_audit[PATH_MAX] = DEFAULT_AUDIT;
static char g_pid[PATH_MAX] = DEFAULT_PID;

static void json_escape(char *dst, size_t cap, const char *src);

static int read_full(int fd, void *buf, size_t n) {
    unsigned char *p = buf;
    size_t done = 0;
    while (done < n) {
        ssize_t r = recv(fd, p + done, n - done, 0);
        if (r == 0) return done == 0 ? 0 : -1;
        if (r < 0) { if (errno == EINTR) continue; return -1; }
        done += (size_t)r;
    }
    return 1;
}
static int write_full(int fd, const void *buf, size_t n) {
    const unsigned char *p = buf;
    size_t done = 0;
    while (done < n) {
        ssize_t r = send(fd, p + done, n - done, MSG_NOSIGNAL);
        if (r < 0) { if (errno == EINTR) continue; return -1; }
        if (r == 0) return -1;
        done += (size_t)r;
    }
    return 0;
}
static int write_file_full(int fd, const void *buf, size_t n) {
    const unsigned char *p = buf;
    size_t done = 0;
    while (done < n) {
        ssize_t r = write(fd, p + done, n - done);
        if (r < 0) { if (errno == EINTR) continue; return -1; }
        if (r == 0) { errno = EIO; return -1; }
        done += (size_t)r;
    }
    return 0;
}
static int send_frame(int fd, uint16_t type, const void *payload, uint32_t len) {
    unsigned char h[DISU_HEADER_SIZE];
    disu_put_le32(h, DISU_MAGIC);
    disu_put_le16(h + 4, DISU_VERSION);
    disu_put_le16(h + 6, type);
    disu_put_le32(h + 8, len);
    if (write_full(fd, h, sizeof(h)) < 0) return -1;
    return len ? write_full(fd, payload, len) : 0;
}
static int recv_frame(int fd, uint16_t *type, unsigned char **payload, uint32_t *len) {
    unsigned char h[DISU_HEADER_SIZE];
    int r = read_full(fd, h, sizeof(h));
    if (r <= 0) return r;
    uint32_t magic = disu_get_le32(h);
    uint16_t ver = disu_get_le16(h + 4);
    *type = disu_get_le16(h + 6);
    *len = disu_get_le32(h + 8);
    if (magic != DISU_MAGIC || ver != DISU_VERSION || *len > DISU_MAX_PAYLOAD) {
        errno = EPROTO; return -1;
    }
    *payload = NULL;
    if (*len) {
        *payload = malloc(*len);
        if (!*payload) return -1;
        r = read_full(fd, *payload, *len);
        if (r != 1) { free(*payload); *payload = NULL; errno = EPROTO; return -1; }
    }
    return 1;
}
static void on_signal(int sig) {
    (void)sig;
    stopping = 1;
    if (listener >= 0) close(listener);
    listener = -1;
}
static void audit_event(const struct ucred *c, const char *event, const char *detail,
                        int result_errno) {
    char line[1024];
    char safe_detail[512];
    json_escape(safe_detail, sizeof(safe_detail), detail ? detail : "");
    int n = snprintf(line, sizeof(line),
        "{\"ts\":%lld,\"event\":\"%s\",\"uid\":%u,\"gid\":%u,"
        "\"pid\":%u,\"detail\":\"%s\",\"errno\":%d}\n",
        (long long)time(NULL), event, (unsigned)c->uid, (unsigned)c->gid,
        (unsigned)c->pid, safe_detail, result_errno);
    if (n <= 0) return;
    if ((size_t)n >= sizeof(line)) n = (int)sizeof(line) - 1;
    int fd = open(g_audit, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0600);
    if (fd < 0) return;
    (void)write_file_full(fd, line, (size_t)n);
    close(fd);
}
static int parse_u32_after(const char *s, const char *key, uint32_t *out) {
    const char *p = strstr(s, key);
    if (!p) return -1;
    p += strlen(key);
    while (*p == ' ' || *p == '\t' || *p == '"') p++;
    char *end = NULL;
    unsigned long v = strtoul(p, &end, 10);
    if (end == p || v > UINT32_MAX) return -1;
    *out = (uint32_t)v;
    return 0;
}
static int parse_u64_after(const char *s, const char *key, uint64_t *out) {
    const char *p = strstr(s, key);
    if (!p) return -1;
    p += strlen(key);
    while (*p == ' ' || *p == '\t' || *p == '"') p++;
    char *end = NULL;
    unsigned long long v = strtoull(p, &end, 10);
    if (end == p) return -1;
    *out = (uint64_t)v;
    return 0;
}
static int parse_bool_after(const char *s, const char *key) {
    const char *p = strstr(s, key);
    if (!p) return 0;
    p += strlen(key);
    while (*p == ' ' || *p == '\t' || *p == '"') p++;
    return !strncmp(p, "true", 4);
}
static int save_policy(const struct policy *p) {
    char tmp[PATH_MAX];
    if (snprintf(tmp, sizeof(tmp), "%s.tmp", g_policy) >= (int)sizeof(tmp)) {
        errno = ENAMETOOLONG; return -1;
    }
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (fd < 0) return -1;
    char head[256];
    int n = snprintf(head, sizeof(head),
        "{\"version\":1,\"admin_uid\":%u,\"manager_uid\":%u,"
        "\"allow_all_cli\":%s,\"grants\":[",
        p->admin_uid, p->manager_uid, p->allow_all_cli ? "true" : "false");
    if (n < 0 || write_file_full(fd, head, (size_t)n) < 0) { close(fd); unlink(tmp); errno=EIO; return -1; }
    for (size_t i = 0; i < p->count; i++) {
        char item[128];
        n = snprintf(item, sizeof(item), "%s{\"uid\":%u,\"expires_at\":%lld}",
                     i ? "," : "", p->grants[i].uid, (long long)p->grants[i].expires_at);
        if (n < 0 || write_file_full(fd, item, (size_t)n) < 0) { close(fd); unlink(tmp); errno=EIO; return -1; }
    }
    if (write_file_full(fd, "]}\n", 3) < 0 || fsync(fd) < 0) { close(fd); unlink(tmp); errno=EIO; return -1; }
    if (fchown(fd, 0, 0) < 0 || fchmod(fd, 0600) < 0) { close(fd); unlink(tmp); return -1; }
    close(fd);
    if (rename(tmp, g_policy) < 0) { unlink(tmp); return -1; }
    return 0;
}
static int load_policy(struct policy *p, uint32_t initial_admin) {
    memset(p, 0, sizeof(*p));
    p->admin_uid = initial_admin;
    int fd = open(g_policy, O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        if (errno != ENOENT) return -1;
        return save_policy(p);
    }
    struct stat st;
    if (fstat(fd, &st) < 0) { close(fd); return -1; }
    if (st.st_uid != 0 || (st.st_mode & 077) != 0) { close(fd); errno = EPERM; return -1; }
    char buf[32768];
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n < 0) return -1;
    buf[n] = '\0';
    (void)parse_u32_after(buf, "\"admin_uid\":", &p->admin_uid);
    (void)parse_u32_after(buf, "\"manager_uid\":", &p->manager_uid);
    p->allow_all_cli = parse_bool_after(buf, "\"allow_all_cli\":");
    const char *q = strstr(buf, "\"grants\":[");
    while (q && (q = strstr(q, "\"uid\":")) != NULL && p->count < MAX_GRANTS) {
        uint32_t uid = 0; uint64_t exp = 0;
        if (parse_u32_after(q, "\"uid\":", &uid) < 0 ||
            parse_u64_after(q, "\"expires_at\":", &exp) < 0) break;
        p->grants[p->count].uid = uid;
        p->grants[p->count].expires_at = (int64_t)exp;
        p->count++;
        q += 6;
    }
    return 0;
}
static int has_grant(const struct policy *p, uint32_t uid) {
    int64_t now = (int64_t)time(NULL);
    for (size_t i = 0; i < p->count; i++)
        if (p->grants[i].uid == uid &&
            (p->grants[i].expires_at == 0 || p->grants[i].expires_at > now)) return 1;
    return 0;
}
static int is_controller(const struct policy *p, uint32_t uid) {
    return uid == 0 || uid == p->admin_uid ||
           (p->manager_uid != 0 && uid == p->manager_uid);
}
static void json_escape(char *dst, size_t cap, const char *src) {
    size_t j = 0;
    for (size_t i = 0; src[i] && j + 3 < cap; i++) {
        unsigned char c = (unsigned char)src[i];
        if (c == '"' || c == '\\') { dst[j++]='\\'; dst[j++]=(char)c; }
        else if (c == '\n') { dst[j++]='\\'; dst[j++]='n'; }
        else if (c == '\r') { dst[j++]='\\'; dst[j++]='r'; }
        else if (c >= 0x20) dst[j++] = (char)c;
    }
    dst[j] = '\0';
}
static int ctl_response(int fd, int ok, int err, const char *result) {
    char *out = calloc(1, DISU_MAX_PAYLOAD);
    char *escaped = calloc(1, DISU_MAX_PAYLOAD);
    if (!out || !escaped) { free(out); free(escaped); return -1; }
    json_escape(escaped, DISU_MAX_PAYLOAD, result ? result : "");
    int n = snprintf(out, DISU_MAX_PAYLOAD,
        "{\"ok\":%s,\"errno\":%d,\"result\":\"%s\"}",
        ok ? "true" : "false", err, escaped);
    free(escaped);
    if (n < 0 || (uint32_t)n >= DISU_MAX_PAYLOAD) { free(out); errno=EOVERFLOW; return -1; }
    int rc = send_frame(fd, DISU_CTL_RESP, out, (uint32_t)n);
    free(out); return rc;
}
static int read_audit_tail(unsigned tail, char *out, size_t cap) {
    FILE *f = fopen(g_audit, "r");
    if (!f) return snprintf(out, cap, "audit unavailable: %s", strerror(errno));
    char **lines = calloc(tail ? tail : 1, sizeof(char *));
    if (!lines) { fclose(f); return -1; }
    size_t count = 0, idx = 0;
    char *line = NULL; size_t n = 0;
    while (getline(&line, &n, f) >= 0) {
        free(lines[idx]);
        lines[idx] = strdup(line);
        idx = (idx + 1) % (tail ? tail : 1);
        if (count < tail) count++;
    }
    free(line); fclose(f);
    size_t used = 0;
    for (size_t i = 0; i < count; i++) {
        size_t pos = (idx + (tail - count) + i) % (tail ? tail : 1);
        const char *s = lines[pos] ? lines[pos] : "";
        size_t len = strlen(s);
        if (used + len + 1 >= cap) break;
        memcpy(out + used, s, len); used += len;
    }
    out[used] = '\0';
    for (unsigned i = 0; i < (tail ? tail : 1); i++) free(lines[i]);
    free(lines);
    return (int)used;
}
static int handle_ctl(int fd, const struct ucred *cred, const unsigned char *payload, uint32_t len) {
    if (!payload || !len || len >= 65536) return ctl_response(fd, 0, EINVAL, "invalid control request");
    char *req = calloc(1, (size_t)len + 1);
    if (!req) return -1;
    memcpy(req, payload, len);
    struct policy pol;
    if (load_policy(&pol, cred->uid) < 0) {
        int e = errno; free(req); return ctl_response(fd, 0, e, "policy read failed");
    }
    const char *op = strstr(req, "\"op\"");
    if (!op || !(op = strchr(op, ':'))) { free(req); return ctl_response(fd,0,EINVAL,"missing op"); }
    op++; while (*op == ' ' || *op == '\t') op++;
    if (*op != '"') { free(req); return ctl_response(fd,0,EINVAL,"op must be string"); }
    op++;
    char opname[40]; size_t oi=0;
    while (*op && *op != '"' && oi + 1 < sizeof(opname)) opname[oi++] = *op++;
    opname[oi] = '\0';
    int admin = (cred->uid == 0 || cred->uid == pol.admin_uid);
    int manager = pol.manager_uid != 0 && cred->uid == pol.manager_uid;
    char result[32768] = {0};
    int rc = 0, err = 0;
    if (!strcmp(opname, "status")) {
        if (!is_controller(&pol, cred->uid)) { rc=-1; err=EACCES; }
        else snprintf(result, sizeof(result),
          "socket=%s;admin_uid=%u;manager_uid=%u;allow_all_cli=%s;grants=%zu",
          g_socket, pol.admin_uid, pol.manager_uid, pol.allow_all_cli ? "true":"false", pol.count);
    } else if (!strcmp(opname, "grant") || !strcmp(opname, "deny")) {
        uint32_t uid = UINT32_MAX; uint64_t ttl = 0;
        if (!admin && !manager) { rc=-1; err=EACCES; }
        else if (parse_u32_after(req, "\"uid\":", &uid) < 0) { rc=-1; err=EINVAL; }
        else {
            size_t pos = pol.count;
            for (size_t j=0;j<pol.count;j++) if (pol.grants[j].uid==uid) { pos=j; break; }
            if (!strcmp(opname,"grant")) {
                if (parse_u64_after(req, "\"ttl\":", &ttl) < 0 || ttl == 0 || ttl > 31536000ULL) { rc=-1; err=EINVAL; }
                else if (pos == MAX_GRANTS) { rc=-1; err=ENOSPC; }
                else {
                    if (pos == pol.count) pol.count++;
                    pol.grants[pos].uid = uid;
                    pol.grants[pos].expires_at = ttl ? (int64_t)time(NULL)+(int64_t)ttl : 0;
                    if (save_policy(&pol)<0) { rc=-1; err=errno; }
                    else snprintf(result,sizeof(result),"granted uid=%u ttl=%llu",uid,(unsigned long long)ttl);
                }
            } else {
                if (pos < pol.count) {
                    for (size_t j=pos+1;j<pol.count;j++) pol.grants[j-1]=pol.grants[j];
                    pol.count--;
                }
                if (save_policy(&pol)<0) { rc=-1; err=errno; }
                else snprintf(result,sizeof(result),"denied uid=%u",uid);
            }
        }
    } else if (!strcmp(opname, "allow_all_cli")) {
        if (!admin) { rc=-1; err=EACCES; }
        else if (!strstr(req, "\"confirm\":\"I_ACCEPT_ROOT_RISK\"")) { rc=-1; err=EINVAL; }
        else {
            pol.allow_all_cli = 1;
            if (save_policy(&pol)<0) { rc=-1; err=errno; }
            else snprintf(result,sizeof(result),"allow-all-cli enabled for admin_uid=%u only",pol.admin_uid);
        }
    } else if (!strcmp(opname, "manager_uid")) {
        uint32_t uid = 0;
        if (!admin || parse_u32_after(req, "\"uid\":", &uid)<0 || uid==0) { rc=-1; err=admin?EINVAL:EACCES; }
        else {
            pol.manager_uid=uid;
            if (save_policy(&pol)<0) { rc=-1; err=errno; }
            else snprintf(result,sizeof(result),"manager uid registered=%u",uid);
        }
    } else if (!strcmp(opname, "list")) {
        if (!is_controller(&pol,cred->uid)) { rc=-1; err=EACCES; }
        else {
            size_t used=0;
            for (size_t j=0;j<pol.count;j++) {
                int n=snprintf(result+used,sizeof(result)-used,"uid=%u expires_at=%lld\n",
                    pol.grants[j].uid,(long long)pol.grants[j].expires_at);
                if (n<0 || (size_t)n>=sizeof(result)-used) break;
                used+=(size_t)n;
            }
            if (!used) snprintf(result,sizeof(result),"no grants");
        }
    } else if (!strcmp(opname, "log")) {
        uint64_t tail=50; (void)parse_u64_after(req,"\"tail\":",&tail);
        if (!is_controller(&pol,cred->uid)) { rc=-1; err=EACCES; }
        else if (tail<1 || tail>200) { rc=-1; err=EINVAL; }
        else if (read_audit_tail((unsigned)tail,result,sizeof(result))<0) { rc=-1; err=EIO; }
    } else {
        rc=-1; err=EOPNOTSUPP;
    }
    if (rc < 0) audit_event(cred,"control_denied",opname,err);
    else if (strcmp(opname,"status") && strcmp(opname,"list") && strcmp(opname,"log"))
        audit_event(cred,"control",opname,0);
    free(req);
    return ctl_response(fd, rc==0, err, result[0] ? result : (rc==0 ? "ok" : strerror(err)));
}
static int parse_exec(const unsigned char *p, uint32_t n, uint32_t *flags,
                      uint32_t *uid, uint16_t *rows, uint16_t *cols,
                      char ***argv_out, size_t *argc_out) {
    if (n < 20) { errno=EPROTO; return -1; }
    *flags=disu_get_le32(p); *uid=disu_get_le32(p+4);
    uint32_t argc=disu_get_le32(p+8);
    *rows=disu_get_le16(p+12); *cols=disu_get_le16(p+14);
    if (argc==0 || argc>MAX_ARGS) { errno=EINVAL; return -1; }
    char **argv=calloc((size_t)argc+1,sizeof(char *));
    if (!argv) return -1;
    size_t off=20,total=0;
    for (uint32_t i=0;i<argc;i++) {
        if (off+4>n) { errno=EPROTO; goto bad; }
        uint32_t len=disu_get_le32(p+off); off+=4;
        if (!len || len>MAX_ARG_BYTES || off+len>n || memchr(p+off,0,len)) { errno=EINVAL; goto bad; }
        total+=len;
        if (total>MAX_ARG_BYTES) { errno=E2BIG; goto bad; }
        argv[i]=malloc((size_t)len+1);
        if (!argv[i]) goto bad;
        memcpy(argv[i],p+off,len); argv[i][len]='\0'; off+=len;
    }
    if (off!=n) { errno=EPROTO; goto bad; }
    *argv_out=argv; *argc_out=argc; return 0;
bad:
    for (uint32_t i=0;i<argc;i++) free(argv[i]);
    free(argv); return -1;
}
static void free_argv(char **argv, size_t argc) {
    for (size_t i=0;i<argc;i++) free(argv[i]);
    free(argv);
}
static int spawn_exec_session(int client, const struct ucred *cred,
                              const unsigned char *payload, uint32_t len) {
    uint32_t flags, target_uid;
    uint16_t rows, cols;
    char **argv=NULL; size_t argc=0;
    if (parse_exec(payload,len,&flags,&target_uid,&rows,&cols,&argv,&argc)<0) {
        int e=errno; uint8_t b[4]; disu_put_le32(b,(uint32_t)e);
        (void)send_frame(client,DISU_EXEC_ACK,b,4); audit_event(cred,"exec_invalid","frame",e); return -1;
    }
    if (flags & ~(DISU_EXEC_PTY | DISU_EXEC_LOGIN | DISU_EXEC_PRESERVE_ENV | DISU_EXEC_MOUNT_NS)) {
        uint8_t b[4]; disu_put_le32(b, EINVAL);
        (void)send_frame(client, DISU_EXEC_ACK, b, 4);
        audit_event(cred, "exec_invalid", "unknown_exec_flags", EINVAL);
        free_argv(argv, argc); errno = EINVAL; return -1;
    }
    if (flags & (DISU_EXEC_PRESERVE_ENV | DISU_EXEC_MOUNT_NS)) {
        uint8_t b[4]; disu_put_le32(b, EOPNOTSUPP);
        (void)send_frame(client, DISU_EXEC_ACK, b, 4);
        audit_event(cred, "exec_unsupported", "environment_or_mount_namespace", EOPNOTSUPP);
        free_argv(argv, argc); errno = EOPNOTSUPP; return -1;
    }
    struct policy pol;
    if (load_policy(&pol,cred->uid)<0) {
        int e=errno; uint8_t b[4]; disu_put_le32(b,(uint32_t)e);
        (void)send_frame(client,DISU_EXEC_ACK,b,4); free_argv(argv,argc); return -1;
    }
    int allowed = has_grant(&pol,cred->uid) ||
                  (pol.allow_all_cli && cred->uid==pol.admin_uid);
    if (!allowed) {
        uint8_t b[4]; disu_put_le32(b,EACCES);
        (void)send_frame(client,DISU_EXEC_ACK,b,4);
        audit_event(cred,"exec_denied","policy_default_deny",EACCES);
        free_argv(argv,argc); errno=EACCES; return -1;
    }

    int inpipe[2]={-1,-1}, outpipe[2]={-1,-1}, errpipe[2]={-1,-1};
    int master=-1, slave=-1, use_pty=(flags & DISU_EXEC_PTY)!=0;
    struct winsize ws={.ws_row=rows,.ws_col=cols};
    if (use_pty) {
        master=posix_openpt(O_RDWR|O_NOCTTY|O_CLOEXEC);
        if (master<0 || grantpt(master)<0 || unlockpt(master)<0) goto fail_setup;
        char *slave_name=ptsname(master);
        if (!slave_name) goto fail_setup;
        slave=open(slave_name,O_RDWR|O_NOCTTY|O_CLOEXEC);
        if (slave<0) goto fail_setup;
        (void)ioctl(slave,TIOCSWINSZ,&ws);
    } else {
        if (pipe(inpipe)<0 || pipe(outpipe)<0 || pipe(errpipe)<0) goto fail_setup;
        for (int i=0;i<2;i++) {
            (void)fcntl(inpipe[i],F_SETFD,FD_CLOEXEC);
            (void)fcntl(outpipe[i],F_SETFD,FD_CLOEXEC);
            (void)fcntl(errpipe[i],F_SETFD,FD_CLOEXEC);
        }
    }

    pid_t pid=fork();
    if (pid<0) goto fail_setup;
    if (pid==0) {
        if (use_pty) {
            close(master);
            (void)setsid();
            (void)ioctl(slave,TIOCSCTTY,0);
            dup2(slave,STDIN_FILENO); dup2(slave,STDOUT_FILENO); dup2(slave,STDERR_FILENO);
            if (slave>2) close(slave);
        } else {
            close(inpipe[1]); close(outpipe[0]); close(errpipe[0]);
            (void)setpgid(0,0);
            dup2(inpipe[0],STDIN_FILENO); dup2(outpipe[1],STDOUT_FILENO); dup2(errpipe[1],STDERR_FILENO);
            close(inpipe[0]); close(outpipe[1]); close(errpipe[1]);
        }
        if (target_uid != UINT32_MAX && target_uid != 0) {
            (void)setgid((gid_t)target_uid);
            if (setuid((uid_t)target_uid)<0) { dprintf(STDERR_FILENO,"setuid(%u): %s\n",target_uid,strerror(errno)); _exit(126); }
        }
        if (!(flags & DISU_EXEC_PRESERVE_ENV)) {
            clearenv();
            setenv("PATH","/system/bin:/system/xbin:/vendor/bin:/vendor/xbin",1);
            setenv("HOME","/",1);
            setenv("SHELL","/system/bin/sh",1);
        }
        if (flags & DISU_EXEC_LOGIN) {
            const char *base=strrchr(argv[0],'/'); base=base?base+1:argv[0];
            char login_name[256];
            snprintf(login_name,sizeof(login_name),"-%s",base);
            argv[0]=strdup(login_name);
        }
        execvp(argv[0],argv);
        dprintf(STDERR_FILENO,"dirtyinit-sud: exec %s: %s\n",argv[0],strerror(errno));
        _exit(errno==ENOENT?127:126);
    }

    if (use_pty) {
        close(slave);
        (void)setpgid(pid,pid);
    } else {
        close(inpipe[0]); inpipe[0]=-1;
        close(outpipe[1]); outpipe[1]=-1;
        close(errpipe[1]); errpipe[1]=-1;
        (void)setpgid(pid,pid);
    }
    {
        uint8_t b[4]={0}; (void)send_frame(client,DISU_EXEC_ACK,b,4);
    }
    audit_event(cred,"exec_start",argv[0],0);

    int child_done=0, disconnected=0, stdin_open=1;
    int in_fd=use_pty?master:inpipe[1];
    int out_fd=use_pty?master:outpipe[0];
    int err_fd=use_pty?-1:errpipe[0];
    int out_open=1, err_open=!use_pty;
    int child_exit=0, child_sig=0;
    while (!child_done || out_open || err_open) {
        struct pollfd pf[3];
        pf[0]=(struct pollfd){.fd=client,.events=POLLIN|POLLHUP|POLLERR};
        pf[1]=(struct pollfd){.fd=out_open?out_fd:-1,.events=POLLIN|POLLHUP|POLLERR};
        pf[2]=(struct pollfd){.fd=err_open?err_fd:-1,.events=POLLIN|POLLHUP|POLLERR};
        nfds_t nf=3;
        int pr=poll(pf,nf,100);
        if (pr<0 && errno!=EINTR) { disconnected=1; break; }
        if (pf[0].revents & (POLLHUP|POLLERR|POLLNVAL)) { disconnected=1; break; }
        if (pf[0].revents & POLLIN) {
            uint16_t t; unsigned char *b=NULL; uint32_t z=0;
            int rr=recv_frame(client,&t,&b,&z);
            if (rr<=0) { free(b); disconnected=1; break; }
            if (t==DISU_STDIN_DATA) {
                if (z==0) {
                    if (use_pty) { const char eof=4; (void)write(in_fd,&eof,1); }
                    else if (stdin_open) { close(in_fd); stdin_open=0; in_fd=-1; }
                } else if (stdin_open && in_fd>=0) {
                    size_t off=0;
                    while (off<z) { ssize_t wr=write(in_fd,b+off,z-off); if (wr<0&&errno==EINTR)continue; if(wr<=0)break; off+=(size_t)wr; }
                }
            } else if (t==DISU_WIN_RESIZE && z==8 && use_pty) {
                struct winsize nw={.ws_row=disu_get_le16(b),.ws_col=disu_get_le16(b+2),
                    .ws_xpixel=disu_get_le16(b+4),.ws_ypixel=disu_get_le16(b+6)};
                (void)ioctl(master,TIOCSWINSZ,&nw); (void)kill(-pid,SIGWINCH);
            } else if (t==DISU_SIGNAL_FWD && z==4) {
                int sig=(int)disu_get_le32(b);
                if (sig>0 && sig<NSIG && sig!=SIGCHLD && sig!=SIGSTOP)
                    (void)kill(-pid,sig);
            } else { free(b); disconnected=1; break; }
            free(b);
        }
        for (nfds_t i=1;i<nf;i++) {
            if (!(pf[i].revents & (POLLIN|POLLHUP|POLLERR))) continue;
            unsigned char buf[IO_CHUNK]; ssize_t nr=read(pf[i].fd,buf,sizeof(buf));
            if (nr>0) {
                if (send_frame(client,i==1?DISU_STDOUT_DATA:DISU_STDERR_DATA,buf,(uint32_t)nr)<0) {
                    disconnected=1; break;
                }
            } else {
                if (i==1) out_open=0; else err_open=0;
                close(pf[i].fd);
                if (i==1 && !use_pty) out_fd=-1;
                if (i==2) err_fd=-1;
            }
        }
        if (disconnected) break;
        if (!child_done) {
            int st=0; pid_t w=waitpid(pid,&st,WNOHANG);
            if (w==pid) {
                child_done=1;
                if (WIFEXITED(st)) { child_exit=WEXITSTATUS(st); child_sig=0; }
                else if (WIFSIGNALED(st)) { child_exit=128+WTERMSIG(st); child_sig=WTERMSIG(st); }
            }
        }
    }
    if (disconnected && !child_done) {
        (void)kill(-pid,SIGTERM);
        usleep(100000);
        (void)kill(-pid,SIGKILL);
        (void)waitpid(pid,NULL,0);
        audit_event(cred,"exec_disconnect_cleanup","process_group_terminated",0);
    } else if (!child_done) {
        int st=0; while(waitpid(pid,&st,0)<0&&errno==EINTR){}
        if(WIFEXITED(st)){child_exit=WEXITSTATUS(st);child_sig=0;}
        else if(WIFSIGNALED(st)){child_exit=128+WTERMSIG(st);child_sig=WTERMSIG(st);}
    }
    {
        uint8_t status[8]; disu_put_le32(status,(uint32_t)child_exit);
        disu_put_le32(status+4,(uint32_t)child_sig);
        if (!disconnected) (void)send_frame(client,DISU_EXIT_STATUS,status,8);
    }
    audit_event(cred,"exec_exit",child_exit==0?"exit0":"exit_nonzero",child_sig);
    if (inpipe[1]>=0) close(inpipe[1]);
    if (outpipe[0]>=0) close(outpipe[0]);
    if (errpipe[0]>=0) close(errpipe[0]);
    if (master>=0) close(master);
    free_argv(argv,argc);
    return disconnected?-1:child_exit;
fail_setup:
    {
        int e=errno; uint8_t b[4]; disu_put_le32(b,(uint32_t)e);
        (void)send_frame(client,DISU_EXEC_ACK,b,4);
        audit_event(cred,"exec_spawn_failed",argv[0],e);
        if(inpipe[0]>=0)close(inpipe[0]);if(inpipe[1]>=0)close(inpipe[1]);
        if(outpipe[0]>=0)close(outpipe[0]);if(outpipe[1]>=0)close(outpipe[1]);
        if(errpipe[0]>=0)close(errpipe[0]);if(errpipe[1]>=0)close(errpipe[1]);
        if(master>=0)close(master);if(slave>=0)close(slave);
        free_argv(argv,argc); errno=e; return -1;
    }
}
static int handle_client(int fd) {
    struct ucred cred; socklen_t clen=sizeof(cred);
    if (getsockopt(fd,SOL_SOCKET,SO_PEERCRED,&cred,&clen)<0 || clen!=sizeof(cred)) {
        int e=errno?errno:EPROTO; return -e;
    }
    uint16_t type; unsigned char *payload=NULL; uint32_t len=0;
    int rr=recv_frame(fd,&type,&payload,&len);
    if (rr<=0) { free(payload); return rr; }
    int rc;
    if (type==DISU_CTL_REQ) rc=handle_ctl(fd,&cred,payload,len);
    else if (type==DISU_EXEC_REQ) rc=spawn_exec_session(fd,&cred,payload,len);
    else {
        audit_event(&cred,"protocol_rejected","unexpected_initial_opcode",EPROTO);
        uint8_t b[4]; disu_put_le32(b,EPROTO);
        (void)send_frame(fd,type==DISU_CTL_REQ?DISU_CTL_RESP:DISU_EXEC_ACK,b,4);
        rc=-EPROTO;
    }
    free(payload);
    return rc;
}
static void daemonize_self(void) {
    pid_t p=fork();
    if (p<0) { perror("fork"); exit(1); }
    if (p>0) _exit(0);
    if (setsid()<0) _exit(1);
    p=fork();
    if (p<0) _exit(1);
    if (p>0) _exit(0);
    chdir("/");
    umask(0077);
    int logfd=open(DEFAULT_DIR "/daemon.log",O_WRONLY|O_CREAT|O_APPEND,0600);
    if(logfd>=0){dup2(logfd,STDOUT_FILENO);dup2(logfd,STDERR_FILENO);if(logfd>2)close(logfd);}
    int nullfd=open("/dev/null",O_RDONLY);
    if(nullfd>=0){dup2(nullfd,STDIN_FILENO);if(nullfd>2)close(nullfd);}
}
int main(int argc,char **argv) {
    int daemon_mode=0;
    uint32_t admin_uid=(uint32_t)getuid();
    for(int i=1;i<argc;i++) {
        if(!strcmp(argv[i],"--daemon")) daemon_mode=1;
        else if(!strcmp(argv[i],"--socket")&&i+1<argc) snprintf(g_socket,sizeof(g_socket),"%s",argv[++i]);
        else if(!strcmp(argv[i],"--policy")&&i+1<argc) snprintf(g_policy,sizeof(g_policy),"%s",argv[++i]);
        else if(!strcmp(argv[i],"--audit")&&i+1<argc) snprintf(g_audit,sizeof(g_audit),"%s",argv[++i]);
        else if(!strcmp(argv[i],"--pid")&&i+1<argc) snprintf(g_pid,sizeof(g_pid),"%s",argv[++i]);
        else if(!strcmp(argv[i],"--admin-uid")&&i+1<argc) admin_uid=(uint32_t)strtoul(argv[++i],NULL,10);
        else { fprintf(stderr,"usage: %s [--daemon] [--admin-uid UID] [--socket PATH] [--policy PATH] [--audit PATH] [--pid PATH]\n",argv[0]); return 64; }
    }
    if(strlen(g_socket)>=sizeof(((struct sockaddr_un*)0)->sun_path)) return 64;
    if(daemon_mode) daemonize_self();
    umask(0077);
    if(mkdir(DEFAULT_DIR,0755)<0 && errno!=EEXIST){perror("mkdir disu");return 1;}
    (void)chown(DEFAULT_DIR,0,0); (void)chmod(DEFAULT_DIR,0711);
    struct policy p;
    if(load_policy(&p,admin_uid)<0){perror("policy");return 1;}
    if(access(g_audit,F_OK)<0){int af=open(g_audit,O_WRONLY|O_CREAT|O_APPEND,0600);if(af>=0){fchown(af,0,0);fchmod(af,0600);close(af);}}
    struct stat st;
    if(lstat(g_socket,&st)==0){if(!S_ISSOCK(st.st_mode)){fprintf(stderr,"refusing to unlink non-socket %s\n",g_socket);return 1;}unlink(g_socket);}
    listener=socket(AF_UNIX,SOCK_STREAM|SOCK_CLOEXEC,0);
    if(listener<0){perror("socket");return 1;}
    struct sockaddr_un addr;memset(&addr,0,sizeof(addr));addr.sun_family=AF_UNIX;
    snprintf(addr.sun_path,sizeof(addr.sun_path),"%s",g_socket);
    if(bind(listener,(struct sockaddr*)&addr,sizeof(addr))<0){perror("bind");return 1;}
    if(chown(g_socket,0,0)<0||chmod(g_socket,0666)<0||listen(listener,32)<0){perror("chmod/listen");unlink(g_socket);return 1;}
    int pf=open(g_pid,O_WRONLY|O_CREAT|O_TRUNC,0600);
    if(pf>=0){dprintf(pf,"%ld\n",(long)getpid());fchown(pf,0,0);fchmod(pf,0600);close(pf);}
    struct sigaction sa;memset(&sa,0,sizeof(sa));sa.sa_handler=on_signal;sigemptyset(&sa.sa_mask);
    sigaction(SIGTERM,&sa,NULL);sigaction(SIGINT,&sa,NULL);signal(SIGPIPE,SIG_IGN);
    audit_event(&(struct ucred){.uid=0,.gid=0,.pid=getpid()},"daemon_start","toolbox_broker",0);
    while(!stopping) {
        int c=accept4(listener,NULL,NULL,SOCK_CLOEXEC);
        if(c<0){if(errno==EINTR)continue;if(stopping||errno==EBADF)break;continue;}
        pid_t child=fork();
        if(child==0){close(listener);int cr=handle_client(c);close(c);_exit(cr<0?1:cr>255?255:cr);}
        close(c);
        while(waitpid(-1,NULL,WNOHANG)>0){}
    }
    if(listener>=0)close(listener);
    unlink(g_socket);unlink(g_pid);
    audit_event(&(struct ucred){.uid=0,.gid=0,.pid=getpid()},"daemon_stop","shutdown",0);
    return 0;
}
