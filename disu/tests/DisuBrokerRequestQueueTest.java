package org.onnxscibroccoli.disu;

import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.Map;

public final class DisuBrokerRequestQueueTest {
    public static void main(String[] args) throws Exception {
        Class<?> broker = DisuBroker.class;
        Class<?> peerType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$Peer");
        Class<?> execType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$ExecRequest");
        Class<?> pendingType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$PendingRequest");
        Constructor<?> peerCtor = peerType.getDeclaredConstructor(int.class, int.class, int.class);
        peerCtor.setAccessible(true);
        Object peer = peerCtor.newInstance(12345, 23456, 34567);
        Constructor<?> execCtor = execType.getDeclaredConstructor();
        execCtor.setAccessible(true);
        Object request = execCtor.newInstance();
        Field argvField = execType.getDeclaredField("argv");
        argvField.setAccessible(true);
        argvField.set(request, new String[] { "/system/bin/sh", "-c", "echo safe", "--token=TOP_SECRET_VALUE" });

        Method create = broker.getDeclaredMethod("createPendingRequest", peerType, execType);
        create.setAccessible(true);
        Method list = broker.getDeclaredMethod("listPendingRequests");
        list.setAccessible(true);
        Method await = broker.getDeclaredMethod("awaitPendingDecision", pendingType);
        await.setAccessible(true);
        Field mapField = broker.getDeclaredField("PENDING_REQUESTS");
        mapField.setAccessible(true);
        @SuppressWarnings("unchecked") Map<String, Object> pending = (Map<String, Object>) mapField.get(null);
        pending.clear();

        Object first = create.invoke(null, peer, request);
        if (first == null) throw new AssertionError("pending request was not created");
        Field idField = pendingType.getDeclaredField("id");
        Field commandField = pendingType.getDeclaredField("command");
        Field decisionField = pendingType.getDeclaredField("decision");
        idField.setAccessible(true); commandField.setAccessible(true); decisionField.setAccessible(true);
        String id = (String) idField.get(first);
        String command = (String) commandField.get(first);
        if (!id.matches("[a-z0-9-]{1,48}")) throw new AssertionError("invalid request id: " + id);
        if (!command.contains("[redacted]") || command.contains("TOP_SECRET_VALUE"))
            throw new AssertionError("command secret was not redacted: " + command);
        String listed = (String) list.invoke(null);
        if (!listed.contains("uid=12345") || !listed.contains("command=" + command))
            throw new AssertionError("pending request missing from queue: " + listed);

        Field lockField = broker.getDeclaredField("REQUEST_LOCK");
        lockField.setAccessible(true);
        Object lock = lockField.get(null);
        final String[] observed = new String[1];
        Thread waiter = new Thread(new Runnable() {
            @Override public void run() {
                try { observed[0] = (String) await.invoke(null, first); }
                catch (Exception e) { throw new RuntimeException(e); }
            }
        }, "request-queue-test-waiter");
        waiter.start();
        Thread.sleep(50L);
        synchronized (lock) {
            decisionField.set(first, "allow_once");
            lock.notifyAll();
        }
        waiter.join(2000L);
        if (waiter.isAlive() || !"allow_once".equals(observed[0]))
            throw new AssertionError("allow-once decision did not wake the request waiter");
        if (!"no pending requests".equals(list.invoke(null)))
            throw new AssertionError("decided request was not removed from queue");

        pending.clear();
        for (int i = 0; i < 32; i++) {
            Object item = create.invoke(null, peer, request);
            if (item == null) throw new AssertionError("queue rejected request " + i);
        }
        if (create.invoke(null, peer, request) != null)
            throw new AssertionError("queue capacity was not enforced");
        pending.clear();
        System.out.println("DISU_BROKER_REQUEST_QUEUE_TEST_PASS");
    }
}
