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

    public static void main(String[] args) throws Exception {
        try {
            mark("MAIN_ENTER");
            Class.forName("org.onnxscibroccoli.disu.DisuPty", true,
                          DisuPtySmoke.class.getClassLoader());
            mark("JNI_LOAD_OK");
            int[] child = DisuPty.spawnPty(
                new String[]{"/system/bin/sh", "-c", "printf 'PTY_OK\\n'; stty size"},
                new String[]{"PATH=/system/bin:/system/xbin", "TERM=xterm", "HOME=/"},
                "/", 24, 80);
            if (child == null || child.length != 2 || child[0] < 0 || child[1] <= 1)
                throw new IllegalStateException("invalid spawn result");
            int master = child[0], pid = child[1];
            byte[] buf = new byte[1024];
            StringBuilder out = new StringBuilder();
            try {
                for (;;) {
                    int n = DisuPty.read(master, buf);
                    if (n == 0 || n == -5) break;
                    if (n < 0) throw new IllegalStateException("PTY read errno=" + (-n));
                    out.append(new String(buf, 0, n, StandardCharsets.UTF_8));
                }
            } finally {
                DisuPty.closeFd(master);
            }
            int status = DisuPty.waitChild(pid);
            mark("PTY_CHILD_PID=" + pid);
            mark("PTY_WAIT_STATUS=" + status);
            mark("PTY_OUTPUT=" + out.toString().replace("\n", "|"));
            if (!out.toString().contains("PTY_OK") || !out.toString().contains("24 80"))
                throw new IllegalStateException("PTY smoke output/size mismatch");
            mark("PTY_SMOKE_PASS");
        } catch (Throwable t) {
            mark("PTY_SMOKE_FAIL=" + t);
            t.printStackTrace(System.err);
            throw t;
        }
    }
}
