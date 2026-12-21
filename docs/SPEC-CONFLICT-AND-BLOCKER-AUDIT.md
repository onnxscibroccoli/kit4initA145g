# Conflict Audit — Superseded by the Unified RC1 Specification

This file is retained as a historical branch-reconciliation record. The normative design and current acceptance procedure are in:

    docs/BLOCKER-RESOLUTION-IMPLEMENTATION.md

The integration branch feat/disu-kali-production-rc1 reconciles:
- feat/agentic-blocker-resolution at 644973436f9f01a8d7d0b42830d6047aab77feb6
- feat/kali-root-gui-prompt-spec-resolution at f25bd57ccc4695f82c6fd239778e8f37b5d605b6

The previous conflict between a boot-scoped persistent-grants.json sidecar and policy.json permanent grants is resolved in favor of the single root-owned policy.json: expires_at=0 means persistent until revoked. The old boot-scoped sidecar is not an active authorization source.

Only the opaque pending request ID is passed to SuPromptActivity. The Activity obtains peer UID/GID/PID/command through the broker and maps the verified peer UID to package names through PackageManager. Caller-supplied package strings are not authoritative.

The single NetHunter interface is scripts/kit-nethunter with --mode root for DISU-authorized chroot and --mode proot for guest UID 0 emulation plus the DISU host-root bridge. The two modes are not equivalent.

The updated init stages hash-verified broker JAR/JNI/control artifacts through the manually initialized DirtyInit relay and calls the safe broker-start helper after DNS verification. A healthy broker is not restarted. Missing artifacts cause a visible skip; stale sockets and orphan processes fail closed.

Current evidence labels and the complete SM-A146U acceptance runbook are maintained only in docs/BLOCKER-RESOLUTION-IMPLEMENTATION.md. Android 15 / One UI prompt visibility and live Kali root/capability/mount tests remain NOT_PROVEN until device acceptance is recorded.
