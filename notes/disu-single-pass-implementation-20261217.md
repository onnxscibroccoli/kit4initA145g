# DISU single-pass implementation run — 2026-12-17

## Repository baseline

- Repository: `onnxscibroccoli/kit4initA145g`
- Branch: `feat/dirtyinit-sud-shim`
- Branch HEAD observed before edits: `1e9a7f13b27aabca23b42532805d1623b57ec008`
- Parent/base: `9b3d7033e8ef8db8f128183f07489252c2375ff1`
- The HEAD already contained the commit-bound Manager build workflow. Work continued from HEAD; no reset or force-push was performed.

## Device and preservation

- Device: Samsung Galaxy A14 5G, model SM-A146U, Android 15, SDK 35.
- Kernel: `6.6.127-android15-8-abA146USQUKEZJ3-4k`.
- Termux peer: UID/GID 10347; SELinux context `u:r:untrusted_app_27:s0:c91,c257,c512,c768`.
- DEXEC toolbox identity probe: UID 0, context `u:r:toolbox:s0`, process exit 0.
- `~/dirtyinit`, `~/dirtyinit-stable-v2`, `~/dexec-safe.sh`, `~/init`, DNS/TLS, hosts, OverlayFS, and backing partitions were not modified.
- No PATH hook, shell init hook, or manager package UID registration was installed.
- No daemon or socket was left running.

## Implemented source in this working tree

- Reworked `disu/dirtyinit-sud.c` to include SO_PEERCRED authentication, default-deny UID policy with TTL, atomic policy replacement, append-only JSONL audit, process pipes, PTY allocation/resize, signal forwarding, disconnect teardown, and the 0x09/0x0A control requests.
- Expanded `disu/disu_proto.h` with binary EXEC framing and 0x03–0x0C opcodes.
- Added `disu/disu_shim.c` with the requested option parser, framed stream client, PTY detection, SIGWINCH and signal forwarding.
- Reworked `disu/disu-ctl.c` for status/grant/deny/allow-all-cli/manager UID/list/audit-tail RPC.
- Added `disu/Makefile`.
- Updated `disu/README.md` with the contract and unverified/blocked status.

The companion MainActivity was subsequently wired in source to client-side 0x09/0x0A status, grant/revoke, grant-list, and audit-tail RPC. It verifies the bundled empty-default `repos.json` SHA-256 and can inspect a selected module ZIP for bounded size, safe paths, root `module.prop`, and archive SHA-256. It does not install modules; enable/disable/remove and the privileged module RPC backend remain disabled. The APK has not yet been rebuilt or runtime-tested after this UI change. Opcodes 0x0B/0x0C remain reserved only.

## Build and CLI tests

On-device command:

```sh
cd "$HOME/kit4initA145g/disu"
make clean
make CC=clang
```

Observed build:
- `dirtyinit-sud.c`: compiled successfully.
- `disu_shim.c`: compiled successfully.
- `disu-ctl.c`: compiled successfully.
- Flags: `-O2 -Wall -Wextra -Werror -std=c11`.
- `git diff --check`: exit 0.

Client checks executed in Termux:
| Command | Exit | Result |
|---|---:|---|
| `./disu_shim -v` | 0 | PASS |
| `./disu_shim --help` | 0 | PASS |
| `./disu-ctl status` | 1 | FAIL — socket connect `ENOENT (2)` |
| `./disu_shim -c 'echo ok'` | 125 | FAIL — socket connect `ENOENT (2)` |
| `./disu_shim -c 'exit 23'` | 125 | FAIL — socket connect `ENOENT (2)` |
| `./disu_shim -c 'printf "a b\\n"'` | 125 | FAIL — socket connect `ENOENT (2)` |

## Broker launch blocker and exact failure

Files were staged using system `mkdir/cp/chmod/chown` via DEXEC into `/data/local/tmp/disu/bin`:
- `dirtyinit-sud`
- `su`
- `disu-ctl`

Staging commands returned 0. The target directory is root-owned mode 0711; `bin` and binaries are root-owned mode 0755. The staged ELF has SELinux file label `u:object_r:shell_data_file:s0`.

Broker launch attempts:
| Command shape | Observed |
|---|---|
| `dexec -d toolbox /data/local/tmp/disu/bin/dirtyinit-sud --daemon --admin-uid 10347` | child killed by SIGKILL; wrapper reported signal 9 |
| `dexec -d toolbox /data/local/tmp/disu/bin/dirtyinit-sud --admin-uid 10347` | child killed by SIGKILL; wrapper reported signal 9 |
| `dexec -d toolbox /system/bin/sh -c '/data/local/tmp/disu/bin/su -v'` | shell killed by SIGKILL; wrapper exit 137 |
| `dexec -d toolbox /system/bin/sh -c '/data/local/tmp/disu/bin/dirtyinit-sud --help'` | shell killed by SIGKILL; wrapper exit 137 |

- `getenforce`: `Permissive`.
- Captured AVC output had no matching denial attributable to `dirtyinit-sud`; current evidence does not establish a syscall errno for the SIGKILL.
- DEXEC can execute system ELF files such as `/system/bin/id` and `/system/bin/sh`, but the custom staged ELF is killed.
- `/data/local/tmp/disu/su.sock`: absent; connect errno **2 / ENOENT**.
- `/data/local/tmp/disu/dirtyinit-sud.pid`: absent.
- Process table: no `dirtyinit-sud` daemon remains.
- No test daemon/socket cleanup was required because neither was created.

Do not infer EACCES/EPERM or claim a SELinux denial from the signal-9 observations. The DEXEC wrapper's prior stdio tests also remain failed; this broker has not run long enough to test its own 0x03–0x08 transport.

## Phase matrix

| Phase | Status |
|---|---|
| 1 — prior framing/credential/audit scaffold | Previously present; not treated as runtime authorization |
| 2 — broker source and compile | Compile pass; launch and Gate 2 blocked by SIGKILL |
| 3 — shim source and CLI flags | Source/build pass; actual su calls blocked by ENOENT |
| 4 — staged binaries | Staged in isolated directory; no PATH/init integration |
| 5 — policy/audit/control source | Implemented in source; no live grant/deny/status RPC verification |
| 6 — Manager | Partial source: 0x09/0x0A status/policy/audit RPC and ZIP inspection; APK rebuild/runtime pending; module lifecycle disabled |

## Security caveats

- The broker is privileged code and must remain disabled until runtime verification and independent source review.
- Default command authorization is deny; no grant or allow-all policy was created.
- The socket is intended to be 0666 for client reachability; all accepted sessions must use kernel SO_PEERCRED and policy checks.
- The Manager UID has not been registered. A package UID must be obtained from the installed APK on device and explicitly provisioned before its control actions are enabled.
- `-mm/-M` mount namespace and `-p/-m` caller-environment preservation are not implemented. The broker explicitly rejects these flags with `EOPNOTSUPP (95)`.
- Module opcodes are reserved; arbitrary ZIP module installation is not implemented.
