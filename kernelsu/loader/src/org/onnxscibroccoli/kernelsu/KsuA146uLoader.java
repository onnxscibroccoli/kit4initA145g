package org.onnxscibroccoli.kernelsu;

/**
 * DEFEX SafePlace-compliant loader for SM-A146U KernelSU LKM.
 * Runs inside /system/bin/app_process (stock system binary) and loads libksud.so
 * in-process via System.load() without execve() of any /data/local/tmp binary.
 */
public final class KsuA146uLoader {
    private static native String nativeVersion();
    private static native String nativeLastError();
    private static native int nativeInit();
    private static native int nativeHasKernelSU();
    private static native int nativeLoadModuleFile(String koPath, String params);

    private static void usage() {
        System.err.println("Usage:");
        System.err.println("  KsuA146uLoader --probe --lib <libksud.so>");
        System.err.println("  KsuA146uLoader --load  --lib <libksud.so> --ko <kernelsu.ko> [--params <str>]");
    }

    public static void main(String[] args) {
        String mode = null;
        String libPath = null;
        String koPath = null;
        String params = "allow_shell=1";

        for (int i = 0; i < args.length; i++) {
            String a = args[i];
            if ("--probe".equals(a)) {
                mode = "probe";
            } else if ("--load".equals(a)) {
                mode = "load";
            } else if ("--lib".equals(a) && i + 1 < args.length) {
                libPath = args[++i];
            } else if ("--ko".equals(a) && i + 1 < args.length) {
                koPath = args[++i];
            } else if ("--params".equals(a) && i + 1 < args.length) {
                params = args[++i];
            } else {
                System.err.println("Unknown or incomplete argument: " + a);
                usage();
                System.exit(64);
            }
        }

        if (mode == null || libPath == null || ("load".equals(mode) && koPath == null)) {
            usage();
            System.exit(64);
        }

        try {
            System.load(libPath);
        } catch (Throwable t) {
            System.err.println("LOAD_LIB_FAIL=" + t);
            t.printStackTrace(System.err);
            System.exit(2);
        }

        String ver = nativeVersion();
        int initRc = nativeInit();
        int hasBefore = nativeHasKernelSU();
        System.out.println("LIBKSUD_VERSION=" + ver);
        System.out.println("KSUD_INIT_BEFORE=" + initRc);
        System.out.println("HAS_KSU_BEFORE=" + hasBefore);

        if ("probe".equals(mode)) {
            System.exit(0);
        }

        int loadRc = nativeLoadModuleFile(koPath, params);
        int hasAfter = nativeHasKernelSU();
        String lastErr = nativeLastError();
        System.out.println("LOAD_RC=" + loadRc);
        System.out.println("HAS_KSU_AFTER=" + hasAfter);
        if (lastErr != null && !lastErr.isEmpty()) {
            System.out.println("LAST_ERROR=" + lastErr);
        }
        System.exit(loadRc == 0 ? 0 : 1);
    }
}
