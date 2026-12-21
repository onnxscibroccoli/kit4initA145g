package org.onnxscibroccoli.disu;

/**
 * Pure decision validation for interactive DISU approvals.
 * Persistent grants are stored as expires_at=0 in the authoritative policy.json.
 * DisuBroker performs authorization and atomic persistence after SO_PEERCRED checks.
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
            this.kind = kind; this.ttlSeconds = ttlSeconds; this.error = error;
        }
        boolean valid() { return kind != Kind.INVALID; }
        boolean executes() {
            return kind == Kind.ALLOW_ONCE || kind == Kind.BOUNDED_GRANT ||
                kind == Kind.PERSISTENT_GRANT;
        }
        boolean createsGrant() {
            return kind == Kind.BOUNDED_GRANT || kind == Kind.PERSISTENT_GRANT;
        }
    }

    private DisuApprovalPolicy() {}

    static Outcome evaluate(String decision, long ttlSeconds, String confirm) {
        if (decision == null) return invalid("missing decision");
        if (DECISION_ALLOW_ONCE.equals(decision))
            return new Outcome(Kind.ALLOW_ONCE, 0L, null);
        if (DECISION_DENY.equals(decision))
            return new Outcome(Kind.DENY, 0L, null);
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
}
