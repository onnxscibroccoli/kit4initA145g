package org.onnxscibroccoli.disu;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.LinkedHashSet;
import java.util.Locale;
import java.util.Map;
import java.util.Properties;
import java.util.Set;
import java.util.regex.Pattern;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Safe, inert module package store for DISU. Installation extracts validated
 * files into a private data directory. Enable/disable only changes state; this
 * class never executes module scripts or installs system/boot hooks.
 */
public final class DisuModuleManager {
    private static final Object LOCK = new Object();
    private static final Pattern ID_PATTERN = Pattern.compile("[A-Za-z0-9][A-Za-z0-9._-]{0,63}");
    private static final Pattern SHA_PATTERN = Pattern.compile("[0-9a-f]{64}");
    private static final long MAX_ARCHIVE_BYTES = 64L * 1024L * 1024L;
    private static final long MAX_ENTRY_BYTES = 32L * 1024L * 1024L;
    private static final long MAX_TOTAL_BYTES = 128L * 1024L * 1024L;
    private static final int MAX_ENTRIES = 2048;
    private static final int MAX_MANIFEST_BYTES = 65536;

    private DisuModuleManager() {}

    private static final class EntryMeta {
        final String name;
        final boolean directory;
        final long compressed;
        final long size;
        EntryMeta(String name, boolean directory, long compressed, long size) {
            this.name = name; this.directory = directory;
            this.compressed = compressed; this.size = size;
        }
    }

    private static final class Manifest {
        String id;
        String name;
        String version;
        long versionCode;
        String arch = "all";
        String author = "";
        String description = "";
        String hooks = "";
        String conflicts = "";
        String minKernel = "";
        String maxKernel = "";
        long minApi;
        long maxApi;
        boolean scriptsPresent;
    }

    public static String install(String base, String id, String sourcePath, String expectedSha)
            throws Exception {
        return install(base, id, sourcePath, expectedSha, 0);
    }

    public static String install(String base, String id, String sourcePath, String expectedSha,
            int sourceUid) throws Exception {
        synchronized (LOCK) {
            requireId(id);
            if (expectedSha == null || !SHA_PATTERN.matcher(expectedSha).matches())
                throw new IllegalArgumentException("invalid sha256");
            File baseDir = new File(base).getCanonicalFile();
            File quarantine = new File(baseDir, "quarantine");
            File modules = new File(baseDir, "modules");
            ensurePrivateDirectory(quarantine);
            ensurePrivateDirectory(modules);
            File source = validateSource(quarantine, sourcePath, sourceUid);
            String actualSha = sha256(source);
            if (!actualSha.equals(expectedSha)) throw new SecurityException("source sha256 mismatch");

            List<EntryMeta> entries = validateArchive(source);
            Manifest manifest = readManifest(source, entries);
            if (!id.equals(manifest.id)) throw new IllegalArgumentException("manifest id does not match request");
            validateCompatibility(manifest);
            validateConflicts(baseDir, manifest);

            File target = new File(modules, id);
            if (existsNoFollow(target)) throw new IOException("module already installed");
            File staging = new File(modules, ".staging-" + id + "-" + Long.toString(System.nanoTime() & Long.MAX_VALUE));
            if (!staging.mkdir()) throw new IOException("cannot create module staging directory");
            chmod(staging, 0700); chown(staging, 0, 0);
            boolean published = false;
            try {
                File payload = new File(staging, "payload");
                if (!payload.mkdir()) throw new IOException("cannot create payload directory");
                chmod(payload, 0700); chown(payload, 0, 0);
                File packageFile = new File(staging, "package.zip");
                copyFile(source, packageFile, 0600);
                if (!actualSha.equals(sha256(packageFile)))
                    throw new SecurityException("module archive changed while staging");
                List<EntryMeta> stagedEntries = validateArchive(packageFile);
                Manifest stagedManifest = readManifest(packageFile, stagedEntries);
                if (!manifest.id.equals(stagedManifest.id) ||
                    !manifest.name.equals(stagedManifest.name) ||
                    !manifest.version.equals(stagedManifest.version) ||
                    manifest.versionCode != stagedManifest.versionCode)
                    throw new SecurityException("staged module metadata changed");
                validateCompatibility(stagedManifest);
                validateConflicts(baseDir, stagedManifest);
                extractValidated(packageFile, payload, stagedEntries);
                stagedManifest.scriptsPresent = containsScripts(stagedEntries);
                writeState(new File(staging, "state.properties"), stateFor(stagedManifest, actualSha, false));
                fsyncDirectory(payload.getAbsolutePath());
                fsyncDirectory(staging.getAbsolutePath());
                rename(staging, target);
                fsyncDirectory(modules.getAbsolutePath());
                published = true;
                return "installed id=" + id + " sha256=" + actualSha +
                    " enabled=false scripts_present=" + manifest.scriptsPresent +
                    " execution=disabled";
            } finally {
                if (!published && existsNoFollow(staging)) deleteTreeNoLinks(staging);
            }
        }
    }

    public static String setEnabled(String base, String id, boolean enabled) throws Exception {
        synchronized (LOCK) {
            requireId(id);
            File module = moduleDirectory(base, id);
            Properties state = readState(module);
            if (enabled) validateEnableConflicts(new File(new File(base).getCanonicalFile(), "modules"), id, state);
            boolean old = Boolean.parseBoolean(state.getProperty("enabled", "false"));
            if (old == enabled) return "module " + id + " already " + (enabled ? "enabled" : "disabled") +
                "; hooks=not-executed";
            state.setProperty("enabled", Boolean.toString(enabled));
            state.setProperty("updated_at", Long.toString(System.currentTimeMillis() / 1000L));
            writeState(new File(module, "state.properties"), state);
            return "module " + id + " " + (enabled ? "enabled" : "disabled") +
                "; hooks=not-executed";
        }
    }

    public static String remove(String base, String id) throws Exception {
        synchronized (LOCK) {
            requireId(id);
            File modules = new File(new File(base).getCanonicalFile(), "modules");
            validatePrivateDirectory(modules);
            File module = new File(modules, id);
            if (!existsNoFollow(module)) throw new IOException("module not found");
            validateDirectory(module);
            validateTreeNoLinks(module);
            Properties state = readState(module);
            if (!id.equals(state.getProperty("id"))) throw new SecurityException("module state id mismatch");
            File tombstone = new File(modules, ".remove-" + id + "-" + Long.toString(System.nanoTime() & Long.MAX_VALUE));
            rename(module, tombstone);
            fsyncDirectory(modules.getAbsolutePath());
            deleteTreeNoLinks(tombstone);
            fsyncDirectory(modules.getAbsolutePath());
            return "removed id=" + id + "; uninstall_hooks=not-executed";
        }
    }

    public static String list(String base) throws Exception {
        synchronized (LOCK) {
            File modules = new File(new File(base).getCanonicalFile(), "modules");
            ensurePrivateDirectory(modules);
            File[] children = modules.listFiles();
            if (children == null) throw new IOException("cannot enumerate module directory");
            Arrays.sort(children, new Comparator<File>() {
                @Override public int compare(File a, File b) { return a.getName().compareTo(b.getName()); }
            });
            StringBuilder out = new StringBuilder();
            for (File child : children) {
                if (child.getName().startsWith(".")) continue;
                if (!ID_PATTERN.matcher(child.getName()).matches()) continue;
                validateDirectory(child);
                validateTreeNoLinks(child);
                Properties state = readState(child);
                if (!child.getName().equals(state.getProperty("id")))
                    throw new SecurityException("module state id mismatch: " + child.getName());
                if (out.length() > 0) out.append('\n');
                out.append("id=").append(state.getProperty("id"))
                    .append(" name=").append(state.getProperty("name", ""))
                    .append(" version=").append(state.getProperty("version", ""))
                    .append(" enabled=").append(state.getProperty("enabled", "false"))
                    .append(" sha256=").append(state.getProperty("sha256", ""));
            }
            return out.length() == 0 ? "no modules" : out.toString();
        }
    }

    public static String inspect(String base, String id) throws Exception {
        synchronized (LOCK) {
            requireId(id);
            Properties state = readState(moduleDirectory(base, id));
            List<String> keys = new ArrayList<String>(state.stringPropertyNames());
            Collections.sort(keys);
            StringBuilder out = new StringBuilder();
            for (String key : keys) {
                if (out.length() > 0) out.append('\n');
                out.append(key).append('=').append(state.getProperty(key));
            }
            return out.toString();
        }
    }

    public static String disableAll(String base) throws Exception {
        synchronized (LOCK) {
            File modules = new File(new File(base).getCanonicalFile(), "modules");
            ensurePrivateDirectory(modules);
            File[] children = modules.listFiles();
            if (children == null) throw new IOException("cannot enumerate module directory");
            int changed = 0;
            for (File child : children) {
                if (child.getName().startsWith(".") || !ID_PATTERN.matcher(child.getName()).matches()) continue;
                validateDirectory(child);
                validateTreeNoLinks(child);
                Properties state = readState(child);
                if (!child.getName().equals(state.getProperty("id")))
                    throw new SecurityException("module state id mismatch: " + child.getName());
                if (Boolean.parseBoolean(state.getProperty("enabled", "false"))) {
                    state.setProperty("enabled", "false");
                    state.setProperty("updated_at", Long.toString(System.currentTimeMillis() / 1000L));
                    writeState(new File(child, "state.properties"), state);
                    changed++;
                }
            }
            return "disabled=" + changed + "; hooks=not-executed";
        }
    }

    private static File moduleDirectory(String base, String id) throws Exception {
        File modules = new File(new File(base).getCanonicalFile(), "modules");
        validatePrivateDirectory(modules);
        File module = new File(modules, id);
        if (!existsNoFollow(module)) throw new IOException("module not found");
        validateDirectory(module);
        validateTreeNoLinks(module);
        Properties state = readState(module);
        if (!id.equals(state.getProperty("id"))) throw new SecurityException("module state id mismatch");
        return module;
    }

    private static void requireId(String id) {
        if (id == null || !ID_PATTERN.matcher(id).matches())
            throw new IllegalArgumentException("invalid module id");
    }

    private static File validateSource(File quarantine, String sourcePath, int sourceUid) throws Exception {
        if (sourcePath == null || sourcePath.length() > 1024 || !sourcePath.startsWith("/"))
            throw new IllegalArgumentException("invalid source path");
        if (sourcePath.indexOf(':') >= 0 || sourcePath.indexOf((char) 0) >= 0 || sourcePath.contains("/../"))
            throw new IllegalArgumentException("unsafe source path");
        File allowedParent;
        int expectedUid;
        String rootParent = quarantine.getCanonicalPath() + File.separator;
        if (sourcePath.startsWith(rootParent)) {
            validatePrivateDirectory(quarantine);
            allowedParent = quarantine;
            expectedUid = 0;
        } else {
            if (sourceUid < 1) throw new SecurityException("invalid manager source UID");
            allowedParent = new File("/data/user/0/com.onnxscibroccoli.disumanager/cache/disu-quarantine");
            Object parentStat = lstat(allowedParent);
            int parentMode = intField(parentStat, "st_mode");
            int parentUid = intField(parentStat, "st_uid");
            if ((parentMode & 0170000) != 0040000 || parentUid != sourceUid ||
                (parentMode & 0077) != 0)
                throw new SecurityException("manager quarantine directory owner/mode invalid");
            expectedUid = sourceUid;
        }
        File source = new File(sourcePath);
        String parent = allowedParent.getCanonicalPath() + File.separator;
        String canonical = source.getCanonicalPath();
        if (!canonical.startsWith(parent) || canonical.substring(parent.length()).contains(File.separator))
            throw new SecurityException("source must be a direct quarantine child");
        Object st = lstat(source);
        int mode = intField(st, "st_mode");
        int uid = intField(st, "st_uid");
        long links = longField(st, "st_nlink");
        long size = longField(st, "st_size");
        if ((mode & 0170000) != 0100000 || uid != expectedUid || links != 1 || (mode & 0022) != 0)
            throw new SecurityException("unsafe quarantine source type/owner/mode/link count");
        if (size < 1 || size > MAX_ARCHIVE_BYTES) throw new IOException("archive size outside limit");
        return source;
    }

    static void validateArchiveForTest(File archive) throws Exception {
        validateArchive(archive);
    }

    static void validateManifestForTest(File archive) throws Exception {
        Manifest manifest = readManifest(archive, validateArchive(archive));
        validateCompatibility(manifest);
    }

    private static List<EntryMeta> validateArchive(File archive) throws Exception {
        if (archive.length() < 22 || archive.length() > MAX_ARCHIVE_BYTES)
            throw new IOException("archive size outside limit");
        List<EntryMeta> entries = new ArrayList<EntryMeta>();
        Set<String> names = new HashSet<String>();
        Set<String> files = new HashSet<String>();
        long total = 0;
        RandomAccessFile raf = new RandomAccessFile(archive, "r");
        try {
            long length = raf.length();
            int tailSize = (int) Math.min(length, 65557L);
            byte[] tail = new byte[tailSize];
            raf.seek(length - tailSize);
            raf.readFully(tail);
            int eocd = -1;
            for (int i = tail.length - 22; i >= 0; i--) {
                if (u32(tail, i) == 0x06054b50L) {
                    int comment = u16(tail, i + 20);
                    if (i + 22 + comment == tail.length) { eocd = i; break; }
                }
            }
            if (eocd < 0) throw new IOException("ZIP end record missing");
            int disk = u16(tail, eocd + 4);
            int cdDisk = u16(tail, eocd + 6);
            int diskEntries = u16(tail, eocd + 8);
            int count = u16(tail, eocd + 10);
            long cdSize = u32(tail, eocd + 12);
            long cdOffset = u32(tail, eocd + 16);
            long eocdOffset = length - tailSize + eocd;
            if (disk != 0 || cdDisk != 0 || diskEntries != count || count < 1 || count > MAX_ENTRIES)
                throw new IOException("multi-disk or invalid ZIP entry count");
            if (count == 0xffff || cdSize == 0xffffffffL || cdOffset == 0xffffffffL)
                throw new IOException("ZIP64 is not supported");
            if (cdOffset + cdSize > eocdOffset) throw new IOException("central directory outside archive");
            raf.seek(cdOffset);
            long consumed = 0;
            List<long[]> dataRanges = new ArrayList<long[]>();
            for (int index = 0; index < count; index++) {
                byte[] fixed = new byte[46];
                raf.readFully(fixed);
                consumed += fixed.length;
                if (u32(fixed, 0) != 0x02014b50L) throw new IOException("invalid central directory entry");
                int madeBy = u16(fixed, 4);
                int flags = u16(fixed, 8);
                int method = u16(fixed, 10);
                long compressed = u32(fixed, 20);
                long size = u32(fixed, 24);
                int nameLen = u16(fixed, 28);
                int extraLen = u16(fixed, 30);
                int commentLen = u16(fixed, 32);
                int startDisk = u16(fixed, 34);
                long external = u32(fixed, 38);
                long localOffset = u32(fixed, 42);
                if (startDisk != 0 || compressed == 0xffffffffL || size == 0xffffffffL || localOffset == 0xffffffffL)
                    throw new IOException("multi-disk/ZIP64 entry is not supported");
                if ((flags & 0x0001) != 0 || (flags & 0x0040) != 0)
                    throw new IOException("encrypted ZIP entries are not supported");
                if (method != 0 && method != 8) throw new IOException("unsupported ZIP compression method");
                if (nameLen < 1 || nameLen > 1024 || extraLen > 8192 || commentLen > 8192)
                    throw new IOException("ZIP entry metadata exceeds limit");
                byte[] nameBytes = new byte[nameLen];
                raf.readFully(nameBytes); consumed += nameLen;
                for (byte value : nameBytes) if ((value & 0xff) < 0x20 || (value & 0xff) > 0x7e)
                    throw new IOException("non-ASCII ZIP entry path");
                String name = new String(nameBytes, StandardCharsets.US_ASCII);
                boolean directory = name.endsWith("/");
                String normalized = safeArchivePath(name, directory);
                byte[] extra = new byte[extraLen];
                raf.readFully(extra); consumed += extraLen;
                validateExtraFields(extra);
                raf.seek(raf.getFilePointer() + commentLen); consumed += commentLen;
                String key = normalized.toLowerCase(Locale.US);
                if (!names.add(key)) throw new IOException("duplicate ZIP entry path");
                if (!directory) files.add(normalized);
                if (size > MAX_ENTRY_BYTES) throw new IOException("ZIP entry exceeds per-file limit");
                total += size;
                if (total > MAX_TOTAL_BYTES) throw new IOException("ZIP expanded size exceeds total limit");
                if (size > 0 && (compressed == 0 || size > compressed * 100L))
                    throw new IOException("ZIP compression ratio exceeds limit");
                int os = (madeBy >>> 8) & 0xff;
                int unixMode = (int) ((external >>> 16) & 0xffff);
                if (os == 3) {
                    int type = unixMode & 0170000;
                    if (type == 0120000) throw new IOException("ZIP symlink entry rejected");
                    if (type != 0 && type != 0100000 && type != 0040000)
                        throw new IOException("ZIP special file entry rejected");
                    if (directory && type == 0100000) throw new IOException("file marked as directory");
                    if (!directory && type == 0040000) throw new IOException("directory marked as file");
                } else if (os != 0 && os != 10) {
                    throw new IOException("unsupported ZIP creator platform");
                }
                long localEnd = validateLocalHeader(raf, localOffset, cdOffset, nameBytes,
                    flags, method, compressed);
                long localStart = localOffset;
                for (long[] range : dataRanges) {
                    if (localStart < range[1] && range[0] < localEnd)
                        throw new IOException("overlapping ZIP local entries");
                }
                dataRanges.add(new long[] { localStart, localEnd });
                entries.add(new EntryMeta(name, directory, compressed, size));
                raf.seek(cdOffset + consumed);
            }
            if (consumed != cdSize) throw new IOException("central directory size mismatch");
            for (String file : files) {
                int slash = file.indexOf('/');
                while (slash > 0) {
                    String parent = file.substring(0, slash);
                    if (files.contains(parent)) throw new IOException("file/directory path conflict");
                    slash = file.indexOf('/', slash + 1);
                }
            }
            boolean hasProp = names.contains("module.prop");
            boolean hasYaml = names.contains("module.yaml");
            if (!hasProp && !hasYaml) throw new IOException("module.prop or module.yaml required at archive root");
        } finally {
            raf.close();
        }
        return entries;
    }

    private static long validateLocalHeader(RandomAccessFile raf, long offset, long cdOffset,
            byte[] centralName, int centralFlags, int centralMethod, long compressed) throws IOException {
        if (offset < 0 || offset + 30 > cdOffset) throw new IOException("invalid local header offset");
        long returnPos = raf.getFilePointer();
        try {
            raf.seek(offset);
            byte[] fixed = new byte[30];
            raf.readFully(fixed);
            if (u32(fixed, 0) != 0x04034b50L) throw new IOException("invalid local ZIP header");
            int flags = u16(fixed, 6);
            int method = u16(fixed, 8);
            int nameLen = u16(fixed, 26);
            int extraLen = u16(fixed, 28);
            if (extraLen > 8192) throw new IOException("local ZIP extra field exceeds limit");
            if (flags != centralFlags || method != centralMethod || nameLen != centralName.length)
                throw new IOException("central/local ZIP header mismatch");
            byte[] localName = new byte[nameLen];
            raf.readFully(localName);
            if (!Arrays.equals(localName, centralName)) throw new IOException("central/local filename mismatch");
            byte[] localExtra = new byte[extraLen];
            raf.readFully(localExtra);
            validateExtraFields(localExtra);
            long dataStart = raf.getFilePointer();
            long end = dataStart + compressed;
            if (end < dataStart || end > cdOffset) throw new IOException("ZIP data outside archive");
            return end;
        } finally {
            raf.seek(returnPos);
        }
    }

    private static String safeArchivePath(String name, boolean directory) throws IOException {
        if (name == null || name.length() == 0 || name.length() > 1024 || name.startsWith("/") ||
            name.indexOf('\\') >= 0 || name.indexOf(':') >= 0 || name.indexOf('\0') >= 0)
            throw new IOException("unsafe ZIP entry path");
        String value = directory ? name.substring(0, name.length() - 1) : name;
        if (value.length() == 0) throw new IOException("empty ZIP path");
        String[] parts = value.split("/", -1);
        for (String part : parts) {
            if (part.length() == 0 || ".".equals(part) || "..".equals(part) || part.length() > 255)
                throw new IOException("ZIP traversal/empty path component");
        }
        return value;
    }

    private static void validateExtraFields(byte[] extra) throws IOException {
        int off = 0;
        while (off < extra.length) {
            if (off + 4 > extra.length) throw new IOException("truncated ZIP extra field");
            int id = u16(extra, off);
            int len = u16(extra, off + 2);
            off += 4;
            if (off + len > extra.length) throw new IOException("invalid ZIP extra field length");
            if (id == 0x0001 || id == 0x756e || id == 0x000d || id == 0x7875)
                throw new IOException("ZIP64/Unix link metadata rejected");
            off += len;
        }
    }

    private static Manifest readManifest(File archive, List<EntryMeta> entries) throws Exception {
        ZipFile zip = new ZipFile(archive);
        try {
            String text = null;
            ZipEntry prop = zip.getEntry("module.prop");
            ZipEntry yaml = zip.getEntry("module.yaml");
            if (prop != null && !prop.isDirectory()) text = readZipText(zip, prop);
            if (yaml != null && !yaml.isDirectory()) {
                String y = readZipText(zip, yaml);
                if (text == null) text = y;
                else {
                    Manifest a = parseManifest(text, false);
                    Manifest b = parseManifest(y, true);
                    if (!a.id.equals(b.id) || !a.name.equals(b.name) || !a.version.equals(b.version) ||
                        a.versionCode != b.versionCode || !a.arch.equals(b.arch) ||
                        a.minApi != b.minApi || a.maxApi != b.maxApi ||
                        !a.hooks.equals(b.hooks) || !a.conflicts.equals(b.conflicts) ||
                        !a.minKernel.equals(b.minKernel) || !a.maxKernel.equals(b.maxKernel))
                        throw new IOException("module.prop/module.yaml metadata mismatch");
                }
            }
            if (text == null) throw new IOException("module manifest unavailable");
            Manifest manifest = parseManifest(text, yaml != null && prop == null);
            manifest.scriptsPresent = containsScripts(entries);
            return manifest;
        } finally { zip.close(); }
    }

    private static String readZipText(ZipFile zip, ZipEntry entry) throws IOException {
        if (entry.getSize() < 0 || entry.getSize() > MAX_MANIFEST_BYTES)
            throw new IOException("module manifest size outside limit");
        InputStream in = zip.getInputStream(entry);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try {
            byte[] buffer = new byte[4096];
            int n;
            while ((n = in.read(buffer)) >= 0) {
                if (out.size() + n > MAX_MANIFEST_BYTES) throw new IOException("module manifest too large");
                out.write(buffer, 0, n);
            }
        } finally { in.close(); }
        return new String(out.toByteArray(), StandardCharsets.UTF_8);
    }

    private static Manifest parseManifest(String text, boolean yaml) throws IOException {
        Map<String, String> values = new HashMap<String, String>();
        String[] lines = text.split("\\r?\\n");
        for (String line : lines) {
            String trimmed = line.trim();
            if (trimmed.length() == 0 || trimmed.startsWith("#")) continue;
            int at = yaml ? trimmed.indexOf(':') : trimmed.indexOf('=');
            if (at <= 0) continue;
            String key = trimmed.substring(0, at).trim();
            String value = trimmed.substring(at + 1).trim();
            if (value.length() >= 2 && ((value.startsWith("\"") && value.endsWith("\"")) ||
                (value.startsWith("'") && value.endsWith("'")))) value = value.substring(1, value.length() - 1);
            if (key.length() > 64 || value.length() > 512) throw new IOException("manifest field exceeds limit");
            if (values.containsKey(key)) throw new IOException("duplicate manifest key: " + key);
            values.put(key, value);
        }
        Manifest m = new Manifest();
        m.id = values.get("id");
        m.name = values.get("name");
        m.version = values.get("version");
        String versionCode = values.get("versionCode");
        if (versionCode == null) versionCode = values.get("version_code");
        if (m.id == null || !ID_PATTERN.matcher(m.id).matches() || m.name == null || m.name.length() == 0 ||
            m.version == null || m.version.length() == 0 || versionCode == null)
            throw new IOException("manifest requires id, name, version, and versionCode");
        try { m.versionCode = Long.parseLong(versionCode); }
        catch (NumberFormatException e) { throw new IOException("invalid versionCode"); }
        if (m.versionCode < 1) throw new IOException("versionCode must be positive");
        m.arch = values.containsKey("arch") ? values.get("arch") : values.getOrDefault("architecture", "all");
        String arch = m.arch.toLowerCase(Locale.US);
        if (!("all".equals(arch) || "any".equals(arch) || "arm64".equals(arch) ||
              "arm64-v8a".equals(arch) || "aarch64".equals(arch)))
            throw new IOException("module architecture is incompatible with arm64 device");
        m.minApi = parseOptionalLong(values.get("minApi"), values.get("min_api"), 0L, "minApi");
        m.maxApi = parseOptionalLong(values.get("maxApi"), values.get("max_api"), 0L, "maxApi");
        if (m.minApi > 0 && m.maxApi > 0 && m.minApi > m.maxApi)
            throw new IOException("module minApi exceeds maxApi");
        m.author = safeProperty(values.get("author"));
        m.description = safeProperty(values.get("description"));
        m.hooks = normalizeList(values.get("hooks"), false);
        m.conflicts = normalizeList(values.get("conflicts"), true);
        m.minKernel = safeProperty(values.get("minKernel"));
        m.maxKernel = safeProperty(values.get("maxKernel"));
        if (containsListValue(m.conflicts, m.id)) throw new IOException("module cannot conflict with itself");
        return m;
    }

    private static long parseOptionalLong(String first, String second, long fallback, String key)
            throws IOException {
        String value = first != null ? first : second;
        if (value == null || value.length() == 0) return fallback;
        try { return Long.parseLong(value); }
        catch (NumberFormatException e) { throw new IOException("invalid " + key); }
    }

    private static void validateCompatibility(Manifest manifest) throws IOException {
        int api = androidApiLevel();
        if (manifest.minApi > 0 && manifest.minApi > api) throw new IOException("module requires newer Android API");
        if (manifest.maxApi > 0 && manifest.maxApi < api) throw new IOException("module does not support this Android API");
        String currentKernel = System.getProperty("os.version", "");
        if (manifest.minKernel.length() > 0 && compareKernel(currentKernel, manifest.minKernel) < 0)
            throw new IOException("module requires newer kernel");
        if (manifest.maxKernel.length() > 0 && compareKernel(currentKernel, manifest.maxKernel) > 0)
            throw new IOException("module does not support this kernel");
    }

    private static int compareKernel(String current, String constraint) throws IOException {
        int[] a = kernelParts(current);
        int[] b = kernelParts(constraint);
        if (a == null || b == null) throw new IOException("kernel compatibility cannot be verified");
        for (int i = 0; i < 3; i++) if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
        return 0;
    }

    private static int[] kernelParts(String value) {
        if (value == null) return null;
        java.util.regex.Matcher matcher = Pattern.compile("^(\\d+)\\.(\\d+)(?:\\.(\\d+))?").matcher(value.trim());
        if (!matcher.find()) return null;
        try { return new int[] { Integer.parseInt(matcher.group(1)), Integer.parseInt(matcher.group(2)),
            matcher.group(3) == null ? 0 : Integer.parseInt(matcher.group(3)) }; }
        catch (NumberFormatException e) { return null; }
    }

    private static String normalizeList(String value, boolean moduleIds) throws IOException {
        if (value == null || value.trim().length() == 0) return "";
        String[] parts = value.split("[,;]");
        Set<String> unique = new LinkedHashSet<String>();
        for (String part : parts) {
            String item = part.trim().toLowerCase(Locale.US);
            if (item.length() == 0) continue;
            if (moduleIds ? !ID_PATTERN.matcher(item).matches() :
                !Pattern.matches("[a-z0-9][a-z0-9._-]{0,63}", item))
                throw new IOException("invalid module hooks/conflicts metadata");
            if (!unique.add(item)) throw new IOException("duplicate module hooks/conflicts metadata");
        }
        StringBuilder out = new StringBuilder();
        for (String item : unique) { if (out.length() > 0) out.append(','); out.append(item); }
        return out.toString();
    }

    private static boolean containsListValue(String values, String value) {
        if (values == null || values.length() == 0) return false;
        for (String item : values.split(",")) if (item.equalsIgnoreCase(value)) return true;
        return false;
    }

    private static void validateConflicts(File base, Manifest manifest) throws Exception {
        File modules = new File(base, "modules");
        if (!existsNoFollow(modules)) return;
        File[] children = modules.listFiles();
        if (children == null) throw new IOException("cannot enumerate module directory");
        for (File child : children) {
            if (child.getName().startsWith(".") || !ID_PATTERN.matcher(child.getName()).matches()) continue;
            validateDirectory(child); validateTreeNoLinks(child);
            Properties existing = readState(child);
            String existingId = existing.getProperty("id", child.getName());
            if (containsListValue(manifest.conflicts, existingId) ||
                containsListValue(existing.getProperty("conflicts", ""), manifest.id))
                throw new IOException("module conflict with installed module " + existingId);
        }
    }

    private static void validateEnableConflicts(File modules, String id, Properties state) throws Exception {
        File[] children = modules.listFiles();
        if (children == null) throw new IOException("cannot enumerate module directory");
        for (File child : children) {
            if (child.getName().startsWith(".") || child.getName().equals(id) ||
                !ID_PATTERN.matcher(child.getName()).matches()) continue;
            validateDirectory(child); validateTreeNoLinks(child);
            Properties other = readState(child);
            if (Boolean.parseBoolean(other.getProperty("enabled", "false")) &&
                (containsListValue(state.getProperty("conflicts", ""), other.getProperty("id", child.getName())) ||
                 containsListValue(other.getProperty("conflicts", ""), id)))
                throw new IOException("module conflict with enabled module " + child.getName());
        }
    }

    private static int androidApiLevel() {
        try {
            Class<?> version = Class.forName("android.os.Build$VERSION");
            return version.getField("SDK_INT").getInt(null);
        } catch (Throwable ignored) { return 35; }
    }

    private static boolean containsScripts(List<EntryMeta> entries) {
        for (EntryMeta entry : entries) {
            if (entry.directory) continue;
            String name = entry.name.toLowerCase(Locale.US);
            if (name.equals("install.sh") || name.equals("uninstall.sh") || name.equals("service.sh") ||
                name.equals("post-fs-data.sh") || name.endsWith("/install.sh") || name.endsWith("/service.sh") ||
                name.endsWith("/post-fs-data.sh")) return true;
        }
        return false;
    }

    private static void extractValidated(File archive, File payload, List<EntryMeta> entries) throws Exception {
        Map<String, EntryMeta> expected = new HashMap<String, EntryMeta>();
        for (EntryMeta entry : entries) expected.put(entry.name, entry);
        ZipFile zip = new ZipFile(archive);
        long total = 0;
        try {
            Enumeration<? extends ZipEntry> enumeration = zip.entries();
            while (enumeration.hasMoreElements()) {
                ZipEntry entry = enumeration.nextElement();
                EntryMeta meta = expected.get(entry.getName());
                if (meta == null || meta.directory != entry.isDirectory())
                    throw new IOException("ZIP extraction entry mismatch");
                String relative = safeArchivePath(entry.getName(), entry.isDirectory());
                File out = new File(payload, relative).getCanonicalFile();
                String root = payload.getCanonicalPath() + File.separator;
                if (!out.getPath().startsWith(root)) throw new SecurityException("ZIP extraction escaped payload");
                if (entry.isDirectory()) {
                    if (existsNoFollow(out)) validateDirectory(out);
                    else if (!out.mkdirs()) throw new IOException("cannot create extracted directory");
                    chmod(out, 0700); chown(out, 0, 0);
                    continue;
                }
                File parent = out.getParentFile();
                if (!parent.exists() && !parent.mkdirs()) throw new IOException("cannot create extraction parent");
                validateExtractParents(payload, parent);
                if (existsNoFollow(out)) throw new IOException("duplicate extraction target");
                InputStream in = new BufferedInputStream(zip.getInputStream(entry));
                FileOutputStream fileOut = new FileOutputStream(out, false);
                long written = 0;
                try {
                    byte[] buffer = new byte[8192];
                    int n;
                    while ((n = in.read(buffer)) >= 0) {
                        written += n; total += n;
                        if (written > MAX_ENTRY_BYTES || total > MAX_TOTAL_BYTES)
                            throw new IOException("expanded module exceeds size limit");
                        fileOut.write(buffer, 0, n);
                    }
                    fileOut.flush(); fileOut.getFD().sync();
                } finally { in.close(); fileOut.close(); }
                if (meta.size != written) throw new IOException("ZIP entry size mismatch");
                chmod(out, 0600); chown(out, 0, 0);
            }
        } finally { zip.close(); }
    }

    private static void validateExtractParents(File root, File parent) throws Exception {
        String rootPath = root.getCanonicalPath();
        File current = parent;
        while (current != null && current.getCanonicalPath().startsWith(rootPath)) {
            if (existsNoFollow(current)) validateDirectory(current);
            if (current.getCanonicalPath().equals(rootPath)) return;
            current = current.getParentFile();
        }
        throw new SecurityException("unsafe extraction parent");
    }

    private static Properties stateFor(Manifest manifest, String sha, boolean enabled) {
        Properties p = new Properties();
        p.setProperty("id", manifest.id);
        p.setProperty("name", safeProperty(manifest.name));
        p.setProperty("version", safeProperty(manifest.version));
        p.setProperty("versionCode", Long.toString(manifest.versionCode));
        p.setProperty("sha256", sha);
        p.setProperty("installed_at", Long.toString(System.currentTimeMillis() / 1000L));
        p.setProperty("enabled", Boolean.toString(enabled));
        p.setProperty("arch", safeProperty(manifest.arch));
        p.setProperty("author", safeProperty(manifest.author));
        p.setProperty("description", safeProperty(manifest.description));
        p.setProperty("hooks", safeProperty(manifest.hooks));
        p.setProperty("conflicts", safeProperty(manifest.conflicts));
        p.setProperty("minKernel", safeProperty(manifest.minKernel));
        p.setProperty("maxKernel", safeProperty(manifest.maxKernel));
        p.setProperty("minApi", Long.toString(manifest.minApi));
        p.setProperty("maxApi", Long.toString(manifest.maxApi));
        p.setProperty("scripts_present", Boolean.toString(manifest.scriptsPresent));
        p.setProperty("execution", "disabled-by-disu");
        return p;
    }

    private static String safeProperty(String value) {
        if (value == null) return "";
        StringBuilder out = new StringBuilder();
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            if (c >= 0x20 && c <= 0x7e && c != '=' && c != '\\') out.append(c);
            else out.append(' ');
        }
        return out.toString().trim();
    }

    private static Properties readState(File module) throws Exception {
        validateDirectory(module);
        File stateFile = new File(module, "state.properties");
        validateRegularFile(stateFile, 0);
        Properties p = new Properties();
        FileInputStream in = new FileInputStream(stateFile);
        try { p.load(in); } finally { in.close(); }
        if (!module.getName().equals(p.getProperty("id"))) throw new SecurityException("module state id mismatch");
        String sha = p.getProperty("sha256", "");
        if (!SHA_PATTERN.matcher(sha).matches()) throw new SecurityException("module state hash invalid");
        File packageFile = new File(module, "package.zip");
        validateRegularFile(packageFile, 0);
        if (!sha.equals(sha256(packageFile))) throw new SecurityException("installed module package hash mismatch");
        return p;
    }

    private static void writeState(File file, Properties properties) throws Exception {
        StringBuilder text = new StringBuilder();
        List<String> keys = new ArrayList<String>(properties.stringPropertyNames());
        Collections.sort(keys);
        for (String key : keys) text.append(key).append('=').append(safeProperty(properties.getProperty(key))).append('\n');
        writeAtomic(file, text.toString().getBytes(StandardCharsets.UTF_8), 0600);
    }

    private static void writeAtomic(File file, byte[] data, int mode) throws Exception {
        File parent = file.getParentFile();
        if (parent == null) throw new IOException("missing parent directory");
        String tmp = file.getAbsolutePath() + ".tmp." + Long.toString(System.nanoTime() & Long.MAX_VALUE);
        boolean renamed = false;
        try {
            FileOutputStream out = new FileOutputStream(tmp, false);
            try { out.write(data); out.flush(); out.getFD().sync(); } finally { out.close(); }
            chown(new File(tmp), 0, 0); chmod(new File(tmp), mode);
            FileOutputStream sync = new FileOutputStream(tmp, true);
            try { sync.getFD().sync(); } finally { sync.close(); }
            rename(new File(tmp), file);
            renamed = true;
            fsyncDirectory(parent.getAbsolutePath());
        } finally {
            if (!renamed) new File(tmp).delete();
        }
    }

    private static void copyFile(File source, File destination, int mode) throws Exception {
        InputStream in = new BufferedInputStream(new FileInputStream(source));
        FileOutputStream out = new FileOutputStream(destination, false);
        try {
            byte[] buffer = new byte[8192];
            int n;
            while ((n = in.read(buffer)) >= 0) out.write(buffer, 0, n);
            out.flush(); out.getFD().sync();
        } finally { in.close(); out.close(); }
        chown(destination, 0, 0); chmod(destination, mode);
    }

    private static String sha256(File file) throws Exception {
        MessageDigest digest = MessageDigest.getInstance("SHA-256");
        InputStream in = new BufferedInputStream(new FileInputStream(file));
        try {
            byte[] buffer = new byte[8192];
            int n;
            while ((n = in.read(buffer)) >= 0) digest.update(buffer, 0, n);
        } finally { in.close(); }
        StringBuilder out = new StringBuilder(64);
        for (byte value : digest.digest()) out.append(String.format(Locale.US, "%02x", value & 0xff));
        return out.toString();
    }

    private static void ensurePrivateDirectory(File dir) throws Exception {
        if (!existsNoFollow(dir)) {
            if (!dir.mkdirs() && !dir.isDirectory()) throw new IOException("cannot create " + dir);
            chown(dir, 0, 0); chmod(dir, 0700);
            fsyncDirectory(dir.getParentFile().getAbsolutePath());
        }
        validatePrivateDirectory(dir);
    }

    private static void validatePrivateDirectory(File dir) throws Exception {
        Object st = lstat(dir);
        int mode = intField(st, "st_mode");
        int uid = intField(st, "st_uid");
        if ((mode & 0170000) != 0040000 || uid != 0 || (mode & 0022) != 0)
            throw new SecurityException("unsafe module directory: " + dir);
    }

    private static void validateDirectory(File dir) throws Exception {
        Object st = lstat(dir);
        int mode = intField(st, "st_mode");
        int uid = intField(st, "st_uid");
        if ((mode & 0170000) != 0040000 || uid != 0 || (mode & 0022) != 0)
            throw new SecurityException("unsafe module directory: " + dir);
    }

    private static void validateRegularFile(File file, int maxMode) throws Exception {
        Object st = lstat(file);
        int mode = intField(st, "st_mode");
        int uid = intField(st, "st_uid");
        long links = longField(st, "st_nlink");
        if ((mode & 0170000) != 0100000 || uid != 0 || links != 1 || (mode & 0022) != 0)
            throw new SecurityException("unsafe module file: " + file);
    }

    private static void validateTreeNoLinks(File file) throws Exception {
        Object st = lstat(file);
        int mode = intField(st, "st_mode");
        int uid = intField(st, "st_uid");
        if (uid != 0) throw new SecurityException("non-root module entry");
        int type = mode & 0170000;
        if (type == 0120000) throw new SecurityException("symlink in module tree");
        if (type == 0100000) {
            if (longField(st, "st_nlink") != 1 || (mode & 0022) != 0)
                throw new SecurityException("unsafe hardlink/permissions in module tree");
            return;
        }
        if (type != 0040000 || (mode & 0022) != 0)
            throw new SecurityException("special/unsafe module entry");
        File[] children = file.listFiles();
        if (children == null) throw new IOException("cannot enumerate module tree");
        for (File child : children) validateTreeNoLinks(child);
    }

    private static void deleteTreeNoLinks(File file) throws Exception {
        Object st = lstat(file);
        int mode = intField(st, "st_mode");
        int uid = intField(st, "st_uid");
        if (uid != 0) throw new SecurityException("non-root module entry");
        int type = mode & 0170000;
        if (type == 0120000) throw new SecurityException("symlink in module tree");
        if (type == 0100000) {
            if (longField(st, "st_nlink") != 1 || (mode & 0022) != 0)
                throw new SecurityException("unsafe hardlink/permissions in module tree");
            if (!file.delete()) throw new IOException("cannot delete module file " + file.getName());
            return;
        }
        if (type != 0040000 || (mode & 0022) != 0)
            throw new SecurityException("special/unsafe module entry");
        File[] children = file.listFiles();
        if (children == null) throw new IOException("cannot enumerate module tree");
        for (File child : children) deleteTreeNoLinks(child);
        if (!file.delete()) throw new IOException("cannot delete module directory " + file.getName());
    }

    private static boolean existsNoFollow(File file) throws Exception {
        try { lstat(file); return true; }
        catch (Exception e) { if (errno(e) == 2) return false; throw e; }
    }

    private static Object lstat(File file) throws Exception {
        return callStatic("android.system.Os", "lstat", new Class<?>[] { String.class }, file.getAbsolutePath());
    }

    private static int intField(Object object, String name) throws Exception {
        return object.getClass().getField(name).getInt(object);
    }

    private static long longField(Object object, String name) throws Exception {
        return object.getClass().getField(name).getLong(object);
    }

    private static int errno(Throwable error) {
        Throwable t = error;
        while (t != null) {
            try { return t.getClass().getField("errno").getInt(t); }
            catch (Throwable ignored) { t = t.getCause(); }
        }
        return -1;
    }

    private static void chmod(File file, int mode) throws Exception {
        callStatic("android.system.Os", "chmod", new Class<?>[] { String.class, int.class },
            file.getAbsolutePath(), Integer.valueOf(mode));
    }

    private static void chown(File file, int uid, int gid) throws Exception {
        callStatic("android.system.Os", "chown", new Class<?>[] { String.class, int.class, int.class },
            file.getAbsolutePath(), Integer.valueOf(uid), Integer.valueOf(gid));
    }

    private static void rename(File source, File destination) throws Exception {
        callStatic("android.system.Os", "rename", new Class<?>[] { String.class, String.class },
            source.getAbsolutePath(), destination.getAbsolutePath());
    }

    private static void fsyncDirectory(String path) throws Exception {
        FileDescriptor fd = (FileDescriptor) callStatic("android.system.Os", "open",
            new Class<?>[] { String.class, int.class, int.class }, path, Integer.valueOf(0), Integer.valueOf(0));
        try {
            callStatic("android.system.Os", "fsync", new Class<?>[] { FileDescriptor.class }, fd);
        } finally {
            callStatic("android.system.Os", "close", new Class<?>[] { FileDescriptor.class }, fd);
        }
    }

    private static Object callStatic(String className, String methodName, Class<?>[] types, Object... args)
            throws Exception {
        Class<?> type = Class.forName(className);
        return type.getMethod(methodName, types).invoke(null, args);
    }

    private static int u16(byte[] data, int offset) {
        return (data[offset] & 0xff) | ((data[offset + 1] & 0xff) << 8);
    }

    private static long u32(byte[] data, int offset) {
        return ((long) data[offset] & 0xffL) |
            (((long) data[offset + 1] & 0xffL) << 8) |
            (((long) data[offset + 2] & 0xffL) << 16) |
            (((long) data[offset + 3] & 0xffL) << 24);
    }
}
