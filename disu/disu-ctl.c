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

#define DEFAULT_SOCKET "/data/local/tmp/disu/su.sock"
static int io_full(int fd,void *buf,size_t n,int wr){
    unsigned char *p=buf;
    while(n){
        ssize_t r=wr?send(fd,p,n,MSG_NOSIGNAL):recv(fd,p,n,0);
        if(r<0&&errno==EINTR)continue;
        if(r<=0)return -1;
        p+=r;
        n-=r;
    }
    return 0;
}
static int frame(int fd,uint16_t type,const void *data,uint32_t len,int wr){
    unsigned char h[DISU_HEADER_SIZE];
    if(wr){
        disu_put_le32(h,DISU_MAGIC);
        disu_put_le16(h+4,DISU_VERSION);
        disu_put_le16(h+6,type);
        disu_put_le32(h+8,len);
        if(io_full(fd,h,12,1)<0)return -1;
        return len?io_full(fd,(void *)data,len,1):0;
    }
    if(io_full(fd,h,12,0)<0)return -1;
    if(disu_get_le32(h)!=DISU_MAGIC||disu_get_le16(h+4)!=DISU_VERSION){
        errno=EPROTO;
        return -1;
    }
    return 0;
}
static int valid_module_id(const char *s){
    if(!s||!*s||strlen(s)>64)return 0;
    if(!((*s>='a'&&*s<='z')||(*s>='A'&&*s<='Z')||(*s>='0'&&*s<='9')))return 0;
    for(const unsigned char *p=(const unsigned char *)s;*p;p++)
        if(!((*p>='a'&&*p<='z')||(*p>='A'&&*p<='Z')||(*p>='0'&&*p<='9')||*p=='.'||*p=='_'||*p=='-'))return 0;
    return 1;
}
static int valid_request_id(const char *s){
    if(!s||!*s||strlen(s)>48)return 0;
    for(const unsigned char *p=(const unsigned char *)s;*p;p++)
        if(!((*p>='a'&&*p<='z')||(*p>='0'&&*p<='9')||*p=='-'))return 0;
    return 1;
}
static int valid_sha256(const char *s){
    if(!s||strlen(s)!=64)return 0;
    for(const unsigned char *p=(const unsigned char *)s;*p;p++)
        if(!((*p>='0'&&*p<='9')||(*p>='a'&&*p<='f')))return 0;
    return 1;
}
static int valid_module_path(const char *path,const char *base){
    char prefix[768];
    if(!path||!base||snprintf(prefix,sizeof(prefix),"%s/quarantine/",base)>=(int)sizeof(prefix))return 0;
    size_t n=strlen(prefix);
    if(strncmp(path,prefix,n)||!path[n]||strlen(path)>1024)return 0;
    const char *name=path+n;
    if(!strcmp(name,".")||!strcmp(name,"..")||strstr(name,"..")||strchr(name,'/'))return 0;
    for(const unsigned char *p=(const unsigned char *)name;*p;p++)
        if(!((*p>='a'&&*p<='z')||(*p>='A'&&*p<='Z')||(*p>='0'&&*p<='9')||*p=='.'||*p=='_'||*p=='-'))return 0;
    return 1;
}
static void usage(const char *p){
    fprintf(stderr,"Usage: %s [--socket PATH] status|list|log [--tail N]\n"
      "       %s [--socket PATH] grant --uid UID (--ttl SECONDS | --always)\n"
      "       %s [--socket PATH] deny --uid UID\n"
      "       %s [--socket PATH] request-list\n"
      "       %s [--socket PATH] request-decide --id ID --decision allow_once|allow_always|grant|deny [--ttl SECONDS] [--confirm I_ACCEPT_PERSISTENT_ROOT_RISK]\n"
      "       %s [--socket PATH] manager-uid --uid UID\n"
      "       %s [--socket PATH] allow-all-cli --confirm I_ACCEPT_ROOT_RISK\n"
      "       %s [--socket PATH] module-install --id ID --path QUARANTINE_FILE --sha256 SHA256\n"
      "       %s [--socket PATH] module-enable|module-disable|module-remove|module-inspect --id ID\n"
      "       %s [--socket PATH] module-list|modules-disable-all\n",p,p,p,p,p,p,p,p,p,p);
}
int main(int argc,char **argv){
    const char *path=getenv("DISU_SOCKET");
    if(!path||!*path)path=DEFAULT_SOCKET;
    int i=1;
    if(i+1<argc&&!strcmp(argv[i],"--socket")){path=argv[i+1];i+=2;}
    if(i>=argc){usage(argv[0]);return 64;}
    char req[2048]={0};
    const char *op=argv[i++];
    if(!strcmp(op,"status")||!strcmp(op,"list")){
        if(i!=argc)return 64;
        snprintf(req,sizeof(req),"{\"op\":\"%s\"}",op);
    } else if(!strcmp(op,"request-list")){
        if(i!=argc)return 64;
        snprintf(req,sizeof(req),"{\"op\":\"request_list\"}");
    } else if(!strcmp(op,"request-decide")){
        const char *id=NULL,*decision=NULL,*confirm=NULL;
        uint64_t ttl=0;
        while(i<argc){
            if(!strcmp(argv[i],"--id")&&i+1<argc){id=argv[i+1];i+=2;}
            else if(!strcmp(argv[i],"--decision")&&i+1<argc){decision=argv[i+1];i+=2;}
            else if(!strcmp(argv[i],"--ttl")&&i+1<argc){ttl=strtoull(argv[i+1],NULL,10);i+=2;}
            else if(!strcmp(argv[i],"--confirm")&&i+1<argc){confirm=argv[i+1];i+=2;}
            else{usage(argv[0]);return 64;}
        }
        if(!valid_request_id(id)||!decision)return 64;
        if(!strcmp(decision,"allow_once")||!strcmp(decision,"allow_always")||!strcmp(decision,"deny")){
            if(ttl!=0)return 64;
            if(!strcmp(decision,"allow_always")){
                if(!confirm||strcmp(confirm,"I_ACCEPT_PERSISTENT_ROOT_RISK"))return 64;
                snprintf(req,sizeof(req),"{\"op\":\"request_decide\",\"id\":\"%s\",\"decision\":\"%s\",\"confirm\":\"I_ACCEPT_PERSISTENT_ROOT_RISK\"}",id,decision);
            } else {
                if(confirm)return 64;
                snprintf(req,sizeof(req),"{\"op\":\"request_decide\",\"id\":\"%s\",\"decision\":\"%s\"}",id,decision);
            }
        } else if(!strcmp(decision,"grant")){
            if(ttl<60||ttl>31536000)return 64;
            snprintf(req,sizeof(req),"{\"op\":\"request_decide\",\"id\":\"%s\",\"decision\":\"grant\",\"ttl\":%" PRIu64 "}",id,ttl);
        } else {
            return 64;
        }
    } else if(!strcmp(op,"log")){
        uint64_t tail=50;
        if(i<argc){
            if(i+2!=argc||strcmp(argv[i],"--tail")){usage(argv[0]);return 64;}
            tail=strtoull(argv[i+1],NULL,10);
        }
        if(tail<1||tail>200)return 64;
        snprintf(req,sizeof(req),"{\"op\":\"log\",\"tail\":%" PRIu64 "}",tail);
    } else if(!strcmp(op,"grant")||!strcmp(op,"deny")||!strcmp(op,"manager-uid")){
        uint64_t uid=UINT64_MAX,ttl=0;
        int always=0;
        while(i<argc){
            if(!strcmp(argv[i],"--uid")&&i+1<argc){uid=strtoull(argv[i+1],NULL,10);i+=2;}
            else if(!strcmp(argv[i],"--ttl")&&i+1<argc){ttl=strtoull(argv[i+1],NULL,10);i+=2;}
            else if(!strcmp(argv[i],"--always")){always=1;i++;}
            else{usage(argv[0]);return 64;}
        }
        if(uid>UINT32_MAX)return 64;
        if(!strcmp(op,"grant")){
            if(always){
                if(ttl!=0)return 64;
                snprintf(req,sizeof(req),"{\"op\":\"grant\",\"uid\":%" PRIu64 ",\"permanent\":true}",uid);
            } else {
                if(!ttl||ttl>31536000)return 64;
                snprintf(req,sizeof(req),"{\"op\":\"grant\",\"uid\":%" PRIu64 ",\"ttl\":%" PRIu64 "}",uid,ttl);
            }
        } else if(!strcmp(op,"deny")){
            if(always||ttl)return 64;
            snprintf(req,sizeof(req),"{\"op\":\"deny\",\"uid\":%" PRIu64 "}",uid);
        } else {
            if(always||ttl)return 64;
            snprintf(req,sizeof(req),"{\"op\":\"manager_uid\",\"uid\":%" PRIu64 "}",uid);
        }
    } else if(!strcmp(op,"allow-all-cli")){
        if(i+2!=argc||strcmp(argv[i],"--confirm")||strcmp(argv[i+1],"I_ACCEPT_ROOT_RISK")){usage(argv[0]);return 64;}
        fprintf(stderr,"WARNING: this grants root execution only to the configured admin UID.\n");
        snprintf(req,sizeof(req),"{\"op\":\"allow_all_cli\",\"confirm\":\"I_ACCEPT_ROOT_RISK\"}");
    } else if(!strcmp(op,"module-list")){
        if(i!=argc)return 64;
        snprintf(req,sizeof(req),"{\"op\":\"module_list\"}");
    } else if(!strcmp(op,"module-install")){
        const char *id=NULL,*module_path=NULL,*sha=NULL;
        while(i<argc){
            if(!strcmp(argv[i],"--id")&&i+1<argc){id=argv[i+1];i+=2;}
            else if(!strcmp(argv[i],"--path")&&i+1<argc){module_path=argv[i+1];i+=2;}
            else if(!strcmp(argv[i],"--sha256")&&i+1<argc){sha=argv[i+1];i+=2;}
            else{usage(argv[0]);return 64;}
        }
        const char *base=getenv("DISU_BASE");
        if(!base||!*base)base="/data/local/tmp/disu";
        if(!valid_module_id(id)||!valid_sha256(sha)||!valid_module_path(module_path,base))return 64;
        if(snprintf(req,sizeof(req),"{\"op\":\"module_install\",\"id\":\"%s\",\"path\":\"%s\",\"sha256\":\"%s\"}",id,module_path,sha)>=(int)sizeof(req))return 64;
    } else if(!strcmp(op,"module-enable")||!strcmp(op,"module-disable")||!strcmp(op,"module-remove")||!strcmp(op,"module-inspect")){
        const char *id=NULL;
        if(i+2!=argc||strcmp(argv[i],"--id"))return 64;
        id=argv[i+1];
        if(!valid_module_id(id))return 64;
        const char *rpc=!strcmp(op,"module-enable")?"module_enable":!strcmp(op,"module-disable")?"module_disable":!strcmp(op,"module-remove")?"module_remove":"module_inspect";
        snprintf(req,sizeof(req),"{\"op\":\"%s\",\"id\":\"%s\"}",rpc,id);
    } else if(!strcmp(op,"modules-disable-all")){
        if(i!=argc)return 64;
        snprintf(req,sizeof(req),"{\"op\":\"modules_disable_all\"}");
    } else {
        usage(argv[0]);
        return 64;
    }

    int fd=socket(AF_UNIX,SOCK_STREAM|SOCK_CLOEXEC,0);
    if(fd<0){perror("socket");return 1;}
    struct sockaddr_un a;
    memset(&a,0,sizeof(a));
    a.sun_family=AF_UNIX;
    if(strlen(path)>=sizeof(a.sun_path)){close(fd);return 64;}
    strcpy(a.sun_path,path);
    if(connect(fd,(struct sockaddr *)&a,sizeof(a))<0){
        int e=errno;
        close(fd);
        fprintf(stderr,"connect: %s (errno=%d)\n",strerror(e),e);
        return e==EACCES?13:1;
    }
    if(frame(fd,DISU_CTL_REQ,req,(uint32_t)strlen(req),1)<0){perror("request");close(fd);return 1;}
    unsigned char h[DISU_HEADER_SIZE];
    if(io_full(fd,h,12,0)<0){perror("response");close(fd);return 1;}
    if(disu_get_le32(h)!=DISU_MAGIC||disu_get_le16(h+4)!=DISU_VERSION||disu_get_le16(h+6)!=DISU_CTL_RESP){
        fprintf(stderr,"invalid control response\n");
        close(fd);
        return 1;
    }
    uint32_t len=disu_get_le32(h+8);
    if(len>DISU_MAX_PAYLOAD){fprintf(stderr,"oversized control response\n");close(fd);return 1;}
    char *resp=malloc(len+1);
    if(!resp){close(fd);return 1;}
    if(len&&io_full(fd,resp,len,0)<0){free(resp);close(fd);return 1;}
    resp[len]='\0';
    printf("%s\n",resp);
    int ok=strstr(resp,"\"ok\":true")!=NULL;
    free(resp);
    close(fd);
    return ok?0:1;
}
