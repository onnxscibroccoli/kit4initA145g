package org.onnxscibroccoli.disu;

import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.atomic.AtomicReference;

/** Concurrent ART-thread/fork qualification for the native PTY child path. */
public final class DisuPtyStress {
    private static final int WORKERS = 4;
    private static final int ITERATIONS = 10;
    private static final String MARKER = (System.getenv("DISU_STRESS_RESULT") == null ||
        System.getenv("DISU_STRESS_RESULT").length() == 0) ?
        "/data/local/tmp/disu/pty-smoke/stress-result.txt" : System.getenv("DISU_STRESS_RESULT");

    private static void mark(String value) {
        try (FileOutputStream out = new FileOutputStream(MARKER, true)) {
            out.write((value + "\n").getBytes(StandardCharsets.UTF_8));
            out.getFD().sync();
        } catch (Throwable t) {
            System.err.println("STRESS_MARKER_WRITE_FAILED=" + t);
        }
        System.err.println(value);
    }

    private static void require(boolean ok, String message) {
        if (!ok) throw new IllegalStateException(message);
    }

    private static void writeAll(int fd, byte[] data) {
        int off = 0;
        while (off < data.length) {
            int n = DisuPty.write(fd, data, off, data.length - off);
            require(n > 0, "write errno/result=" + n);
            off += n;
        }
    }

    private static String readUntilEof(int fd) {
        byte[] b = new byte[512];
        StringBuilder out = new StringBuilder();
        for (;;) {
            int n = DisuPty.read(fd, b);
            if (n == 0 || n == -5) return out.toString();
            require(n > 0, "read errno=" + (-n));
            out.append(new String(b, 0, n, StandardCharsets.UTF_8));
        }
    }

    private static void one(int worker, int iteration) {
        int[] child = DisuPty.spawnPty(
            new String[] {"/system/bin/sh", "-c", "printf 'READY'; IFS= read -r x; printf 'W%dI%d=%s' " +
                worker + " " + iteration + " \"$x\""},
            new String[] {"PATH=/system/bin:/system/xbin", "TERM=xterm", "HOME=/"},
            "/", 24, 80);
        require(child != null && child.length == 2 && child[0] >= 0 && child[1] > 1,
                "invalid PTY spawn");
        int fd = child[0];
        int pid = child[1];
        try {
            byte[] b = new byte[256];
            StringBuilder ready = new StringBuilder();
            while (ready.indexOf("READY") < 0) {
                int n = DisuPty.read(fd, b);
                require(n > 0, "child closed before READY: " + n);
                ready.append(new String(b, 0, n, StandardCharsets.UTF_8));
            }
            writeAll(fd, ("payload-" + worker + "-" + iteration + "\n")
                .getBytes(StandardCharsets.UTF_8));
            String tail = readUntilEof(fd);
            String all = ready + tail;
            require(all.contains("W" + worker + "I" + iteration + "=payload-" +
                worker + "-" + iteration), "PTY output mismatch: " + all);
        } finally {
            DisuPty.closeFd(fd);
        }
        int status = DisuPty.waitChild(pid);
        require(status == 0, "wait status=" + status);
    }

    private static void oneNative(int worker, int iteration) {
        String[] env = new String[] {
            "PATH=/system/bin:/system/xbin:/vendor/bin:/vendor/xbin:/product/bin",
            "HOME=/", "TERM=xterm-256color", "LANG=C.UTF-8"
        };
        int[] child = DisuPty.spawnExec(
            "/system/bin/sh",
            new String[] {"sh", "-c", "printf 'NATIVE_W" + worker + "I" + iteration + "'; printf 'NATIVE_ERR' >&2"},
            env, "/", 0, 0, 65534, -1, false, false);
        require(child != null && child.length == 4 && child[0] >= 0 &&
                child[1] >= 0 && child[2] >= 0 && child[3] > 1,
                "generic native spawn invalid");
        DisuPty.closeFd(child[0]);
        String out = readUntilEof(child[1]);
        String err = readUntilEof(child[2]);
        DisuPty.closeFd(child[1]);
        DisuPty.closeFd(child[2]);
        int status = DisuPty.waitChild(child[3]);
        require(out.contains("NATIVE_W" + worker + "I" + iteration) &&
                err.contains("NATIVE_ERR") && status == 0,
                "generic native child mismatch out=" + out + " err=" + err +
                " status=" + status);
    }

    public static void main(String[] args) throws Exception {
        mark("STRESS_MAIN_ENTER workers=" + WORKERS + " iterations=" + ITERATIONS);
        try {
            final CountDownLatch start = new CountDownLatch(1);
            final CountDownLatch done = new CountDownLatch(WORKERS);
            final AtomicReference<Throwable> failure = new AtomicReference<Throwable>();
            for (int w = 0; w < WORKERS; w++) {
                final int worker = w;
                Thread t = new Thread(new Runnable() {
                    @Override public void run() {
                        try {
                            start.await();
                            for (int i = 0; i < ITERATIONS; i++) {
                                one(worker, i);
                                oneNative(worker, i);
                            }
                        } catch (Throwable t) {
                            failure.compareAndSet(null, t);
                        } finally {
                            done.countDown();
                        }
                    }
                }, "disu-pty-stress-" + w);
                t.start();
            }
            // Keep ART allocation/GC activity concurrent with native fork/exec.
            Thread churn = new Thread(new Runnable() {
                @Override public void run() {
                    try {
                        start.await();
                        for (int i = 0; i < 10000; i++) {
                            String value = "ART-CONCURRENT-" + i + "-" + new byte[1024].length;
                            value.hashCode();
                        }
                    } catch (InterruptedException e) {
                        Thread.currentThread().interrupt();
                    }
                }
            }, "disu-art-churn");
            churn.start();
            start.countDown();
            done.await();
            churn.join();
            if (failure.get() != null)
                throw new IllegalStateException("PTY stress failed", failure.get());
            mark("PTY_CONCURRENT_ART_STRESS_PASS workers=" + WORKERS +
                " iterations=" + ITERATIONS + " children=" + (WORKERS * ITERATIONS));
            mark("NATIVE_PIPE_CONCURRENT_ART_STRESS_PASS workers=" + WORKERS +
                " iterations=" + ITERATIONS + " children=" + (WORKERS * ITERATIONS));
        } catch (Exception e) {
            mark("PTY_CONCURRENT_ART_STRESS_FAIL=" + e);
            throw e;
        } catch (Error e) {
            mark("PTY_CONCURRENT_ART_STRESS_FAIL=" + e);
            throw e;
        }
    }
}
