package org.onnxscibroccoli.disu;

import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.List;
import java.util.Map;

public final class DisuBrokerPolicyAndPromptTest {
    @SuppressWarnings("unchecked")
    public static void main(String[] args) throws Exception {
        Class<?> broker = DisuBroker.class;
        Class<?> peerType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$Peer");
        Class<?> execType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$ExecRequest");
        Class<?> pendingType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$PendingRequest");
        Class<?> policyType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$Policy");
        Class<?> grantType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$Grant");

        Constructor<?> policyCtor = policyType.getDeclaredConstructor();
        policyCtor.setAccessible(true);
        Object policy = policyCtor.newInstance();
        Field grantsField = policyType.getDeclaredField("grants");
        grantsField.setAccessible(true);
        List<Object> grants = (List<Object>) grantsField.get(policy);

        Constructor<?> grantCtor = grantType.getDeclaredConstructor(int.class, long.class);
        grantCtor.setAccessible(true);

        Method hasGrant = broker.getDeclaredMethod("hasGrant", policyType, int.class);
        hasGrant.setAccessible(true);
        Method pruneExpired = broker.getDeclaredMethod("pruneExpiredGrants", policyType);
        pruneExpired.setAccessible(true);
        Method findGrant = broker.getDeclaredMethod("findGrant", policyType, int.class);
        findGrant.setAccessible(true);

        // 1. Permanent ("Allow Always") grant: expiresAt == 0L
        grants.add(grantCtor.newInstance(10347, 0L));
        // 2. Expired timed grant: expiresAt == 1L
        grants.add(grantCtor.newInstance(10348, 1L));
        // 3. Future timed grant
        long future = (System.currentTimeMillis() / 1000L) + 3600L;
        grants.add(grantCtor.newInstance(10349, future));

        if (!((Boolean) hasGrant.invoke(null, policy, 10347)).booleanValue())
            throw new AssertionError("permanent allow-always grant (expiresAt=0) must be active");
        if (((Boolean) hasGrant.invoke(null, policy, 10348)).booleanValue())
            throw new AssertionError("expired grant must not be active");
        if (!((Boolean) hasGrant.invoke(null, policy, 10349)).booleanValue())
            throw new AssertionError("future timed grant must be active");

        int pruned = ((Integer) pruneExpired.invoke(null, policy)).intValue();
        if (pruned != 1)
            throw new AssertionError("expected exactly 1 expired grant pruned, got " + pruned);
        if (!((Boolean) hasGrant.invoke(null, policy, 10347)).booleanValue())
            throw new AssertionError("permanent allow-always grant must survive pruning");

        // 4. Revocation removes permanent grant immediately
        int idx = ((Integer) findGrant.invoke(null, policy, 10347)).intValue();
        if (idx < 0) throw new AssertionError("permanent grant not found");
        grants.remove(idx);
        if (((Boolean) hasGrant.invoke(null, policy, 10347)).booleanValue())
            throw new AssertionError("revoked permanent grant must not be active");

        // 5. Pending request allow_always decision & GUI prompt command builder
        Constructor<?> peerCtor = peerType.getDeclaredConstructor(int.class, int.class, int.class);
        peerCtor.setAccessible(true);
        Object peer = peerCtor.newInstance(10347, 10347, 4242);

        Constructor<?> execCtor = execType.getDeclaredConstructor();
        execCtor.setAccessible(true);
        Object request = execCtor.newInstance();
        Field argvField = execType.getDeclaredField("argv");
        argvField.setAccessible(true);
        argvField.set(request, new String[] { "/system/bin/sh", "-c", "chroot /data/kali id" });

        Method create = broker.getDeclaredMethod("createPendingRequest", peerType, execType);
        create.setAccessible(true);
        Method await = broker.getDeclaredMethod("awaitPendingDecision", pendingType);
        await.setAccessible(true);
        Method buildPromptCmd = broker.getDeclaredMethod("buildManagerPromptCommand", pendingType);
        buildPromptCmd.setAccessible(true);
        Method triggerPrompt = broker.getDeclaredMethod("triggerManagerPrompt", pendingType, int.class);
        triggerPrompt.setAccessible(true);

        Field mapField = broker.getDeclaredField("PENDING_REQUESTS");
        mapField.setAccessible(true);
        Map<String, Object> pendingMap = (Map<String, Object>) mapField.get(null);
        pendingMap.clear();

        Object pending = create.invoke(null, peer, request);
        if (pending == null) throw new AssertionError("pending request creation failed");

        // Verify prompt command structure when DISU_PROMPT_CMD is not set
        List<String> cmd = (List<String>) buildPromptCmd.invoke(null, pending);
        {
            if (!"/system/bin/am".equals(cmd.get(0)) || !cmd.contains("com.onnxscibroccoli.disumanager/.SuPromptActivity"))
                throw new AssertionError("unexpected default prompt command: " + cmd);
            if (!cmd.contains("com.onnxscibroccoli.disumanager.ACTION_SU_PROMPT"))
                throw new AssertionError("missing ACTION_SU_PROMPT in prompt command: " + cmd);
            if (!cmd.contains("--user") || !cmd.contains("0") ||
                !cmd.contains("--activity-new-task") ||
                !cmd.contains("--activity-exclude-from-recents"))
                throw new AssertionError("prompt command missing Android user/task flags: " + cmd);
            if (cmd.contains("uid") || cmd.contains("gid") || cmd.contains("pid") ||
                cmd.contains("command"))
                throw new AssertionError("prompt Intent must carry only request ID: " + cmd);
        }

        // Fail-closed: unregistered managerUid (0) must not trigger prompt
        if (((Boolean) triggerPrompt.invoke(null, pending, 0)).booleanValue())
            throw new AssertionError("triggerManagerPrompt must return false when managerUid <= 0");

        // Verify allow_always wakes waiter cleanly
        Field decisionField = pendingType.getDeclaredField("decision");
        decisionField.setAccessible(true);
        Field lockField = broker.getDeclaredField("REQUEST_LOCK");
        lockField.setAccessible(true);
        Object lock = lockField.get(null);

        final String[] observed = new String[1];
        Thread waiter = new Thread(new Runnable() {
            @Override public void run() {
                try { observed[0] = (String) await.invoke(null, pending); }
                catch (Exception e) { throw new RuntimeException(e); }
            }
        }, "policy-prompt-test-waiter");
        waiter.start();
        Thread.sleep(50L);
        synchronized (lock) {
            decisionField.set(pending, "allow_always");
            lock.notifyAll();
        }
        waiter.join(2000L);
        if (waiter.isAlive() || !"allow_always".equals(observed[0]))
            throw new AssertionError("allow_always decision did not wake waiter: " + observed[0]);

        pendingMap.clear();
        System.out.println("DISU_BROKER_POLICY_AND_PROMPT_TEST_PASS");
    }
}
