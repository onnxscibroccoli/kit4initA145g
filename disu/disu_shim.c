#define _GNU_SOURCE
#include "disu_proto.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <termios.h>
#include <unistd.h>

#define DISU_DEFAULT_SOCKET "/data/local/tmp/disu/su.sock"
#define DISU_VERSION_TEXT "DISU su 0.2.0"
#define MAX_ARGS 128
#define MAX_ENV 128
#define MAX_ENV_BYTES 32768u
#define MAX_REQUEST DISU_MAX_PAYLOAD

extern char **environ;

static volatile sig_atomic_t pending_signal;
static volatile sig_atomic_t pending_winch;
static void on_signal(int sig) {
    if (sig == SIGWINCH) pending_winch = 1;
    else pending_signal = sig;
}
static int io_full(int fd, void *buf, size_t n, int wr) {
    unsigned char *p=buf;
    while(n) {
        ssize_t r=wr?send(fd,p,n,MSG_NOSIGNAL):recv(fd,p,n,0);
        if(r<0&&errno==EINTR)continue;
        if(r<=0)return -1;
        p+=(size_t)r;n-=(size_t)r;
    }
    return 0;
}
static int write_fd_full(int fd, const void *buf, size_t n) {
    const unsigned char *p = (const unsigned char *)buf;
    while (n > 0) {
        ssize_t written = write(fd, p, n);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) {
            if (written == 0) errno = EIO;
            return -1;
        }
        p += (size_t)written;
        n -= (size_t)written;
    }
    return 0;
}
static int send_frame(int fd,uint16_t type,const void *data,uint32_t len) {
    unsigned char h[DISU_HEADER_SIZE];
    disu_put_le32(h,DISU_MAGIC);disu_put_le16(h+4,DISU_VERSION);
    disu_put_le16(h+6,type);disu_put_le32(h+8,len);
    if(io_full(fd,h,sizeof(h),1)<0)return -1;
    return len?io_full(fd,(void *)data,len,1):0;
}
static int recv_frame(int fd,uint16_t *type,unsigned char **data,uint32_t *len) {
    if (data == NULL || type == NULL || len == NULL) { errno = EINVAL; return -1; }
    *data = NULL;
    unsigned char h[DISU_HEADER_SIZE];
    if(io_full(fd,h,sizeof(h),0)<0)return -1;
    if(disu_get_le32(h)!=DISU_MAGIC||disu_get_le16(h+4)!=DISU_VERSION){errno=EPROTO;return -1;}
    *type=disu_get_le16(h+6);*len=disu_get_le32(h+8);
    if(*len>DISU_MAX_PAYLOAD){errno=EOVERFLOW;return -1;}
    *data=NULL;
    if(*len){*data=malloc(*len);if(!*data)return -1;if(io_full(fd,*data,*len,0)<0){free(*data);*data=NULL;return -1;}}
    return 0;
}
static int connect_broker(const char *path) {
    int fd=socket(AF_UNIX,SOCK_STREAM|SOCK_CLOEXEC,0);
    if(fd<0)return -1;
    struct sockaddr_un a;memset(&a,0,sizeof(a));a.sun_family=AF_UNIX;
    if(strlen(path)>=sizeof(a.sun_path)){close(fd);errno=ENAMETOOLONG;return -1;}
    strcpy(a.sun_path,path);
    if(connect(fd,(struct sockaddr *)&a,sizeof(a))<0){int e=errno;close(fd);errno=e;return -1;}
    return fd;
}
static int parse_target_uid(const char *text, uint32_t *uid) {
    if (!text || !*text || !uid) return -1;
    for (const unsigned char *p = (const unsigned char *)text; *p; ++p) {
        if (*p < '0' || *p > '9') return -1;
    }
    errno = 0;
    char *end = NULL;
    unsigned long value = strtoul(text, &end, 10);
    /* UINT32_MAX is the wire sentinel for the default root target. */
    if (errno == ERANGE || end == text || !end || *end != '\0' ||
        value >= UINT32_MAX) return -1;
    *uid = (uint32_t)value;
    return 0;
}

static int has_env_assignment(const char *item) {
    if (!item) return 0;
    const char *equals = strchr(item, '=');
    return equals && equals != item;
}

static void usage(const char *p) {
    fprintf(stderr,
      "Usage: %s [-l|-] [-p|-m] [-s SHELL] [-mm|-M] [-u UID] [-g GID] [-c COMMAND] [--] [COMMAND [ARG...]]\n"
      "       %s -v | --help\n"
      "DISU brokered superuser client. Authorization is controlled by SO_PEERCRED UID policy.\n",p,p);
}
int main(int argc,char **argv) {
    const char *socket_path=getenv("DISU_SOCKET");
    if(!socket_path||!*socket_path)socket_path=DISU_DEFAULT_SOCKET;
    const char *shell="/system/bin/sh", *command=NULL;
    uint32_t flags=0, target_uid=UINT32_MAX, target_gid=UINT32_MAX;
    int i=1;
    while(i<argc) {
        const char *a=argv[i];
        if(!strcmp(a,"--")){i++;break;}
        if(!strcmp(a,"--help")){usage(argv[0]);return 0;}
        if(!strcmp(a,"-v")||!strcmp(a,"-V")){puts(DISU_VERSION_TEXT);return 0;}
        if(!strcmp(a,"-l")||!strcmp(a,"-")){flags|=DISU_EXEC_LOGIN;i++;continue;}
        if(!strcmp(a,"-p")||!strcmp(a,"-m")){flags|=DISU_EXEC_PRESERVE_ENV;i++;continue;}
        if(!strcmp(a,"-mm")||!strcmp(a,"-M")){flags|=DISU_EXEC_MOUNT_NS;i++;continue;}
        if(!strcmp(a,"-s")&&i+1<argc){shell=argv[i+1];i+=2;continue;}
        if(!strcmp(a,"-c")&&i+1<argc){command=argv[i+1];i+=2;continue;}
        if(!strcmp(a,"-u")&&i+1<argc){
            if(parse_target_uid(argv[i+1], &target_uid)<0){
                fprintf(stderr,"su: invalid UID\n");
                return 64;
            }
            i+=2;continue;
        }
        if(!strcmp(a,"-g")&&i+1<argc){
            if(parse_target_uid(argv[i+1], &target_gid)<0){
                fprintf(stderr,"su: invalid GID\n");
                return 64;
            }
            i+=2;continue;
        }
        if(a[0]=='-'&&a[1]&&strcmp(a,"-")){fprintf(stderr,"su: unsupported option: %s\n",a);usage(argv[0]);return 64;}
        break;
    }
    char *cmdv[MAX_ARGS+1];int n=0;
    if(command) {
        if(i<argc) { fprintf(stderr,"su: arguments after -c are unsupported\n"); return 64; }
        cmdv[n++]=(char *)shell;cmdv[n++]="-c";cmdv[n++]=(char *)command;
    } else if(i<argc) {
        while(i<argc&&n<MAX_ARGS)cmdv[n++]=argv[i++];
        if(i<argc){fprintf(stderr,"su: too many arguments\n");return 64;}
    } else {
        cmdv[n++]=(char *)shell;
    }
    cmdv[n]=NULL;
    if(flags&DISU_EXEC_PTY){} /* Explicitly set below from TTY state. */
    const char *force_pty = getenv("DISU_FORCE_PTY");
    int use_pty = force_pty && !strcmp(force_pty, "1") &&
                  isatty(STDIN_FILENO) && isatty(STDOUT_FILENO);
    if(use_pty)flags|=DISU_EXEC_PTY;

    size_t total=20;
    for(int k=0;k<n;k++){size_t z=strlen(cmdv[k]);if(z>MAX_REQUEST||total+4+z>MAX_REQUEST){fprintf(stderr,"su: argv too large\n");return 64;}total+=4+z;}
    uint32_t envc=0;
    size_t env_bytes=0;
    if((flags&DISU_EXEC_PRESERVE_ENV) || target_gid!=UINT32_MAX){
        total+=12; /* extension magic, target GID, and environment count */
        if(flags&DISU_EXEC_PRESERVE_ENV) for(char **item=environ;item&&*item;item++){
            size_t z=strlen(*item);
            if(!has_env_assignment(*item)) continue;
            if(z>4096||envc>=MAX_ENV||env_bytes+z>MAX_ENV_BYTES||total+4+z>MAX_REQUEST){
                fprintf(stderr,"su: caller environment exceeds safe transport bounds\n");
                return 64;
            }
            envc++;
            env_bytes+=z;
            total+=4+z;
        }
    }
    if(total>MAX_REQUEST){fprintf(stderr,"su: request too large\n");return 64;}
    unsigned char *payload=calloc(1,total);
    if(!payload)return 1;
    disu_put_le32(payload,flags);disu_put_le32(payload+4,target_uid);
    disu_put_le32(payload+8,(uint32_t)n);
    struct winsize ws={0};
    if(use_pty){
        if(ioctl(STDIN_FILENO,TIOCGWINSZ,&ws)<0){memset(&ws,0,sizeof(ws));}
        if(ws.ws_row==0)ws.ws_row=24;
        if(ws.ws_col==0)ws.ws_col=80;
        if(ws.ws_row>500)ws.ws_row=500;
        if(ws.ws_col>500)ws.ws_col=500;
        disu_put_le16(payload+12,ws.ws_row);disu_put_le16(payload+14,ws.ws_col);
        disu_put_le16(payload+16,ws.ws_xpixel);disu_put_le16(payload+18,ws.ws_ypixel);
    }
    size_t off=20;
    for(int k=0;k<n;k++){uint32_t z=(uint32_t)strlen(cmdv[k]);disu_put_le32(payload+off,z);off+=4;memcpy(payload+off,cmdv[k],z);off+=z;}
    if((flags&DISU_EXEC_PRESERVE_ENV) || target_gid!=UINT32_MAX){
        disu_put_le32(payload+off,DISU_EXEC_EXT_MAGIC);off+=4; /* XTE3 */
        disu_put_le32(payload+off,target_gid);off+=4;
        disu_put_le32(payload+off,envc);off+=4;
        if(flags&DISU_EXEC_PRESERVE_ENV) for(char **item=environ;item&&*item;item++){
            if(!has_env_assignment(*item)) continue;
            uint32_t z=(uint32_t)strlen(*item);
            disu_put_le32(payload+off,z);off+=4;
            memcpy(payload+off,*item,z);off+=z;
        }
    }
    if(off!=total){fprintf(stderr,"su: internal request length mismatch\n");free(payload);return 70;}

    int fd=connect_broker(socket_path);
    if(fd<0){fprintf(stderr,"su: broker connect %s: %s (errno=%d)\n",socket_path,strerror(errno),errno);free(payload);return 125;}
    if(send_frame(fd,DISU_EXEC_REQ,payload,(uint32_t)total)<0){fprintf(stderr,"su: request: %s\n",strerror(errno));close(fd);free(payload);return 125;}
    free(payload);
    uint16_t typ;unsigned char *b=NULL;uint32_t len=0;
    if(recv_frame(fd,&typ,&b,&len)<0||typ!=DISU_EXEC_ACK||len!=4){
        fprintf(stderr,"su: invalid broker acknowledgement\n");free(b);close(fd);return 125;
    }
    int ack=(int)disu_get_le32(b);free(b);b=NULL;
    if(ack){fprintf(stderr,"su: authorization/spawn denied: %s (errno=%d)\n",strerror(ack),ack);close(fd);return ack==EACCES?126:125;}

    struct termios saved_termios;
    int raw_enabled=0;
    if(use_pty && tcgetattr(STDIN_FILENO,&saved_termios)==0){
        struct termios raw=saved_termios;
        cfmakeraw(&raw);
        if(tcsetattr(STDIN_FILENO,TCSAFLUSH,&raw)==0)raw_enabled=1;
    }
    signal(SIGPIPE,SIG_IGN);
    struct sigaction sa;memset(&sa,0,sizeof(sa));sa.sa_handler=on_signal;sigemptyset(&sa.sa_mask);
    sigaction(SIGINT,&sa,NULL);sigaction(SIGTERM,&sa,NULL);sigaction(SIGHUP,&sa,NULL);
    sigaction(SIGQUIT,&sa,NULL);sigaction(SIGTSTP,&sa,NULL);sigaction(SIGWINCH,&sa,NULL);
    int stdin_open=1,done=0,exit_code=125;
    while(!done) {
        if(pending_signal){uint8_t s[4];disu_put_le32(s,(uint32_t)pending_signal);(void)send_frame(fd,DISU_SIGNAL_FWD,s,4);pending_signal=0;}
        if(pending_winch&&use_pty){
            struct winsize nw={0};(void)ioctl(STDIN_FILENO,TIOCGWINSZ,&nw);
            uint8_t z[8];disu_put_le16(z,nw.ws_row);disu_put_le16(z+2,nw.ws_col);
            disu_put_le16(z+4,nw.ws_xpixel);disu_put_le16(z+6,nw.ws_ypixel);
            (void)send_frame(fd,DISU_WIN_RESIZE,z,8);pending_winch=0;
        }
        struct pollfd p[2];
        p[0]=(struct pollfd){.fd=fd,.events=POLLIN|POLLHUP|POLLERR};
        p[1]=(struct pollfd){.fd=stdin_open?STDIN_FILENO:-1,.events=POLLIN|POLLHUP};
        int pr=poll(p,2,100);
        if(pr<0){if(errno==EINTR)continue;break;}
        if(p[0].revents&(POLLHUP|POLLERR|POLLNVAL))break;
        if(p[0].revents&POLLIN){
            if(recv_frame(fd,&typ,&b,&len)<0)break;
            if (typ == DISU_STDOUT_DATA) {
                if (len && write_fd_full(STDOUT_FILENO, b, len) < 0) {
                    exit_code = 125;
                    done = 1;
                }
            } else if (typ == DISU_STDERR_DATA) {
                if (len && write_fd_full(STDERR_FILENO, b, len) < 0) {
                    exit_code = 125;
                    done = 1;
                }
            }
            else if(typ==DISU_EXIT_STATUS&&len==8){
                uint32_t code=disu_get_le32(b),sig=disu_get_le32(b+4);
                exit_code=sig?128+(int)sig:(int)code;done=1;
            } else { errno=EPROTO; exit_code=125; done=1; }
            free(b);b=NULL;
        }
        if(stdin_open&&(p[1].revents&(POLLIN|POLLHUP))){
            unsigned char buf[8192];ssize_t nr=read(STDIN_FILENO,buf,sizeof(buf));
            if(nr>0){if(send_frame(fd,DISU_STDIN_DATA,buf,(uint32_t)nr)<0)break;}
            else if(nr==0){(void)send_frame(fd,DISU_STDIN_DATA,NULL,0);stdin_open=0;}
        }
    }
    if (b != NULL) { free(b); b = NULL; }
    if(raw_enabled)(void)tcsetattr(STDIN_FILENO,TCSANOW,&saved_termios);
    close(fd);
    return exit_code;
}
