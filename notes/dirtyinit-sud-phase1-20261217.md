# DirtyInit Superuser Broker — Phase 0/1 complete, Phase 2 blocked

Date: 2026-12-17
Branch: `feat/dirtyinit-sud-shim`
Base commit: `0f4b387dad912a508ec2509baddbe4c9a8749c5d`

## Phase 0 — repository/source audit

- Created the requested feature branch from main.
- The repository does not contain `native/dirtyinit.c`; the DEXEC stability patch is tracked at `patches/dirtyinit-dexec-stability-20261217.patch`.
- The local Termux source tree exists at `$HOME/DirtyInit-source/native/dirtyinit.c`, HEAD `0b00e38ae18842910a79c4156ee9bda07b8abaf5`, with the previously applied local DEXEC stability modifications and pre-patch snapshot.
- The earlier failure note documented 139 exits. Current stable-v2 tests now pass; see test log.

## Phase 1 — protocol and echo daemon

Files:
- `disu/disu_proto.h`
- `disu/dirtyinit-sud.c`
- `disu/README.md`

Implementation:
- Explicit little-endian 12-byte frame header, version 1, max payload 65536.
- AF_UNIX/SOCK_STREAM.
- Kernel SO_PEERCRED UID/GID/PID authentication.
- Strict magic, version, payload-size, and opcode validation.
- Append-only JSONL audit log.
- Audit file mode 0600.
- Socket mode 0666 for staging protocol compatibility.
- No shell, execve, DEXEC, module, or privileged action is reachable from the daemon.
- All recognized opcodes return EOPNOTSUPP in this phase.

On-device gate passed with clang 21.1.8 and `-Wall -Wextra -Werror`. See `notes/dirtyinit-sud-phase1-testlog-20261217.md`.

## DEXEC v2 revalidation

Current read-only probes passed:
- toolbox toybox id -> child exit 0;
- safe wrapper shell exit 23 -> wrapper returned 23;
- spaced argument -> wrapper returned 0.

The earlier 139 investigation is retained as historical evidence, not treated as current status.

## Phase 2 — blocked on transport mismatch

The current DEXEC execve request sets `envp=NULL` and does not transfer stdin/stdout/stderr descriptors. The current implementation does not expose the framed bidirectional pipe/SCM_RIGHTS interface required by this blueprint.

The safe wrapper preserves argv and exit status; it does not provide interactive PTY, stdin forwarding, output multiplexing, environment propagation, or cwd restoration.

Phase 2 cannot pass until that contract is implemented and tested. No attempt was made to fake stream support by claiming the DEXEC banner or status output is child stdout.

## Safety / preservation

- No production su binary path shadowing.
- No system bind mount or mount namespace propagation.
- No PATH hook in `~/init`.
- No production daemon start or root command broker.
- No module installation.
- No manager APK.
- No DNS/TLS, hosts, or Private DNS modifications.
- Global fail-open root access is not enabled. A root daemon exposed to all local UIDs must default-deny and grant only explicit, revocable caller permissions; TTL grants may be used after authorization.

## Next gate

Extend DEXEC transport with a bounded, authenticated bidirectional channel for stdin/stdout/stderr and explicit environment/cwd policy, preserving SELinux exec-context readback and zero post-start retries. Then rerun exit 0, exit 23, spaced argv, stream round-trip, signal forwarding, timeout, disconnect teardown, and credential authorization tests. Do not proceed to PATH hooking or the APK until Phase 2 passes.
