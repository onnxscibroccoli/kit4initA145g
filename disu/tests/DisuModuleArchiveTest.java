package org.onnxscibroccoli.disu;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

public final class DisuModuleArchiveTest {
    private DisuModuleArchiveTest() {}

    private static void add(ZipOutputStream zip, String name, String value) throws IOException {
        zip.putNextEntry(new ZipEntry(name));
        zip.write(value.getBytes(StandardCharsets.UTF_8));
        zip.closeEntry();
    }

    private static File zip(File dir, String name, String[][] entries) throws IOException {
        File file = new File(dir, name);
        ZipOutputStream out = new ZipOutputStream(new FileOutputStream(file));
        try {
            for (String[] entry : entries) add(out, entry[0], entry[1]);
        } finally { out.close(); }
        return file;
    }

    private static void reject(File file, String label) throws Exception {
        try {
            DisuModuleManager.validateArchiveForTest(file);
            throw new AssertionError(label + " unexpectedly accepted");
        } catch (IOException expected) {
            System.out.println("REJECT_" + label + "_PASS: " + expected.getMessage());
        }
    }

    private static void markUnixSymlink(File file, String entryName) throws Exception {
        RandomAccessFile raf = new RandomAccessFile(file, "rw");
        try {
            long length = raf.length();
            long found = -1;
            byte[] fixed = new byte[46];
            for (long at = 0; at + 46 <= length; at++) {
                raf.seek(at);
                raf.readFully(fixed);
                if ((fixed[0] & 0xff) == 0x50 && (fixed[1] & 0xff) == 0x4b &&
                    (fixed[2] & 0xff) == 0x01 && (fixed[3] & 0xff) == 0x02) {
                    int n = (fixed[28] & 0xff) | ((fixed[29] & 0xff) << 8);
                    if (n == entryName.length()) {
                        byte[] name = new byte[n]; raf.readFully(name);
                        if (entryName.equals(new String(name, StandardCharsets.US_ASCII))) { found = at; break; }
                    }
                }
            }
            if (found < 0) throw new IOException("central entry not found for symlink fixture");
            raf.seek(found + 4); raf.writeByte(20); raf.writeByte(3); // Unix creator
            raf.seek(found + 38);
            raf.write(new byte[] { 0, 0, (byte) 0xff, (byte) 0xa1 }); // S_IFLNK | 0777
        } finally { raf.close(); }
    }

    public static void main(String[] args) throws Exception {
        File dir = Files.createTempDirectory("disu-module-archive-test").toFile();
        String manifest = "id=sample\nname=Sample Module\nversion=1.0\nversionCode=1\narch=arm64-v8a\n";
        File valid = zip(dir, "valid.zip", new String[][] {
            { "module.prop", manifest }, { "payload.txt", "safe payload" },
            { "install.sh", "touch /tmp/DISU_MODULE_SCRIPT_MUST_NOT_RUN" }
        });
        DisuModuleManager.validateArchiveForTest(valid);
        System.out.println("VALID_ARCHIVE_PASS");

        File yaml = zip(dir, "valid-yaml.zip", new String[][] {
            { "module.yaml", "id: yamltest\nname: YAML Test\nversion: 1.0\nversionCode: 1\narch: all\n" },
            { "payload.txt", "payload" }
        });
        DisuModuleManager.validateManifestForTest(yaml);
        System.out.println("VALID_YAML_MANIFEST_PASS");

        File upperId = zip(dir, "upper-id.zip", new String[][] {
            { "module.prop", "id=AD_Killer_By_NFQUEUE\nname=Uppercase Module ID\nversion=1.0\nversionCode=1\narch=arm64-v8a\n" }
        });
        DisuModuleManager.validateManifestForTest(upperId);
        System.out.println("VALID_UPPERCASE_MODULE_ID_PASS");

        File dualMismatch = zip(dir, "dual-mismatch.zip", new String[][] {
            { "module.prop", "id=dual\nname=Dual Module\nversion=1.0\nversionCode=1\narch=all\n" },
            { "module.yaml", "id: dual\nname: Different Name\nversion: 1.0\nversionCode: 1\narch: all\n" }
        });
        try {
            DisuModuleManager.validateManifestForTest(dualMismatch);
            throw new AssertionError("mismatched dual manifests unexpectedly accepted");
        } catch (IOException expected) {
            System.out.println("REJECT_DUAL_MANIFEST_MISMATCH_PASS: " + expected.getMessage());
        }

        File traversal = zip(dir, "traversal.zip", new String[][] {
            { "module.prop", manifest }, { "../escape.txt", "escape" }
        });
        reject(traversal, "TRAVERSAL");

        File absolute = zip(dir, "absolute.zip", new String[][] {
            { "module.prop", manifest }, { "/absolute.txt", "escape" }
        });
        reject(absolute, "ABSOLUTE_PATH");

        File conflict = zip(dir, "conflict.zip", new String[][] {
            { "module.prop", manifest }, { "a", "file" }, { "a/b", "child" }
        });
        reject(conflict, "FILE_DIRECTORY_CONFLICT");

        File symlink = zip(dir, "symlink.zip", new String[][] {
            { "module.prop", manifest }, { "link", "payload.txt" }
        });
        markUnixSymlink(symlink, "link");
        reject(symlink, "SYMLINK");

        File unixExtra = new File(dir, "unix-extra.zip");
        ZipOutputStream out = new ZipOutputStream(new FileOutputStream(unixExtra));
        try {
            add(out, "module.prop", manifest);
            ZipEntry link = new ZipEntry("link");
            link.setExtra(new byte[] { 0x6e, 0x75, 0, 0 }); // ASi Unix extra field
            out.putNextEntry(link); out.write("target".getBytes(StandardCharsets.US_ASCII)); out.closeEntry();
        } finally { out.close(); }
        reject(unixExtra, "UNIX_LINK_METADATA");

        File bomb = new File(dir, "bomb.zip");
        ZipOutputStream bombOut = new ZipOutputStream(new FileOutputStream(bomb));
        try {
            add(bombOut, "module.prop", manifest);
            bombOut.putNextEntry(new ZipEntry("expanded.bin"));
            byte[] zeros = new byte[1024 * 1024];
            bombOut.write(zeros);
            bombOut.closeEntry();
        } finally { bombOut.close(); }
        reject(bomb, "COMPRESSION_BOMB");
        System.out.println("DISU_MODULE_ARCHIVE_TEST_PASS");
    }
}
