package org.onnxscibroccoli.disu;

/**
 * Native PTY backend for the DISU app_process broker.
 * The broker must call these methods only from dedicated I/O/wait threads.
 */
public final class DisuPty {
    static {
        String library = System.getenv("DISU_PTY_LIBRARY");
        if (library == null || library.length() == 0)
            library = System.getProperty("disu.pty.library");
        if (library == null || library.length() == 0)
            library = "/data/local/tmp/disu/lib/libdisu_pty.so";
        System.load(library);
    }

    private DisuPty() {}

    /** Returns {masterFd, childPid}; child is a session/process-group leader. */
    public static native int[] spawnPty(String[] argv, String[] envp,
                                        String cwd, int rows, int cols);
    /**
     * Spawn a pipe or PTY child with explicit exec path, argv[0], environment,
     * namespace isolation, and optional UID/GID drop. Returns
     * {stdinFd, stdoutFd, stderrFd, childPid}; PTY mode aliases stdin/stdout
     * to the same master descriptor and returns stderrFd=-1.
     * targetUid=-1 retains root UID; targetGid=-1 defaults to the selected
     * UID (or root GID when targetUid=-1). Explicit credential changes clear
     * supplementary groups and set real/effective/saved IDs before exec.
     */
    public static native int[] spawnExec(String executable, String[] argv,
                                         String[] envp, String cwd,
                                         int rows, int cols, int targetUid, int targetGid,
                                         boolean mountNamespace, boolean pty);
    /** Reads up to dst.length bytes; 0 means EOF, negative values are -errno. */
    public static native int read(int masterFd, byte[] dst);
    /** Writes up to len bytes from src starting at off; negative values are -errno. */
    public static native int write(int masterFd, byte[] src, int off, int len);
    /** Applies a validated terminal size to the PTY master. */
    public static native int setWindowSize(int masterFd, int rows, int cols);
    /** Sends an allowlisted signal to the child process group. */
    public static native int sendSignalPgid(int pgid, int signal);
    /** Blocks until child exits; returns raw waitpid status or -errno. */
    public static native int waitChild(int pid);
    /** Closes a broker-owned descriptor; returns 0 or -errno. */
    public static native int closeFd(int fd);
}
