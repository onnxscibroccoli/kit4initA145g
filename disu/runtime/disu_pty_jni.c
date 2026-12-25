#define _GNU_SOURCE
#include <jni.h>
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <sched.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <termios.h>
#include <unistd.h>


enum child_setup_stage {
    CHILD_STAGE_SETSID = 1,
    CHILD_STAGE_OPEN_SLAVE = 2,
    CHILD_STAGE_TIOCSCTTY = 3,
    CHILD_STAGE_DUP_STDIN = 4,
    CHILD_STAGE_DUP_STDOUT = 5,
    CHILD_STAGE_DUP_STDERR = 6,
    CHILD_STAGE_CHDIR = 7,
    CHILD_STAGE_EXECVE = 8,
    CHILD_STAGE_UNSHARE = 9,
    CHILD_STAGE_PRIVATE_MOUNTS = 10,
    CHILD_STAGE_SETGROUPS = 11,
    CHILD_STAGE_SETGID = 12,
    CHILD_STAGE_SETUID = 13
};

struct child_setup_error {
    int32_t stage;
    int32_t error_number;
};

/*
 * Called only in the fork child.  The pipe is O_CLOEXEC and the record is
 * smaller than PIPE_BUF, so the parent receives either the complete record
 * or EOF from a successful exec.  Keep this helper async-signal-safe:
 * no JNI, stdio, allocation, logging, strerror, or ART interaction.
 */
_Noreturn static void child_report_setup_error(int fd, int32_t stage, int error_number) {
    struct child_setup_error record;
    const unsigned char *bytes = (const unsigned char *)&record;
    size_t remaining = sizeof(record);
    record.stage = stage;
    record.error_number = error_number;
    while (remaining > 0) {
        ssize_t n = write(fd, bytes + (sizeof(record) - remaining), remaining);
        if (n > 0) {
            remaining -= (size_t)n;
        } else if (n < 0 && errno == EINTR) {
            continue;
        } else {
            break;
        }
    }
    _exit(126);
}

static const char *child_setup_stage_name(int32_t stage) {
    switch (stage) {
        case CHILD_STAGE_SETSID: return "setsid";
        case CHILD_STAGE_OPEN_SLAVE: return "open(slave)";
        case CHILD_STAGE_TIOCSCTTY: return "ioctl(TIOCSCTTY)";
        case CHILD_STAGE_DUP_STDIN: return "dup2(stdin)";
        case CHILD_STAGE_DUP_STDOUT: return "dup2(stdout)";
        case CHILD_STAGE_DUP_STDERR: return "dup2(stderr)";
        case CHILD_STAGE_CHDIR: return "chdir";
        case CHILD_STAGE_EXECVE: return "execve";
        case CHILD_STAGE_UNSHARE: return "unshare(CLONE_NEWNS)";
        case CHILD_STAGE_PRIVATE_MOUNTS: return "mount(MS_REC|MS_PRIVATE)";
        case CHILD_STAGE_SETGROUPS: return "setgroups";
        case CHILD_STAGE_SETGID: return "setresgid";
        case CHILD_STAGE_SETUID: return "setresuid";
        default: return "unknown";
    }
}

static void throw_child_setup_error(JNIEnv *env, int32_t stage, int error_number) {
    char message[192];
    jclass exception_class = (*env)->FindClass(env, "java/lang/IllegalStateException");
    if (exception_class == NULL) return;
    (void)snprintf(message, sizeof(message),
                   "child setup failed at %s (errno=%d)",
                   child_setup_stage_name(stage), error_number);
    (*env)->ThrowNew(env, exception_class, message);
}

static int allowed_signal(int s) {
    return s == 0 || s == 1 || s == 2 || s == 3 || s == 9 ||
           s == 15 || s == 18 || s == 19;
}

JNIEXPORT jintArray JNICALL
Java_org_onnxscibroccoli_disu_DisuPty_spawnPty(
    JNIEnv *env, jclass clazz, jobjectArray jargv, jobjectArray jenvp,
    jstring jcwd, jint rows, jint cols) {
    (void)clazz;
    if (!jargv || (*env)->GetArrayLength(env, jargv) < 1 ||
        rows < 1 || rows > 500 || cols < 1 || cols > 500) {
        errno = EINVAL; return NULL;
    }
    jsize argc = (*env)->GetArrayLength(env, jargv);
    jsize envc = jenvp ? (*env)->GetArrayLength(env, jenvp) : 0;
    if (argc > 128 || envc > 128) { errno = E2BIG; return NULL; }

    char **argv = calloc((size_t)argc + 1, sizeof(char *));
    char **envp = calloc((size_t)envc + 1, sizeof(char *));
    if (!argv || !envp) { free(argv); free(envp); errno = ENOMEM; return NULL; }
    for (jsize i = 0; i < argc; ++i) {
        jstring s = (jstring)(*env)->GetObjectArrayElement(env, jargv, i);
        if (!s) { errno = EINVAL; goto fail; }
        const char *p = (*env)->GetStringUTFChars(env, s, NULL);
        if (!p) { (*env)->DeleteLocalRef(env, s); goto fail; }
        argv[i] = strdup(p);
        (*env)->ReleaseStringUTFChars(env, s, p);
        (*env)->DeleteLocalRef(env, s);
        if (!argv[i]) { errno = ENOMEM; goto fail; }
    }
    if (argv[0] == NULL || argv[0][0] == '\0') { errno = EINVAL; goto fail; }
    for (jsize i = 0; i < envc; ++i) {
        jstring s = (jstring)(*env)->GetObjectArrayElement(env, jenvp, i);
        if (!s) { errno = EINVAL; goto fail; }
        const char *p = (*env)->GetStringUTFChars(env, s, NULL);
        if (!p) { (*env)->DeleteLocalRef(env, s); goto fail; }
        envp[i] = strdup(p);
        (*env)->ReleaseStringUTFChars(env, s, p);
        (*env)->DeleteLocalRef(env, s);
        if (!envp[i]) { errno = ENOMEM; goto fail; }
        if (!strchr(envp[i], '=')) { errno = EINVAL; goto fail; }
    }
    char *cwd = NULL;
    if (jcwd) {
        const char *p = (*env)->GetStringUTFChars(env, jcwd, NULL);
        if (!p) goto fail;
        cwd = strdup(p);
        (*env)->ReleaseStringUTFChars(env, jcwd, p);
        if (!cwd) { errno = ENOMEM; goto fail; }
    }
    int master = posix_openpt(O_RDWR | O_NOCTTY | O_CLOEXEC);
    if (master < 0) { free(cwd); goto fail; }
    if (grantpt(master) < 0 || unlockpt(master) < 0) {
        int e = errno; close(master); free(cwd); errno = e; goto fail;
    }
    char slave_name[128];
    int pe = ptsname_r(master, slave_name, sizeof(slave_name));
    if (pe != 0) { close(master); free(cwd); errno = pe; goto fail; }
    struct winsize ws;
    memset(&ws, 0, sizeof(ws)); ws.ws_row = (unsigned short)rows; ws.ws_col = (unsigned short)cols;
    if (ioctl(master, TIOCSWINSZ, &ws) < 0) {
        int e = errno; close(master); free(cwd); errno = e; goto fail;
    }
    long maxfd = sysconf(_SC_OPEN_MAX);
    if (maxfd < 0 || maxfd > 65536) maxfd = 4096;

    int child_error_pipe[2];
    if (pipe2(child_error_pipe, O_CLOEXEC) < 0) {
        int e = errno;
        close(master);
        free(cwd);
        errno = e;
        goto fail;
    }

    pid_t pid = fork();
    if (pid < 0) {
        int e = errno;
        close(child_error_pipe[0]);
        close(child_error_pipe[1]);
        close(master);
        free(cwd);
        errno = e;
        goto fail;
    }
    if (pid == 0) {
        close(child_error_pipe[0]);
        if (setsid() < 0)
            child_report_setup_error(child_error_pipe[1], CHILD_STAGE_SETSID, errno);
        int slave = open(slave_name, O_RDWR | O_NOCTTY);
        if (slave < 0)
            child_report_setup_error(child_error_pipe[1], CHILD_STAGE_OPEN_SLAVE, errno);
        if (ioctl(slave, TIOCSCTTY, 0) < 0)
            child_report_setup_error(child_error_pipe[1], CHILD_STAGE_TIOCSCTTY, errno);
        if (dup2(slave, STDIN_FILENO) < 0)
            child_report_setup_error(child_error_pipe[1], CHILD_STAGE_DUP_STDIN, errno);
        if (dup2(slave, STDOUT_FILENO) < 0)
            child_report_setup_error(child_error_pipe[1], CHILD_STAGE_DUP_STDOUT, errno);
        if (dup2(slave, STDERR_FILENO) < 0)
            child_report_setup_error(child_error_pipe[1], CHILD_STAGE_DUP_STDERR, errno);
        if (slave > STDERR_FILENO) close(slave);
        close(master);
        if (cwd && chdir(cwd) < 0)
            child_report_setup_error(child_error_pipe[1], CHILD_STAGE_CHDIR, errno);

        /*
         * Preserve only the O_CLOEXEC error-pipe writer.  On successful
         * execve the kernel closes it and the parent observes EOF.
         */
        for (int fd = 3; fd < (int)maxfd; ++fd) {
            if (fd != child_error_pipe[1]) close(fd);
        }
        execve(argv[0], argv, envp);
        child_report_setup_error(child_error_pipe[1], CHILD_STAGE_EXECVE, errno);
    }

    close(child_error_pipe[1]);
    struct child_setup_error setup_error;
    size_t error_bytes = 0;
    int pipe_read_error = 0;
    while (error_bytes < sizeof(setup_error)) {
        ssize_t n = read(child_error_pipe[0],
                         (uint8_t *)&setup_error + error_bytes,
                         sizeof(setup_error) - error_bytes);
        if (n > 0) {
            error_bytes += (size_t)n;
        } else if (n == 0) {
            break;
        } else if (errno == EINTR) {
            continue;
        } else {
            pipe_read_error = errno;
            break;
        }
    }
    close(child_error_pipe[0]);

    if (pipe_read_error != 0 || error_bytes != 0) {
        int error_number = pipe_read_error ? pipe_read_error :
                           (error_bytes == sizeof(setup_error) ?
                                setup_error.error_number : EPROTO);
        int32_t error_stage = (error_bytes == sizeof(setup_error)) ?
                              setup_error.stage : 0;
        int status = 0;
        close(master);
        if (pipe_read_error != 0 || error_bytes != sizeof(setup_error)) {
            (void)kill(-pid, SIGKILL);
            (void)kill(pid, SIGKILL);
        }
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
        free(cwd);
        for (jsize i = 0; i < argc; ++i) free(argv[i]);
        for (jsize i = 0; i < envc; ++i) free(envp[i]);
        free(argv);
        free(envp);
        throw_child_setup_error(env, error_stage, error_number);
        return NULL;
    }

    free(cwd);
    for (jsize i = 0; i < argc; ++i) free(argv[i]);
    for (jsize i = 0; i < envc; ++i) free(envp[i]);
    free(argv); free(envp);
    jint values[2] = {(jint)master, (jint)pid};
    jintArray result = (*env)->NewIntArray(env, 2);
    if (!result) { int st; close(master); kill(-pid, SIGKILL); while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {} return NULL; }
    (*env)->SetIntArrayRegion(env, result, 0, 2, values);
    return result;

fail:
    if (argv) for (jsize i = 0; i < argc; ++i) free(argv[i]);
    if (envp) for (jsize i = 0; i < envc; ++i) free(envp[i]);
    free(argv); free(envp);
    return NULL;
}

/*
 * Generic child launcher used for Gate 3 semantics.  The caller prepares all
 * Java strings and the complete environment before fork.  The child performs
 * only low-level setup, credential/namespace syscalls, descriptor wiring, and
 * execve; failures are returned through the same CLOEXEC error channel.
 * Returns {stdin_fd, stdout_fd, stderr_fd, child_pid}.  For PTY mode the first
 * two entries are the same master descriptor and stderr_fd is -1.
 */
JNIEXPORT jintArray JNICALL
Java_org_onnxscibroccoli_disu_DisuPty_spawnExec(
    JNIEnv *env, jclass clazz, jstring jexec, jobjectArray jargv,
    jobjectArray jenvp, jstring jcwd, jint rows, jint cols,
    jint target_uid, jint target_gid, jboolean mount_namespace, jboolean use_pty) {
    (void)clazz;
    char *exec_path = NULL;
    char *cwd = NULL;
    char **argv = NULL;
    char **envp = NULL;
    jsize argc = 0;
    jsize envc = 0;
    int inpipe[2] = {-1, -1};
    int outpipe[2] = {-1, -1};
    int errpipe[2] = {-1, -1};
    int master = -1;
    int error_pipe[2] = {-1, -1};
    int parent_in = -1;
    int parent_out = -1;
    int parent_err = -1;
    char slave_name[128] = {0};

    if (jexec == NULL || jargv == NULL || (*env)->GetArrayLength(env, jargv) < 1 ||
        (use_pty && (rows < 1 || rows > 500 || cols < 1 || cols > 500))) {
        errno = EINVAL;
        return NULL;
    }
    argc = (*env)->GetArrayLength(env, jargv);
    envc = jenvp ? (*env)->GetArrayLength(env, jenvp) : 0;
    if (argc > 128 || envc > 128) { errno = E2BIG; return NULL; }

    const char *exec_utf = (*env)->GetStringUTFChars(env, jexec, NULL);
    if (exec_utf == NULL) return NULL;
    exec_path = strdup(exec_utf);
    (*env)->ReleaseStringUTFChars(env, jexec, exec_utf);
    if (exec_path == NULL || exec_path[0] == '\0') { errno = EINVAL; goto fail; }

    argv = calloc((size_t)argc + 1, sizeof(char *));
    envp = calloc((size_t)envc + 1, sizeof(char *));
    if (argv == NULL || envp == NULL) { errno = ENOMEM; goto fail; }
    for (jsize i = 0; i < argc; ++i) {
        jstring item = (jstring)(*env)->GetObjectArrayElement(env, jargv, i);
        if (item == NULL) { errno = EINVAL; goto fail; }
        const char *value = (*env)->GetStringUTFChars(env, item, NULL);
        if (value == NULL) { (*env)->DeleteLocalRef(env, item); goto fail; }
        argv[i] = strdup(value);
        (*env)->ReleaseStringUTFChars(env, item, value);
        (*env)->DeleteLocalRef(env, item);
        if (argv[i] == NULL) { errno = ENOMEM; goto fail; }
    }
    if (argv[0] == NULL || argv[0][0] == '\0') { errno = EINVAL; goto fail; }
    for (jsize i = 0; i < envc; ++i) {
        jstring item = (jstring)(*env)->GetObjectArrayElement(env, jenvp, i);
        if (item == NULL) { errno = EINVAL; goto fail; }
        const char *value = (*env)->GetStringUTFChars(env, item, NULL);
        if (value == NULL) { (*env)->DeleteLocalRef(env, item); goto fail; }
        envp[i] = strdup(value);
        (*env)->ReleaseStringUTFChars(env, item, value);
        (*env)->DeleteLocalRef(env, item);
        if (envp[i] == NULL) { errno = ENOMEM; goto fail; }
        if (strchr(envp[i], '=') == NULL || envp[i][0] == '=') {
            errno = EINVAL;
            goto fail;
        }
    }
    if (jcwd != NULL) {
        const char *value = (*env)->GetStringUTFChars(env, jcwd, NULL);
        if (value == NULL) goto fail;
        cwd = strdup(value);
        (*env)->ReleaseStringUTFChars(env, jcwd, value);
        if (cwd == NULL) { errno = ENOMEM; goto fail; }
    }

    if (use_pty) {
        master = posix_openpt(O_RDWR | O_NOCTTY | O_CLOEXEC);
        if (master < 0) goto fail;
        if (grantpt(master) < 0 || unlockpt(master) < 0) goto fail;
        int pe = ptsname_r(master, slave_name, sizeof(slave_name));
        if (pe != 0) { errno = pe; goto fail; }
        struct winsize ws;
        memset(&ws, 0, sizeof(ws));
        ws.ws_row = (unsigned short)rows;
        ws.ws_col = (unsigned short)cols;
        if (ioctl(master, TIOCSWINSZ, &ws) < 0) goto fail;
    } else {
        if (pipe2(inpipe, O_CLOEXEC) < 0 ||
            pipe2(outpipe, O_CLOEXEC) < 0 ||
            pipe2(errpipe, O_CLOEXEC) < 0) goto fail;
    }
    if (pipe2(error_pipe, O_CLOEXEC) < 0) goto fail;

    long maxfd = sysconf(_SC_OPEN_MAX);
    if (maxfd < 0 || maxfd > 65536) maxfd = 4096;
    pid_t pid = fork();
    if (pid < 0) goto fail;
    if (pid == 0) {
        close(error_pipe[0]);
        if (use_pty) {
            close(master);
            if (setsid() < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_SETSID, errno);
            int slave = open(slave_name, O_RDWR | O_NOCTTY);
            if (slave < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_OPEN_SLAVE, errno);
            if (ioctl(slave, TIOCSCTTY, 0) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_TIOCSCTTY, errno);
            if (dup2(slave, STDIN_FILENO) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_DUP_STDIN, errno);
            if (dup2(slave, STDOUT_FILENO) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_DUP_STDOUT, errno);
            if (dup2(slave, STDERR_FILENO) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_DUP_STDERR, errno);
            if (slave > STDERR_FILENO) close(slave);
        } else {
            close(inpipe[1]);
            close(outpipe[0]);
            close(errpipe[0]);
            if (setsid() < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_SETSID, errno);
            if (dup2(inpipe[0], STDIN_FILENO) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_DUP_STDIN, errno);
            if (dup2(outpipe[1], STDOUT_FILENO) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_DUP_STDOUT, errno);
            if (dup2(errpipe[1], STDERR_FILENO) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_DUP_STDERR, errno);
            close(inpipe[0]);
            close(outpipe[1]);
            close(errpipe[1]);
        }

        if (mount_namespace) {
            if (unshare(CLONE_NEWNS) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_UNSHARE, errno);
            if (mount(NULL, "/", NULL, MS_REC | MS_PRIVATE, NULL) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_PRIVATE_MOUNTS, errno);
        }
        uint32_t raw_uid = (uint32_t)target_uid;
        uint32_t raw_gid = (uint32_t)target_gid;
        if (raw_uid != UINT32_MAX || raw_gid != UINT32_MAX) {
            uid_t uid = raw_uid == UINT32_MAX ? 0 : (uid_t)raw_uid;
            gid_t gid = raw_gid == UINT32_MAX ? (gid_t)uid : (gid_t)raw_gid;
            if (setgroups(0, NULL) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_SETGROUPS, errno);
            if (setresgid(gid, gid, gid) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_SETGID, errno);
            if (setresuid(uid, uid, uid) < 0)
                child_report_setup_error(error_pipe[1], CHILD_STAGE_SETUID, errno);
        }
        if (cwd != NULL && chdir(cwd) < 0)
            child_report_setup_error(error_pipe[1], CHILD_STAGE_CHDIR, errno);
        for (int fd = 3; fd < (int)maxfd; ++fd) {
            if (fd != error_pipe[1]) close(fd);
        }
        execve(exec_path, argv, envp);
        child_report_setup_error(error_pipe[1], CHILD_STAGE_EXECVE, errno);
    }

    close(error_pipe[1]);
    error_pipe[1] = -1;
    if (use_pty) {
        parent_in = master;
        parent_out = master;
        parent_err = -1;
        master = -1;
    } else {
        close(inpipe[0]); inpipe[0] = -1;
        close(outpipe[1]); outpipe[1] = -1;
        close(errpipe[1]); errpipe[1] = -1;
        parent_in = inpipe[1]; inpipe[1] = -1;
        parent_out = outpipe[0]; outpipe[0] = -1;
        parent_err = errpipe[0]; errpipe[0] = -1;
    }

    struct child_setup_error setup_error;
    size_t error_bytes = 0;
    int pipe_read_error = 0;
    while (error_bytes < sizeof(setup_error)) {
        ssize_t n = read(error_pipe[0],
                         (uint8_t *)&setup_error + error_bytes,
                         sizeof(setup_error) - error_bytes);
        if (n > 0) error_bytes += (size_t)n;
        else if (n == 0) break;
        else if (errno == EINTR) continue;
        else { pipe_read_error = errno; break; }
    }
    close(error_pipe[0]); error_pipe[0] = -1;
    if (pipe_read_error != 0 || error_bytes != 0) {
        int error_number = pipe_read_error ? pipe_read_error :
            (error_bytes == sizeof(setup_error) ? setup_error.error_number : EPROTO);
        int32_t stage = error_bytes == sizeof(setup_error) ? setup_error.stage : 0;
        if (parent_in >= 0) close(parent_in);
        if (parent_out >= 0 && parent_out != parent_in) close(parent_out);
        if (parent_err >= 0) close(parent_err);
        (void)kill(-pid, SIGKILL);
        (void)kill(pid, SIGKILL);
        int status = 0;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
        throw_child_setup_error(env, stage, error_number);
        goto fail;
    }

    free(exec_path); free(cwd);
    for (jsize i = 0; i < argc; ++i) free(argv[i]);
    for (jsize i = 0; i < envc; ++i) free(envp[i]);
    free(argv); free(envp);
    jint values[4] = {(jint)parent_in, (jint)parent_out,
                      (jint)parent_err, (jint)pid};
    jintArray result = (*env)->NewIntArray(env, 4);
    if (result == NULL) {
        (void)kill(-pid, SIGKILL);
        (void)kill(pid, SIGKILL);
        int status = 0;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
        if (parent_in >= 0) close(parent_in);
        if (parent_out >= 0 && parent_out != parent_in) close(parent_out);
        if (parent_err >= 0) close(parent_err);
        return NULL;
    }
    (*env)->SetIntArrayRegion(env, result, 0, 4, values);
    if ((*env)->ExceptionCheck(env)) {
        (void)kill(-pid, SIGKILL);
        (void)kill(pid, SIGKILL);
        int status = 0;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
        if (parent_in >= 0) close(parent_in);
        if (parent_out >= 0 && parent_out != parent_in) close(parent_out);
        if (parent_err >= 0) close(parent_err);
        return NULL;
    }
    return result;

fail:
    if (master >= 0) close(master);
    for (int i = 0; i < 2; ++i) {
        if (inpipe[i] >= 0) close(inpipe[i]);
        if (outpipe[i] >= 0) close(outpipe[i]);
        if (errpipe[i] >= 0) close(errpipe[i]);
        if (error_pipe[i] >= 0) close(error_pipe[i]);
    }
    free(exec_path); free(cwd);
    if (argv != NULL) for (jsize i = 0; i < argc; ++i) free(argv[i]);
    if (envp != NULL) for (jsize i = 0; i < envc; ++i) free(envp[i]);
    free(argv); free(envp);
    return NULL;
}

JNIEXPORT jint JNICALL
Java_org_onnxscibroccoli_disu_DisuPty_read(JNIEnv *env, jclass c, jint fd, jbyteArray dst) {
    (void)c;
    if (fd < 0 || !dst) return -EINVAL;
    jsize cap = (*env)->GetArrayLength(env, dst);
    if (cap <= 0) return 0;
    jbyte *buf = (*env)->GetByteArrayElements(env, dst, NULL);
    if (!buf) return -ENOMEM;
    ssize_t n;
    do { n = read(fd, buf, (size_t)cap); } while (n < 0 && errno == EINTR);
    int e = errno;
    (*env)->ReleaseByteArrayElements(env, dst, buf, n > 0 ? 0 : JNI_ABORT);
    if (n < 0) return e == EIO ? 0 : -e;
    return (jint)n;
}

JNIEXPORT jint JNICALL
Java_org_onnxscibroccoli_disu_DisuPty_write(JNIEnv *env, jclass c, jint fd,
                                            jbyteArray src, jint off, jint len) {
    (void)c;
    if (fd < 0 || !src || off < 0 || len < 0 ||
        off > (*env)->GetArrayLength(env, src) ||
        len > (*env)->GetArrayLength(env, src) - off) return -EINVAL;
    jbyte *buf = (*env)->GetByteArrayElements(env, src, NULL);
    if (!buf) return -ENOMEM;
    sigset_t blocked;
    sigset_t old_mask;
    sigemptyset(&blocked);
    sigaddset(&blocked, SIGPIPE);
    int mask_error = pthread_sigmask(SIG_BLOCK, &blocked, &old_mask);
    if (mask_error != 0) {
        (*env)->ReleaseByteArrayElements(env, src, buf, JNI_ABORT);
        return -mask_error;
    }
    ssize_t n;
    do { n = write(fd, buf + off, (size_t)len); } while (n < 0 && errno == EINTR);
    int e = errno;
    if (n < 0 && e == EPIPE && sigismember(&old_mask, SIGPIPE) == 0) {
        sigset_t pending;
        if (sigpending(&pending) == 0 && sigismember(&pending, SIGPIPE) == 1) {
            struct timespec no_wait = {0, 0};
            (void)sigtimedwait(&blocked, NULL, &no_wait);
        }
    }
    (void)pthread_sigmask(SIG_SETMASK, &old_mask, NULL);
    (*env)->ReleaseByteArrayElements(env, src, buf, JNI_ABORT);
    if (n < 0) return -e;
    return (jint)n;
}

JNIEXPORT jint JNICALL
Java_org_onnxscibroccoli_disu_DisuPty_setWindowSize(JNIEnv *env, jclass c,
                                                    jint fd, jint rows, jint cols) {
    (void)env; (void)c;
    if (fd < 0 || rows < 1 || rows > 500 || cols < 1 || cols > 500) return -EINVAL;
    struct winsize ws;
    memset(&ws, 0, sizeof(ws)); ws.ws_row = (unsigned short)rows; ws.ws_col = (unsigned short)cols;
    return ioctl(fd, TIOCSWINSZ, &ws) == 0 ? 0 : -errno;
}

JNIEXPORT jint JNICALL
Java_org_onnxscibroccoli_disu_DisuPty_sendSignalPgid(JNIEnv *env, jclass c,
                                                     jint pgid, jint sig) {
    (void)env; (void)c;
    if (pgid <= 1 || !allowed_signal(sig)) return -EINVAL;
    return kill(-pgid, sig) == 0 ? 0 : -errno;
}

JNIEXPORT jint JNICALL
Java_org_onnxscibroccoli_disu_DisuPty_waitChild(JNIEnv *env, jclass c, jint pid) {
    (void)env; (void)c;
    if (pid <= 1) return -EINVAL;
    int status = 0;
    pid_t r;
    do { r = waitpid((pid_t)pid, &status, 0); } while (r < 0 && errno == EINTR);
    return r < 0 ? -errno : status;
}

JNIEXPORT jint JNICALL
Java_org_onnxscibroccoli_disu_DisuPty_closeFd(JNIEnv *env, jclass c, jint fd) {
    (void)env; (void)c;
    if (fd < 0) return -EINVAL;
    return close(fd) == 0 ? 0 : -errno;
}
