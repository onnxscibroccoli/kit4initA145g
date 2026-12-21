package org.onnxscibroccoli.disu;

/**
 * Pure decision model for interactive superuser approval prompts.
 *
 * THEORIZED / NOT YET DEVICE-VERIFIED (feat/agentic-blocker-resolution).
 *
 * This class performs no I/O, no policy writes and no process execution. It only
 * validates a Manager decision for a pending request and describes the resulting
 * grant kind. DisuBroker remains the sole authority that applies the result, and
 * only after SO_PEERCRED has established that the deciding peer is the registered
 * Manager, the admin UID or root.
 *
 * Fail-closed rules implemented here:
 *  - unknown, null or malformed decisions are DENY;
 *  - a persistent "allow always" grant requires the explicit confirmation token
 *    {@link #PERSISTENT_CONFIRMATION}; without it the decision is rejected and no
 *    grant is created;
 *  - a persistent grant is scoped to one boot: it is recorded against the boot ID
 *    observed when it was created and stops authorizing once the boot ID changes
 *    or cannot be read;
 *  - bounded grants keep the existing 60..31536000 second TTL window.
 */
final class DisuApprovalPolicy {
    static final String DECISION_ALLOW_ONCE = "allow_once";
    static final String DECISION_GRANT = "grant";
    static final String DECISION_ALLOW_ALWAYS = "allow_always";
    static final String DECISION_DENY = "deny";
    static final String PERSISTENT_CONFIRMATION = "I_ACCEPT_PERSISTENT_ROOT_RISK";
    static final long MIN_BOUNDED_TTL = 60L;
    static final long MAX_BOUNDED_TTL = 31536000L;

    enum Kind { ALLOW_ONCE, BOUNDED_GRANT, PERSISTENT_GRANT, DENY, INVALID }

    static final class Outcome {
        final Kind kind;
        final long ttlSeconds;
        final String error;

        Outcome(Kind kind, long ttlSeconds, String error) {
            this.kind = kind;
            this.ttlSeconds = ttlSeconds;
            this.error = error;
        }

        boolean valid() { return kind != Kind.INVALID; }
        boolean executes() { return kind == Kind.ALLOW_ONCE || kind == Kind.BOUNDED_GRANT || kind == Kind.PERSISTENT_GRANT; }
        boolean createsGrant() { return kind == Kind.BOUNDED_GRANT || kind == Kind.PERSISTENT_GRANT; }
    }

    private DisuApprovalPolicy() {}

    /**
     * @param decision   decision string from the authenticated control RPC
     * @param ttlSeconds requested TTL for a bounded grant (ignored otherwise)
     * @param confirm    confirmation token supplied for allow_always
     */
    static Outcome evaluate(String decision, long ttlSeconds, String confirm) {
        if (decision == null) return invalid("missing decision");
        if (DECISION_ALLOW_ONCE.equals(decision)) return new Outcome(Kind.ALLOW_ONCE, 0L, null);
        if (DECISION_DENY.equals(decision)) return new Outcome(Kind.DENY, 0L, null);
        if (DECISION_GRANT.equals(decision)) {
            if (ttlSeconds < MIN_BOUNDED_TTL || ttlSeconds > MAX_BOUNDED_TTL)
                return invalid("grant ttl must be 60..31536000 seconds");
            return new Outcome(Kind.BOUNDED_GRANT, ttlSeconds, null);
        }
        if (DECISION_ALLOW_ALWAYS.equals(decision)) {
            if (!PERSISTENT_CONFIRMATION.equals(confirm))
                return invalid("allow_always requires confirm=" + PERSISTENT_CONFIRMATION);
            return new Outcome(Kind.PERSISTENT_GRANT, 0L, null);
        }
        return invalid("decision must be allow_once, grant, allow_always, or deny");
    }

    private static Outcome invalid(String error) {
        return new Outcome(Kind.INVALID, 0L, error);
    }

    /** Accepts only a canonical lowercase UUID boot ID; anything else is unusable. */
    static boolean validBootId(String bootId) {
        return bootId != null && bootId.matches("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}");
    }

    /**
     * Returns true when a stored persistent grant may authorize execution now.
     * A persistent grant is active only while the recorded boot ID equals the
     * current boot ID and both are valid. Unreadable boot IDs fail closed.
     */
    static boolean persistentGrantActive(String recordedBootId, String currentBootId) {
        return validBootId(recordedBootId) && validBootId(currentBootId)
            && recordedBootId.equals(currentBootId);
    }
}
