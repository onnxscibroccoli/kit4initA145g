package org.onnxscibroccoli.disu;

/**
 * Native PTY backend for the DISU app_process broker.
 * The broker must call these methods only from dedicated I/O/wait threads.
 */
public final class DisuPty {
    static {
        System.load("/data/local/tmp/disu/lib/libdisu_pty.so");
    }

    private DisuPty() {}

    /** Returns {masterFd, childPid}; child is a session/process-group leader. */
    public static native int[] spawnPty(String[] argv, String[] envp,
                                        String cwd, int rows, int cols);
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
