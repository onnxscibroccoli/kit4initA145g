package org.onnxscibroccoli.disu;

import java.nio.charset.StandardCharsets;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.atomic.AtomicReference;

/** Concurrent ART-thread/fork qualification for the native PTY child path. */
public final class DisuPtyStress {
    private static final int WORKERS = 4;
    private static final int ITERATIONS = 10;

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

    public static void main(String[] args) throws Exception {
        final CountDownLatch start = new CountDownLatch(1);
        final CountDownLatch done = new CountDownLatch(WORKERS);
        final AtomicReference<Throwable> failure = new AtomicReference<Throwable>();
        for (int w = 0; w < WORKERS; w++) {
            final int worker = w;
            Thread t = new Thread(new Runnable() {
                @Override public void run() {
                    try {
                        start.await();
                        for (int i = 0; i < ITERATIONS; i++) one(worker, i);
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
        if (failure.get() != null) throw new IllegalStateException("PTY stress failed", failure.get());
        System.out.println("PTY_CONCURRENT_ART_STRESS_PASS workers=" + WORKERS +
            " iterations=" + ITERATIONS + " children=" + (WORKERS * ITERATIONS));
    }
}
