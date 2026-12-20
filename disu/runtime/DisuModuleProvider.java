package org.onnxscibroccoli.disu;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.security.MessageDigest;
import java.util.Properties;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;

/**
 * Explicit adapter to an already-installed Magisk or KernelSU provider.
 *
 * DISU never emulates either provider. It delegates installation only when
 * the provider's own executable and module root are present and executable.
 */
public final class DisuModuleProvider {
    private static final Pattern ID = Pattern.compile("[A-Za-z0-9][A-Za-z0-9._-]{0,63}");
    private static final Pattern SHA = Pattern.compile("[0-9a-f]{64}");
    private static final int MAX_OUTPUT = 65536;
    private static final long INSTALL_TIMEOUT_MS = 120000L;
    private static final String MODULE_ROOT = "/data/adb/modules";
    private static final String MAGISK_DEFAULT = "/data/adb/magisk/magisk";
    private static final String KSU_DEFAULT = "/data/adb/ksud";
    private static final String KSU_FALLBACK = "/data/adb/ksu/bin/ksud";

    private DisuModuleProvider() {}

    public static final class Probe {
        public final boolean magiskAvailable;
        public final boolean kernelSuAvailable;
        public final String magiskPath;
        public final String kernelSuPath;
        public final String moduleRoot;
        Probe(boolean magisk, boolean ksu, String magiskPath, String ksuPath, String root) {
            this.magiskAvailable = magisk;
            this.kernelSuAvailable = ksu;
            this.magiskPath = magiskPath;
            this.kernelSuPath = ksuPath;
            this.moduleRoot = root;
        }
        public String describe() {
            return "magisk=" + (magiskAvailable ? "available" : "unavailable") +
                ";magisk_path=" + magiskPath +
                ";kernelsu=" + (kernelSuAvailable ? "available" : "unavailable") +
                ";kernelsu_path=" + kernelSuPath +
                ";module_root=" + moduleRoot +
                ";install_delegation=" + ((magiskAvailable || kernelSuAvailable) ? "candidate" : "unavailable") +
                ";probe=filesystem_only;runtime_install=not_verified;disu_store=inert";
        }
    }

    public static Probe probe() {
        String ksu = executable(KSU_DEFAULT) ? KSU_DEFAULT : KSU_FALLBACK;
        return probe(MAGISK_DEFAULT, ksu, MODULE_ROOT);
    }

    static Probe probe(String magisk, String ksu, String root) {
        File moduleRoot = new File(root);
        boolean rootReady = moduleRoot.isDirectory() && moduleRoot.canRead() && moduleRoot.canWrite();
        boolean magiskReady = executable(magisk) && rootReady;
        boolean ksuReady = executable(ksu) && rootReady;
        return new Probe(magiskReady, ksuReady,
            magiskReady ? canonical(magisk) : "not-detected",
            ksuReady ? canonical(ksu) : "not-detected",
            rootReady ? canonical(root) : "not-detected");
    }

    public static String status() {
        return probe().describe();
    }

    public static String install(String base, String id, String provider) throws Exception {
        return install(base, id, provider, probe(), INSTALL_TIMEOUT_MS);
    }

    static String install(String base, String id, String provider, Probe probe, long timeoutMs)
            throws Exception {
        if (id == null || !ID.matcher(id).matches()) throw new IllegalArgumentException("invalid module id");
        if (timeoutMs < 1000L || timeoutMs > 300000L)
            throw new IllegalArgumentException("provider timeout outside 1..300 seconds");
        String executable;
        String[] command;
        if ("magisk".equals(provider)) {
            if (!probe.magiskAvailable) throw new IOException("Magisk provider unavailable");
            executable = probe.magiskPath;
            command = new String[] { executable, "--install-module", packagePath(base, id) };
        } else if ("kernelsu".equals(provider)) {
            if (!probe.kernelSuAvailable) throw new IOException("KernelSU provider unavailable");
            executable = probe.kernelSuPath;
            command = new String[] { executable, "module", "install", packagePath(base, id) };
        } else {
            throw new IllegalArgumentException("provider must be magisk or kernelsu");
        }

        ProcessBuilder builder = new ProcessBuilder(command);
        builder.redirectErrorStream(true);
        builder.environment().clear();
        builder.environment().put("PATH", "/system/bin:/system/xbin:/vendor/bin");
        builder.environment().put("HOME", "/");
        builder.environment().put("TMPDIR", "/data/local/tmp");
        Process process = builder.start();
        ByteArrayOutputStream captured = new ByteArrayOutputStream();
        Thread reader = new Thread(() -> drain(process.getInputStream(), captured), "disu-provider-output");
        reader.setDaemon(true);
        reader.start();

        boolean completed = process.waitFor(timeoutMs, TimeUnit.MILLISECONDS);
        if (!completed) {
            process.destroy();
            if (!process.waitFor(2L, TimeUnit.SECONDS)) process.destroyForcibly();
            reader.join(2000L);
            throw new IOException(provider + " installer timed out; process terminated");
        }
        reader.join(3000L);
        int exit = process.exitValue();
        byte[] logBytes;
        synchronized (captured) { logBytes = captured.toByteArray(); }
        File logFile = writeInstallLog(base, id, logBytes);
        if (exit != 0) throw new IOException(provider + " installer exit=" + exit +
            ";log=" + logFile.getAbsolutePath());
        return "provider=" + provider + ";installer_exit=0;reboot_may_be_required=true" +
            ";log=" + logFile.getAbsolutePath();
    }

    private static String packagePath(String base, String id) throws Exception {
        File root = new File(new File(base).getCanonicalFile(), "modules").getCanonicalFile();
        File module = new File(root, id).getCanonicalFile();
        if (!module.getParentFile().equals(root)) throw new SecurityException("module path escaped store");
        File stateFile = new File(module, "state.properties");
        File archive = new File(module, "package.zip");
        if (!stateFile.isFile() || !archive.isFile() || !archive.canRead())
            throw new IOException("staged module package not found");
        if (!stateFile.getCanonicalFile().getParentFile().equals(module) ||
            !archive.getCanonicalFile().getParentFile().equals(module))
            throw new SecurityException("staged package contains redirected metadata or archive");
        Properties state = new Properties();
        try (InputStream in = new FileInputStream(stateFile)) { state.load(in); }
        if (!id.equals(state.getProperty("id"))) throw new SecurityException("staged module identity mismatch");
        String expected = state.getProperty("sha256", "");
        if (!SHA.matcher(expected).matches() || !expected.equals(sha256(archive)))
            throw new SecurityException("staged package SHA-256 mismatch");
        return archive.getCanonicalPath();
    }

    private static String sha256(File file) throws Exception {
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        byte[] buffer = new byte[32768];
        try (InputStream in = new FileInputStream(file)) {
            int count;
            while ((count = in.read(buffer)) >= 0) if (count > 0) digest.update(buffer, 0, count);
        }
        StringBuilder out = new StringBuilder(64);
        for (byte b : digest.digest()) out.append(String.format("%02x", b & 0xff));
        return out.toString();
    }

    private static File writeInstallLog(String base, String id, byte[] bytes) throws IOException {
        File logs = new File(new File(base).getCanonicalFile(), "logs").getCanonicalFile();
        if (!logs.exists() && !logs.mkdirs()) throw new IOException("cannot create provider log directory");
        if (!logs.isDirectory() || !logs.canWrite()) throw new IOException("provider log directory unavailable");
        logs.setReadable(false, false);
        logs.setWritable(false, false);
        logs.setExecutable(false, false);
        logs.setReadable(true, true);
        logs.setWritable(true, true);
        logs.setExecutable(true, true);
        if (!logs.canRead() || !logs.canWrite() || !logs.canExecute())
            throw new IOException("cannot establish private provider log directory permissions");
        File target = new File(logs, "module-install-" + id + "-" +
            Long.toString(System.currentTimeMillis()) + ".log");
        try (java.io.FileOutputStream out = new java.io.FileOutputStream(target)) {
            out.write(bytes);
            out.getFD().sync();
        }
        target.setReadable(false, false);
        target.setWritable(false, false);
        target.setReadable(true, true);
        target.setWritable(true, true);
        return target;
    }

    private static void drain(InputStream input, ByteArrayOutputStream output) {
        byte[] buffer = new byte[4096];
        try (InputStream in = input) {
            int count;
            while ((count = in.read(buffer)) >= 0) {
                if (count == 0) continue;
                synchronized (output) {
                    int remaining = MAX_OUTPUT - output.size();
                    if (remaining > 0) output.write(buffer, 0, Math.min(count, remaining));
                }
            }
        } catch (IOException ignored) {
            // Process exit or timeout closes the stream; diagnostic output is best-effort.
        }
    }

    private static boolean executable(String path) {
        if (path == null || path.length() == 0) return false;
        File file = new File(path);
        return file.isFile() && file.canExecute();
    }

    private static String canonical(String path) {
        try { return new File(path).getCanonicalPath(); }
        catch (IOException e) { return path; }
    }

}
