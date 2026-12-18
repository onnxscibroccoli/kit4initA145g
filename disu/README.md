# DISU — DirtyInit Superuser Interface

DISU is an experimental local superuser broker for the DirtyInit environment. It is not production-ready and must not be placed on a global PATH or used as a general-purpose `su` implementation until the runtime gates below pass.

## Components

- `dirtyinit-sud.c`: AF_UNIX broker, peer credentials, policy checks, audit records, command sessions.
- `disu_shim.c`: client-side `su` argument parser and framed stream client.
- `disu-ctl.c`: local policy/status/audit CLI.
- `disu_proto.h`: version 1 little-endian framing contract.
- `Makefile`: Termux/Android NDK-compatible native build and staging targets.

## Wire contract

Every frame has a 12-byte header:

| Offset | Size | Meaning |
|---:|---:|---|
| 0 | 4 | magic `0x44495355` (little-endian) |
| 4 | 2 | protocol version (1) |
| 6 | 2 | message opcode |
| 8 | 4 | payload length (little-endian; max 1 MiB) |

Opcodes `0x03–0x08` are broker stream/control frames:

- `0x03`: stdin data; a zero-length frame means EOF.
- `0x04`: stdout data.
- `0x05`: stderr data.
- `0x06`: PTY window size (rows, columns, x-pixel, y-pixel; four u16 values).
- `0x07`: forwarded signal (u32 signal number).
- `0x08`: exit status (u32 exit code, u32 terminating signal).

Control opcodes `0x09/0x0A` exchange UTF-8 JSON. Initial control operations are `status`, `grant`, `deny`, `allow_all_cli`, `manager_uid`, `list`, and `log`. The module opcodes `0x0B/0x0C` are reserved only; a privileged module RPC/installer is not implemented.

The companion MainActivity now contains client-side 0x09/0x0A RPC for status, UID grant/revoke, grant listing, and audit tail. It verifies the bundled empty-default `repos.json` digest and inspects a selected ZIP without extracting it: compressed size is limited to 32 MiB, expanded content to 128 MiB, entry count to 4096, paths are checked for traversal, `module.prop` is limited to 64 KiB, and the archive SHA-256 is displayed. The manager's module lifecycle controls remain disabled: no privileged ZIP import/install, enable/disable/remove, or module RPC backend is implemented.

The EXEC request is a binary payload containing flags, target UID, argc, initial terminal geometry, then length-prefixed argv strings. No caller-supplied UID field is trusted: the broker obtains the peer UID/PID/GID from `SO_PEERCRED` on every accepted connection.

## Policy and audit design

- Initial policy denies command execution.
- A grant is UID-scoped and expires by wall-clock TTL.
- `allow_all_cli --confirm I_ACCEPT_ROOT_RISK` is explicit opt-in, disabled by default, and limited to the configured admin UID. It must never mean all Android application UIDs.
- The policy file is written to a temporary sibling, fsynced, and renamed atomically.
- Audit records are append-only JSONL and intended to be root-owned, mode 0600.
- Socket mode is 0666 to permit local clients to connect; this is not authorization. `SO_PEERCRED` plus the default-deny policy are mandatory.

CLI examples (only once the broker has passed the runtime gate):

```sh
disu-ctl status
disu-ctl grant --uid 10347 --ttl 300
disu-ctl deny --uid 10347
disu-ctl list
disu-ctl log --tail 50
disu-ctl allow-all-cli --confirm I_ACCEPT_ROOT_RISK
su -v
su -c 'id'
```

`-mm/-M` and `-p/-m` are parsed by the shim but are not implemented by this protocol version; the broker source is intended to reject unsupported namespace flags with `EOPNOTSUPP (95)`. This response has not been verified against a live broker. Do not rely on these options until a versioned contract implements and verifies their exact semantics.

## Build and stage

On the A14 Termux environment:

```sh
cd "$HOME/kit4initA145g/disu"
make clean
make CC=clang
```

The current staged files are under `/data/local/tmp/disu/bin` (`dirtyinit-sud`, `su`, `disu-ctl`). No shell/PATH hook was changed. Do not add the directory to PATH until the broker is confirmed running and all tests pass.

## Current execution status — 2026-12-17

The native broker, shim, and control CLI compile on the SM-A146U with:

```sh
clang -O2 -Wall -Wextra -Werror -std=c11
```

Device observations:
- `dexec -d toolbox /system/bin/id` launches as UID 0, `u:r:toolbox:s0`, and exits 0.
- Executing the custom `dirtyinit-sud` ELF through DEXEC in both foreground and `--daemon` modes ends with **SIGKILL (reported exit 137)**.
- A DEXEC system shell that attempts to launch the staged custom `su` or broker ELF also ends with SIGKILL (137).
- `getenforce` reports `Permissive`. The staged binary file label is `u:object_r:shell_data_file:s0`. The captured AVC log did not identify a matching denial for `dirtyinit-sud`; no syscall errno is established for the SIGKILL.
- `/data/local/tmp/disu/su.sock` and the broker PID file are absent. No daemon process remains.
- `su -v` and `su --help` exit 0 in Termux. Broker-dependent requests fail at connect with **ENOENT (2)**; `su -c` returns 125 because no broker endpoint exists.
- The DEXEC wrapper's earlier stdin/stdout/stderr tests remain failed. The standalone broker implementation has not yet passed those tests because the kernel/relay execution path kills its ELF before it binds the socket.

The directory `/data/local/tmp/disu` is root-owned mode 0711; its `bin` directory and staged executables are root-owned, mode 0755. No socket, pidfile, root daemon, module, PATH hook, or init change is active.

## Verification gate

| Gate | Status | Evidence |
|---|---|---|
| Phase 1 framing/credential skeleton | Prior implementation only | Existing Phase 1 test notes |
| Phase 2 compile | PASS | A14 clang build with `-Wall -Wextra -Werror` |
| Phase 2 broker launch / socket | BLOCKED | Custom ELF killed by signal 9; socket absent |
| Phase 2 stdin/stdout/stderr, PTY, signals, disconnect | NOT VERIFIED | Requires running broker |
| Phase 3 `su` parsing | PARTIAL | `-v` and `--help` pass; no broker execution |
| Phase 4 staging | PARTIAL | Files staged in dedicated directory; no PATH or shell bootstrap |
| Phase 5 policy/ctl | SOURCE + BUILD ONLY | No live RPC; no deny/grant behavior verified |
| Phase 6 Manager | PARTIAL SOURCE | 0x09/0x0A client UI + ZIP inspection/hash; no APK install/runtime test and module lifecycle disabled |
| CI artifact integrity | Workflow configured | Must be verified for the commit that includes this source |

No production authorization has been granted. Do not enable or install this broker until the runtime gate passes and the Manager's package UID is verified and explicitly registered.


## Runtime differential update — 2026-12-18

The original `~/dirtyinit` binary is stale for DEXEC and segfaults (139) after its transition banner. Use the existing `~/dirtyinit-stable-v2` executable: its toolbox `/system/bin/id` launch passed with exit 0, and an explicit child `exit 23` was propagated as 23.

The broker launch failure was isolated beyond linker flags. Default clang dynamic, explicit PIE dynamic, and a static no-interpreter AArch64 probe were each killed with signal 9 (137), while system-labelled `/system/bin/toybox true` passed. This rules out PIE or Bionic dynamic-linker startup as the sole cause; the precise kernel enforcement source remains unproven. The current logcat query showed no matching AVC, and `dmesg` itself is blocked by the caller's seccomp filter.

After cleanup, `dirtyinit-sud.pid`, `su.sock`, `policy.json`, and `audit.log` are absent. No broker process remains. The shim help/version checks pass, but broker-dependent operations are still blocked by socket `ENOENT (2)`. No protocol stream, policy RPC, Manager live RPC, module lifecycle, or Gate 2 result is claimed as passed.

Full command output, ELF matrix, file labels, hashes, and exact residual status: [runtime-matrix-20261218.md](runtime-matrix-20261218.md). The CI workflow `.github/workflows/disu-native.yml` now builds API-35 AArch64 ELF artifacts and the Manager APK with commit-bound checksums; CI completion is pending.
