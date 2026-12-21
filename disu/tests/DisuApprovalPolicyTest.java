package org.onnxscibroccoli.disu;

import java.io.File;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.List;

/** Host regression for decision validation and unified permanent/timed policy storage. */
public final class DisuApprovalPolicyTest {
    private static int checks;
    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) throw new AssertionError(what);
    }

    @SuppressWarnings("unchecked")
    public static void main(String[] args) throws Exception {
        DisuApprovalPolicy.Outcome o;
        o = DisuApprovalPolicy.evaluate("allow_once", -1L, null);
        check(o.kind == DisuApprovalPolicy.Kind.ALLOW_ONCE && o.executes() && !o.createsGrant(),
            "allow_once is request-scoped");
        o = DisuApprovalPolicy.evaluate("deny", -1L, null);
        check(o.kind == DisuApprovalPolicy.Kind.DENY && !o.executes(), "deny");
        o = DisuApprovalPolicy.evaluate("grant", 3600L, null);
        check(o.kind == DisuApprovalPolicy.Kind.BOUNDED_GRANT && o.ttlSeconds == 3600L,
            "bounded grant");
        check(!DisuApprovalPolicy.evaluate("grant", 59L, null).valid(), "short TTL rejected");
        check(!DisuApprovalPolicy.evaluate("grant", 31536001L, null).valid(), "long TTL rejected");
        check(!DisuApprovalPolicy.evaluate("grant", -1L, null).valid(), "missing TTL rejected");
        o = DisuApprovalPolicy.evaluate("allow_always", -1L,
            DisuApprovalPolicy.PERSISTENT_CONFIRMATION);
        check(o.kind == DisuApprovalPolicy.Kind.PERSISTENT_GRANT && o.createsGrant(),
            "allow_always requires explicit confirmation");
        check(!DisuApprovalPolicy.evaluate("allow_always", -1L, null).valid(),
            "persistent approval without confirmation rejected");
        check(!DisuApprovalPolicy.evaluate("allow_always", -1L, "wrong").valid(),
            "persistent approval wrong confirmation rejected");
        check(!DisuApprovalPolicy.evaluate(null, -1L, null).valid(), "missing decision rejected");
        check(!DisuApprovalPolicy.evaluate("ALLOW_ONCE", -1L, null).valid(), "case variant rejected");

        String base = System.getenv("DISU_BASE");
        check(base != null && !base.isEmpty(), "DISU_BASE must point to test temp directory");
        File dir = new File(base);
        check((dir.isDirectory() || dir.mkdirs()), "test policy directory available");

        Class<?> broker = DisuBroker.class;
        Class<?> policyType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$Policy");
        Class<?> grantType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$Grant");
        Constructor<?> policyCtor = policyType.getDeclaredConstructor();
        policyCtor.setAccessible(true);
        Constructor<?> grantCtor = grantType.getDeclaredConstructor(int.class, long.class);
        grantCtor.setAccessible(true);

        Object policy = policyCtor.newInstance();
        Field admin = policyType.getDeclaredField("adminUid");
        Field manager = policyType.getDeclaredField("managerUid");
        Field allowAll = policyType.getDeclaredField("allowAllCli");
        Field grantsField = policyType.getDeclaredField("grants");
        admin.setAccessible(true);
        manager.setAccessible(true);
        allowAll.setAccessible(true);
        grantsField.setAccessible(true);
        admin.setInt(policy, 10347);
        manager.setInt(policy, 10411);
        allowAll.setBoolean(policy, false);
        List<Object> grants = (List<Object>) grantsField.get(policy);

        long now = System.currentTimeMillis() / 1000L;
        grants.add(grantCtor.newInstance(12001, 0L));
        grants.add(grantCtor.newInstance(12002, now + 3600L));
        grants.add(grantCtor.newInstance(12003, 1L));

        Method hasGrant = broker.getDeclaredMethod("hasGrant", policyType, int.class);
        hasGrant.setAccessible(true);
        Method prune = broker.getDeclaredMethod("pruneExpiredGrants", policyType);
        prune.setAccessible(true);
        check((Boolean) hasGrant.invoke(null, policy, 12001), "permanent grant authorizes");
        check((Boolean) hasGrant.invoke(null, policy, 12002), "future timed grant authorizes");
        check(!(Boolean) hasGrant.invoke(null, policy, 12003), "expired grant denies");
        check(((Integer) prune.invoke(null, policy)) == 1, "expired grant pruned");
        check((Boolean) hasGrant.invoke(null, policy, 12001), "permanent grant survives pruning");

        Method save = broker.getDeclaredMethod("savePolicyLocked", policyType);
        save.setAccessible(true);
        save.invoke(null, policy);
        File policyFile = new File(dir, "policy.json");
        check(policyFile.isFile(), "policy.json atomically written");
        String json = new String(Files.readAllBytes(policyFile.toPath()), StandardCharsets.UTF_8);
        check(json.contains("\"uid\":12001,\"expires_at\":0"),
            "permanent grant serialized in policy.json as expires_at=0");
        check(!new File(dir, "persistent-grants.json").exists(),
            "no competing persistent grant sidecar is created");

        Method load = broker.getDeclaredMethod("loadPolicy", int.class);
        load.setAccessible(true);
        Object reloaded = load.invoke(null, 10347);
        check((Boolean) hasGrant.invoke(null, reloaded, 12001),
            "permanent grant survives policy reload and broker restart model");
        check((Boolean) hasGrant.invoke(null, reloaded, 12002), "timed grant survives policy reload");

        List<Object> reloadedGrants = (List<Object>) grantsField.get(reloaded);
        Field uidField = grantType.getDeclaredField("uid");
        uidField.setAccessible(true);
        reloadedGrants.removeIf(item -> {
            try { return uidField.getInt(item) == 12001; }
            catch (Exception e) { throw new RuntimeException(e); }
        });
        save.invoke(null, reloaded);
        Object revoked = load.invoke(null, 10347);
        check(!(Boolean) hasGrant.invoke(null, revoked, 12001),
            "removing UID from policy revokes permanent grant");
        System.out.println("DISU_APPROVAL_POLICY_TEST_PASS checks=" + checks);
    }
}
