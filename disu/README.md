# DISU — DirtyInit Superuser Interface

DISU is an experimental local superuser broker for the DirtyInit environment. The tested runtime path is a Java/Dalvik broker launched by Android's /system/bin/app_process entrypoint. C clients speak the shared framed protocol. The native broker ELF remains a build artifact only: the target device kills standalone custom ELFs launched through DEXEC with SIGKILL (137).

Do not add a global PATH or init hook until detached daemon lifecycle, reboot recovery, Manager identity registration, and the remaining acceptance gates are verified.

## Components

- runtime/DisuBroker.java: DEX broker using Android LocalSocket/LocalServerSocket, kernel SO_PEERCRED, default-deny UID policy, JSONL audit, and pipe-based child execution.
- dirtyinit-sud.c: reference native broker; not the device runtime.
- disu_shim.c: su argument parser and framed stream client.
- disu-ctl.c: policy/status/audit CLI.
- disu_proto.h: protocol v1.
- companion/: Android Manager client. Current app source has status/policy/audit views and read-only ZIP inspection; privileged module lifecycle remains disabled.

## Wire contract

Every frame has a 12-byte header: magic 0x44495355 (u32 LE), version 1 (u16 LE), opcode (u16 LE), payload length (u32 LE). Maximum payload is 65,536 bytes, aligned across native clients, DEX broker, and Manager client. This replaces the earlier 1 MiB draft.

Opcodes 0x01–0x08 provide EXEC request/ack, stdin, stdout, stderr, PTY resize, signal forwarding, and exit status. Control opcodes 0x09/0x0A exchange UTF-8 JSON. Implemented control operations: status, grant, deny, manager_uid, allow_all_cli, deny_all_cli, list, and log. Module opcodes 0x0B/0x0C are reserved; the broker returns EOPNOTSUPP (95) because privileged module installation/lifecycle is not implemented.

Every accepted AF_UNIX connection is identified using kernel SO_PEERCRED. Socket mode is not authorization. EXEC argv entries are length-prefixed UTF-8 strings and are never concatenated into a shell command.

## Runtime capability boundary

The DEX broker binds a filesystem LocalSocket, listens through LocalServerSocket, and reads getPeerCredentials() for UID/GID/PID on each accepted connection. Pipe execution uses ProcessBuilder with /system/bin/setsid. The child receives a minimal environment and argv is preserved. Separate workers transport stdin, stdout, and stderr. Signal forwarding targets the child process group; disconnect cleanup attempts SIGTERM, waits three seconds, then sends SIGKILL.

Explicit limits:

- PTY allocation is not implemented. The shim defaults to pipe transport; DISU_FORCE_PTY=1 requests PTY and receives EOPNOTSUPP (95).
- Login-shell semantics, caller environment preservation (-p/-m), mount namespace mode (-mm/-M), and non-root target UIDs fail closed with EOPNOTSUPP (95). The `-u UID` parser accepts decimal digits only and rejects signs, whitespace, non-decimal input, overflow, and `UINT32_MAX` (reserved as the protocol's default-root sentinel) with exit 64 before connecting.
- Module RPC and privileged ZIP install/enable/disable/remove are not implemented.
- A signal field is inferred only when the process exits with conventional code 128 + signal. Java Process does not expose raw waitpid status; do not treat that field as an independently verified kernel wait status.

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

Build the DEX broker with Termux javac and Android d8:

~~~sh
cd "$HOME/kit4initA145g"
B="$HOME/.disu-broker-build"
rm -rf "$B"
mkdir -p "$B/classes" "$B/dex"
javac -source 8 -target 8 -Xlint:-options -Xlint:all -Werror \
  -d "$B/classes" disu/runtime/DisuBroker.java
CLASSES="$(find "$B/classes" -type f -name '*.class' | sort)"
d8 --min-api 26 --output "$B/dex" $CLASSES
(cd "$B/dex" && jar cf "$B/disu-broker.jar" classes.dex)
sha256sum "$B/disu-broker.jar"
~~~

Build native clients outside tracked paths:

~~~sh
mkdir -p "$HOME/.disu-client-build"
clang -O2 -Wall -Wextra -Werror -std=c11 -I disu \
  disu/disu_shim.c -o "$HOME/.disu-client-build/su"
clang -O2 -Wall -Wextra -Werror -std=c11 -I disu \
  disu/disu-ctl.c -o "$HOME/.disu-client-build/disu-ctl"
clang -O2 -Wall -Wextra -Werror -std=c11 -I disu \
  disu/dirtyinit-sud.c -o "$HOME/.disu-client-build/dirtyinit-sud"
~~~

On this device, invoke the DEX entrypoint through the existing ~/dirtyinit-stable-v2 system-binary DEXEC path. Do not invoke custom native ELFs through DEXEC; the documented SIGKILL boundary waiver remains in force. No global PATH hook, init hook, DNS/TLS change, hosts change, OverlayFS change, or backing-partition change is part of this work.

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

The current listener is a foreground app_process instance attached to its DEXEC invocation. A detached daemon bootstrap, reboot restoration, and clean shutdown lifecycle are not complete. Do not treat this foreground test as a boot-persistent service.

## Remaining gates

| Gate | Result | Evidence / limitation |
|---|---|---|
| Phase 1 mount/mask/context | PASS | One-pass readback; protected mounts/hosts untouched |
| Phase 2 app_process DEX load/socket | PASS | UID-0 toolbox broker bound filesystem socket |
| Phase 2 SO_PEERCRED/default-deny | PASS | Kernel peer identity; EACCES 13 on ungranted exec |
| Phase 2 pipes/stdin/stdout/stderr/exit | PASS | Exit 23, separate streams, spaced argv |
| Phase 2 signal/disconnect teardown | PASS on prior DEX build | Re-run against final CI artifact |
| Phase 2 PTY | NOT IMPLEMENTED | EOPNOTSUPP 95 |
| Phase 2 detached daemon/reboot survival | NOT VERIFIED | Current process is foreground under DEXEC |
| Phases 3–4 shim and staging | PARTIAL | Pipe client works; no global PATH/startup hook |
| Phase 5 policy/audit/ctl | PARTIAL PASS | Status/grant/deny/list/default-deny tested; full review remains |
| Phase 6 Manager APK/live registration | NOT VERIFIED | No device install or package UID registration |
| Module import/lifecycle | NOT IMPLEMENTED | 0x0B/0x0C reserved |
| CI artifact integrity | PENDING | Must run for the continuation commit |

CI run 50232582154 is bound to the pinned pre-continuation commit and is not evidence for these uncommitted changes. A new commit and CI run are required before release claims.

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

Important remaining limits:

- Gate 3 is still IN_PROGRESS: login-shell argv0, filtered caller environment transport, mount namespace isolation, and non-root group/UID transition remain explicitly unsupported (EOPNOTSUPP 95).
- Gate 4 is still PENDING: no global PATH hook or staged su install was made.
- Gate 5 is still PENDING: module import/enable/disable/remove backend is not implemented.
- Gate 6 is PARTIAL/PENDING: the Manager is installed and its control RPC is configured, but module lifecycle controls remain disabled. The bundled repos.json is a verified empty safe-default list; no module can currently be loaded.
- Production broker PID 10531 remains untouched by this continuation. Do not restart it or enable modules until the module execution model, install validation, and isolated lifecycle tests are implemented.


## Companion Manager: repository catalog and superuser requests

The product direction is specified in [the Core Defaults and Companion Module Manager specification](../docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md). The Manager is to support external Magisk and KernelSU module sources (including the KernelSU Modules catalog and Magisk Modules Alt Repo JSON v2), plus user-added HTTPS/GitHub repositories through versioned adapters. It must show source provenance, validate ZIP contents and SHA-256, quarantine downloads, and keep module lifecycle disabled until a tested privileged backend exists.

The Manager must also provide a GUI Superuser Requests queue. DISU derives caller identity from SO_PEERCRED; the app displays package/UID and command context and submits explicit deny/allow-once/bounded-grant decisions through authenticated control RPC. Default-deny remains mandatory; no silent grants or allow-all behavior. Pending-request events and the full approval UI are planned work, not currently implemented. Module opcodes 0x0B/0x0C remain reserved and return EOPNOTSUPP until their backend is independently tested.
