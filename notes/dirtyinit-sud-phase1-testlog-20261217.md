# DISU Phase 1 on-device test log — 2026-12-17

Device: Galaxy A14 5G SM-A146U; Termux Android 15.
Compiler: clang 21.1.8.

## Build

Command:
`clang -std=c11 -Wall -Wextra -Werror -O2 dirtyinit-sud.c -o dirtyinit-sud`

Result: PASS.

Final staging binary SHA-256:
`bfa7d48c571199b49a735c749798386531dd8785332e494419c3ee3783dbe23c`

## Socket and framing

Staging socket was under the Termux home directory, not the production /dev/socket path:
`$HOME/disu/phase1.sock`

The daemon:
- bound AF_UNIX/SOCK_STREAM;
- set socket mode 0666;
- authenticated kernel peer credentials with SO_PEERCRED;
- recorded UID 10347, GID 10347, PID 30817 for the test client;
- wrote audit log mode 0600;
- removed the socket on SIGTERM.

Tests:
- valid DISU EXEC_REQ frame: framed EXEC_ACK returned with EOPNOTSUPP (95), as designed;
- invalid magic: rejected;
- invalid version: rejected;
- payload length 65537: rejected;
- unknown opcode 0x7f: rejected;
- audit entries included kernel UID/GID/PID and result codes.

Final result: `PHASE1_FINAL_GATE_PASS`.

## DEXEC v2 read-only compatibility tests

Current device execution path was retested after the earlier historical exit-139 investigation:

- `dirtyinit-stable-v2 dexec -d toolbox /system/bin/toybox id`: child exit 0.
- `dexec-safe.sh --domain toolbox -- /system/bin/sh -c 'exit 23'`: wrapper returned 23 and logged VERIFIED child_exit=23, attempt=1.
- spaced argument test (`arg with spaces`): wrapper returned 0.
- a separate `/system/bin/id` invocation returned child exit 0.

This supersedes the earlier statement that every current invocation still fails with 139. The historical failure-investigation note remains as a record of earlier observations.

## Phase 2 blocker: DEXEC transport contract

The current DEXEC source at local `DirtyInit-source/native/dirtyinit.c` constructs the child execve request with:
- argv pointer array;
- `envp = NULL`;
- no explicit stdin/stdout/stderr descriptor transfer.

The implementation waits for child completion and captures selected logcat lines, but does not implement the proposed DISU stream multiplexing or SCM_RIGHTS descriptor relay. The existing safe wrapper only preserves the relay client's exit result; it is not an interactive su transport.

Therefore Phase 2's required stdin/stdout/stderr + environment + cwd contract is NOT passed. Do not claim a complete su bridge. Do not add a daemon command-execution path until the relay transport is extended and independently tested.

## Security decisions

- No production socket was created.
- No su shim was installed or added to PATH.
- No bind mounts or namespace changes were made.
- No module installation or companion APK was built.
- The requested global fail-open policy (auto-root any caller) is not enabled. A world-accessible root broker must not grant arbitrary command execution by default. The future policy should default-deny and require explicit UID/package authorization, with TTL as an optional bounded grant.
- No DNS/TLS files, hosts file, or Private DNS settings were touched.
