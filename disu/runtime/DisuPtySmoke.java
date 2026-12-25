package org.onnxscibroccoli.disu;

import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;

public final class DisuPtySmoke {
    private static final String MARKER = (System.getenv("DISU_SMOKE_RESULT") == null ||
        System.getenv("DISU_SMOKE_RESULT").length() == 0) ?
        "/data/local/tmp/disu/pty-smoke/result.txt" : System.getenv("DISU_SMOKE_RESULT");

    private static void mark(String value) {
        try (FileOutputStream out = new FileOutputStream(MARKER, true)) {
            out.write((value + "\n").getBytes(StandardCharsets.UTF_8));
            out.getFD().sync();
        } catch (Throwable t) {
            System.err.println("MARKER_WRITE_FAILED=" + t);
        }
        System.err.println(value);
    }

    private static void require(boolean condition, String message) {
        if (!condition) throw new IllegalStateException(message);
    }

    private static String readToEof(int masterFd) {
        byte[] buffer = new byte[1024];
        StringBuilder output = new StringBuilder();
        for (;;) {
            int count = DisuPty.read(masterFd, buffer);
            if (count == 0 || count == -5) break; // PTY master reports EIO after slave closes.
            if (count < 0) throw new IllegalStateException("PTY read errno=" + (-count));
            output.append(new String(buffer, 0, count, StandardCharsets.UTF_8));
        }
        return output.toString();
    }

    private static void writeAll(int masterFd, byte[] bytes) {
        int offset = 0;
        while (offset < bytes.length) {
            int count = DisuPty.write(masterFd, bytes, offset, bytes.length - offset);
            if (count <= 0) throw new IllegalStateException("PTY write result=" + count);
            offset += count;
        }
    }

    public static void main(String[] args) throws Exception {
        try {
            mark("MAIN_ENTER");
            Class.forName("org.onnxscibroccoli.disu.DisuPty", true,
                          DisuPtySmoke.class.getClassLoader());
            mark("JNI_LOAD_OK");

            int[] child = DisuPty.spawnPty(
                new String[]{
                    "/system/bin/sh", "-c",
                    "printf 'INITIAL='; stty size; printf 'READY\\n'; " +
                    "IFS= read -r line; printf 'ECHO=%s\\n' \"$line\"; " +
                    "printf 'RESIZED='; stty size"
                },
                new String[]{"PATH=/system/bin:/system/xbin", "TERM=xterm", "HOME=/"},
                "/", 24, 80);
            require(child != null && child.length == 2 && child[0] >= 0 && child[1] > 1,
                    "invalid spawn result");

            int master = child[0];
            int pid = child[1];
            String output;
            try {
                byte[] buffer = new byte[1024];
                StringBuilder beforeReady = new StringBuilder();
                while (!beforeReady.toString().contains("READY")) {
                    int count = DisuPty.read(master, buffer);
                    if (count <= 0) throw new IllegalStateException(
                        "PTY closed before READY; read=" + count);
                    beforeReady.append(new String(buffer, 0, count, StandardCharsets.UTF_8));
                }
                output = beforeReady.toString();

                int resizeRc = DisuPty.setWindowSize(master, 42, 123);
                require(resizeRc == 0, "TIOCSWINSZ errno=" + (-resizeRc));
                byte[] input = "HELLO_FROM_PARENT\n".getBytes(StandardCharsets.UTF_8);
                writeAll(master, input);
                mark("PTY_WRITE_BYTES=" + input.length + ";WINDOW=42x123");

                output += readToEof(master);
            } finally {
                DisuPty.closeFd(master);
            }

            int status = DisuPty.waitChild(pid);
            mark("PTY_CHILD_PID=" + pid);
            mark("PTY_WAIT_STATUS=" + status);
            mark("PTY_OUTPUT=" + output.replace("\r", "<CR>").replace("\n", "|"));
            require(output.contains("INITIAL=24 80"), "initial window size not observed");
            require(output.contains("READY"), "child readiness marker missing");
            require(output.contains("ECHO=HELLO_FROM_PARENT"), "bidirectional PTY write/read failed");
            require(output.contains("RESIZED=42 123"), "post-spawn TIOCSWINSZ not observed");
            require(status == 0, "child wait status=" + status);
            mark("PTY_ALLOC_PASS");
            mark("PTY_READ_WRITE_PASS");
            mark("PTY_TIOCSWINSZ_PASS");
            mark("PTY_WAIT_CHILD_PASS");

            boolean setupErrorReported = false;
            try {
                DisuPty.spawnPty(
                    new String[]{"/data/local/tmp/disu/pty-smoke/no-such-executable"},
                    new String[]{"PATH=/system/bin"}, "/", 24, 80);
            } catch (IllegalStateException expected) {
                String message = String.valueOf(expected.getMessage());
                mark("PTY_SETUP_ERROR=" + message);
                setupErrorReported = message.contains("execve") && message.contains("errno=2");
            }
            require(setupErrorReported, "child exec failure was not reported deterministically");
            mark("PTY_CHILD_ERROR_PIPE_PASS");

            String[] safeEnv = new String[] {
                "PATH=/system/bin:/system/xbin", "HOME=/", "TERM=xterm-256color", "LANG=C.UTF-8"
            };
            int[] pipe = DisuPty.spawnExec(
                "/system/bin/sh",
                new String[] {"sh", "-c", "printf 'PIPE_OUT'; printf 'PIPE_ERR' >&2"},
                safeEnv, "/", 0, 0, -1, -1, false, false);
            require(pipe != null && pipe.length == 4 && pipe[0] >= 0 && pipe[1] >= 0 &&
                    pipe[2] >= 0 && pipe[3] > 1, "generic pipe spawn failed");
            DisuPty.closeFd(pipe[0]);
            String pipeOut = readToEof(pipe[1]);
            String pipeErr = readToEof(pipe[2]);
            DisuPty.closeFd(pipe[1]);
            DisuPty.closeFd(pipe[2]);
            int pipeStatus = DisuPty.waitChild(pipe[3]);
            require("PIPE_OUT".equals(pipeOut) && "PIPE_ERR".equals(pipeErr) && pipeStatus == 0,
                    "generic pipe transport mismatch out=" + pipeOut + " err=" + pipeErr +
                    " status=" + pipeStatus);
            mark("GENERIC_PIPE_STDOUT_STDERR_PASS");

            int[] login = DisuPty.spawnExec(
                "/system/bin/sh",
                new String[] {"-sh", "-c", "printf 'ARGV0=%s' \"$0\""},
                safeEnv, "/", 0, 0, -1, -1, false, false);
            require(login != null && login.length == 4, "login argv0 spawn failed");
            DisuPty.closeFd(login[0]);
            String loginOut = readToEof(login[1]);
            DisuPty.closeFd(login[1]);
            DisuPty.closeFd(login[2]);
            int loginStatus = DisuPty.waitChild(login[3]);
            require("ARGV0=-sh".equals(loginOut) && loginStatus == 0,
                    "login argv0 mismatch=" + loginOut + " status=" + loginStatus);
            mark("LOGIN_ARGV0_PASS");

            int[] nobody = DisuPty.spawnExec(
                "/system/bin/id", new String[] {"id"}, safeEnv,
                "/", 0, 0, 65534, -1, false, false);
            require(nobody != null && nobody.length == 4, "target UID spawn failed");
            DisuPty.closeFd(nobody[0]);
            String nobodyOut = readToEof(nobody[1]);
            DisuPty.closeFd(nobody[1]);
            DisuPty.closeFd(nobody[2]);
            int nobodyStatus = DisuPty.waitChild(nobody[3]);
            require(nobodyOut.contains("uid=65534") && nobodyOut.contains("gid=65534") &&
                    nobodyStatus == 0, "target UID/GID mismatch=" + nobodyOut +
                    " status=" + nobodyStatus);
            mark("TARGET_UID_GID_DROP_PASS");

            int[] nobodyGid = DisuPty.spawnExec(
                "/system/bin/id", new String[] {"id"}, safeEnv,
                "/", 0, 0, 65534, 3003, false, false);
            require(nobodyGid != null && nobodyGid.length == 4,
                    "explicit target GID spawn failed");
            DisuPty.closeFd(nobodyGid[0]);
            String nobodyGidOut = readToEof(nobodyGid[1]);
            DisuPty.closeFd(nobodyGid[1]);
            DisuPty.closeFd(nobodyGid[2]);
            int nobodyGidStatus = DisuPty.waitChild(nobodyGid[3]);
            require(nobodyGidOut.contains("uid=65534") && nobodyGidOut.contains("gid=3003") &&
                    nobodyGidStatus == 0, "explicit target GID mismatch=" + nobodyGidOut +
                    " status=" + nobodyGidStatus);
            mark("TARGET_GID_OVERRIDE_PASS");

            String parentMountNs = Files.readSymbolicLink(Paths.get("/proc/self/ns/mnt")).toString();
            int[] isolated = DisuPty.spawnExec(
                "/system/bin/readlink", new String[] {"readlink", "/proc/self/ns/mnt"},
                safeEnv, "/", 0, 0, -1, -1, true, false);
            require(isolated != null && isolated.length == 4, "mount namespace spawn failed");
            DisuPty.closeFd(isolated[0]);
            String childMountNs = readToEof(isolated[1]).trim();
            DisuPty.closeFd(isolated[1]);
            DisuPty.closeFd(isolated[2]);
            int mountStatus = DisuPty.waitChild(isolated[3]);
            require(childMountNs.length() > 0 && !parentMountNs.equals(childMountNs) &&
                    mountStatus == 0, "mount namespace not isolated parent=" + parentMountNs +
                    " child=" + childMountNs + " status=" + mountStatus);
            mark("MOUNT_NAMESPACE_ISOLATION_PASS parent=" + parentMountNs +
                " child=" + childMountNs);

            int[] nativePty = DisuPty.spawnExec(
                "/system/bin/sh",
                new String[] {"-sh", "-c", "printf 'READY:%s:%s\\n' \"$0\" \"$(id -u)\"; " +
                    "IFS= read -r line; printf 'GOT:%s\\n' \"$line\"; " +
                    "printf 'SIZE='; stty size"},
                safeEnv, "/", 24, 80, 65534, -1, true, true);
            require(nativePty != null && nativePty.length == 4 &&
                    nativePty[0] >= 0 && nativePty[0] == nativePty[1] &&
                    nativePty[2] == -1 && nativePty[3] > 1,
                    "generic PTY spawn failed");
            int nativeMaster = nativePty[0];
            byte[] nativeBuffer = new byte[1024];
            StringBuilder nativeBeforeReady = new StringBuilder();
            while (nativeBeforeReady.indexOf("READY:") < 0) {
                int n = DisuPty.read(nativeMaster, nativeBuffer);
                require(n > 0, "generic PTY closed before READY: " + n);
                nativeBeforeReady.append(new String(nativeBuffer, 0, n, StandardCharsets.UTF_8));
            }
            require(nativeBeforeReady.toString().contains("READY:-sh:65534"),
                    "generic PTY login/UID mismatch=" + nativeBeforeReady);
            require(DisuPty.setWindowSize(nativeMaster, 42, 123) == 0,
                    "generic PTY resize failed");
            writeAll(nativeMaster, "gate3-pty\n".getBytes(StandardCharsets.UTF_8));
            String nativeAfterReady = readToEof(nativeMaster);
            DisuPty.closeFd(nativeMaster);
            int nativePtyStatus = DisuPty.waitChild(nativePty[3]);
            require(nativeAfterReady.contains("GOT:gate3-pty") &&
                    nativeAfterReady.contains("42 123") && nativePtyStatus == 0,
                    "generic PTY stream/resize mismatch=" + nativeAfterReady +
                    " status=" + nativePtyStatus);
            mark("GENERIC_PTY_LOGIN_UID_MOUNT_RESIZE_PASS");
            mark("PTY_SMOKE_PASS");
        } catch (Throwable t) {
            mark("PTY_SMOKE_FAIL=" + t);
            t.printStackTrace(System.err);
            throw t;
        }
    }
}
