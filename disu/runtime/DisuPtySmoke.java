package org.onnxscibroccoli.disu;

import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;

public final class DisuPtySmoke {
    private static final String MARKER = "/data/local/tmp/disu/pty-smoke/result.txt";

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
            mark("PTY_SMOKE_PASS");
        } catch (Throwable t) {
            mark("PTY_SMOKE_FAIL=" + t);
            t.printStackTrace(System.err);
            throw t;
        }
    }
}
