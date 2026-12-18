# DirtyInit Superuser Broker — Phase 0/1 checkpoint

Date: 2026-12-17
Branch: feat/dirtyinit-sud-shim
Base: main @ 0f4b387dad912a508ec2509baddbe4c9a8749c5d

## Audit findings

- The requested feature branch did not exist; it has now been created from main.
- The repository does not contain `native/dirtyinit.c`. The prior DEXEC patch is present at `patches/dirtyinit-dexec-stability-20261217.patch`.
- The source-level investigation note is present at `notes/dexec-failure-investigation-20261217.md`.
- That investigation records repeated exit 139 failures in several earlier DEXEC invocations. It explicitly states that transition banners were not proof of child execution and that no matching tombstone/root cause was identified.
- The prior DEXEC stability report and patch are retained unchanged.
- RDC localhost device was online at audit time. Remote shell inventory calls were still pending when this checkpoint was prepared.

## Phase 1 implementation

Added:
- `disu/disu_proto.h`: explicit little-endian 12-byte DISU frame header, protocol version 1, max payload 65536, opcodes 0x01–0x0A.
- `disu/dirtyinit-sud.c`: staging Unix stream daemon, obtains peer identity from kernel `SO_PEERCRED`, validates magic/version/payload bounds, writes append-only JSONL audit records, and returns a framed ACK.

Security boundary for this gate:
- The daemon is an echo/credential-validation service only.
- It does not invoke dirtyinit, DEXEC, shell commands, or execute user payloads.
- An EXEC_REQ returns EOPNOTSUPP.
- The requested 0666 socket is used only for protocol testing; peer credentials are always recorded.
- No fail-open authorization or root command execution is enabled in this phase.

## Required gates not yet passed

1. Android compile with `-Wall -Wextra -Werror`.
2. Host/client test of valid and malformed frames.
3. Verify actual SO_PEERCRED uid/pid from two distinct callers.
4. Verify oversized payload and bad magic/version fail closed.
5. Phase 2 bridge is blocked until the device's current DEXEC v2 behavior is revalidated. The earlier failure investigation contradicts any assumption that a transition banner proves successful execution.

## Deferred

No su PATH hook, bind mount, zygote namespace mutation, module installer, fail-open root policy, or Companion APK has been installed or enabled. No DNS/TLS files or existing DirtyInit binaries were modified.
