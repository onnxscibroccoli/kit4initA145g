package org.onnxscibroccoli.disu;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.Properties;

public final class DisuModuleProviderTest {
    public static void main(String[] args) throws Exception {
        File temp = Files.createTempDirectory("disu-provider-test").toFile();
        try {
            File root = new File(temp, "data-adb-modules");
            if (!root.mkdir()) throw new AssertionError("module root create failed");
            File magisk = executable(new File(temp, "magisk"), "#!/bin/sh\nprintf 'magisk-called:%s\\n' \"$*\"\n");
            File ksud = executable(new File(temp, "ksud"), "#!/bin/sh\nprintf 'ksud-called:%s\\n' \"$*\"\n");
            DisuModuleProvider.Probe none = DisuModuleProvider.probe(
                new File(temp, "missing-magisk").getAbsolutePath(),
                new File(temp, "missing-ksud").getAbsolutePath(), root.getAbsolutePath());
            check(!none.magiskAvailable && !none.kernelSuAvailable, "missing providers must be unavailable");

            DisuModuleProvider.Probe both = DisuModuleProvider.probe(
                magisk.getAbsolutePath(), ksud.getAbsolutePath(), root.getAbsolutePath());
            check(both.magiskAvailable && both.kernelSuAvailable, "both executable providers should be detected");

            File base = new File(temp, "disu");
            File module = new File(new File(base, "modules"), "fixture.noop");
            check(module.mkdirs(), "module store create failed");
            byte[] payload = "synthetic no-op archive bytes".getBytes(StandardCharsets.UTF_8);
            File archive = new File(module, "package.zip");
            try (FileOutputStream out = new FileOutputStream(archive)) { out.write(payload); }
            String sha = sha256(payload);
            Properties state = new Properties();
            state.setProperty("id", "fixture.noop");
            state.setProperty("sha256", sha);
            try (FileOutputStream out = new FileOutputStream(new File(module, "state.properties"))) {
                state.store(out, "test fixture");
            }

            String m = DisuModuleProvider.install(base.getAbsolutePath(), "fixture.noop", "magisk", both, 5000L);
            check(m.contains("provider=magisk") && m.contains("installer_exit=0") &&
                logContents(m).contains("magisk-called:--install-module"), "Magisk CLI delegation failed: " + m);
            String k = DisuModuleProvider.install(base.getAbsolutePath(), "fixture.noop", "kernelsu", both, 5000L);
            check(k.contains("provider=kernelsu") && k.contains("installer_exit=0") &&
                logContents(k).contains("ksud-called:module install"), "KernelSU CLI delegation failed: " + k);

            state.setProperty("sha256", repeat('0', 64));
            try (FileOutputStream out = new FileOutputStream(new File(module, "state.properties"))) {
                state.store(out, "tampered fixture");
            }
            expectFailure(() -> DisuModuleProvider.install(
                base.getAbsolutePath(), "fixture.noop", "magisk", both, 5000L), "SHA-256 mismatch");
            expectFailure(() -> DisuModuleProvider.install(
                base.getAbsolutePath(), "../escape", "magisk", both, 5000L), "invalid module id");
            expectFailure(() -> DisuModuleProvider.install(
                base.getAbsolutePath(), "fixture.noop", "unknown", both, 5000L), "provider must be");

            System.out.println("DisuModuleProviderTest: PASS");
        } finally {
            delete(temp);
        }
    }

    private static File executable(File file, String script) throws Exception {
        Files.write(file.toPath(), script.getBytes(StandardCharsets.UTF_8));
        if (!file.setExecutable(true)) throw new AssertionError("chmod failed: " + file);
        return file;
    }

    private static String logContents(String result) throws Exception {
        int at = result.indexOf(";log=");
        if (at < 0) throw new AssertionError("provider log path missing: " + result);
        return new String(Files.readAllBytes(new File(result.substring(at + 5)).toPath()),
            StandardCharsets.UTF_8);
    }

    private static String sha256(byte[] bytes) throws Exception {
        StringBuilder out = new StringBuilder();
        for (byte b : MessageDigest.getInstance("SHA-256").digest(bytes))
            out.append(String.format("%02x", b & 0xff));
        return out.toString();
    }

    private static String repeat(char c, int count) {
        StringBuilder out = new StringBuilder(count);
        for (int i = 0; i < count; i++) out.append(c);
        return out.toString();
    }

    private static void expectFailure(Throwing action, String expected) throws Exception {
        try { action.run(); }
        catch (Exception e) {
            if (e.getMessage() != null && e.getMessage().contains(expected)) return;
            throw new AssertionError("expected " + expected + ", got " + e, e);
        }
        throw new AssertionError("expected failure: " + expected);
    }

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private static void delete(File file) {
        if (file.isDirectory()) {
            File[] children = file.listFiles();
            if (children != null) for (File child : children) delete(child);
        }
        file.delete();
    }

    private interface Throwing { void run() throws Exception; }
}
