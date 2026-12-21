package org.onnxscibroccoli.disu;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.EOFException;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.FileDescriptor;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.Arrays;
import java.util.Comparator;
import java.util.Locale;
import java.util.Deque;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public final class DisuBroker {
    private static final String BASE = (System.getenv("DISU_BASE") == null ||
        System.getenv("DISU_BASE").length() == 0) ? "/data/local/tmp/disu" :
        System.getenv("DISU_BASE");
    private static final String SOCKET = BASE + "/su.sock";
    private static final String DISU_BIN_DIR = resolveDisuBinDir();
    private static final String POLICY = BASE + "/policy.json";
    // THEORIZED / NOT YET DEVICE-VERIFIED: persistent "allow always" grants live in a
    // separate root-private sidecar so policy.json keeps its existing format.
    private static final String PERSISTENT_GRANTS = BASE + "/persistent-grants.json";
    private static final String BOOT_ID_PATH = "/proc/sys/kernel/random/boot_id";
    private static final Object PERSISTENT_LOCK = new Object();
    private static final String AUDIT = BASE + "/audit.log";
    private static final long AUDIT_MAX_BYTES = resolveAuditMaxBytes();
    private static final int MAX_AUDIT_ROTATIONS = 3;
    private static final String PIDFILE = BASE + "/dirtyinit-sud.pid";
    private static final String DAEMON_LOG = BASE + "/daemon.log";
    private static final int MAGIC = 0x44495355;
    private static final int VERSION = 1;
    private static final int HEADER = 12;
    private static final int MAX_PAYLOAD = 65536;
    private static final int MAX_GRANTS = 256;
    private static final int MAX_PENDING_REQUESTS = 32;
    private static final long PENDING_REQUEST_TIMEOUT_MS = 45000L;
    private static long pendingRequestSequence;
    private static final int MAX_ARGS = 128;
    private static final int MAX_ARG_BYTES = 32768;
    private static final int MAX_ENV = 128;
    private static final int MAX_ENV_BYTES = 32768;
    private static final String SAFE_PATH = "/system/bin:/system/xbin:/vendor/bin:/vendor/xbin:/product/bin";

    private static long resolveAuditMaxBytes() {
        String configured = System.getenv("DISU_AUDIT_MAX_BYTES");
        if (configured == null || configured.length() == 0) return 4L * 1024L * 1024L;
        try {
            long value = Long.parseLong(configured);
            if (value < 1024L || value > 16L * 1024L * 1024L)
                throw new IllegalArgumentException("DISU_AUDIT_MAX_BYTES outside 1KiB..16MiB");
            return value;
        } catch (NumberFormatException e) {
            throw new IllegalArgumentException("invalid DISU_AUDIT_MAX_BYTES", e);
        }
    }

    private static String resolveDisuBinDir() {
        String configured = System.getenv("DISU_BIN_DIR");
        if (configured == null || configured.length() == 0)
            return "/data/local/tmp/disu/bin";
        if (!configured.startsWith("/") || configured.indexOf(':') >= 0 ||
            configured.indexOf('\0') >= 0 || configured.length() > 1024)
            throw new IllegalArgumentException("invalid DISU_BIN_DIR");
        String[] parts = configured.split("/");
        for (String part : parts) {
            if ("..".equals(part)) throw new IllegalArgumentException("invalid DISU_BIN_DIR traversal");
        }
        return configured.endsWith("/") ? configured.substring(0, configured.length() - 1) : configured;
    }

    private static final int EXEC_REQ = 0x01;
    private static final int EXEC_ACK = 0x02;
    private static final int STDIN_DATA = 0x03;
    private static final int STDOUT_DATA = 0x04;
    private static final int STDERR_DATA = 0x05;
    private static final int WIN_RESIZE = 0x06;
    private static final int SIGNAL_FWD = 0x07;
    private static final int EXIT_STATUS = 0x08;
    private static final int CTL_REQ = 0x09;
    private static final int CTL_RESP = 0x0a;
    private static final int MODULE_DATA = 0x0b;
    private static final int MODULE_RESP = 0x0c;
    private static final int EXEC_PTY = 1;
    private static final int EXEC_LOGIN = 0x02;
    private static final int EXEC_PRESERVE_ENV = 0x04;
    private static final int EXEC_MOUNT_NS = 0x08;
    private static final int EXEC_EXT_MAGIC = 0x33455458;

    private static final int EACCES = 13;
    private static final int EINVAL = 22;
    private static final int EIO = 5;
    private static final int ENOENT = 2;
    private static final int EEXIST = 17;
    private static final int ENOSPC = 28;
    private static final int EOPNOTSUPP = 95;
    private static final Object POLICY_LOCK = new Object();
    private static final Object REQUEST_LOCK = new Object();
    private static final Map<String, PendingRequest> PENDING_REQUESTS = new LinkedHashMap<String, PendingRequest>();
    private static volatile Object serverSocket;
    private static volatile Object boundSocket;
    private static volatile boolean stopping;

    private static final class Peer {
        final int uid;
        final int gid;
        final int pid;
        Peer(int uid, int gid, int pid) {
            this.uid = uid; this.gid = gid; this.pid = pid;
        }
    }

    private static final class Grant {
        final int uid;
        final long expiresAt;
        Grant(int uid, long expiresAt) {
            this.uid = uid; this.expiresAt = expiresAt;
        }
    }

    private static final class Policy {
        int adminUid;
        int managerUid;
        boolean allowAllCli;
        final List<Grant> grants = new ArrayList<Grant>();
        // Persistent allow-always grants active for the current boot (sidecar).
        final List<PersistentGrant> persistent = new ArrayList<PersistentGrant>();
    }

    private static final class PersistentGrant {
        final int uid;
        final String bootId;
        final long createdAt;
        PersistentGrant(int uid, String bootId, long createdAt) {
            this.uid = uid; this.bootId = bootId; this.createdAt = createdAt;
        }
    }

    private static final class PendingRequest {
        final String id;
        final int uid;
        final int gid;
        final int pid;
        final long createdAt;
        final String command;
        String decision;
        long grantTtl;
        boolean persistentGrant;
        PendingRequest(String id, Peer peer, long createdAt, String command) {
            this.id = id; this.uid = peer.uid; this.gid = peer.gid; this.pid = peer.pid;
            this.createdAt = createdAt; this.command = command;
        }
    }

    private static final class Frame {
        final int type;
        final byte[] payload;
        Frame(int type, byte[] payload) {
            this.type = type; this.payload = payload;
        }
    }

    private static final class ExecRequest {
        int flags;
        long targetUid;
        long targetGid = 0xffffffffL;
        int rows;
        int cols;
        String[] argv;
        String[] envp = new String[0];
    }

    public static void main(String[] args) {
        try {
            boolean foreground = false;
            int adminUid = 0;
            for (int i = 0; i < args.length; i++) {
                if ("--foreground".equals(args[i])) {
                    foreground = true;
                } else if ("--admin-uid".equals(args[i]) && i + 1 < args.length) {
                    adminUid = Integer.parseInt(args[++i]);
                    if (adminUid < 0) throw new IllegalArgumentException("negative admin UID");
                } else if ("--help".equals(args[i])) {
                    System.out.println("DISU DEX broker --admin-uid UID [--foreground]");
                    return;
                } else {
                    throw new IllegalArgumentException("unknown argument: " + args[i]);
                }
            }
            if (foreground) {
                serve(adminUid);
            } else {
                daemonize(adminUid);
            }
        } catch (Throwable t) {
            System.err.println("DISU_FATAL " + t);
            t.printStackTrace(System.err);
            System.exit(1);
        }
    }

    private static void daemonize(int adminUid) throws Exception {
        ensureDirectory();
        File pidFile = new File(PIDFILE);
        File socketFile = new File(SOCKET);
        if (pidFile.exists()) {
            long oldPid = readPid();
            if (oldPid > 1 && processExists((int) oldPid)) {
                System.out.println("DISU_ALREADY_RUNNING pid=" + oldPid);
                return;
            }
            if (socketFile.exists()) {
                if (!isSocketFile(socketFile)) {
                    throw new IOException("refusing to remove non-socket endpoint: " + SOCKET);
                }
                unlink(SOCKET);
            }
            if (!pidFile.delete()) throw new IOException("cannot remove stale pidfile");
        } else if (socketFile.exists()) {
            if (!isSocketFile(socketFile)) {
                throw new IOException("refusing to remove non-socket endpoint: " + SOCKET);
            }
            unlink(SOCKET);
        }

        String classPath = System.getProperty("java.class.path");
        if (classPath == null || classPath.length() == 0) {
            throw new IOException("ART java.class.path is empty");
        }
        File log = new File(DAEMON_LOG);
        if (!log.exists()) {
            FileOutputStream createLog = new FileOutputStream(log, true);
            createLog.getFD().sync();
            createLog.close();
            chown(DAEMON_LOG, 0, 0);
            chmod(DAEMON_LOG, 0600);
        }
        ProcessBuilder pb = new ProcessBuilder(
            "/system/bin/setsid",
            "/system/bin/app_process",
            "/system/bin",
            DisuBroker.class.getName(),
            "--foreground",
            "--admin-uid",
            Integer.toString(adminUid)
        );
        Map<String, String> env = pb.environment();
        env.put("CLASSPATH", classPath);
        pb.redirectInput(new File("/dev/null"));
        pb.redirectOutput(ProcessBuilder.Redirect.appendTo(log));
        pb.redirectError(ProcessBuilder.Redirect.appendTo(log));
        Process child = pb.start();

        for (int i = 0; i < 50; i++) {
            if (pidFile.isFile() && socketFile.exists()) {
                long pid = readPid();
                if (pid > 1) {
                    System.out.println("DISU_DAEMON_STARTED pid=" + pid);
                    return;
                }
            }
            if (!child.isAlive()) {
                throw new IOException("setsid/app_process launcher exited " +
                    child.exitValue() + "; inspect " + DAEMON_LOG);
            }
            Thread.sleep(100L);
        }
        throw new IOException("broker did not publish pid/socket within 5 seconds; inspect " + DAEMON_LOG);
    }

    private static void serve(int initialAdminUid) throws Exception {
        callStatic("android.system.Os", "umask",
            new Class<?>[] { int.class }, Integer.valueOf(0077));
        ensureDirectory();
        Policy policy = loadPolicy(initialAdminUid);
        ensureAuditFile();

        File socketFile = new File(SOCKET);
        if (socketFile.exists()) {
            if (!isSocketFile(socketFile)) {
                throw new IOException("refusing to unlink non-socket " + SOCKET);
            }
            unlink(SOCKET);
        }

        Class<?> localSocketClass = Class.forName("android.net.LocalSocket");
        Class<?> addressClass = Class.forName("android.net.LocalSocketAddress");
        Class<?> namespaceClass = Class.forName("android.net.LocalSocketAddress$Namespace");
        Object filesystemNamespace = namespaceClass.getField("FILESYSTEM").get(null);
        Object address = addressClass
            .getConstructor(String.class, namespaceClass)
            .newInstance(SOCKET, filesystemNamespace);

        Object binder = localSocketClass.getConstructor().newInstance();
        callInstance(binder, "bind", new Class<?>[] { addressClass }, address);
        FileDescriptor fd = (FileDescriptor) callInstance(
            binder, "getFileDescriptor", new Class<?>[0]);
        callStatic("android.system.Os", "listen",
            new Class<?>[] { FileDescriptor.class, int.class }, fd, Integer.valueOf(32));

        Class<?> serverClass = Class.forName("android.net.LocalServerSocket");
        Object listener = serverClass.getConstructor(FileDescriptor.class).newInstance(fd);
        serverSocket = listener;
        boundSocket = binder;

        chown(SOCKET, 0, 0);
        chmod(SOCKET, 0666);
        writePid((int) callStatic("android.system.Os", "getpid", new Class<?>[0]));
        auditEvent(new Peer(0, 0, (int) callStatic(
            "android.system.Os", "getpid", new Class<?>[0])),
            "daemon_start", "app_process toolbox broker", 0);

        System.out.println("DISU_LISTENING socket=" + SOCKET +
            " admin_uid=" + policy.adminUid + " max_payload=" + MAX_PAYLOAD);
        while (!stopping) {
            Object client;
            try {
                client = callInstance(listener, "accept", new Class<?>[0]);
            } catch (Exception e) {
                if (stopping) break;
                throw e;
            }
            Thread handler = new Thread(new Runnable() {
                @Override public void run() {
                    handleClient(client);
                }
            }, "disu-client");
            handler.setDaemon(true);
            handler.start();
        }
    }

    private static void handleClient(Object client) {
        Peer peer = null;
        try {
            Object credential = callInstance(client, "getPeerCredentials", new Class<?>[0]);
            int uid = ((Integer) callInstance(credential, "getUid", new Class<?>[0])).intValue();
            int gid = ((Integer) callInstance(credential, "getGid", new Class<?>[0])).intValue();
            int pid = ((Integer) callInstance(credential, "getPid", new Class<?>[0])).intValue();
            peer = new Peer(uid, gid, pid);

            InputStream input = (InputStream) callInstance(client, "getInputStream", new Class<?>[0]);
            OutputStream output = (OutputStream) callInstance(client, "getOutputStream", new Class<?>[0]);
            Frame frame = readFrame(input);
            if (frame == null) return;

            if (frame.type == CTL_REQ) {
                handleControl(peer, frame.payload, output);
            } else if (frame.type == EXEC_REQ) {
                handleExec(peer, frame.payload, client, input, output);
            } else if (frame.type == MODULE_DATA) {
                auditEvent(peer, "module_rpc_unimplemented", "module opcode", EOPNOTSUPP);
                sendFrame(output, new Object(), MODULE_RESP,
                    ctlJson(false, EOPNOTSUPP, "module lifecycle backend is not implemented")
                        .getBytes(StandardCharsets.UTF_8));
            } else {
                auditEvent(peer, "protocol_rejected", "unexpected initial opcode " + frame.type, EINVAL);
                sendErrorFrame(output, frame.type == MODULE_DATA ? MODULE_RESP : EXEC_ACK, EINVAL);
            }
        } catch (Throwable t) {
            if (peer != null) auditEvent(peer, "client_error", t.toString(), errno(t, EIO));
            else System.err.println("DISU_PEER_CREDENTIALS_FAILED " + t);
        } finally {
            try { callInstance(client, "close", new Class<?>[0]); } catch (Throwable ignored) {}
        }
    }

    private static void handleControl(Peer peer, byte[] payload, OutputStream output) throws Exception {
        String request = new String(payload, StandardCharsets.UTF_8);
        String op = jsonString(request, "op");
        if (op == null) {
            sendCtl(output, false, EINVAL, "missing op");
            return;
        }
        if (op.startsWith("module_") || "modules_disable_all".equals(op)) {
            handleModuleControl(peer, request, op, output);
            return;
        }
        if ("request_list".equals(op) || "request_decide".equals(op)) {
            handleRequestControl(peer, request, op, output);
            return;
        }

        int err = 0;
        int expiredGrants = 0;
        String result = "ok";
        synchronized (POLICY_LOCK) {
            Policy p = loadPolicy(peer.uid);
            expiredGrants = pruneExpiredGrants(p);
            if (expiredGrants > 0) savePolicyLocked(p);
            boolean admin = peer.uid == 0 || peer.uid == p.adminUid;
            boolean manager = p.managerUid > 0 && peer.uid == p.managerUid;
            boolean controller = admin || manager;

            if ("status".equals(op)) {
                if (!controller) err = EACCES;
                else result = "socket=" + SOCKET + ";admin_uid=" + p.adminUid +
                    ";manager_uid=" + p.managerUid + ";allow_all_cli=" + p.allowAllCli +
                    ";grants=" + p.grants.size() + ";transport=app_process";
            } else if ("grant".equals(op) || "deny".equals(op)) {
                if (!admin && !manager) {
                    err = EACCES;
                } else {
                    long target = jsonLong(request, "uid", -1L);
                    if (target < 0 || target > Integer.MAX_VALUE) {
                        err = EINVAL;
                    } else if ("grant".equals(op)) {
                        long ttl = jsonLong(request, "ttl", -1L);
                        if (ttl < 1 || ttl > 31536000L) {
                            err = EINVAL;
                        } else {
                            int uid = (int) target;
                            int at = findGrant(p, uid);
                            if (at < 0 && p.grants.size() >= MAX_GRANTS) {
                                err = ENOSPC;
                            } else {
                                Grant g = new Grant(uid, nowSeconds() + ttl);
                                if (at >= 0) p.grants.set(at, g); else p.grants.add(g);
                                savePolicy(p);
                                result = "granted uid=" + uid + " ttl=" + ttl;
                            }
                        }
                    } else {
                        int uid = (int) target;
                        int at = findGrant(p, uid);
                        if (at >= 0) p.grants.remove(at);
                        savePolicy(p);
                        boolean persistentRemoved = removePersistentGrantLocked(uid);
                        result = "denied uid=" + uid +
                            (persistentRemoved ? ";persistent_grant_revoked" : "");
                    }
                }
            } else if ("manager_uid".equals(op)) {
                if (!admin) {
                    err = EACCES;
                } else {
                    long target = jsonLong(request, "uid", -1L);
                    if (target <= 0 || target > Integer.MAX_VALUE) err = EINVAL;
                    else {
                        p.managerUid = (int) target;
                        savePolicy(p);
                        result = "manager uid registered=" + target;
                    }
                }
            } else if ("allow_all_cli".equals(op)) {
                if (!admin) err = EACCES;
                else if (!"I_ACCEPT_ROOT_RISK".equals(jsonString(request, "confirm"))) err = EINVAL;
                else {
                    p.allowAllCli = true;
                    savePolicy(p);
                    result = "allow-all-cli enabled for admin_uid=" + p.adminUid;
                }
            } else if ("deny_all_cli".equals(op)) {
                if (!admin) err = EACCES;
                else {
                    p.allowAllCli = false;
                    savePolicy(p);
                    result = "allow-all-cli disabled";
                }
            } else if ("list".equals(op)) {
                if (!controller) err = EACCES;
                else {
                    StringBuilder b = new StringBuilder();
                    for (Grant g : p.grants) {
                        if (b.length() > 0) b.append('\n');
                        b.append("uid=").append(g.uid)
                            .append(" expires_at=").append(g.expiresAt)
                            .append(" active=").append(g.expiresAt == 0 || g.expiresAt > nowSeconds());
                    }
                    String boot = currentBootId();
                    for (PersistentGrant g : p.persistent) {
                        if (b.length() > 0) b.append('\n');
                        b.append("uid=").append(g.uid)
                            .append(" persistent=until_reboot_or_revoke")
                            .append(" created_at=").append(g.createdAt)
                            .append(" active=").append(DisuApprovalPolicy.persistentGrantActive(g.bootId, boot));
                    }
                    result = b.length() == 0 ? "no grants" : b.toString();
                }
            } else if ("log".equals(op)) {
                if (!controller) err = EACCES;
                else {
                    long tail = jsonLong(request, "tail", 50L);
                    if (tail < 1 || tail > 200) err = EINVAL;
                    else result = readAuditTail((int) tail);
                }
            } else {
                err = EOPNOTSUPP;
                result = "unsupported control operation: " + op;
            }
        }

        if (expiredGrants > 0) auditEvent(peer, "grant_expired", "count=" + expiredGrants, 0);
        if (err != 0) auditEvent(peer, "control_denied", op, err);
        else if (!"status".equals(op) && !"list".equals(op) && !"log".equals(op))
            auditEvent(peer, "control", op, 0);
        sendCtl(output, err == 0, err, err == 0 ? result : strerror(err));
    }

    private static void handleRequestControl(Peer peer, String request, String op,
            OutputStream output) throws Exception {
        Policy policy;
        synchronized (POLICY_LOCK) { policy = loadPolicy(peer.uid); }
        boolean controller = peer.uid == 0 || peer.uid == policy.adminUid ||
            (policy.managerUid > 0 && peer.uid == policy.managerUid);
        int err = 0;
        String result = "ok";
        if (!controller) {
            err = EACCES;
        } else if ("request_list".equals(op)) {
            result = listPendingRequests();
        } else {
            String id = jsonString(request, "id");
            String decision = jsonString(request, "decision");
            if (id == null || !id.matches("[a-z0-9-]{1,48}") || decision == null) {
                err = EINVAL;
                result = "invalid pending-request decision";
            } else {
                synchronized (REQUEST_LOCK) {
                    PendingRequest pending = PENDING_REQUESTS.get(id);
                    if (pending == null) {
                        err = ENOENT;
                        result = "pending request not found or expired";
                    } else if (pending.decision != null) {
                        err = EEXIST;
                        result = "pending request already decided";
                    } else if ("allow_once".equals(decision) || "deny".equals(decision)) {
                        pending.decision = decision;
                        REQUEST_LOCK.notifyAll();
                        result = "request " + id + " " + decision;
                    } else if (DisuApprovalPolicy.DECISION_ALLOW_ALWAYS.equals(decision)) {
                        // THEORIZED / NOT YET DEVICE-VERIFIED. Persistent grant requires the
                        // explicit confirmation token and a readable boot ID; otherwise the
                        // request stays pending and nothing is granted.
                        DisuApprovalPolicy.Outcome outcome = DisuApprovalPolicy.evaluate(
                            decision, -1L, jsonString(request, "confirm"));
                        if (!outcome.valid()) {
                            err = EINVAL;
                            result = outcome.error;
                        } else if (currentBootId() == null) {
                            err = EIO;
                            result = "boot id unavailable; persistent grant refused";
                        } else {
                            try {
                                synchronized (POLICY_LOCK) { putPersistentGrantLocked(pending.uid); }
                            } catch (Exception e) {
                                err = EIO;
                                result = "persistent grant could not be recorded";
                            }
                            if (err == 0) {
                                pending.persistentGrant = true;
                                pending.decision = DisuApprovalPolicy.DECISION_ALLOW_ALWAYS;
                                REQUEST_LOCK.notifyAll();
                                result = "persistent grant uid=" + pending.uid +
                                    " scope=until_reboot_or_revoke for request=" + id;
                            }
                        }
                    } else if ("grant".equals(decision)) {
                        long ttl = jsonLong(request, "ttl", -1L);
                        if (ttl < 60L || ttl > 31536000L) {
                            err = EINVAL;
                            result = "grant ttl must be 60..31536000 seconds";
                        } else {
                            synchronized (POLICY_LOCK) {
                                Policy current = loadPolicy(peer.uid);
                                int at = findGrant(current, pending.uid);
                                if (at < 0 && current.grants.size() >= MAX_GRANTS) {
                                    err = ENOSPC;
                                    result = "grant table full";
                                } else {
                                    Grant grant = new Grant(pending.uid, nowSeconds() + ttl);
                                    if (at < 0) current.grants.add(grant); else current.grants.set(at, grant);
                                    savePolicyLocked(current);
                                }
                            }
                            if (err == 0) {
                                pending.grantTtl = ttl;
                                pending.decision = "grant";
                                REQUEST_LOCK.notifyAll();
                                result = "granted uid=" + pending.uid + " ttl=" + ttl + " for request=" + id;
                            }
                        }
                    } else {
                        err = EINVAL;
                        result = "decision must be allow_once, grant, allow_always, or deny";
                    }
                }
            }
        }
        auditEvent(peer, err == 0 ? "request_decision" : "request_decision_denied", op + ":" + result, err);
        sendCtl(output, err == 0, err, result);
    }

    private static PendingRequest createPendingRequest(Peer peer, ExecRequest request) {
        synchronized (REQUEST_LOCK) {
            if (PENDING_REQUESTS.size() >= MAX_PENDING_REQUESTS) return null;
            String id = Long.toString(System.currentTimeMillis(), 36) + "-" +
                Long.toString(++pendingRequestSequence, 36);
            PendingRequest pending = new PendingRequest(id, peer, nowSeconds(), summarizeCommand(request.argv));
            PENDING_REQUESTS.put(id, pending);
            return pending;
        }
    }

    private static String awaitPendingDecision(PendingRequest pending) {
        long deadline = System.currentTimeMillis() + PENDING_REQUEST_TIMEOUT_MS;
        synchronized (REQUEST_LOCK) {
            while (pending.decision == null && !stopping) {
                long remaining = deadline - System.currentTimeMillis();
                if (remaining <= 0L) break;
                try { REQUEST_LOCK.wait(remaining); }
                catch (InterruptedException e) { Thread.currentThread().interrupt(); break; }
            }
            PENDING_REQUESTS.remove(pending.id);
            return pending.decision;
        }
    }

    private static String listPendingRequests() {
        synchronized (REQUEST_LOCK) {
            StringBuilder out = new StringBuilder();
            for (PendingRequest pending : PENDING_REQUESTS.values()) {
                if (pending.decision != null) continue;
                if (out.length() > 0) out.append('\n');
                out.append("id=").append(pending.id).append(" uid=").append(pending.uid)
                    .append(" gid=").append(pending.gid).append(" pid=").append(pending.pid)
                    .append(" created_at=").append(pending.createdAt)
                    .append(" command=").append(pending.command);
            }
            return out.length() == 0 ? "no pending requests" : out.toString();
        }
    }

    private static String summarizeCommand(String[] argv) {
        StringBuilder out = new StringBuilder();
        boolean redactNext = false;
        for (int i = 0; i < argv.length && i < 8; i++) {
            String arg = argv[i] == null ? "" : argv[i];
            String lower = arg.toLowerCase(Locale.US);
            boolean sensitive = lower.contains("password") || lower.contains("token") ||
                lower.contains("secret") || lower.contains("api_key") || lower.contains("apikey");
            String safe;
            if (redactNext) {
                safe = "[redacted]";
                redactNext = false;
            } else if (sensitive && !arg.contains("=")) {
                safe = arg;
                redactNext = true;
            } else if (sensitive && arg.contains("=")) {
                safe = arg.substring(0, arg.indexOf('=') + 1) + "[redacted]";
            } else {
                safe = arg;
            }
            for (int j = 0; j < safe.length(); j++) {
                char c = safe.charAt(j);
                if (c < 0x20 || c > 0x7e) out.append(' '); else out.append(c);
            }
            if (out.length() > 256) { out.setLength(256); break; }
            if (i + 1 < argv.length && i < 7) out.append(' ');
        }
        return out.toString();
    }

    private static void handleModuleControl(Peer peer, String request, String op,
            OutputStream output) throws Exception {
        Policy policy;
        synchronized (POLICY_LOCK) { policy = loadPolicy(peer.uid); }
        boolean admin = peer.uid == 0 || peer.uid == policy.adminUid;
        boolean manager = policy.managerUid > 0 && peer.uid == policy.managerUid;
        boolean controller = admin || manager;
        int err = 0;
        String result = "ok";
        try {
            if (!controller) {
                err = EACCES;
            } else if ("module_backend_status".equals(op)) {
                result = DisuModuleProvider.status();
            } else if ("module_provider_install".equals(op)) {
                String id = jsonString(request, "id");
                String provider = jsonString(request, "provider");
                String confirm = jsonString(request, "confirm");
                if (id == null || provider == null ||
                    !"INSTALL_MODULE_WITH_PROVIDER".equals(confirm)) {
                    err = EINVAL;
                    result = "explicit provider installation confirmation required";
                } else {
                    result = DisuModuleProvider.install(BASE, id, provider);
                }
            } else if ("module_install".equals(op)) {
                String id = jsonString(request, "id");
                String path = jsonString(request, "path");
                String sha = jsonString(request, "sha256");
                if (id == null || path == null || sha == null) err = EINVAL;
                else result = DisuModuleManager.install(BASE, id, path, sha, peer.uid);
            } else if ("module_enable".equals(op) || "module_disable".equals(op)) {
                String id = jsonString(request, "id");
                if (id == null) err = EINVAL;
                else result = DisuModuleManager.setEnabled(BASE, id, "module_enable".equals(op));
            } else if ("module_remove".equals(op)) {
                String id = jsonString(request, "id");
                if (!controller) err = EACCES;
                else if (id == null) err = EINVAL;
                else result = DisuModuleManager.remove(BASE, id);
            } else if ("module_list".equals(op)) {
                result = DisuModuleManager.list(BASE);
            } else if ("module_inspect".equals(op)) {
                String id = jsonString(request, "id");
                if (id == null) err = EINVAL;
                else result = DisuModuleManager.inspect(BASE, id);
            } else if ("modules_disable_all".equals(op)) {
                if (!admin) err = EACCES;
                else result = DisuModuleManager.disableAll(BASE);
            } else {
                err = EOPNOTSUPP;
                result = "unsupported module operation";
            }
        } catch (SecurityException e) {
            err = EACCES;
            result = e.getMessage() == null ? "module security validation failed" : e.getMessage();
        } catch (IllegalArgumentException e) {
            err = EINVAL;
            result = e.getMessage() == null ? "invalid module request" : e.getMessage();
        } catch (Throwable e) {
            String message = e.getMessage() == null ? e.toString() : e.getMessage();
            if (message.contains("not found")) err = ENOENT;
            else if (message.contains("already installed")) err = EEXIST;
            else if (message.contains("ZIP") || message.contains("manifest") || message.contains("module") ||
                     message.contains("architecture") || message.contains("Android API")) err = EINVAL;
            else err = EIO;
            result = message;
        }
        if (err != 0) auditEvent(peer, "module_control_denied", op + ":" + result, err);
        else auditEvent(peer, "module_control", op + ":" + result, 0);
        sendCtl(output, err == 0, err, err == 0 ? result : result);
    }

    private static boolean safeEnvironmentName(String name) {
        if (name == null || name.length() == 0 || name.length() > 128) return false;
        for (int i = 0; i < name.length(); i++) {
            char c = name.charAt(i);
            if (!(c == '_' || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                  (i > 0 && c >= '0' && c <= '9'))) return false;
        }
        return true;
    }

    private static boolean safeEnvironmentValue(String name, String value) {
        if (value == null || value.length() > 256) return false;
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            if (c < 0x20 || c > 0x7e) return false;
        }
        if ("TERM".equals(name) || "COLORTERM".equals(name))
            return value.matches("[A-Za-z0-9._+-]{1,64}");
        if ("LANG".equals(name) || name.startsWith("LC_"))
            return value.matches("[A-Za-z0-9_.@+-]{0,128}");
        if ("COLUMNS".equals(name) || "LINES".equals(name))
            return value.matches("[0-9]{1,4}");
        return value.length() <= 32;
    }

    private static final class ChildEnvironment {
        final String[] values;
        final int accepted;
        final int filtered;
        ChildEnvironment(String[] values, int accepted, int filtered) {
            this.values = values; this.accepted = accepted; this.filtered = filtered;
        }
    }

    private static ChildEnvironment buildChildEnvironment(ExecRequest request, String shellPath, boolean mountNamespace) {
        LinkedHashMap<String, String> values = new LinkedHashMap<String, String>();
        values.put("PATH", (mountNamespace ? DISU_BIN_DIR + ":" : "") + SAFE_PATH);
        values.put("DISU_SOCKET", SOCKET);
        values.put("HOME", "/");
        String shellName = new File(shellPath).getName();
        boolean isShell = "sh".equals(shellName) || "mksh".equals(shellName) ||
            "bash".equals(shellName) || "ash".equals(shellName);
        values.put("SHELL", isShell ? shellPath : "/system/bin/sh");
        values.put("TERM", "xterm-256color");
        values.put("LANG", "C.UTF-8");
        values.put("TMPDIR", "/data/local/tmp");
        int accepted = 0;
        int filtered = 0;
        if ((request.flags & EXEC_PRESERVE_ENV) != 0) {
            for (String item : request.envp) {
                int equals = item.indexOf('=');
                if (equals <= 0) { filtered++; continue; }
                String name = item.substring(0, equals);
                String value = item.substring(equals + 1);
                boolean allow = safeEnvironmentName(name) && safeEnvironmentValue(name, value) &&
                    ("TERM".equals(name) || "COLORTERM".equals(name) ||
                     "LANG".equals(name) || "NO_COLOR".equals(name) ||
                     "CLICOLOR".equals(name) || "COLUMNS".equals(name) ||
                     "LINES".equals(name) || name.startsWith("LC_"));
                if (allow) {
                    values.put(name, value);
                    accepted++;
                } else {
                    filtered++;
                }
            }
        }
        String[] result = new String[values.size()];
        int i = 0;
        for (Map.Entry<String, String> entry : values.entrySet())
            result[i++] = entry.getKey() + "=" + entry.getValue();
        return new ChildEnvironment(result, accepted, filtered);
    }

    private static String resolveExecutable(String requested) throws IOException {
        if (requested == null || requested.length() == 0) throw new IOException("empty executable");
        if (requested.indexOf('/') >= 0) {
            File file = new File(requested);
            if (!file.isAbsolute()) file = new File("/", requested);
            if (!file.isFile() || !file.canExecute()) throw new FileNotFoundException(requested);
            return file.getAbsolutePath();
        }
        String[] paths = SAFE_PATH.split(":");
        for (String path : paths) {
            File candidate = new File(path, requested);
            if (candidate.isFile() && candidate.canExecute()) return candidate.getAbsolutePath();
        }
        throw new FileNotFoundException(requested);
    }

    private static void writeNativeAll(int fd, byte[] data) throws IOException {
        int done = 0;
        while (done < data.length) {
            int n = DisuPty.write(fd, data, done, data.length - done);
            if (n < 0) throw new IOException("native stdin write errno=" + (-n));
            if (n == 0) throw new IOException("native stdin write returned zero");
            done += n;
        }
    }

    private static void handleNativeExec(Peer peer, ExecRequest request, Object client,
                                         InputStream input, OutputStream output) throws Exception {
        final boolean pty = (request.flags & EXEC_PTY) != 0;
        final boolean mountNamespace = (request.flags & EXEC_MOUNT_NS) != 0;
        final boolean login = (request.flags & EXEC_LOGIN) != 0;
        String executable;
        try {
            executable = resolveExecutable(request.argv[0]);
        } catch (IOException e) {
            int error = ENOENT;
            sendErrorFrame(output, EXEC_ACK, error);
            auditEvent(peer, "exec_spawn_failed", request.argv[0], error);
            return;
        }
        String[] childArgv = request.argv.clone();
        if (login) childArgv[0] = "-" + new File(executable).getName();
        ChildEnvironment childEnvironment = buildChildEnvironment(request, executable, mountNamespace);
        int targetUid = request.targetUid == 0xffffffffL ? -1 : (int) request.targetUid;
        int targetGid = request.targetGid == 0xffffffffL ? -1 : (int) request.targetGid;
        int rows = pty ? request.rows : 0;
        int cols = pty ? request.cols : 0;
        final int[] spawned;
        try {
            spawned = DisuPty.spawnExec(executable, childArgv, childEnvironment.values,
                "/", rows, cols, targetUid, targetGid, mountNamespace, pty);
        } catch (Throwable t) {
            int error = errno(t, EIO);
            sendErrorFrame(output, EXEC_ACK, error);
            auditEvent(peer, "exec_spawn_failed", request.argv[0] + " native setup", error);
            return;
        }
        if (spawned == null || spawned.length != 4 || spawned[0] < 0 ||
            spawned[1] < 0 || spawned[3] <= 1 || (!pty && spawned[2] < 0) ||
            (pty && (spawned[0] != spawned[1] || spawned[2] != -1))) {
            sendErrorFrame(output, EXEC_ACK, EIO);
            if (spawned != null && spawned.length == 4) {
                if (spawned[3] > 1) {
                    try { DisuPty.sendSignalPgid(spawned[3], 9); } catch (Throwable ignored) {}
                    try { DisuPty.waitChild(spawned[3]); } catch (Throwable ignored) {}
                }
                if (spawned[0] >= 0) try { DisuPty.closeFd(spawned[0]); } catch (Throwable ignored) {}
                if (spawned[1] >= 0 && spawned[1] != spawned[0])
                    try { DisuPty.closeFd(spawned[1]); } catch (Throwable ignored) {}
                if (spawned[2] >= 0) try { DisuPty.closeFd(spawned[2]); } catch (Throwable ignored) {}
            }
            auditEvent(peer, "exec_spawn_failed", "native launcher returned invalid descriptors", EIO);
            return;
        }

        final int stdinFd = spawned[0];
        final int stdoutFd = spawned[1];
        final int stderrFd = spawned[2];
        final int childPid = spawned[3];
        final Object writeLock = new Object();
        try {
            sendFrame(output, writeLock, EXEC_ACK, le32(0));
        } catch (IOException e) {
            try { DisuPty.sendSignalPgid(childPid, 9); } catch (Throwable ignored) {}
            try { DisuPty.waitChild(childPid); } catch (Throwable ignored) {}
            try { DisuPty.closeFd(stdinFd); } catch (Throwable ignored) {}
            if (stdoutFd != stdinFd) try { DisuPty.closeFd(stdoutFd); } catch (Throwable ignored) {}
            if (stderrFd >= 0) try { DisuPty.closeFd(stderrFd); } catch (Throwable ignored) {}
            throw e;
        }
        auditEvent(peer, "exec_start", request.argv[0] + " pid=" + childPid +
            " native=1 pty=" + pty + " target_uid=" + request.targetUid +
            " target_gid=" + request.targetGid + " mount_ns=" + mountNamespace +
            " login=" + login + " disu_path=" + (mountNamespace ? DISU_BIN_DIR : "disabled") +
            " env_kept=" + childEnvironment.accepted +
            " env_filtered=" + childEnvironment.filtered, 0);

        final AtomicBoolean disconnected = new AtomicBoolean(false);
        final AtomicBoolean stdinClosed = new AtomicBoolean(false);
        final AtomicInteger rawStatus = new AtomicInteger(Integer.MIN_VALUE);
        final CountDownLatch childDone = new CountDownLatch(1);
        Thread waiter = new Thread(new Runnable() {
            @Override public void run() {
                rawStatus.set(DisuPty.waitChild(childPid));
                childDone.countDown();
            }
        }, "disu-native-wait");
        waiter.setDaemon(true);
        waiter.start();

        Thread stdout = new Thread(new Runnable() {
            @Override public void run() {
                byte[] buffer = new byte[8192];
                try {
                    for (;;) {
                        int n = DisuPty.read(stdoutFd, buffer);
                        if (n == 0) break;
                        if (n < 0) throw new IOException("stdout read errno=" + (-n));
                        sendFrame(output, writeLock, STDOUT_DATA, Arrays.copyOf(buffer, n));
                    }
                } catch (Throwable t) {
                    if (childDone.getCount() != 0L && disconnected.compareAndSet(false, true)) {
                        auditEvent(peer, "exec_disconnect_cleanup", "native stdout transport", EIO);
                        terminatePtyChild(childPid, childDone);
                    }
                }
            }
        }, "disu-native-stdout");
        stdout.setDaemon(true);
        stdout.start();

        Thread stderr = null;
        if (!pty) {
            stderr = new Thread(new Runnable() {
                @Override public void run() {
                    byte[] buffer = new byte[8192];
                    try {
                        for (;;) {
                            int n = DisuPty.read(stderrFd, buffer);
                            if (n == 0) break;
                            if (n < 0) throw new IOException("stderr read errno=" + (-n));
                            sendFrame(output, writeLock, STDERR_DATA, Arrays.copyOf(buffer, n));
                        }
                    } catch (Throwable t) {
                        if (childDone.getCount() != 0L && disconnected.compareAndSet(false, true)) {
                            auditEvent(peer, "exec_disconnect_cleanup", "native stderr transport", EIO);
                            terminatePtyChild(childPid, childDone);
                        }
                    }
                }
            }, "disu-native-stderr");
            stderr.setDaemon(true);
            stderr.start();
        }

        final Thread stderrThread = stderr;
        Thread stdin = new Thread(new Runnable() {
            @Override public void run() {
                try {
                    while (!disconnected.get() && childDone.getCount() != 0L) {
                        Frame frame = readFrame(input);
                        if (frame == null) throw new EOFException("native exec client disconnected");
                        if (frame.type == STDIN_DATA) {
                            if (frame.payload.length == 0) {
                                if (pty) writeNativeAll(stdinFd, new byte[] { 4 });
                                else if (stdinClosed.compareAndSet(false, true))
                                    DisuPty.closeFd(stdinFd);
                            } else if (!stdinClosed.get()) {
                                writeNativeAll(stdinFd, frame.payload);
                            }
                        } else if (frame.type == WIN_RESIZE && pty) {
                            if (frame.payload.length != 8) throw new IOException("invalid WIN_RESIZE length");
                            int newRows = getLe16(frame.payload, 0);
                            int newCols = getLe16(frame.payload, 2);
                            if (newRows < 1 || newRows > 500 || newCols < 1 || newCols > 500)
                                throw new IOException("WIN_RESIZE outside 1..500");
                            int rc = DisuPty.setWindowSize(stdinFd, newRows, newCols);
                            if (rc != 0) throw new IOException("TIOCSWINSZ errno=" + (-rc));
                        } else if (frame.type == SIGNAL_FWD) {
                            if (frame.payload.length != 4) throw new IOException("invalid SIGNAL_FWD length");
                            int sig = getLe32(frame.payload, 0);
                            if (!allowedPtySignal(sig)) throw new IOException("signal not allowlisted");
                            int rc = DisuPty.sendSignalPgid(childPid, sig);
                            if (rc != 0 && rc != -3) throw new IOException("signal errno=" + (-rc));
                        } else {
                            throw new IOException("unexpected native exec opcode " + frame.type);
                        }
                    }
                } catch (Throwable t) {
                    if (childDone.getCount() != 0L && disconnected.compareAndSet(false, true)) {
                        auditEvent(peer, "exec_disconnect_cleanup", "native SIGTERM grace=3000ms then SIGKILL", 0);
                        terminatePtyChild(childPid, childDone);
                    }
                } finally {
                    if (!pty && stdinClosed.compareAndSet(false, true))
                        try { DisuPty.closeFd(stdinFd); } catch (Throwable ignored) {}
                }
            }
        }, "disu-native-stdin");
        stdin.setDaemon(true);
        stdin.start();

        try {
            childDone.await();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            disconnected.set(true);
            terminatePtyChild(childPid, childDone);
        }
        try { stdout.join(3000L); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
        if (stderrThread != null)
            try { stderrThread.join(3000L); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
        if (!pty && stdinClosed.compareAndSet(false, true))
            try { DisuPty.closeFd(stdinFd); } catch (Throwable ignored) {}
        try { DisuPty.closeFd(stdoutFd); } catch (Throwable ignored) {}
        if (!pty) try { DisuPty.closeFd(stderrFd); } catch (Throwable ignored) {}

        int status = rawStatus.get();
        int exitCode = 125;
        int signal = 0;
        if (status >= 0) {
            int sig = status & 0x7f;
            if (sig == 0) exitCode = (status >>> 8) & 0xff;
            else if (sig != 0x7f) { signal = sig; exitCode = 128 + sig; }
        }
        if (!disconnected.get()) {
            byte[] result = new byte[8];
            putLe32(result, 0, exitCode);
            putLe32(result, 4, signal);
            sendFrame(output, writeLock, EXIT_STATUS, result);
        }
        auditEvent(peer, "exec_exit", request.argv[0] + " pid=" + childPid +
            " exit=" + exitCode + " signal=" + signal, status < 0 ? -status : 0);
        try { callInstance(client, "close", new Class<?>[0]); } catch (Throwable ignored) {}
    }

    private static void handleExec(Peer peer, byte[] payload, Object client,
                                   InputStream input, OutputStream output) throws Exception {
        ExecRequest request;
        try {
            request = parseExec(payload);
        } catch (Throwable t) {
            sendErrorFrame(output, EXEC_ACK, errno(t, EINVAL));
            auditEvent(peer, "exec_invalid", "payload", errno(t, EINVAL));
            return;
        }

        if ((request.flags & ~0x0f) != 0) {
            sendErrorFrame(output, EXEC_ACK, EINVAL);
            auditEvent(peer, "exec_invalid", "unknown flags", EINVAL);
            return;
        }
        Policy policy;
        int expiredGrants;
        synchronized (POLICY_LOCK) {
            policy = loadPolicy(peer.uid);
            expiredGrants = pruneExpiredGrants(policy);
            if (expiredGrants > 0) savePolicyLocked(policy);
        }
        if (expiredGrants > 0) auditEvent(peer, "grant_expired", "count=" + expiredGrants, 0);
        boolean allowed = hasGrant(policy, peer.uid) ||
            (policy.allowAllCli && peer.uid == policy.adminUid);
        if (!allowed) {
            PendingRequest pending = createPendingRequest(peer, request);
            if (pending != null) {
                auditEvent(peer, "exec_pending", "id=" + pending.id + " command=" + pending.command, 0);
                String decision = awaitPendingDecision(pending);
                allowed = "allow_once".equals(decision) || "grant".equals(decision) ||
                    DisuApprovalPolicy.DECISION_ALLOW_ALWAYS.equals(decision);
                auditEvent(peer, "exec_pending_decision", "id=" + pending.id + " decision=" +
                    (decision == null ? "timeout" : decision), allowed ? 0 : EACCES);
            } else {
                auditEvent(peer, "exec_pending_queue_full", "uid=" + peer.uid, ENOSPC);
            }
            if (!allowed) {
                sendErrorFrame(output, EXEC_ACK, EACCES);
                auditEvent(peer, "exec_denied", "policy_default_deny", EACCES);
                return;
            }
        }
        boolean advancedExecution = (request.flags & (EXEC_LOGIN | EXEC_PRESERVE_ENV | EXEC_MOUNT_NS)) != 0 ||
            request.targetUid != 0xffffffffL || request.targetGid != 0xffffffffL;
        if (advancedExecution) {
            handleNativeExec(peer, request, client, input, output);
            return;
        }
        if ((request.flags & EXEC_PTY) != 0) {
            handlePtyExec(peer, request, client, input, output);
            return;
        }

        Process process;
        try {
            List<String> command = new ArrayList<String>();
            command.add("/system/bin/setsid");
            command.addAll(Arrays.asList(request.argv));
            ProcessBuilder pb = new ProcessBuilder(command);
            Map<String, String> env = pb.environment();
            String inheritedTerm = System.getenv("TERM");
            String inheritedLang = System.getenv("LANG");
            env.clear();
            env.put("PATH", "/system/bin:/system/xbin:/vendor/bin:/vendor/xbin:/product/bin");
            env.put("HOME", "/");
            env.put("SHELL", "/system/bin/sh");
            if (inheritedTerm != null) env.put("TERM", inheritedTerm);
            if (inheritedLang != null) env.put("LANG", inheritedLang);
            process = pb.start();
        } catch (Throwable t) {
            int e = errno(t, ENOENT);
            sendErrorFrame(output, EXEC_ACK, e);
            auditEvent(peer, "exec_spawn_failed", request.argv[0], e);
            return;
        }

        long pid = processPid(process);
        boolean processGroup = false;
        if (pid > 1 && pid <= Integer.MAX_VALUE) {
            for (int i = 0; i < 20 && process.isAlive(); i++) {
                try {
                    int pgid = ((Integer) callStatic("android.system.Os", "getpgid",
                        new Class<?>[] { int.class }, Integer.valueOf((int) pid))).intValue();
                    if (pgid == (int) pid) {
                        processGroup = true;
                        break;
                    }
                } catch (Throwable ignored) {
                    break;
                }
                Thread.sleep(5L);
            }
            if (!processGroup && process.isAlive()) {
                auditEvent(peer, "exec_setsid_unverified", "setsid wrapper did not establish process group", EIO);
            }
        }

        final boolean grouped = processGroup;
        final long childPid = pid;
        final Process childProcess = process;
        Object writeLock = new Object();
        AtomicBoolean disconnected = new AtomicBoolean(false);
        AtomicBoolean cleanupStarted = new AtomicBoolean(false);
        AtomicInteger lastSignal = new AtomicInteger(0);

        sendFrame(output, writeLock, EXEC_ACK, le32(0));
        auditEvent(peer, "exec_start", request.argv[0] + " pid=" + pid, 0);

        Thread stdout = streamOutput(process.getInputStream(), output, writeLock,
            STDOUT_DATA, disconnected, cleanupStarted, childProcess, childPid, grouped);
        Thread stderr = streamOutput(process.getErrorStream(), output, writeLock,
            STDERR_DATA, disconnected, cleanupStarted, childProcess, childPid, grouped);
        Thread stdin = new Thread(new Runnable() {
            @Override public void run() {
                try {
                    DataInputStream frames = new DataInputStream(input);
                    OutputStream childInput = process.getOutputStream();
                    boolean childInputClosed = false;
                    while (true) {
                        Frame f = readFrame(frames);
                        if (f == null) throw new EOFException("client disconnected");
                        if (f.type == STDIN_DATA) {
                            if (f.payload.length == 0) {
                                if (!childInputClosed) {
                                    childInput.close();
                                    childInputClosed = true;
                                }
                            } else if (!childInputClosed) {
                                childInput.write(f.payload);
                                childInput.flush();
                            }
                        } else if (f.type == SIGNAL_FWD && f.payload.length == 4) {
                            int sig = getLe32(f.payload, 0);
                            if (sig == 1 || sig == 2 || sig == 3 || sig == 15) {
                                lastSignal.set(sig);
                                sendSignal(childProcess, childPid, grouped, sig);
                            }
                        } else if (f.type == WIN_RESIZE) {
                            // No PTY was requested; ignore stale resize notifications.
                        } else {
                            throw new IOException("unexpected stream opcode " + f.type);
                        }
                    }
                } catch (Throwable t) {
                    if (childProcess.isAlive()) {
                        disconnected.set(true);
                        if (cleanupStarted.compareAndSet(false, true)) {
                            auditEvent(peer, "exec_disconnect_cleanup",
                                "SIGTERM grace=3000ms then SIGKILL", 0);
                            terminateProcess(childProcess, childPid, grouped);
                        }
                    }
                }
            }
        }, "disu-stdin");
        stdin.setDaemon(true);
        stdin.start();

        int exitCode = 125;
        try {
            exitCode = process.waitFor();
            stdout.join(3000L);
            stderr.join(3000L);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            if (cleanupStarted.compareAndSet(false, true))
                terminateProcess(childProcess, childPid, grouped);
        }

        int signal = 0;
        int sentSignal = lastSignal.get();
        if (sentSignal != 0 && exitCode == 128 + sentSignal) signal = sentSignal;
        if (!disconnected.get()) {
            try {
                byte[] status = new byte[8];
                putLe32(status, 0, exitCode);
                putLe32(status, 4, signal);
                sendFrame(output, writeLock, EXIT_STATUS, status);
            } catch (IOException e) {
                disconnected.set(true);
            }
        }
        auditEvent(peer, "exec_exit", request.argv[0] + " exit=" + exitCode +
            " inferred_signal=" + signal, 0);
        try { callInstance(client, "close", new Class<?>[0]); } catch (Throwable ignored) {}
    }


    private static boolean allowedPtySignal(int sig) {
        return sig == 1 || sig == 2 || sig == 3 || sig == 9 ||
               sig == 15 || sig == 18 || sig == 19;
    }

    private static void writePtyAll(int master, byte[] data, int off, int len)
            throws IOException {
        int done = 0;
        while (done < len) {
            int n = DisuPty.write(master, data, off + done, len - done);
            if (n < 0) throw new IOException("PTY write errno=" + (-n));
            if (n == 0) throw new IOException("PTY write returned zero");
            done += n;
        }
    }

    private static void terminatePtyChild(int pgid, CountDownLatch childDone) {
        boolean interrupted = false;
        try { DisuPty.sendSignalPgid(pgid, 15); } catch (Throwable ignored) {}
        long deadline = System.currentTimeMillis() + 3000L;
        while (System.currentTimeMillis() < deadline) {
            try { childDone.await(50L, TimeUnit.MILLISECONDS); }
            catch (InterruptedException e) { interrupted = true; }
            int groupState = DisuPty.sendSignalPgid(pgid, 0);
            if (groupState == -3) {
                if (interrupted) Thread.currentThread().interrupt();
                return;
            }
            if (groupState != 0 && groupState != -1) break;
        }
        try { DisuPty.sendSignalPgid(pgid, 9); } catch (Throwable ignored) {}
        long killDeadline = System.currentTimeMillis() + 1000L;
        while (System.currentTimeMillis() < killDeadline) {
            try { childDone.await(50L, TimeUnit.MILLISECONDS); }
            catch (InterruptedException e) { interrupted = true; }
            if (DisuPty.sendSignalPgid(pgid, 0) == -3) break;
        }
        try { childDone.await(1000L, TimeUnit.MILLISECONDS); }
        catch (InterruptedException e) { interrupted = true; }
        if (interrupted) Thread.currentThread().interrupt();
    }

    private static void handlePtyExec(Peer peer, ExecRequest request, Object client,
                                      InputStream input, OutputStream output) throws Exception {
        if (request.rows < 1 || request.rows > 500 ||
            request.cols < 1 || request.cols > 500) {
            sendErrorFrame(output, EXEC_ACK, EINVAL);
            auditEvent(peer, "pty_invalid", "rows/cols outside 1..500", EINVAL);
            return;
        }
        if (request.targetUid != 0xffffffffL && request.targetUid != 0L) {
            sendErrorFrame(output, EXEC_ACK, EOPNOTSUPP);
            auditEvent(peer, "pty_unsupported", "non-root target UID", EOPNOTSUPP);
            return;
        }

        String term = System.getenv("TERM");
        String lang = System.getenv("LANG");
        String[] childEnv = new String[] {
            "PATH=/system/bin:/system/xbin:/vendor/bin:/vendor/xbin:/product/bin",
            "HOME=/",
            "TERM=" + (term == null || term.isEmpty() ? "xterm-256color" : term),
            "LANG=" + (lang == null || lang.isEmpty() ? "C.UTF-8" : lang),
            "TMPDIR=/data/local/tmp"
        };
        int[] spawned = DisuPty.spawnPty(request.argv, childEnv, "/", request.rows, request.cols);
        if (spawned == null || spawned.length != 2 || spawned[0] < 0 || spawned[1] <= 1) {
            sendErrorFrame(output, EXEC_ACK, EIO);
            auditEvent(peer, "pty_spawn_failed", "native PTY returned invalid descriptor/PID", EIO);
            return;
        }

        final int master = spawned[0];
        final int childPid = spawned[1];
        final Object writeLock = new Object();
        try {
            sendFrame(output, writeLock, EXEC_ACK, le32(0));
        } catch (IOException e) {
            try { DisuPty.sendSignalPgid(childPid, 9); } catch (Throwable ignored) {}
            try { DisuPty.waitChild(childPid); } catch (Throwable ignored) {}
            try { DisuPty.closeFd(master); } catch (Throwable ignored) {}
            throw e;
        }
        auditEvent(peer, "pty_start", request.argv[0] + " pid=" + childPid, 0);
        final AtomicBoolean disconnected = new AtomicBoolean(false);
        final AtomicInteger rawStatus = new AtomicInteger(Integer.MIN_VALUE);
        final CountDownLatch childDone = new CountDownLatch(1);

        Thread waiter = new Thread(new Runnable() {
            @Override public void run() {
                int status = DisuPty.waitChild(childPid);
                rawStatus.set(status);
                childDone.countDown();
            }
        }, "disu-pty-wait");
        waiter.setDaemon(true);
        waiter.start();

        Thread ptyOutput = new Thread(new Runnable() {
            @Override public void run() {
                byte[] buffer = new byte[8192];
                try {
                    while (!disconnected.get()) {
                        int n = DisuPty.read(master, buffer);
                        if (n == 0 || n == -EIO) break;
                        if (n < 0) throw new IOException("PTY read errno=" + (-n));
                        byte[] chunk = Arrays.copyOf(buffer, n);
                        sendFrame(output, writeLock, STDOUT_DATA, chunk);
                    }
                } catch (Throwable t) {
                    if (childDone.getCount() != 0L) {
                        disconnected.set(true);
                        terminatePtyChild(childPid, childDone);
                    }
                }
            }
        }, "disu-pty-output");
        ptyOutput.setDaemon(true);
        ptyOutput.start();

        Thread ptyInput = new Thread(new Runnable() {
            @Override public void run() {
                try {
                    while (!disconnected.get() && childDone.getCount() != 0L) {
                        Frame frame = readFrame(input);
                        if (frame == null) throw new EOFException("PTY client disconnected");
                        if (frame.type == STDIN_DATA) {
                            if (frame.payload.length == 0) {
                                writePtyAll(master, new byte[] { 4 }, 0, 1);
                            } else {
                                writePtyAll(master, frame.payload, 0, frame.payload.length);
                            }
                        } else if (frame.type == WIN_RESIZE) {
                            if (frame.payload.length != 8) throw new IOException("invalid WIN_RESIZE length");
                            int rows = getLe16(frame.payload, 0);
                            int cols = getLe16(frame.payload, 2);
                            if (rows < 1 || rows > 500 || cols < 1 || cols > 500)
                                throw new IOException("WIN_RESIZE outside 1..500");
                            int rc = DisuPty.setWindowSize(master, rows, cols);
                            if (rc != 0) throw new IOException("TIOCSWINSZ errno=" + (-rc));
                        } else if (frame.type == SIGNAL_FWD) {
                            if (frame.payload.length != 4) throw new IOException("invalid SIGNAL_FWD length");
                            int sig = getLe32(frame.payload, 0);
                            if (!allowedPtySignal(sig))
                                throw new IOException("SIGNAL_FWD signal not allowlisted");
                            int rc = DisuPty.sendSignalPgid(childPid, sig);
                            if (rc != 0 && rc != -3)
                                throw new IOException("signal forwarding errno=" + (-rc));
                        } else {
                            throw new IOException("unexpected PTY stream opcode " + frame.type);
                        }
                    }
                } catch (Throwable t) {
                    if (childDone.getCount() != 0L && disconnected.compareAndSet(false, true)) {
                        auditEvent(peer, "pty_disconnect_cleanup",
                            "SIGTERM grace=3000ms then SIGKILL", 0);
                        terminatePtyChild(childPid, childDone);
                    }
                }
            }
        }, "disu-pty-input");
        ptyInput.setDaemon(true);
        ptyInput.start();

        childDone.await();
        int status = rawStatus.get();
        try { ptyOutput.join(3000L); } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
        try { DisuPty.closeFd(master); } catch (Throwable ignored) {}

        int exitCode = 125;
        int signal = 0;
        if (status >= 0) {
            int sig = status & 0x7f;
            if (sig == 0) exitCode = (status >>> 8) & 0xff;
            else if (sig != 0x7f) {
                signal = sig;
                exitCode = 128 + sig;
            }
        }
        if (!disconnected.get()) {
            byte[] result = new byte[8];
            putLe32(result, 0, exitCode);
            putLe32(result, 4, signal);
            sendFrame(output, writeLock, EXIT_STATUS, result);
        }
        auditEvent(peer, "pty_exit", request.argv[0] + " pid=" + childPid +
            " exit=" + exitCode + " signal=" + signal, status < 0 ? -status : 0);
    }

    private static Thread streamOutput(InputStream childStream, OutputStream socketOutput,
            Object writeLock, int type, AtomicBoolean disconnected,
            AtomicBoolean cleanupStarted, Process process, long pid, boolean processGroup) {
        Thread t = new Thread(new Runnable() {
            @Override public void run() {
                byte[] buffer = new byte[8192];
                try {
                    int n;
                    while ((n = childStream.read(buffer)) >= 0) {
                        if (n == 0) continue;
                        byte[] chunk = Arrays.copyOf(buffer, n);
                        sendFrame(socketOutput, writeLock, type, chunk);
                    }
                } catch (Throwable e) {
                    if (process.isAlive()) {
                        disconnected.set(true);
                        if (cleanupStarted.compareAndSet(false, true))
                            terminateProcess(process, pid, processGroup);
                    }
                } finally {
                    try { childStream.close(); } catch (IOException ignored) {}
                }
            }
        }, type == STDOUT_DATA ? "disu-stdout" : "disu-stderr");
        t.setDaemon(true);
        t.start();
        return t;
    }

    private static void sendSignal(Process process, long pid, boolean group, int signal) {
        try {
            int target = (int) pid;
            if (pid > 1 && group) target = -target;
            callStatic("android.system.Os", "kill",
                new Class<?>[] { int.class, int.class },
                Integer.valueOf(target), Integer.valueOf(signal));
        } catch (Throwable t) {
            if (signal == 15) process.destroy();
            else if (signal == 2) process.destroy();
        }
    }

    private static void terminateProcess(Process process, long pid, boolean group) {
        if (!process.isAlive()) return;
        sendSignal(process, pid, group, 15);
        long deadline = System.currentTimeMillis() + 3000L;
        while (process.isAlive() && System.currentTimeMillis() < deadline) {
            try { Thread.sleep(50L); } catch (InterruptedException e) {
                Thread.currentThread().interrupt(); break;
            }
        }
        if (process.isAlive()) {
            sendSignal(process, pid, group, 9);
            process.destroyForcibly();
        }
        try { process.waitFor(); } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }

    private static ExecRequest parseExec(byte[] payload) throws IOException {
        if (payload == null || payload.length < 20) throw new IOException("short EXEC_REQ");
        ExecRequest r = new ExecRequest();
        r.flags = getLe32(payload, 0);
        r.targetUid = getLe32Unsigned(payload, 4);
        int argc = getLe32(payload, 8);
        r.rows = getLe16(payload, 12);
        r.cols = getLe16(payload, 14);
        if (argc < 1 || argc > MAX_ARGS) throw new IOException("invalid argc");
        String[] argv = new String[argc];
        int off = 20;
        int total = 0;
        for (int i = 0; i < argc; i++) {
            if (off + 4 > payload.length) throw new IOException("truncated argv length");
            int n = getLe32(payload, off);
            off += 4;
            if (n < 1 || n > MAX_ARG_BYTES || off + n > payload.length)
                throw new IOException("invalid argv byte length");
            total += n;
            if (total > MAX_ARG_BYTES) throw new IOException("argv too large");
            for (int j = off; j < off + n; j++) {
                if (payload[j] == 0) throw new IOException("NUL in argv");
            }
            argv[i] = new String(payload, off, n, StandardCharsets.UTF_8);
            off += n;
        }
        if (off < payload.length) {
            if (off + 12 > payload.length) throw new IOException("truncated XTE3 extension");
            if (getLe32(payload, off) != EXEC_EXT_MAGIC) throw new IOException("invalid EXEC_REQ extension magic");
            off += 4;
            r.targetGid = getLe32Unsigned(payload, off);
            off += 4;
            int envc = getLe32(payload, off);
            off += 4;
            if (envc < 0 || envc > MAX_ENV) throw new IOException("invalid envc");
            if ((r.flags & 0x04) == 0 && envc != 0)
                throw new IOException("environment trailer without preserve-env flag");
            String[] envp = new String[envc];
            int envTotal = 0;
            for (int i = 0; i < envc; i++) {
                if (off + 4 > payload.length) throw new IOException("truncated env length");
                int n = getLe32(payload, off);
                off += 4;
                if (n < 2 || n > 4096 || off + n > payload.length)
                    throw new IOException("invalid env byte length");
                envTotal += n;
                if (envTotal > MAX_ENV_BYTES) throw new IOException("environment too large");
                for (int j = off; j < off + n; j++)
                    if (payload[j] == 0) throw new IOException("NUL in environment");
                String item = new String(payload, off, n, StandardCharsets.UTF_8);
                // Keep raw entries bounded here; buildChildEnvironment applies
                // the allowlist and silently drops malformed or unsafe names.
                envp[i] = item;
                off += n;
            }
            r.envp = envp;
        }
        if (off != payload.length) throw new IOException("trailing EXEC_REQ bytes");
        r.argv = argv;
        return r;
    }

    private static void sendCtl(OutputStream output, boolean ok, int err, String result)
            throws IOException {
        byte[] data = ctlJson(ok, err, result).getBytes(StandardCharsets.UTF_8);
        sendFrame(output, new Object(), CTL_RESP, data);
    }

    private static void sendErrorFrame(OutputStream output, int type, int err)
            throws IOException {
        sendFrame(output, new Object(), type, le32(err));
    }

    private static String ctlJson(boolean ok, int err, String result) {
        return "{\"ok\":" + (ok ? "true" : "false") +
            ",\"errno\":" + err + ",\"result\":\"" + jsonEscape(result) + "\"}";
    }

    private static void sendFrame(OutputStream output, Object lock, int type, byte[] payload)
            throws IOException {
        if (payload == null) payload = new byte[0];
        if (payload.length > MAX_PAYLOAD) throw new IOException("frame exceeds " + MAX_PAYLOAD);
        byte[] h = new byte[HEADER];
        putLe32(h, 0, MAGIC);
        putLe16(h, 4, VERSION);
        putLe16(h, 6, type);
        putLe32(h, 8, payload.length);
        synchronized (lock) {
            output.write(h);
            if (payload.length > 0) output.write(payload);
            output.flush();
        }
    }

    private static Frame readFrame(InputStream input) throws IOException {
        DataInputStream in = input instanceof DataInputStream
            ? (DataInputStream) input : new DataInputStream(input);
        int first = in.read();
        if (first < 0) return null;
        byte[] h = new byte[HEADER];
        h[0] = (byte) first;
        in.readFully(h, 1, HEADER - 1);
        if (getLe32(h, 0) != MAGIC || getLe16(h, 4) != VERSION)
            throw new IOException("invalid DISU frame header");
        int type = getLe16(h, 6);
        int length = getLe32(h, 8);
        if (length < 0 || length > MAX_PAYLOAD)
            throw new IOException("invalid DISU payload length " + length);
        byte[] payload = new byte[length];
        if (length > 0) in.readFully(payload);
        return new Frame(type, payload);
    }

    private static Policy loadPolicy(int initialAdminUid) throws Exception {
        synchronized (POLICY_LOCK) {
            File file = new File(POLICY);
            if (!file.exists()) {
                Policy p = new Policy();
                p.adminUid = initialAdminUid;
                p.managerUid = 0;
                p.allowAllCli = false;
                savePolicyLocked(p);
                p.persistent.addAll(loadPersistentGrantsLocked());
                return p;
            }
            Object stat = callStatic("android.system.Os", "lstat",
                new Class<?>[] { String.class }, POLICY);
            int owner = intField(stat, "st_uid");
            int mode = intField(stat, "st_mode");
            if ((mode & 0170000) != 0100000 || owner != 0 || (mode & 0077) != 0)
                throw new IOException("unsafe policy file owner/type/mode");

            String json = readSmallFile(file, 32768);
            Policy p = new Policy();
            long admin = jsonLong(json, "admin_uid", -1L);
            long manager = jsonLong(json, "manager_uid", 0L);
            if (admin < 0 || admin > Integer.MAX_VALUE ||
                manager < 0 || manager > Integer.MAX_VALUE)
                throw new IOException("invalid policy UIDs");
            p.adminUid = (int) admin;
            p.managerUid = (int) manager;
            p.allowAllCli = jsonBoolean(json, "allow_all_cli", false);

            Matcher m = Pattern.compile(
                "\\{\\s*\"uid\"\\s*:\\s*(\\d+)\\s*,\\s*\"expires_at\"\\s*:\\s*(\\d+)\\s*\\}"
            ).matcher(json);
            while (m.find()) {
                if (p.grants.size() >= MAX_GRANTS) throw new IOException("too many policy grants");
                long uid = Long.parseLong(m.group(1));
                long expires = Long.parseLong(m.group(2));
                if (uid < 0 || uid > Integer.MAX_VALUE || expires < 0)
                    throw new IOException("invalid policy grant");
                p.grants.add(new Grant((int) uid, expires));
            }
            if (!json.contains("\"grants\"")) throw new IOException("policy missing grants array");
            p.persistent.addAll(loadPersistentGrantsLocked());
            return p;
        }
    }

    // ---- THEORIZED / NOT YET DEVICE-VERIFIED: boot-scoped persistent grants ----

    /** Returns the current kernel boot ID, or null when it cannot be read or is malformed. */
    private static String currentBootId() {
        try {
            String id = readSmallFile(new File(BOOT_ID_PATH), 128).trim().toLowerCase(Locale.ROOT);
            return DisuApprovalPolicy.validBootId(id) ? id : null;
        } catch (Exception e) {
            return null;
        }
    }

    /**
     * Reads the persistent-grant sidecar. A missing file means no persistent grants.
     * Any unsafe owner/type/mode, malformed content or unreadable file yields an empty
     * list (fail closed) rather than authorizing anything.
     */
    private static List<PersistentGrant> loadPersistentGrantsLocked() {
        List<PersistentGrant> out = new ArrayList<PersistentGrant>();
        synchronized (PERSISTENT_LOCK) {
            File file = new File(PERSISTENT_GRANTS);
            if (!file.exists()) return out;
            try {
                if (androidOsAvailable()) {
                    Object stat = callStatic("android.system.Os", "lstat",
                        new Class<?>[] { String.class }, PERSISTENT_GRANTS);
                    int owner = intField(stat, "st_uid");
                    int mode = intField(stat, "st_mode");
                    if ((mode & 0170000) != 0100000 || owner != 0 || (mode & 0077) != 0) return out;
                } else if (!file.isFile()) {
                    return out;
                }
                String json = readSmallFile(file, 32768);
                if (!json.contains("\"persistent_grants\"")) return out;
                Matcher m = Pattern.compile(
                    "\\{\\s*\"uid\"\\s*:\\s*(\\d+)\\s*,\\s*\"boot_id\"\\s*:\\s*\"([^\"]*)\"\\s*,\\s*\"created_at\"\\s*:\\s*(\\d+)\\s*\\}"
                ).matcher(json);
                while (m.find()) {
                    if (out.size() >= MAX_GRANTS) return new ArrayList<PersistentGrant>();
                    long uid = Long.parseLong(m.group(1));
                    if (uid < 0 || uid > Integer.MAX_VALUE) return new ArrayList<PersistentGrant>();
                    out.add(new PersistentGrant((int) uid, m.group(2), Long.parseLong(m.group(3))));
                }
            } catch (Exception e) {
                return new ArrayList<PersistentGrant>();
            }
        }
        return out;
    }

    private static void savePersistentGrantsLocked(List<PersistentGrant> grants) throws Exception {
        synchronized (PERSISTENT_LOCK) {
            StringBuilder b = new StringBuilder();
            b.append("{\"version\":1,\"scope\":\"until_reboot_or_revoke\",\"persistent_grants\":[");
            for (int i = 0; i < grants.size(); i++) {
                PersistentGrant g = grants.get(i);
                if (i > 0) b.append(',');
                if (!DisuApprovalPolicy.validBootId(g.bootId))
                    throw new IOException("refusing to persist grant with invalid boot id");
                b.append("{\"uid\":").append(g.uid)
                    .append(",\"boot_id\":\"").append(g.bootId)
                    .append("\",\"created_at\":").append(g.createdAt).append('}');
            }
            b.append("]}\n");
            String tmp = PERSISTENT_GRANTS + ".tmp." + System.nanoTime();
            boolean renamed = false;
            try {
                FileOutputStream out = new FileOutputStream(tmp, false);
                try {
                    out.write(b.toString().getBytes(StandardCharsets.UTF_8));
                    out.flush();
                    out.getFD().sync();
                } finally {
                    out.close();
                }
                chown(tmp, 0, 0);
                chmod(tmp, 0600);
                if (androidOsAvailable()) {
                    callStatic("android.system.Os", "rename",
                        new Class<?>[] { String.class, String.class }, tmp, PERSISTENT_GRANTS);
                } else if (!new File(tmp).renameTo(new File(PERSISTENT_GRANTS))) {
                    throw new IOException("cannot replace persistent grant sidecar");
                }
                renamed = true;
                fsyncDirectory(BASE);
            } finally {
                if (!renamed) new File(tmp).delete();
            }
        }
    }

    /** Adds or replaces a persistent grant for uid, bound to the current boot. */
    private static void putPersistentGrantLocked(int uid) throws Exception {
        String boot = currentBootId();
        if (boot == null) throw new IOException("boot id unavailable; persistent grant refused");
        List<PersistentGrant> all = loadPersistentGrantsLocked();
        List<PersistentGrant> kept = new ArrayList<PersistentGrant>();
        for (PersistentGrant g : all) {
            // Drop entries from earlier boots and any previous entry for this UID.
            if (DisuApprovalPolicy.persistentGrantActive(g.bootId, boot) && g.uid != uid) kept.add(g);
        }
        if (kept.size() >= MAX_GRANTS) throw new IOException("persistent grant table full");
        kept.add(new PersistentGrant(uid, boot, nowSeconds()));
        savePersistentGrantsLocked(kept);
    }

    /** Removes any persistent grant for uid. Returns true when one was removed. */
    private static boolean removePersistentGrantLocked(int uid) throws Exception {
        List<PersistentGrant> all = loadPersistentGrantsLocked();
        List<PersistentGrant> kept = new ArrayList<PersistentGrant>();
        boolean removed = false;
        for (PersistentGrant g : all) {
            if (g.uid == uid) removed = true; else kept.add(g);
        }
        if (removed) savePersistentGrantsLocked(kept);
        return removed;
    }

    private static boolean hasPersistentGrant(Policy p, int uid) {
        if (p.persistent.isEmpty()) return false;
        String boot = currentBootId();
        for (PersistentGrant g : p.persistent) {
            if (g.uid == uid && DisuApprovalPolicy.persistentGrantActive(g.bootId, boot)) return true;
        }
        return false;
    }

    private static void savePolicy(Policy p) throws Exception {
        synchronized (POLICY_LOCK) {
            savePolicyLocked(p);
        }
    }

    private static void fsyncDirectory(String path) throws Exception {
        if (!androidOsAvailable()) return;
        FileDescriptor fd = (FileDescriptor) callStatic("android.system.Os", "open",
            new Class<?>[] { String.class, int.class, int.class }, path,
            Integer.valueOf(0), Integer.valueOf(0));
        try {
            callStatic("android.system.Os", "fsync",
                new Class<?>[] { FileDescriptor.class }, fd);
        } finally {
            callStatic("android.system.Os", "close",
                new Class<?>[] { FileDescriptor.class }, fd);
        }
    }

    private static void savePolicyLocked(Policy p) throws Exception {
        StringBuilder b = new StringBuilder();
        b.append("{\"version\":1,\"admin_uid\":").append(p.adminUid)
            .append(",\"manager_uid\":").append(p.managerUid)
            .append(",\"allow_all_cli\":").append(p.allowAllCli)
            .append(",\"grants\":[");
        for (int i = 0; i < p.grants.size(); i++) {
            Grant g = p.grants.get(i);
            if (i > 0) b.append(',');
            b.append("{\"uid\":").append(g.uid)
                .append(",\"expires_at\":").append(g.expiresAt).append('}');
        }
        b.append("]}\n");
        String tmp = POLICY + ".tmp." + System.nanoTime();
        boolean renamed = false;
        try {
            FileOutputStream out = new FileOutputStream(tmp, false);
            try {
                out.write(b.toString().getBytes(StandardCharsets.UTF_8));
                out.flush();
                out.getFD().sync();
            } finally {
                out.close();
            }
            chown(tmp, 0, 0);
            chmod(tmp, 0600);
            FileOutputStream metadataSync = new FileOutputStream(tmp, true);
            try { metadataSync.getFD().sync(); } finally { metadataSync.close(); }
            callStatic("android.system.Os", "rename",
                new Class<?>[] { String.class, String.class }, tmp, POLICY);
            renamed = true;
            fsyncDirectory(BASE);
        } finally {
            if (!renamed) new File(tmp).delete();
        }
    }

    private static void ensureDirectory() throws Exception {
        File d = new File(BASE);
        if (!d.exists() && !d.mkdirs() && !d.isDirectory())
            throw new IOException("cannot create " + BASE);
        if (!d.isDirectory()) throw new IOException(BASE + " is not a directory");
        chown(BASE, 0, 0);
        chmod(BASE, 0711);
    }

    private static void validateAuditFile(File file) throws Exception {
        Object st = callStatic("android.system.Os", "lstat",
            new Class<?>[] { String.class }, file.getAbsolutePath());
        int owner = intField(st, "st_uid");
        int mode = intField(st, "st_mode");
        if ((mode & 0170000) != 0100000 || owner != 0 || (mode & 0077) != 0)
            throw new IOException("unsafe audit file owner/type/mode: " + file.getName());
    }

    private static void ensureAuditFile() throws Exception {
        File f = new File(AUDIT);
        if (f.exists()) {
            validateAuditFile(f);
        } else {
            FileOutputStream out = new FileOutputStream(f, false);
            try { out.getFD().sync(); } finally { out.close(); }
            chown(AUDIT, 0, 0);
            chmod(AUDIT, 0600);
            FileOutputStream metadataSync = new FileOutputStream(AUDIT, true);
            try { metadataSync.getFD().sync(); } finally { metadataSync.close(); }
            fsyncDirectory(BASE);
        }
    }

    private static void pruneAuditRotationsLocked() throws Exception {
        File dir = new File(BASE);
        File[] rotated = dir.listFiles(new java.io.FilenameFilter() {
            @Override public boolean accept(File parent, String name) {
                return name.startsWith("audit.log.");
            }
        });
        if (rotated == null || rotated.length <= MAX_AUDIT_ROTATIONS) return;
        Arrays.sort(rotated, new Comparator<File>() {
            @Override public int compare(File a, File b) {
                return a.getName().compareTo(b.getName());
            }
        });
        int remove = rotated.length - MAX_AUDIT_ROTATIONS;
        for (int i = 0; i < remove; i++) {
            validateAuditFile(rotated[i]);
            if (!rotated[i].delete()) throw new IOException("cannot prune " + rotated[i].getName());
        }
        fsyncDirectory(BASE);
    }

    private static void rotateAuditIfNeededLocked(long incomingBytes) throws Exception {
        File current = new File(AUDIT);
        if (!current.isFile() || current.length() + incomingBytes <= AUDIT_MAX_BYTES) return;
        validateAuditFile(current);
        String rotated = AUDIT + "." + String.format(Locale.US, "%010d-%020d",
            nowSeconds(), Long.valueOf(System.nanoTime() & Long.MAX_VALUE));
        callStatic("android.system.Os", "rename",
            new Class<?>[] { String.class, String.class }, AUDIT, rotated);
        fsyncDirectory(BASE);
        boolean created = false;
        try {
            FileOutputStream out = new FileOutputStream(AUDIT, false);
            try { out.getFD().sync(); } finally { out.close(); }
            chown(AUDIT, 0, 0);
            chmod(AUDIT, 0600);
            FileOutputStream metadataSync = new FileOutputStream(AUDIT, true);
            try { metadataSync.getFD().sync(); } finally { metadataSync.close(); }
            fsyncDirectory(BASE);
            created = true;
        } finally {
            if (!created) {
                new File(AUDIT).delete();
                callStatic("android.system.Os", "rename",
                    new Class<?>[] { String.class, String.class }, rotated, AUDIT);
                fsyncDirectory(BASE);
            }
        }
        pruneAuditRotationsLocked();
    }

    private static void auditEvent(Peer peer, String event, String detail, int error) {
        try {
            String line = "{\"ts\":" + nowSeconds() +
                ",\"event\":\"" + jsonEscape(event) +
                "\",\"uid\":" + peer.uid +
                ",\"gid\":" + peer.gid +
                ",\"pid\":" + peer.pid +
                ",\"detail\":\"" + jsonEscape(detail) +
                "\",\"errno\":" + error + "}\n";
            byte[] bytes = line.getBytes(StandardCharsets.UTF_8);
            synchronized (AUDIT) {
                ensureAuditFile();
                rotateAuditIfNeededLocked(bytes.length);
                FileOutputStream out = new FileOutputStream(AUDIT, true);
                try {
                    out.write(bytes);
                    out.flush();
                    out.getFD().sync();
                } finally {
                    out.close();
                }
            }
        } catch (Throwable t) {
            System.err.println("DISU_AUDIT_FAILURE " + t);
        }
    }

    private static String readAuditTail(int count) throws Exception {
        synchronized (AUDIT) {
            File dir = new File(BASE);
            File[] rotated = dir.listFiles(new java.io.FilenameFilter() {
                @Override public boolean accept(File parent, String name) {
                    return name.startsWith("audit.log.");
                }
            });
            if (rotated == null) rotated = new File[0];
            Arrays.sort(rotated, new Comparator<File>() {
                @Override public int compare(File a, File b) {
                    return a.getName().compareTo(b.getName());
                }
            });
            List<File> files = new ArrayList<File>(Arrays.asList(rotated));
            File current = new File(AUDIT);
            if (current.exists()) files.add(current);
            if (files.isEmpty()) return "audit unavailable";
            Deque<String> tail = new ArrayDeque<String>(count);
            for (File file : files) {
                validateAuditFile(file);
                BufferedReader r = new BufferedReader(new InputStreamReader(
                    new FileInputStream(file), StandardCharsets.UTF_8));
                try {
                    String line;
                    while ((line = r.readLine()) != null) {
                        if (tail.size() == count) tail.removeFirst();
                        tail.addLast(line);
                    }
                } finally {
                    r.close();
                }
            }
            StringBuilder b = new StringBuilder();
            for (String line : tail) {
                if (b.length() > 0) b.append('\n');
                b.append(line);
            }
            return b.toString();
        }
    }

    private static int pruneExpiredGrants(Policy p) {
        long now = nowSeconds();
        int removed = 0;
        java.util.Iterator<Grant> it = p.grants.iterator();
        while (it.hasNext()) {
            Grant grant = it.next();
            if (grant.expiresAt > 0 && grant.expiresAt <= now) {
                it.remove();
                removed++;
            }
        }
        return removed;
    }

    private static boolean hasGrant(Policy p, int uid) {
        long now = nowSeconds();
        for (Grant g : p.grants) {
            if (g.uid == uid && (g.expiresAt == 0 || g.expiresAt > now)) return true;
        }
        return hasPersistentGrant(p, uid);
    }

    private static int findGrant(Policy p, int uid) {
        for (int i = 0; i < p.grants.size(); i++)
            if (p.grants.get(i).uid == uid) return i;
        return -1;
    }

    private static void writePid(int pid) throws Exception {
        String tmp = PIDFILE + ".tmp";
        FileOutputStream out = new FileOutputStream(tmp, false);
        try {
            out.write((Integer.toString(pid) + "\n").getBytes(StandardCharsets.US_ASCII));
            out.flush();
            out.getFD().sync();
        } finally {
            out.close();
        }
        chown(tmp, 0, 0);
        chmod(tmp, 0600);
        callStatic("android.system.Os", "rename",
            new Class<?>[] { String.class, String.class }, tmp, PIDFILE);
        fsyncDirectory(BASE);
    }

    private static long readPid() throws IOException {
        String text = readSmallFile(new File(PIDFILE), 64).trim();
        try { return Long.parseLong(text); }
        catch (NumberFormatException e) { throw new IOException("invalid pidfile", e); }
    }

    private static boolean processExists(int pid) {
        try {
            callStatic("android.system.Os", "kill",
                new Class<?>[] { int.class, int.class }, Integer.valueOf(pid), Integer.valueOf(0));
            return true;
        } catch (Throwable t) {
            return false;
        }
    }

    private static boolean isSocketFile(File f) {
        try {
            Object st = callStatic("android.system.Os", "lstat",
                new Class<?>[] { String.class }, f.getAbsolutePath());
            int mode = intField(st, "st_mode");
            return (mode & 0170000) == 0140000;
        } catch (Throwable t) {
            return false;
        }
    }

    private static void unlink(String path) throws Exception {
        callStatic("android.system.Os", "unlink",
            new Class<?>[] { String.class }, path);
    }

    // Host-side unit tests run on a JVM without android.system.Os. Only when the
    // android.system.Os class itself is absent (never on Android) the owner/mode
    // enforcement below is skipped so sidecar logic can be exercised on the host.
    private static boolean androidOsAvailable() {
        try { Class.forName("android.system.Os"); return true; }
        catch (ClassNotFoundException e) { return false; }
    }

    private static void chmod(String path, int mode) throws Exception {
        if (!androidOsAvailable()) return;
        callStatic("android.system.Os", "chmod",
            new Class<?>[] { String.class, int.class }, path, Integer.valueOf(mode));
    }

    private static void chown(String path, int uid, int gid) throws Exception {
        if (!androidOsAvailable()) return;
        callStatic("android.system.Os", "chown",
            new Class<?>[] { String.class, int.class, int.class },
            path, Integer.valueOf(uid), Integer.valueOf(gid));
    }

    private static Object callStatic(String className, String method,
            Class<?>[] types, Object... args) throws Exception {
        Class<?> c = Class.forName(className);
        return invoke(c.getMethod(method, types), null, args);
    }

    private static Object callInstance(Object receiver, String method,
            Class<?>[] types, Object... args) throws Exception {
        return invoke(receiver.getClass().getMethod(method, types), receiver, args);
    }

    private static Object invoke(Method method, Object receiver, Object... args)
            throws Exception {
        try {
            return method.invoke(receiver, args);
        } catch (InvocationTargetException e) {
            Throwable t = e.getTargetException();
            if (t instanceof Exception) throw (Exception) t;
            throw new RuntimeException(t);
        }
    }

    private static int intField(Object value, String name) throws Exception {
        Field f = value.getClass().getField(name);
        return f.getInt(value);
    }

    private static long processPid(Process process) {
        try {
            Object v = Process.class.getMethod("pid").invoke(process);
            return ((Long) v).longValue();
        } catch (Throwable t) {
            return -1L;
        }
    }

    private static int errno(Throwable t, int fallback) {
        Throwable x = t;
        while (x instanceof InvocationTargetException && ((InvocationTargetException) x).getTargetException() != null)
            x = ((InvocationTargetException) x).getTargetException();
        try {
            return x.getClass().getField("errno").getInt(x);
        } catch (Throwable ignored) {}
        if (x instanceof SecurityException) return EACCES;
        if (x instanceof FileNotFoundException) return ENOENT;
        if (x instanceof IllegalArgumentException) return EINVAL;
        return fallback;
    }

    private static String readSmallFile(File f, int max) throws IOException {
        FileInputStream in = new FileInputStream(f);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try {
            byte[] b = new byte[4096];
            int n;
            while ((n = in.read(b)) >= 0) {
                if (out.size() + n > max) throw new IOException("file exceeds size limit");
                out.write(b, 0, n);
            }
        } finally {
            in.close();
        }
        return new String(out.toByteArray(), StandardCharsets.UTF_8);
    }

    private static String jsonString(String json, String key) {
        Matcher m = Pattern.compile("\"" + Pattern.quote(key) +
            "\"\\s*:\\s*\"((?:\\\\.|[^\"\\\\])*)\"").matcher(json);
        if (!m.find()) return null;
        return m.group(1).replace("\\\"", "\"").replace("\\\\", "\\")
            .replace("\\n", "\n").replace("\\r", "\r");
    }

    private static long jsonLong(String json, String key, long fallback) {
        Matcher m = Pattern.compile("\"" + Pattern.quote(key) +
            "\"\\s*:\\s*(-?[0-9]+)").matcher(json);
        if (!m.find()) return fallback;
        try { return Long.parseLong(m.group(1)); }
        catch (NumberFormatException e) { return fallback; }
    }

    private static boolean jsonBoolean(String json, String key, boolean fallback) {
        Matcher m = Pattern.compile("\"" + Pattern.quote(key) +
            "\"\\s*:\\s*(true|false)").matcher(json);
        if (!m.find()) return fallback;
        return "true".equals(m.group(1));
    }

    private static String jsonEscape(String s) {
        if (s == null) return "";
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '"' || c == '\\') b.append('\\').append(c);
            else if (c == '\n') b.append("\\n");
            else if (c == '\r') b.append("\\r");
            else if (c == '\t') b.append("\\t");
            else if (c >= 0x20) b.append(c);
        }
        return b.toString();
    }

    private static String strerror(int err) {
        switch (err) {
            case EACCES: return "Permission denied";
            case EINVAL: return "Invalid argument";
            case ENOENT: return "No such file or directory";
            case ENOSPC: return "No space left on device";
            case EOPNOTSUPP: return "Operation not supported";
            default: return "I/O error";
        }
    }

    private static long nowSeconds() {
        return System.currentTimeMillis() / 1000L;
    }

    private static int getLe16(byte[] b, int off) {
        return (b[off] & 0xff) | ((b[off + 1] & 0xff) << 8);
    }

    private static int getLe32(byte[] b, int off) {
        return (b[off] & 0xff) | ((b[off + 1] & 0xff) << 8) |
            ((b[off + 2] & 0xff) << 16) | ((b[off + 3] & 0xff) << 24);
    }

    private static long getLe32Unsigned(byte[] b, int off) {
        return getLe32(b, off) & 0xffffffffL;
    }

    private static void putLe16(byte[] b, int off, int v) {
        b[off] = (byte) v; b[off + 1] = (byte) (v >>> 8);
    }

    private static void putLe32(byte[] b, int off, int v) {
        b[off] = (byte) v;
        b[off + 1] = (byte) (v >>> 8);
        b[off + 2] = (byte) (v >>> 16);
        b[off + 3] = (byte) (v >>> 24);
    }

    private static byte[] le32(int v) {
        byte[] b = new byte[4];
        putLe32(b, 0, v);
        return b;
    }
}
