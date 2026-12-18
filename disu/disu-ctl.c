#define _GNU_SOURCE
#include "disu_proto.h"
#include <errno.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

static int io_full(int fd, void *buf, size_t n, int writing) {
    unsigned char *p = buf;
    while (n) {
        ssize_t r = writing ? write(fd, p, n) : read(fd, p, n);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) return -1;
        p += (size_t)r; n -= (size_t)r;
    }
    return 0;
}
static void usage(const char *p) {
    fprintf(stderr,
      "Usage: %s [--socket PATH] status\n"
      "       %s [--socket PATH] grant --uid UID --ttl SECONDS\n"
      "       %s [--socket PATH] deny --uid UID\n"
      "       %s [--socket PATH] allow-all-cli --confirm I_ACCEPT_ROOT_RISK\n"
      "allow-all-cli applies only to the authenticated CLI principal; it must never\n"
      "grant all Android application UIDs. Default policy is deny.\n", p,p,p,p);
}
int main(int argc, char **argv) {
    const char *path = "/data/local/tmp/disu/su.sock";
    int i=1;
    if (i+1<argc && !strcmp(argv[i],"--socket")) { path=argv[i+1]; i+=2; }
    if (i>=argc) { usage(argv[0]); return 64; }
    char payload[1024];
    if (!strcmp(argv[i],"status") && i+1==argc) {
        snprintf(payload,sizeof(payload),"{\"op\":\"status\"}");
    } else if (!strcmp(argv[i],"grant")) {
        uint64_t uid=UINT64_MAX, ttl=0;
        for (i++; i<argc; i++) {
            if (!strcmp(argv[i],"--uid") && i+1<argc) uid=strtoull(argv[++i],NULL,10);
            else if (!strcmp(argv[i],"--ttl") && i+1<argc) ttl=strtoull(argv[++i],NULL,10);
            else { usage(argv[0]); return 64; }
        }
        if (uid==UINT64_MAX || uid>UINT32_MAX || ttl==0 || ttl>86400) {
            fprintf(stderr,"Invalid UID or TTL (1..86400 seconds required).\n"); return 64;
        }
        snprintf(payload,sizeof(payload),"{\"op\":\"grant\",\"uid\":%" PRIu64 ",\"ttl\":%" PRIu64 "}",uid,ttl);
    } else if (!strcmp(argv[i],"deny")) {
        uint64_t uid=UINT64_MAX;
        if (i+3!=argc || strcmp(argv[i+1],"--uid")) { usage(argv[0]); return 64; }
        uid=strtoull(argv[i+2],NULL,10);
        if (uid>UINT32_MAX) { fprintf(stderr,"Invalid UID.\n"); return 64; }
        snprintf(payload,sizeof(payload),"{\"op\":\"deny\",\"uid\":%" PRIu64 "}",uid);
    } else if (!strcmp(argv[i],"allow-all-cli")) {
        if (i+3!=argc || strcmp(argv[i+1],"--confirm") ||
            strcmp(argv[i+2],"I_ACCEPT_ROOT_RISK")) { usage(argv[0]); return 64; }
        fprintf(stderr,
          "!!! SECURITY WARNING !!!\n"
          "This enables unrestricted root execution for the authenticated CLI principal.\n"
          "It does NOT authorize every Android app. Treat this as equivalent to an\n"
          "unrestricted local superuser shell. Use only on a device you control.\n");
        snprintf(payload,sizeof(payload),"{\"op\":\"allow_all_cli\",\"confirmed\":true}");
    } else { usage(argv[0]); return 64; }

    int fd=socket(AF_UNIX,SOCK_STREAM|SOCK_CLOEXEC,0);
    if(fd<0){perror("socket");return 1;}
    struct sockaddr_un a; memset(&a,0,sizeof(a)); a.sun_family=AF_UNIX;
    if(strlen(path)>=sizeof(a.sun_path)){fprintf(stderr,"socket path too long\n");close(fd);return 64;}
    strcpy(a.sun_path,path);
    if(connect(fd,(struct sockaddr*)&a,sizeof(a))<0){perror("connect");close(fd);return 1;}
    size_t len=strlen(payload);
    unsigned char h[DISU_HEADER_SIZE];
    disu_put_le32(h,DISU_MAGIC); disu_put_le16(h+4,DISU_VERSION);
    disu_put_le16(h+6,DISU_CTL_REQ); disu_put_le32(h+8,(uint32_t)len);
    if(io_full(fd,h,sizeof(h),1)||io_full(fd,payload,len,1)){perror("write");close(fd);return 1;}
    if(io_full(fd,h,sizeof(h),0)){fprintf(stderr,"daemon closed without response\n");close(fd);return 1;}
    uint32_t magic=disu_get_le32(h), n=disu_get_le32(h+8);
    uint16_t ver=disu_get_le16(h+4), type=disu_get_le16(h+6);
    if(magic!=DISU_MAGIC||ver!=DISU_VERSION||n>DISU_MAX_PAYLOAD){fprintf(stderr,"invalid response frame\n");close(fd);return 1;}
    char *reply=calloc((size_t)n+1,1);
    if(!reply){close(fd);return 1;}
    if(n&&io_full(fd,reply,n,0)){fprintf(stderr,"truncated response\n");free(reply);close(fd);return 1;}
    close(fd);
    if(type!=DISU_CTL_RESP){fprintf(stderr,"control protocol unavailable (response opcode 0x%02x)\n",type);free(reply);return 69;}
    puts(reply); free(reply); return 0;
}
