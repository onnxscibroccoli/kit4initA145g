package org.onnxscibroccoli.disu;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.Map;

/** Runs under app_process on Android; it never creates or executes an EXEC_REQ. */
public final class DisuBrokerRequestControlDeviceTest {
    private static Class<?> broker;
    private static Class<?> peerType;
    private static Class<?> execType;
    private static Class<?> pendingType;
    private static Method create;
    private static Method await;
    private static Method control;
    private static Field pendingMapField;

    public static void main(String[] args) throws Exception {
        String base = System.getenv("DISU_BASE");
        if (base == null || base.length() == 0) throw new AssertionError("DISU_BASE required");
        File directory = new File(base);
        if (!directory.exists() && !directory.mkdirs()) throw new AssertionError("cannot create test base");
        privateMode(directory, true);
        File policy = new File(directory, "policy.json");
        FileOutputStream output = new FileOutputStream(policy, false);
        try {
            output.write("{\"version\":1,\"admin_uid\":10347,\"manager_uid\":10410,\"allow_all_cli\":false,\"grants\":[]}\n".getBytes(StandardCharsets.UTF_8));
            output.flush(); output.getFD().sync();
        } finally { output.close(); }
        privateMode(policy, false);

        broker = DisuBroker.class;
        peerType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$Peer");
        execType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$ExecRequest");
        pendingType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$PendingRequest");
        Constructor<?> peerCtor = peerType.getDeclaredConstructor(int.class, int.class, int.class);
        peerCtor.setAccessible(true);
        Constructor<?> execCtor = execType.getDeclaredConstructor();
        execCtor.setAccessible(true);
        Field argv = execType.getDeclaredField("argv"); argv.setAccessible(true);
        create = broker.getDeclaredMethod("createPendingRequest", peerType, execType); create.setAccessible(true);
        await = broker.getDeclaredMethod("awaitPendingDecision", pendingType); await.setAccessible(true);
        control = broker.getDeclaredMethod("handleRequestControl", peerType, String.class, String.class,
            java.io.OutputStream.class); control.setAccessible(true);
        pendingMapField = broker.getDeclaredField("PENDING_REQUESTS"); pendingMapField.setAccessible(true);
        @SuppressWarnings("unchecked") Map<String, Object> pendingMap = (Map<String, Object>) pendingMapField.get(null);
        pendingMap.clear();

        Object admin = peerCtor.newInstance(10347, 10347, 40001);
        Object manager = peerCtor.newInstance(10410, 10410, 40004);
        Object untrusted = peerCtor.newInstance(9999, 9999, 40002);
        Object caller = peerCtor.newInstance(12345, 12345, 40003);
        Object request = execCtor.newInstance();
        argv.set(request, new String[] { "/system/bin/sh", "-c", "echo test", "--token=REDACTED_ME" });

        Object once = create.invoke(null, caller, request);
        String onceId = (String) field(pendingType, "id").get(once);
        String listed = invokeControl(manager, "{\"op\":\"request_list\"}", "request_list");
        if (!listed.contains(onceId) || listed.contains("REDACTED_ME")) throw new AssertionError("request list/redaction failed: " + listed);
        assertControlOk(manager, "{\"op\":\"request_decide\",\"id\":\"" + onceId + "\",\"decision\":\"allow_once\"}", "request_decide");
        if (!"allow_once".equals(await.invoke(null, once))) throw new AssertionError("allow_once decision lost");

        Object deny = create.invoke(null, caller, request);
        String denyId = (String) field(pendingType, "id").get(deny);
        assertControlOk(admin, "{\"op\":\"request_decide\",\"id\":\"" + denyId + "\",\"decision\":\"deny\"}", "request_decide");
        if (!"deny".equals(await.invoke(null, deny))) throw new AssertionError("deny decision lost");

        Object grant = create.invoke(null, caller, request);
        String grantId = (String) field(pendingType, "id").get(grant);
        assertControlOk(admin, "{\"op\":\"request_decide\",\"id\":\"" + grantId + "\",\"decision\":\"grant\",\"ttl\":3600}", "request_decide");
        if (!"grant".equals(await.invoke(null, grant))) throw new AssertionError("grant decision lost");
        String policyText = new String(java.nio.file.Files.readAllBytes(policy.toPath()), StandardCharsets.UTF_8);
        if (!policyText.contains("\"uid\":12345") || !policyText.contains("\"expires_at\":"))
            throw new AssertionError("bounded grant was not persisted: " + policyText);

        Object denied = create.invoke(null, caller, request);
        String deniedId = (String) field(pendingType, "id").get(denied);
        String unauthorized = invokeControl(untrusted, "{\"op\":\"request_decide\",\"id\":\"" + deniedId + "\",\"decision\":\"deny\"}", "request_decide");
        if (!unauthorized.contains("\"ok\":false") || !unauthorized.contains("\"errno\":13"))
            throw new AssertionError("unauthorized decision was not denied: " + unauthorized);
        assertControlOk(admin, "{\"op\":\"request_decide\",\"id\":\"" + deniedId + "\",\"decision\":\"deny\"}", "request_decide");
        await.invoke(null, denied);

        if (!"no pending requests".equals(invokeControl(admin, "{\"op\":\"request_list\"}", "request_list")))
            throw new AssertionError("pending queue did not drain");
        pendingMap.clear();
        System.out.println("DISU_BROKER_REQUEST_CONTROL_DEVICE_TEST_PASS");
    }

    private static Field field(Class<?> type, String name) throws Exception {
        Field result = type.getDeclaredField(name); result.setAccessible(true); return result;
    }

    private static String invokeControl(Object peer, String request, String op) throws Exception {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        control.invoke(null, peer, request, op, output);
        byte[] frame = output.toByteArray();
        if (frame.length < 12) throw new AssertionError("short control response");
        int length = (frame[8] & 255) | ((frame[9] & 255) << 8) |
            ((frame[10] & 255) << 16) | ((frame[11] & 255) << 24);
        return new String(frame, 12, length, StandardCharsets.UTF_8);
    }

    private static void assertControlOk(Object peer, String request, String op) throws Exception {
        String response = invokeControl(peer, request, op);
        if (!response.contains("\"ok\":true")) throw new AssertionError("control failed: " + response);
    }

    private static void privateMode(File file, boolean directory) {
        file.setReadable(false, false); file.setWritable(false, false); file.setExecutable(false, false);
        file.setReadable(true, true); file.setWritable(true, true);
        if (directory) file.setExecutable(true, true);
    }
}
