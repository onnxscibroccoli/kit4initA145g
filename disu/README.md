# DISU — DirtyInit Superuser Interface

DISU is an experimental local superuser broker for the DirtyInit environment. The runtime path is a Java/Dalvik broker launched by Android's `/system/bin/app_process` entrypoint; C clients speak the shared framed protocol. As of 2026-12-20, the production broker runs the `425f866` DEX/JNI build (PID 19320), and the reinstalled Manager package UID 10411 is registered in broker policy. The native broker ELF remains a build artifact only: the target device kills standalone custom ELFs launched through DEXEC with SIGKILL (137).

Do not add a global PATH or init hook. Gate 4 is limited to staged, child/namespace-scoped `su` exposure; reboot recovery and the remaining acceptance gates are still separate requirements.

## Components

- `runtime/DisuBroker.java`: authoritative DEX broker. It obtains kernel peer credentials through `LocalSocket.getPeerCredentials()`, enforces default-deny UID policy, records JSONL audit events, and routes advanced execution semantics through the JNI launcher.
- `runtime/DisuPty.java`: JNI contract for PTY allocation, pipe/PTY child launch, stream I/O, resize, process-group signals, wait/reap, and descriptor cleanup.
- `runtime/disu_pty_jni.c`: AArch64 JNI backend. `spawnExec` builds pipe or PTY transports and performs namespace and credential setup in the child before `execve`; a CLOEXEC error pipe returns exact setup stage/errno.
- `runtime/DisuPtySmoke.java` and `DisuPtyStress.java`: isolated device smoke and concurrent ART/fork qualification.
- `dirtyinit-sud.c`: legacy reference native broker; not the device runtime and not the authoritative implementation of the XTE3 extension.
- `disu_shim.c`: `su` argument parser and framed stream client.
- `disu-ctl.c`: policy/status/audit CLI.
- `disu_proto.h`: protocol v1 frame and EXEC payload contract, including the optional XTE3 extension.
- `companion/`: Android Manager client with repository adapters, pending superuser-request UI, local ZIP inspection, and inert package staging. The broker package store does not activate Magisk/KernelSU hooks.

## Wire contract

Every frame has a 12-byte header: magic `0x44495355` (u32 LE), version 1 (u16 LE), opcode (u16 LE), and payload length (u32 LE). Maximum payload is 65,536 bytes. Opcodes `0x01`–`0x0C` retain their existing assignments; no opcode was added or renumbered.

The base `EXEC_REQ` payload is 20 bytes followed by `argc` repetitions of `u32 byte_length + UTF-8 argv bytes` (no NUL). Flag bits are: PTY `0x01`, login shell `0x02`, preserve environment `0x04`, and private mount namespace `0x08`. `target_uid=UINT32_MAX` means retain root UID; otherwise the child drops to the requested UID.

An optional `XTE3` extension (`magic=0x33455458`) follows argv when `-g` or `-p` is used. Base requests remain unchanged; an older broker that does not recognize XTE3 must reject extended requests rather than silently ignore fields:

1. `u32 magic` (`0x33455458`, little-endian bytes `XTE3`)
2. `u32 target_gid` (`UINT32_MAX` means match target UID, or root GID when target UID is the default sentinel)
3. `u32 envc`
4. `envc` repetitions of `u32 byte_length + UTF-8 NAME=VALUE bytes` (no NUL)

Environment transport is capped at 128 entries and 32 KiB aggregate. The DEX broker validates names and lengths and applies a broker-owned allowlist; client-supplied environment is never passed through verbatim. The legacy native reference broker is build-only and does not implement XTE3; do not use it as a runtime endpoint.

## Runtime capability boundary

The DEX broker binds a filesystem `LocalSocket`, listens through `LocalServerSocket`, and reads kernel `SO_PEERCRED` for UID/GID/PID on every accepted connection. The default pipe path retains the existing `ProcessBuilder` transport. Requests using login, preserve-environment, mount-namespace, explicit UID, or explicit GID semantics use the generic JNI launcher for pipe or PTY transport.

The generic JNI child path performs, in order: `setsid`; pipe/PTY descriptor wiring; optional `unshare(CLONE_NEWNS)` and `mount(NULL, "/", NULL, MS_REC|MS_PRIVATE, NULL)`; optional `setgroups(0, NULL)`, `setresgid`, and `setresuid`; `chdir`; close inherited descriptors; and `execve`. Java/ART work, allocation, string conversion, and argument preparation occur before `fork`. Setup failures are returned over a `pipe2(O_CLOEXEC)` error channel. The child path does not call JNI, ART, stdio, logging, or heap allocation.

Supported Gate 3 semantics:

- `-l` prefixes the child `argv[0]` with `-` while retaining the original executable path for `execve`.
- `-p` and `-m` transport caller environment through XTE3. Only `TERM`, `COLORTERM`, `LANG`, `LC_*`, `NO_COLOR`, `CLICOLOR`, `COLUMNS`, and `LINES` can be preserved. `PATH`, `HOME`, `SHELL`, and `TMPDIR` are broker-controlled. `LD_*`, `IFS`, `ENV`, `BASH_ENV`, `PYTHONPATH`, `ANDROID_*`, and other non-allowlisted variables are dropped.
- `-mm` and `-M` create a child-only mount namespace and make mount propagation recursively private. Failure to unshare or privatize mounts fails the spawn; there is no shared-namespace fallback. Only these requests receive the broker-controlled `DISU_BIN_DIR` prefix in `PATH`; the default is `/data/local/tmp/disu/bin`, and a validated broker-process `DISU_BIN_DIR` override is available for isolated tests. `DISU_SOCKET` is also set by the broker to its own socket path, so nested `su` calls cannot be redirected by caller environment.
- `-u UID` sets real/effective/saved UID and defaults primary GID to the same numeric UID. `-g GID` selects a primary GID; when used without `-u`, the child remains UID 0. Explicit credential changes clear supplementary groups and check every `setgroups`, `setresgid`, and `setresuid` result.
- Pipe and PTY writes retry `EINTR`; pipe writes block and consume the thread-local `SIGPIPE` generated by `EPIPE`, preventing broker termination. Disconnect cleanup probes the child process group, sends SIGTERM, allows three seconds, then sends SIGKILL if descendants remain.

Limits and deployment boundary:

- Module opcodes `0x0B`/`0x0C` remain reserved. Module package actions use authenticated control RPC `0x09`/`0x0A` and the inert `DisuModuleManager` private package store; no module script, service hook, boot hook, or system overlay is executed or installed.
- Supplementary group selection (`-G`) is not implemented; explicit credential changes clear supplementary groups.
- Gates 3 and 4 passed isolated acceptance. The `425f866` DEX/JNI source is now cut over to production broker PID 19320. Live pending-request allow-once/resume and deny behavior passed on production; the Manager UID is registered as 10411. Boot/reboot survival remains unverified.
- The detached broker process is running, but boot-time restoration/reboot survival remains unverified. No global PATH hook or init hook is installed; Gate 4 exposes `su` only in child environments that requested a private mount namespace.

## Policy and audit

- Default policy denies command execution.
- UID grants are time-limited, 1–31,536,000 seconds.
- allow_all_cli is false by default and requires admin UID plus explicit I_ACCEPT_ROOT_RISK confirmation.
- policy.json is written to a temporary sibling, fsynced, and atomically renamed.
- audit.log is append-only JSONL, root-owned mode 0600.
- Socket is root-owned mode 0666 beneath a root-owned mode 0711 directory. SO_PEERCRED and policy authorize operations.

CLI examples after a broker has been deliberately started:

~~~sh
disu-ctl status
disu-ctl grant --uid "$(id -u)" --ttl 300
su -c 'id'
disu-ctl deny --uid "$(id -u)"
disu-ctl list
disu-ctl log --tail 50
disu-ctl allow-all-cli --confirm I_ACCEPT_ROOT_RISK
~~~

## Build and test

Build the DEX broker, JNI backend, and smoke/stress classes with the Java 8 API surface and Android D8:

~~~sh
cd "$HOME/kit4initA145g"
B="$HOME/.disu-broker-build"
rm -rf "$B"
mkdir -p "$B/classes" "$B/dex"
javac --release 8 -Xlint:all,-options -Werror -d "$B/classes" \
  disu/runtime/DisuBroker.java disu/runtime/DisuPty.java \
  disu/runtime/DisuPtySmoke.java disu/runtime/DisuPtyStress.java
CLASSES="$(find "$B/classes" -type f -name '*.class' | sort)"
d8 --min-api 35 --output "$B/dex" $CLASSES
jar --create --file "$B/disu-broker-pty.jar" --date=1980-01-01T00:00:02Z --no-manifest -C "$B/dex" classes.dex
JHOME="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
clang -shared -fPIC -O2 -Wall -Wextra -Werror \
  -I"$JHOME/include" -I"$JHOME/include/linux" \
  -o "$B/libdisu_pty.so" disu/runtime/disu_pty_jni.c
clang -O2 -Wall -Wextra -Werror -std=c11 -I disu \
  disu/disu_shim.c -o "$B/su"
sha256sum "$B/disu-broker-pty.jar" "$B/libdisu_pty.so" "$B/su"
~~~

Run host-side parser and repository-default regressions:

~~~sh
bash disu/tests/test-shim-uid.sh
bash scripts/test-filtering-defaults.sh
~~~

On device, stage the DEX/JNI pair only to a separate test base/socket, launch through the stable-v2 DEXEC system-binary path, and run `DisuPtySmoke` and `DisuPtyStress`. Set `DISU_BASE` and `DISU_PTY_LIBRARY` only for the isolated test process. Do not overwrite the production library or restart the production broker during Gate 3 qualification.

## Runtime verification — 2026-12-18

Target: Samsung Galaxy A14 5G SM-A146U, Android 15 / SDK 35, kernel 6.6.127; SELinux reports Permissive.

Phase 1:
- DEXEC /system/bin/id: UID 0, GID 0, context u:r:toolbox:s0.
- /data is F2FS; /dev is tmpfs; /system/etc/hosts remains stock on the read-only system image.
- SELinux exec-context readback in the DEXEC child is empty after launch/clear.
- No protected mount, hosts, DNS/TLS, OverlayFS, backing partition, or relay binary was modified.

Phase 2 foreground DEX broker:
- Broker announces DISU_LISTENING on /data/local/tmp/disu/su.sock, UID 0 in u:r:toolbox:s0.
- A standalone filesystem-socket probe verified SO_PEERCRED reports the actual Termux client UID/GID/PID. The live broker reads credentials for each accepted connection.
- status and list work. Ungranted execution is rejected with EACCES (13); an expired grant does not authorize execution.
- A test grant allowed UID-0 execution; id returned UID 0 and u:r:toolbox:s0. Explicit revoke returned policy to zero grants and allow_all_cli=false.
- stdout/stderr stay separate; exact child exit code 23 is propagated; spaced argv elements remain distinct; stdin round-trip succeeds.
- Signal forwarding and disconnect cleanup passed on the preceding DEX build: SIGINT reached the child; abrupt client termination caused SIGTERM cleanup, and the child plus sleep descendant were no longer present.
- Rebuilt C clients compile cleanly with the 65,536-byte cap. Oversized argv is rejected client-side.
- -p and -mm are explicitly rejected with EOPNOTSUPP (95).

Historical Gate 2A foreground-test checkpoint (2026-12-18): the isolated listener was attached to its DEXEC invocation. This was superseded by the detached production app_process broker deployed on 2026-12-20 (PID 19320). Boot/reboot restoration and clean shutdown lifecycle acceptance remain incomplete; do not infer reboot persistence.

## Remaining gates

| Gate | Result | Evidence / limitation |
|---|---|---|
| Gate 2A — detached broker | PASS | Existing app_process broker identity and socket |
| Gate 2B — pipe/PTY transport | PASS | Signal, disconnect cleanup, JNI PTY, concurrent ART stress |
| Gate 3 — su compatibility semantics | PASS (isolated) | Login argv0, filtered env, mount namespace, UID/GID, pipe + PTY |
| Gate 4 — staged su/PATH exposure | PASS (isolated) | Existing staged su exercised only through `-mm` child PATH; nested SO_PEERCRED deny/grant verified |
| Gate 5 — policy/module lifecycle | PASS (isolated; backend deployed) | Inert package store passed archive/security/lifecycle tests; production module_list returns no modules |
| Gate 6 — Manager/module integration | PARTIAL | APK installed; package UID 10411 registered; production request queue passed allow-once/resume and deny; direct Manager UI RPC refresh pending |
| Boot restoration/reboot survival | NOT VERIFIED | No reboot lifecycle acceptance test |
| CI artifact integrity | PASS (code commit 425f866) | Native, Android companion, and Manager checksum workflows passed; docs-only follow-up runs are tracked separately |

Historical CI note for the pre-continuation checkpoint; superseded by the successful 425f866 code-commit workflows and the 2026-12-20 production artifact verification below.

## Gate 2B PTY integration — 2026-12-19

The isolated JNI loader was validated through dirtyinit-stable-v2 DEXEC with explicit
Android ART/I18N/TZDATA roots and broker-derived boot classpaths. The durable smoke
record includes MAIN_ENTER, JNI_LOAD_OK, PTY allocation, bidirectional I/O,
TIOCSWINSZ (24x80 to 42x123), wait/reap, and deterministic child-setup error-pipe
reporting. The JNI reader maps PTY-master EIO to EOF; PTY signals are restricted to
1, 2, 3, 9, 15, 18, and 19.

The app_process broker now dispatches EXEC_REQ PTY requests to DisuPty, sends
EXEC_ACK before stream frames, accepts bounded WIN_RESIZE frames (1..500 rows and
columns), forwards only the signal allowlist to the child process group, maps PTY
EIO to EOF, and performs SIGTERM/3-second/SIGKILL disconnect cleanup before
waitChild reaping. The CLI defaults a missing PTY size to 24x80 and temporarily
uses raw terminal mode, restoring the caller's termios on exit.

Integrated device check: an actual pseudo-terminal launched the updated shim with
id; exit 23; the broker returned root identity output and exact exit status 23.
A separate pipe check returned ok, exit 0. Final policy readback was
allow_all_cli=false, grants=0. The production broker was cut over once from
PID 4977; a follow-up restart of the first replacement deployed the EXEC_ACK
ordering correction. Current broker PID and context are recorded in
logs/progress-ledger.json.

Gate 3 remains in progress. CLI help/version and fail-loud unsupported-option
behavior are implemented; complete login-shell, caller-environment preservation,
mount-namespace, and target-UID semantics remain to be implemented and verified.
Do not treat accepted parser flags as proof that those broker semantics are live.


## Current continuation status — 2026-12-19

This section supersedes earlier dated snapshots above where they conflict.

### Gate 2B integrated PTY state

- Gate 2B is recorded PASSED in `logs/progress-ledger.json`.
- Live broker: PID 10531, PPID 1, UID/GID 0:0, SELinux context `u:r:toolbox:s0`.
- PTY integration is present in the DEX broker and JNI backend: PTY allocation, 24x80 default size, bidirectional I/O, 0x06 resize, 0x07 signal forwarding, PTY EIO-to-EOF, and disconnect SIGTERM/3000ms/SIGKILL cleanup with child reaping.
- Protocol v1 opcode assignments 0x01–0x0C remain unchanged.

### Gate 3 current verified boundary

The shim CLI parses `-l`/`-`, `-p`/`-m`, `-mm`/`-M`, and `-u UID`; parser acceptance is not broker support. On 2026-12-19, a freshly compiled local shim was tested against the live broker under a temporary UID 10347 grant (TTL 60 seconds). Each of `-l`, `-p`, `-m`, `-mm`, `-M`, and `-u 65534` was rejected by the broker with EXEC_ACK errno 95 (EOPNOTSUPP), shim exit 125, empty stdout, and stderr:

```text
su: authorization/spawn denied: Operation not supported on transport endpoint (errno=95)
```

The grant was revoked. Post-revoke status returned `allow_all_cli=false;grants=0`; list returned `no grants`; ungranted `su -c id` returned exit 126 with errno 13 (EACCES).

Implementation gaps confirmed in the active DEX broker:

- Login-shell argv[0] semantics are explicitly rejected. Both PTY and pipe execution paths need correct argv[0] control.
- Caller environment preservation is not transported in EXEC_REQ; the broker rejects trailing payload bytes and returns EOPNOTSUPP even for authorized admin/root peers. Any extension must be bounded and filtered by a broker-owned allowlist.
- Mount namespace isolation is explicitly rejected. It must occur in the pre-exec child path, not as a post-spawn approximation.
- Non-root target UID is rejected in both PTY and pipe paths. The implementation must perform and check the required group/UID transition before exec.

Gate 3 therefore remains IN_PROGRESS. Do not expose these flags as supported or mark the gate passed until all four behaviors are implemented and independently tested. Keep default-deny enabled; temporary test grants must be revoked.

### CI evidence

For source commit `ebe7cbafc5413ff39e57fdc401dea6055536b4b5`, native/Manager workflow run `50445213836` and companion workflow run `50445213784` completed successfully; Manager-only run `50445213831` also succeeded. The native artifact's `BUILD_COMMIT` matched that source commit, and all eleven `SHA256SUMS` entries verified. These results apply to `ebe7cbaf`; rerun CI after subsequent `disu/**` changes to bind artifacts to the resulting commit.

Frozen infrastructure remains out of scope: `~/init`, OverlayFS mounts, `/system/etc/hosts`, `~/broccoli-dns`, overlay-image scripts, and DirtyInit binaries must not be modified.


### Focused Gate 3/4 sprint preflight — 2026-12-19

- Remote branch reconciliation found `e6721589b415fb22f8b463827508c678d4b2b008` at sprint start; branch subsequently advanced through the CI repair commits.
- The previously supplied `disu-aarch64-manager.zip` is bound to `ebe7cbafc5413ff39e57fdc401dea6055536b4b5`. Its internal SHA256SUMS validates, but it is stale for newer branch heads and is not evidence of a current build.
- The strict UID parser CI run at `e6721589` exposed two `-Werror=unused-result` diagnostics for ignored stdout/stderr writes. `disu/disu_shim.c` now uses checked full writes (EINTR and partial-write handling) in commit `439554ce8cc805067f9fce90ad27bf3b928208e0`.
- The next CI attempt exposed a malformed expected-stderr newline in `disu/tests/test-shim-uid.sh`; the test fixture was corrected in commit `35837f5c0608128dbb044106709012ed8ef57d08`.
- The active DEX broker still returns EOPNOTSUPP (95) for login-shell argv[0], caller environment transport, mount namespace, and non-root target UID. The 0x01–0x0C opcode assignments remain unchanged. These are not complete Gate 3 semantics.
- Device Commander currently reports the target Android device offline. No live broker cutover, temporary grant, namespace mount, PATH staging, or Gate 4 acceptance test was attempted. Keep Gate 3 IN_PROGRESS and Gate 4 PENDING until broker implementation and live-device acceptance pass.


### 2026-12-19 device reconnection and Gate 3 implementation boundary

The Galaxy A14 is reachable again through the authorized Termux device. Current read-only production broker state is PID 10531, PPID 1, UID/GID 0:0, SELinux `u:r:toolbox:s0`, `allow_all_cli=false`, zero grants. No production broker execution, grant, signal, or restart was performed during this preflight.

The local Termux checkout remains at `33c28078628080c9114e9d0a9570ee2bb6289b83` with pre-existing modified and untracked files preserved. Do not reset, clean, checkout over, or overwrite that worktree.

The current broker source still rejects login-shell argv[0], caller environment transport, mount namespace isolation, and non-root target UID with EOPNOTSUPP (95). Gate 3 is not passed. Pipe execution still uses Java ProcessBuilder; the PTY JNI child path lacks child-side namespace and UID/GID setup. Implement and validate these capabilities against a non-production broker/socket before any production cutover.

A fresh native artifact for commit `7db90bd0b2997eca15108667ad7b12e7eda7e9af` has `BUILD_COMMIT` matching and all 11 SHA256SUMS entries independently verified. The remote branch subsequently advanced to `554c7257f793906cea079c0989da81daf68362a4`; that artifact is not bound to the later documentation-only HEAD.

### 2026-12-19 continuation — concurrency, isolated broker, and Manager deployment

The local checkout was reconciled to remote branch history before this continuation. A full pre-reconciliation working-tree snapshot remains in Git stash; no prior files were discarded. Commit c6914741501cb29c3c03347d4cb1258b211b8424 adds the 65,536-byte protocol/Manager frame cap, a concurrent ART/PTY stress harness, and CI build adjustments.

Device qualification against a distinct non-production broker/socket:

- Fresh JNI and DEX artifacts passed the isolated smoke: JNI load, PTY allocation, 24x80 initial size, bidirectional I/O, 42x123 resize, child wait/reap, and deterministic execve errno=2 reporting.
- Four concurrent ART worker threads completed 40 PTY child launches while a separate ART allocation/GC churn thread ran.
- The test broker passed pipe stdio separation, stdin round-trip, exact exit 23, explicit unsupported-option errno 95, and grant/revoke/default-deny.
- Integrated PTY through the C shim passed interactive I/O, resize, SIGINT (client exit 130), and disconnect SIGTERM/3-second/SIGKILL cleanup. Test broker was stopped and its isolated directory removed after verification.
- These results do not establish that the production broker has PTY support. The production broker was not restarted or replaced during this continuation.

Production read-only status after Manager registration: broker endpoint remains /data/local/tmp/disu/su.sock; admin_uid=10347; manager_uid=10410; allow_all_cli=false; grants=0. Unprivileged su -c id remains denied with EACCES (13), shim exit 126.

The Manager APK from companion workflow run 50519679353 (commit c6914741501cb29c3c03347d4cb1258b211b8424) was installed. Package com.onnxscibroccoli.disumanager, version 0.1.0-phase1, package UID 10410. That UID was registered through the admin CLI. The app's status and list-grants RPCs returned broker status and no grants; the UI displayed the live response. An unintended test UI action briefly created a grant for UID 1; it was immediately revoked. Final readback confirms zero grants and default-deny. No execution was issued under that transient grant.

CI run 50519679396 passed the native AArch64, UID parser regression, DEX/JNI, Manager APK/lint, checksum, and artifact steps. Artifact 17322611836 is bound to commit c6914741501cb29c3c03347d4cb1258b211b8424; BUILD_COMMIT matched and all 11 SHA256SUMS entries independently verified. The installed companion APK came from companion workflow artifact 17322681151, also bound to the same commit.

Historical pre-cutover checkpoint — 2026-12-19 (superseded by the production acceptance section below):

Important remaining limits at that checkpoint:

- Gate 3 is still IN_PROGRESS: login-shell argv0, filtered caller environment transport, mount namespace isolation, and non-root group/UID transition remain explicitly unsupported (EOPNOTSUPP 95).
- Gate 4 is still PENDING: no global PATH hook or staged su install was made.
- Gate 5 is still PENDING: module import/enable/disable/remove backend is not implemented.
- Gate 6 is PARTIAL/PENDING: the Manager is installed and its control RPC is configured, but module lifecycle controls remain disabled. The bundled repos.json is a verified empty safe-default list; no module can currently be loaded.
- Production broker PID 10531 remains untouched by this continuation. Do not restart it or enable modules until the module execution model, install validation, and isolated lifecycle tests are implemented.


## Gate 3 implementation and isolated acceptance — 2026-12-19

At the 2026-12-19 checkpoint, this section superseded earlier Gate 3 snapshots and the production broker was deliberately not restarted. The later 2026-12-20 production cutover is recorded in the final acceptance section below.

### Implementation

- Added the optional XTE3 EXEC extension for explicit primary GID and bounded environment transport. The shim supports `-g GID`; `-u UID` defaults GID to UID. Invalid UID/GID syntax and overflow are rejected client-side with exit 64.
- Added generic JNI `spawnExec` for pipe and PTY children. The child can set login `argv[0]`, create a private mount namespace, clear supplementary groups, set real/effective/saved GID and UID, and execute the resolved absolute path with `execve`.
- Added broker-side environment filtering. Caller values are never passed through wholesale; only the documented display/locale allowlist is retained, while path, home, shell, temp, loader, shell-startup, Python, and Android runtime variables are broker-controlled or dropped.
- Hardened JNI read/write for EINTR and SIGPIPE/EPIPE. Disconnect cleanup now probes the process group and kills surviving descendants after the three-second SIGTERM grace.
- Added Java smoke coverage for generic pipe/PTY execution, login argv0, UID/GID transitions, mount namespace isolation, PTY resize, and deterministic child-setup error reporting. Extended concurrent ART stress to cover both PTY and generic native pipe children.

### Device acceptance — isolated test broker only

- Test base/socket: `/data/local/tmp/disu-gate3`; final isolated test broker PID 5009 was stopped after testing. Its policy was returned to `allow_all_cli=false` and zero grants. The isolated audit and smoke/stress result files were preserved in that test directory.
- `DisuPtySmoke` passed JNI load, legacy PTY allocation/duplex I/O/resize/wait, generic pipe stdout/stderr separation, login `argv[0]=-sh`, UID 65534/GID 65534, explicit UID 65534/GID 3003, distinct child mount namespace, and combined PTY login+mount+UID+resize.
- `DisuPtyStress` passed four concurrent ART workers, 40 legacy PTY children plus 40 generic native pipe children, with concurrent ART allocation churn.
- The integrated C shim and isolated broker passed default-deny, login-shell argv0, `-p`/`-m` environment filtering, `-mm`/`-M` mount isolation, `-u` and `-g` credential transitions, combined PTY execution, default pipe regression, SIGINT exit 130, EPIPE/SIGPIPE broker survival, and descendant process-group cleanup.
- A pseudo-terminal integration test used `-l -m -mm -u 65534 -g 3003`; it verified `argv[0]=-sh`, UID 65534, GID 3003, preserved TERM/LANG, broker-controlled PATH/HOME, stripped PYTHONPATH/ANDROID_ROOT/ENV, and resize from 24x80 to 42x123.

### Production isolation

- Production broker PID 10531 remained live and was not restarted, signaled, or modified. No production grant/revoke operation was performed.
- Read-only production status showed `allow_all_cli=false` and an active UID-0 grant; that pre-existing grant was not created or changed by this work. The ungranted Termux UID 10347 request remained denied with EACCES (13).
- No production socket, policy, global PATH, init hook, OverlayFS, hosts, DNS, or frozen DirtyInit infrastructure was changed.
- Gate 3 is therefore complete at the isolated acceptance boundary. Gate 4 is the active next engineering task; no production cutover is authorized by this test result.

## Gate 4 namespace-scoped su exposure — 2026-12-19

Gate 4 passed on an isolated non-production broker. No global PATH, shell startup, or init hook was installed.

### Implementation

- The DEX broker defaults `DISU_BIN_DIR` to `/data/local/tmp/disu/bin`. A broker-process-only override supports isolated test bases; it must be absolute, bounded, and contain no colon, NUL, or `..` component. Clients cannot supply this path.
- `buildChildEnvironment` prepends `DISU_BIN_DIR` only when the request has `-mm`/`-M` and the broker has created a private mount namespace. Non-namespace child PATH remains the fixed system/vendor path and does not include the DISU directory.
- The broker injects `DISU_SOCKET` with its own socket path into advanced child environments. Caller-provided `DISU_SOCKET` is not preserved, preventing nested `su` from accidentally connecting to another broker.
- Added `scripts/stage-disu-su.sh`. It stages a compiled shim to an explicit `/data/local/tmp` directory, sets mode 0755, verifies the remote SHA-256, and refuses to overwrite an existing file with a different hash (exit 73).

### Device acceptance

- The existing production staging path `/data/local/tmp/disu/bin/su` was present, root-owned, mode 0755, SHA-256 `bcf58a5481a921cc47a5a8bf65b17af064c0b31af3db1fd341fa54c9ee8cc866`. It was not overwritten. The staging script's overwrite guard returned 73 and the hash remained unchanged.
- A new test copy was staged at `/data/local/tmp/disu-gate4/bin/su`, root-owned/mode 0755, SHA-256 `f6495dadf3ee97c71a9bcd18663a1d2c8b81618d27e183514c939b478af5160b`.
- The final Gate 4 test broker used `DISU_BIN_DIR=/data/local/tmp/disu/bin`, proving the existing staged production `su` works with broker-injected `DISU_SOCKET` without replacing it.
- Without `-mm`, `command -v su` did not resolve the staged binary. With `-mm`, PATH resolved `/data/local/tmp/disu/bin/su`.
- An outer request from Termux UID 10347 was granted and ran a child as UID 65534. The nested `su -c id -u` was denied with EACCES 13 / exit 126 while UID 65534 had no grant. After granting UID 65534, the same nested request succeeded and returned UID 0. Audit entries independently recorded peer UID 65534 for both denial and successful nested execution.
- The test broker PID 14848 was stopped; its policy is `allow_all_cli=false` with zero grants. Evidence remains under `/data/local/tmp/disu-gate4`.
- Termux PATH remained unchanged. Production broker PID 10531 remained live and untouched; its pre-existing active UID-0 grant was not modified.

### Gate decision

Gate 4 is PASSED at the isolated acceptance boundary. Gate 5 is next. The updated DEX broker has not been deployed to production, and the existing production `su` binary was deliberately preserved.

## Companion Manager: repository catalog and superuser requests

The product direction is specified in [the Core Defaults and Companion Module Manager specification](../docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md). The Manager is to support external Magisk and KernelSU module sources (including the KernelSU Modules catalog and Magisk Modules Alt Repo JSON v2), plus user-added HTTPS/GitHub repositories through versioned adapters. It must show source provenance, validate ZIP contents and SHA-256, quarantine downloads, and keep module lifecycle disabled until a tested privileged backend exists.

The Manager provides a GUI Superuser Requests queue. DISU derives caller identity from SO_PEERCRED; the app displays package/UID and command context and submits explicit deny/allow-once/bounded-grant decisions through authenticated control RPC. Default-deny remains mandatory; no silent grants or allow-all behavior. Live approval of a waiting EXEC_REQ remains a separate device acceptance gate. Module opcodes 0x0B/0x0C remain reserved.


## Gate 5/6 continuation — 2026-12-19 (historical pre-cutover checkpoint; superseded by 2026-12-20 acceptance)

This section supersedes earlier statements in this file that the module backend is unimplemented and the Manager repository catalog is an empty safe-default list.

### Gate 5 — inert package store

`DisuModuleManager` now implements private package staging and metadata lifecycle operations over the authenticated 0x09/0x0A control plane: install-to-private-store, enable, disable, inspect, list, remove, and disable-all. The backend validates SHA-256, ZIP central/local header consistency, path traversal, absolute paths, duplicate paths, symlink/Unix-link metadata, compression ratios, expanded size, entry counts, manifest requirements, architecture, Android API and kernel bounds, and module conflicts. Staging uses a private temporary directory, copied-archive digest recheck, revalidation, fsync, and atomic rename. The broker authorizes module control using `SO_PEERCRED`; module removal and disable-all require an authorized controller.

The manager app downloads into its private `cache/disu-quarantine` directory. For non-root peers, the broker checks that the quarantine directory and archive are owned by the authenticated peer UID, that the directory is private, and that the file is regular, single-link, and not group/world writable. The root broker then copies the archive into its private staging transaction and rechecks its digest before extraction. The CLI's root-owned quarantine path remains supported.

This is an **inert package store**, not a system module loader. `install.sh`, `service.sh`, `uninstall.sh`, `post-fs-data.sh`, and other module hooks are never executed. Enable/disable only flips DISU package metadata. No Magisk/KernelSU kernel integration, boot-time module activation, or system overlay installation is claimed.

Archive regression suite covers valid `module.prop`, valid `module.yaml`, dual-manifest mismatch, traversal, absolute paths, file/directory conflicts, symlink entries, Unix link metadata, and decompression bombs. The final isolated broker test passed: manager-cache ownership was bound to the authenticated peer UID; archive install/list/inspect/enable/disable/remove completed; incompatible Android API, kernel, and conflict metadata were rejected; a mismatched file owner was denied with EACCES; and included install/service scripts were not executed. The production broker was not changed.

### Gate 6 — Manager repository and package UI

The Manager source now includes adapters for the current KernelSU Modules API catalog, Magisk Modules Alt Repo JSON v2, custom JSON v1 indexes, and GitHub owner/repository sources with a root `disu-modules.json` index. It supports repository add/enable/disable/remove, catalog fetch/search, release metadata, source provenance, bounded HTTPS redirects/timeouts/response sizes, SHA-256 verification when the source provides a digest, and explicit confirmation when a digest is absent. User-added sources start disabled until the user enables them. It stages downloaded packages through the authenticated manager UID path. Installed staged packages can be listed, inspected, metadata-enabled/disabled, and removed.

The Android manifest requests INTERNET, and the Manager version is 0.3.0-phase3. CI build/lint passed for exact commit `425f86660c7cda30c08101a1ad65d5e5841a880a`: DISU Android companion run `50576944532`, Manager artifact run `50576944670`, and native/AArch64 run `50576944584` all succeeded. The commit-bound native artifact SHA-256 is `e745bf335c26be6fe04954c5a138748201d95999768793023afc4ac09ea725ce`; the extracted APK SHA-256 is `8ec9b8274c88a424a7bb1297dd6b8ee7a62d7a389725d8993e7cefe83b86cabe`. At this historical checkpoint the APK was staged but not installed; the user later installed it, and its checksum/package UID 10411 were verified on 2026-12-20. The production broker was cut over to the same commit, and live allow-once/resume plus deny acceptance passed. The Manager app's own post-reinstall UI/RPC refresh remains pending. Direct UID grant controls remain separately available.

### Current gate decision

| Gate | Result | Evidence / remaining work |
|---|---|---|
| Gate 3 — `su` execution semantics | PASS (isolated) | PTY/pipe, login, filtered environment, mount namespace, UID/GID, signals, cleanup and concurrency matrix |
| Gate 4 — staged `su` exposure | PASS (isolated) | Namespace-scoped PATH, socket injection, peer-credential deny/grant; no global PATH hook |
| Gate 5 — module package backend | PASS (isolated) | Archive tests, source-owner authentication, compatibility/conflict guards, inert lifecycle and hook non-execution passed |
| Gate 6 — Manager integration | PARTIAL | APK installed (UID 10411), UID registered, production broker active, live request allow-once/resume and deny passed; Manager UI RPC refresh and repository/local ZIP UI exercise pending |
| Production cutover | COMPLETE (2026-12-20) | PID 10531 replaced by PID 19320; commit 425f866 DEX/JNI/shim/control artifacts verified; rollback copies retained |
| Boot/reboot persistence | NOT VERIFIED | Manual relay remains prerequisite; no reboot test performed |

No existing `~/init`, OverlayFS, hosts/DNS, or DirtyInit binary was changed by this DISU continuation.


## Pending Superuser Requests — 2026-12-19 continuation

The broker now keeps a bounded in-memory queue of up to 32 default-denied execution requests. Each request captures the authenticated SO_PEERCRED UID/GID/PID and a sanitized command summary; common password/token/secret/API-key arguments are redacted. The requesting client waits for a decision for up to 45 seconds, then fails closed with EACCES.

The Manager's `Pending superuser requests` view lists waiting requests with package names when Android's PackageManager exposes them, UID/GID/PID, timestamp, and command summary. The operator can allow the current waiting request once, deny it, or grant the UID for one hour (which also resumes the waiting request). One-shot approval does not create a persistent grant. The queue is in-memory and is cleared on broker restart; request decisions are available through the authenticated 0x09/0x0A control RPC (`request_list`, `request_decide`). Opcodes 0x0B/0x0C remain reserved.

The request queue has a JVM regression test for bounded capacity, sanitized command summaries, queue listing, waiter notification, and removal after decision. An Android `app_process` control-plane harness was executed on-device at the earlier UID 10410 checkpoint. That historical isolated control-plane result is supplemented by production acceptance on 2026-12-20: a real `su` EXEC_REQ from UID 10347 entered the queue, allow-once resumed `/system/bin/id` as UID 0, and a second request was denied with EACCES/exit 126. The queue drained and no UID-10347 persistent grant was created. The Manager package was reinstalled as UID 10411 and registered; its direct UI RPC refresh still requires reopening the app.


## Current reproducible broker pin — 2026-12-29

The build now packages `classes.dex` with a fixed ZIP timestamp and no manifest, then verifies the generated JAR/JNI hashes against the fail-closed pins in `scripts/disu-broker-start`.

- Current broker DEX SHA-256: `aeae9ad1f2424103744605f377e7a6ea2918c0272db614f763c3b71c1bbdbb24`.
- Current PTY JNI SHA-256: `f2bb0e539d65af52e38672151d8a9545745be77df5f6a64fcb1b5259490d5869`.
- The Java 17 native workflow produced the exact DEX hash above in run `52630747032`; the first verification attempt failed because the workflow parsed the environment-fallback assignment instead of the literal pin, not because the hashes differed. The parser was corrected in commit `b16959a`.
- A fresh `workflow_dispatch` build is still required to publish the deterministic artifact ZIP. The phone has not yet received this artifact.

## Previous property-aware broker artifact — 2026-12-29 (non-deterministic ZIP timestamp)

The DISU recovery work in [PR #21](https://github.com/onnxscibroccoli/kit4initA145g/pull/21) adds Java system-property fallbacks for broker base and PTY JNI paths so the broker can be launched through the valid DEXEC `zygote_exec` entrypoint without a shell-exported environment.

- Native/AArch64 workflow run: `52628799695` — completed successfully, including DEX/JNI build, DISU/PRoot regressions, Manager APK build, checksums, and artifact upload.
- Artifact ID: `18190925408`; artifact name: `disu-aarch64-manager-b00cde0f57e13f3f5109f5daaacb2cbf4934f0af`.
- Artifact build commit: `b00cde0f57e13f3f5109f5daaacb2cbf4934f0af`.
- `disu-broker-pty.jar` SHA-256: `3fce54b3251db6b263c5e70ce28e819407b295fa1d9c2bdd080db0d0d7a98fe0`.
- `libdisu_pty.so` SHA-256: `f2bb0e539d65af52e38672151d8a9545745be77df5f6a64fcb1b5259490d5869`.
- `disu-ctl` SHA-256: `cb022f29084f98104a470975e0e36c61e773bead248ec726ff891df8674ab35a`.
- `su` / `disu_shim` SHA-256: `c90507b5b53db27415a1fa6e39378defdbe0c4401866fab83e5b50e162e4839b`.

The new DEX and JNI hashes are the current CI artifact pins for the recovery helper. The artifact has not yet been installed on the phone; the earlier 2026-12-20 production acceptance and hashes below remain an immutable historical record until live deployment is verified.

## Production Manager/broker connection acceptance — 2026-12-20

### Deployment identity

- Repository branch: `feat/dirtyinit-sud-shim`; source artifact commit: `425f86660c7cda30c08101a1ad65d5e5841a880a`; pre-cutover documentation HEAD: `5ed2a13b9dd2b96cde9999649fafae4c5f099cef`. The production cutover record was subsequently pushed in documentation commit `0410eee7f2453b94dccbb149c703d772c006fb60`.
- Phone download bundle SHA-256: `e745bf335c26be6fe04954c5a138748201d95999768793023afc4ac09ea725ce`; internal `SHA256SUMS` and `BUILD_COMMIT` verified on-device. CI workflows for the source commit all passed: native/AArch64 run `50576944584`, Manager artifact run `50576944670`, and Android companion run `50576944532`.
- Installed Manager APK SHA-256: `8ec9b8274c88a424a7bb1297dd6b8ee7a62d7a389725d8993e7cefe83b86cabe`; installed package UID is `10411`.
- Reinstall changed the package UID from the previous registration (`10410`) to `10411`. Authenticated admin UID `10347` updated `manager_uid=10411` through control RPC.
- Production broker is listening on `/data/local/tmp/disu/su.sock`, PID `19320`, PPID `1`, UID/GID `0:0`. `allow_all_cli=false`; the pre-existing UID-0 grant was preserved.

### Production artifact hashes

- `disu-broker-pty.jar`: `1a5861598e1149824139f76febcb31c76cf81b33faa3b6dd8595c35a9758caf9`
- `libdisu_pty.so`: `f2bb0e539d65af52e38672151d8a9545745be77df5f6a64fcb1b5259490d5869`
- `/data/local/tmp/disu/bin/su`: `c90507b5b53db27415a1fa6e39378defdbe0c4401866fab83e5b50e162e4839b`
- `/data/local/tmp/disu/bin/disu-ctl`: `f0675fc8fde6c1cd97edb426b1242dfa14b60ce9ed234d4619bfc5cd2406b461`
- Rollback copies of the prior DEX, JNI library, `su`, and `disu-ctl` are retained under `/data/local/tmp/disu-update-425f866/`; the original files were not discarded.

### Live acceptance

- Production control RPC: `status` returned `admin_uid=10347;manager_uid=10411;allow_all_cli=false`; `module_list` returned `no modules`; `request_list` returned `no pending requests`.
- A real `/data/local/tmp/disu/bin/su -c 'id'` request from UID `10347` entered the broker's pending queue. An authenticated `allow_once` decision resumed the request; `/system/bin/id` returned UID 0 in `u:r:toolbox:s0`, exit 0. The request queue then drained.
- A second request was denied; the shim returned EACCES (13), exit 126. Final policy still has `allow_all_cli=false`, no UID-10347 grant, and only the pre-existing UID-0 grant.
- The module package backend is active in the production DEX and returns an empty list. No module was installed or enabled during this acceptance. The package store remains inert: enable/disable changes metadata only; module scripts and boot hooks are never executed.

### Remaining Gate 6 boundary

The Manager APK is installed and its UID is authorized. The Manager's direct app-process RPC was not independently captured after the UID update; reopen DISU Manager so its startup `module_list` probe refreshes against the new broker. Repository adapters support KernelSU Modules, Magisk MMRL JSON v2, custom JSON v1, and GitHub `disu-modules.json`; manual ZIP inspection is available, and catalog downloads can be staged inertly. Do not describe this as active Magisk/KernelSU module loading.

The app manifest requests `INTERNET` but does not request `SYSTEM_ALERT_WINDOW`; its current grant UI is a normal Activity/dialog flow, not a floating overlay. Overlay permission was not granted because the current app does not use or request it. A floating approval overlay would be a separate feature requiring explicit implementation and special-access flow.

Remote Desktop Commander itself remains a Termux process (UID 10347); its blocked-command list is empty. Privileged deployment/test operations were executed through the existing stable DirtyInit relay, which verified `uid=0 gid=0 context=u:r:init:s0`. The relay, not the RDC process identity, supplied root.

## Manager dashboard refinement and module compatibility gates — 2026-12-20

The Manager Activity now has a dashboard-style layout with separate broker connection, pending superuser request, per-UID permission, module manager, and security activity cards. The change preserves the existing authenticated RPC and default-deny semantics. This is an initial native Android UI pass; visual/device acceptance is still pending.

The first commit-bound Gradle build caught a Kotlin call-site error in the catalog action button. It was corrected in commit 5c6e8c16915a4758c48353fd841aadbeed04289c. The corrected Manager build is tracked by Actions run 50666325711; do not treat it as passed until APK assembly and lint complete.

The module compatibility plan is in ../docs/DISU-MODULE-COMPATIBILITY-AND-TEST-MATRIX.md. First external package fixture should be KernelSU-Modules/example-module, which is explicitly a no-op example. Magisk-format parser coverage should use a DISU-owned synthetic no-op ZIP. BusyBox modules are deferred until a functioning provider backend and rollback path are verified.

Current device evidence: DISU broker status is responding with default-deny enabled and two existing grants (UID 0 and Manager UID 10411); module_list is empty. Magisk/KernelSU backend availability is NOT_PROVEN. The privileged DEXEC preflight exited 137 before returning identity or filesystem evidence, so no module install/enablement was attempted. The production package store remains inert and does not execute scripts or install mounts.


## Provider-delegated module installation — 2026-12-20

A provider adapter now distinguishes DISU's inert private package store from actual Magisk/KernelSU module installation:

- Read-only provider candidate probe checks fixed executable paths: Magisk /data/adb/magisk/magisk; KernelSU /data/adb/ksud with /data/adb/ksu/bin/ksud fallback; and writable /data/adb/modules.
- The probe is filesystem-only. It reports runtime_install=not_verified; it does not claim a provider is healthy merely because a binary exists.
- After a staged package is inspected, the Manager exposes a separate provider-install action only when the corresponding provider candidate is detected. The user must explicitly confirm that the provider's root installer/customization scripts may execute.
- The broker rechecks the provider, module ID, package path containment and the staged ZIP SHA-256, then delegates without a shell to Magisk's documented magisk --install-module ZIP or KernelSU's documented ksud module install ZIP.
- Provider output is captured to a root-private log under the DISU base; raw output is not copied into the control response or audit event. A successful CLI exit is reported as installer acceptance, not proof that boot-time mounting succeeded. Reboot may be required.
- DISU does not emulate Magisk or KernelSU, execute their scripts itself, or silently mark an inert package as installed. Provider lifecycle and rollback remain the provider's responsibility.

The provider adapter has a host-side regression test using fake executables. It covers absent/present provider detection, Magisk and KernelSU argument delegation, staged-package digest mismatch, invalid IDs and unknown providers. Device acceptance is still pending. Do not install BusyBox, Zygisk, LSPosed, hosts/DNS or mount-replacing modules until a real no-op fixture succeeds through a detected backend and the recovery path is verified.
