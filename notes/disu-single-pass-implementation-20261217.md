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


## Final pass addendum — 2026-12-17

After the first Manager CI attempt for commit `42e45bb528e8d1504e7b64092b9dcc1e11ec8f7b`, the build log identified two Kotlin compile errors: an invalid `EditText.singleLine` property and an over-escaped backslash character literal in the ZIP path normalizer. Both were corrected in the working tree (`setSingleLine(true)`, Kotlin `'\\'` character literal). The ZIP inspector was additionally changed to drain all entries while enforcing a cumulative 128 MiB expanded-size cap; it performs no extraction.

Native source hardening in the working tree:
- Regular-file writes for policy and audit now loop across partial writes and EINTR.
- Audit detail text is JSON-escaped before appending to JSONL.
- Grant TTL must be in the range 1–31,536,000 seconds; TTL zero can no longer create a permanent grant.
- The C sources rebuilt cleanly on the A14 with `clang -O2 -Wall -Wextra -Werror -std=c11`.
- `./disu_shim -v`: exit 0; `./disu_shim --help`: exit 0.
- `./disu-ctl status`: exit 1; connect failed with `ENOENT (2)` because no broker socket exists.
- `git diff --check`: exit 0.
- Updated staged `dirtyinit-sud` still fails to launch via `dexec -d toolbox`: child PID 14183 was killed by signal 9; DEXEC wrapper returned exit 137. No PID file or socket was created. No kernel errno is inferable from SIGKILL.
- The Manager asset `repos.json` SHA-256 was rechecked as `633d55dcc21c4ff2c3080893d7ee5fdeae8f478774f383c9f5c130ab76dbabb7`.

The earlier Manager workflow for `42e45bb...` failed at Kotlin compilation; it did not generate an APK or checksum. The fixes above must be included in a subsequent commit and the artifact workflow re-run against that exact commit before a final APK/ZIP checksum can be reported.


## Privilege confirmation enforcement

The `allow_all_cli` operation now requires the exact `"confirm":"I_ACCEPT_ROOT_RISK"` value in the broker's 0x09 request; the CLI also rejects any other phrase before connecting. This prevents alternate clients from substituting a generic boolean for the confirmation string. Verification on A14:
- `make clean && make CC=clang`: all three native binaries compile with `-Wall -Wextra -Werror`.
- `disu-ctl allow-all-cli --confirm NOT_THE_PHRASE`: exit 64 (rejected before RPC).
- `disu-ctl allow-all-cli --confirm I_ACCEPT_ROOT_RISK`: CLI passes syntax validation, then exits 1 with connect `ENOENT (2)` because broker remains unavailable. Broker-side confirmation was code-reviewed but cannot be exercised without the daemon.
