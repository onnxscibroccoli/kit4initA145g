package org.onnxscibroccoli.disu;

import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.List;

/**
 * Host-side regression for interactive approval decisions and boot-scoped
 * persistent grants. THEORIZED / NOT YET DEVICE-VERIFIED.
 */
public final class DisuApprovalPolicyTest {
    private static int checks;

    private static void check(boolean ok, String what) {
        checks++;
        if (!ok) throw new AssertionError(what);
    }

    public static void main(String[] args) throws Exception {
        // Pure decision model.
        DisuApprovalPolicy.Outcome o;
        o = DisuApprovalPolicy.evaluate("allow_once", -1, null);
        check(o.kind == DisuApprovalPolicy.Kind.ALLOW_ONCE && o.executes() && !o.createsGrant(), "allow_once");
        o = DisuApprovalPolicy.evaluate("deny", -1, null);
        check(o.kind == DisuApprovalPolicy.Kind.DENY && !o.executes(), "deny");
        o = DisuApprovalPolicy.evaluate("grant", 3600, null);
        check(o.kind == DisuApprovalPolicy.Kind.BOUNDED_GRANT && o.ttlSeconds == 3600, "bounded grant");
        check(!DisuApprovalPolicy.evaluate("grant", 59, null).valid(), "bounded grant below 60 rejected");
        check(!DisuApprovalPolicy.evaluate("grant", 31536001L, null).valid(), "bounded grant above max rejected");
        check(!DisuApprovalPolicy.evaluate("grant", -1, null).valid(), "bounded grant missing ttl rejected");
        o = DisuApprovalPolicy.evaluate("allow_always", -1, "I_ACCEPT_PERSISTENT_ROOT_RISK");
        check(o.kind == DisuApprovalPolicy.Kind.PERSISTENT_GRANT && o.createsGrant(), "persistent grant with confirmation");
        check(!DisuApprovalPolicy.evaluate("allow_always", -1, null).valid(), "persistent grant without confirmation rejected");
        check(!DisuApprovalPolicy.evaluate("allow_always", -1, "yes").valid(), "persistent grant wrong confirmation rejected");
        check(!DisuApprovalPolicy.evaluate(null, -1, null).valid(), "null decision rejected");
        check(!DisuApprovalPolicy.evaluate("ALLOW_ONCE", -1, null).valid(), "case variant rejected");
        check(!DisuApprovalPolicy.evaluate("allow_all", -1, null).valid(), "unknown decision rejected");

        String bootA = "0123abcd-4567-89ef-0123-456789abcdef";
        String bootB = "fedcba98-7654-3210-fedc-ba9876543210";
        check(DisuApprovalPolicy.persistentGrantActive(bootA, bootA), "same boot active");
        check(!DisuApprovalPolicy.persistentGrantActive(bootA, bootB), "different boot inactive");
        check(!DisuApprovalPolicy.persistentGrantActive(bootA, null), "unreadable current boot fails closed");
        check(!DisuApprovalPolicy.persistentGrantActive(null, bootA), "missing recorded boot fails closed");
        check(!DisuApprovalPolicy.persistentGrantActive("", ""), "empty boot ids fail closed");
        check(!DisuApprovalPolicy.validBootId("0123ABCD-4567-89ef-0123-456789abcdef"), "uppercase boot id rejected");

        // Broker sidecar round-trip on the host (android.system.Os unavailable:
        // the broker's owner/mode check cannot run here, so this covers parsing,
        // boot scoping and revocation logic only).
        String base = System.getenv("DISU_BASE");
        check(base != null && base.length() > 0, "DISU_BASE must point at a temp directory");
        Class<?> broker = DisuBroker.class;
        Class<?> policyType = Class.forName("org.onnxscibroccoli.disu.DisuBroker$Policy");
        Constructor<?> pc = policyType.getDeclaredConstructor();
        pc.setAccessible(true);

        Method bootId = broker.getDeclaredMethod("currentBootId");
        bootId.setAccessible(true);
        String boot = (String) bootId.invoke(null);

        Method put = broker.getDeclaredMethod("putPersistentGrantLocked", int.class);
        put.setAccessible(true);
        Method remove = broker.getDeclaredMethod("removePersistentGrantLocked", int.class);
        remove.setAccessible(true);
        Method loadPersistent = broker.getDeclaredMethod("loadPersistentGrantsLocked");
        loadPersistent.setAccessible(true);
        final Class<?> policyTypeF = policyType;
        final Constructor<?> pcF = pc;
        Method hasGrant = broker.getDeclaredMethod("hasGrant", policyType, int.class);
        hasGrant.setAccessible(true);

        File sidecar = new File(base, "persistent-grants.json");
        if (boot == null) {
            boolean refused = false;
            try { put.invoke(null, 12345); } catch (Exception e) { refused = true; }
            check(refused, "persistent grant refused when boot id unreadable");
        } else {
            put.invoke(null, 12345);
            check(sidecar.isFile(), "sidecar written");
            String json = new String(Files.readAllBytes(sidecar.toPath()), StandardCharsets.UTF_8);
            check(json.contains("\"persistent_grants\"") && json.contains("\"uid\":12345")
                && json.contains(boot), "sidecar content: " + json);

            Object policy = loadWithPersistent(broker, policyTypeF, pcF, loadPersistent);
            check((Boolean) hasGrant.invoke(null, policy, 12345), "persistent grant authorizes same boot");
            check(!(Boolean) hasGrant.invoke(null, policy, 12346), "other uid not authorized");

            // Simulate reboot: rewrite sidecar with a different boot id.
            String other = boot.equals(bootA) ? bootB : bootA;
            write(sidecar, "{\"version\":1,\"scope\":\"until_reboot_or_revoke\",\"persistent_grants\":[{\"uid\":12345,\"boot_id\":\"" + other + "\",\"created_at\":1}]}\n");
            policy = loadWithPersistent(broker, policyTypeF, pcF, loadPersistent);
            check(!(Boolean) hasGrant.invoke(null, policy, 12345), "persistent grant inactive after boot change");

            // Malformed sidecar fails closed.
            write(sidecar, "{\"persistent_grants\":[{\"uid\":");
            policy = loadWithPersistent(broker, policyTypeF, pcF, loadPersistent);
            check(!(Boolean) hasGrant.invoke(null, policy, 12345), "malformed sidecar fails closed");

            // Revocation removes the entry.
            put.invoke(null, 12345);
            check((Boolean) remove.invoke(null, 12345), "revoke removes persistent grant");
            policy = loadWithPersistent(broker, policyTypeF, pcF, loadPersistent);
            check(!(Boolean) hasGrant.invoke(null, policy, 12345), "revoked persistent grant no longer authorizes");
            check(!(Boolean) remove.invoke(null, 12345), "second revoke reports nothing removed");
        }

        // Existing policy.json format is unchanged by the sidecar.
        File policyFile = new File(base, "policy.json");
        if (policyFile.isFile()) {
            String p = new String(Files.readAllBytes(policyFile.toPath()), StandardCharsets.UTF_8);
            check(!p.contains("persistent"), "policy.json format unchanged");
        }
        System.out.println("DISU_APPROVAL_POLICY_TEST_PASS checks=" + checks);
    }

    private static Object loadWithPersistent(Class<?> broker, Class<?> policyType,
            Constructor<?> pc, Method loadPersistent) throws Exception {
        Object pol = pc.newInstance();
        Field pf = policyType.getDeclaredField("persistent");
        pf.setAccessible(true);
        @SuppressWarnings("unchecked") List<Object> dst = (List<Object>) pf.get(pol);
        dst.addAll((List<?>) loadPersistent.invoke(null));
        return pol;
    }

    private static void write(File f, String s) throws Exception {
        FileOutputStream out = new FileOutputStream(f, false);
        try { out.write(s.getBytes(StandardCharsets.UTF_8)); } finally { out.close(); }
    }
}
