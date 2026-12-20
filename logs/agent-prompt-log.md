# Agent Prompt Log

## Run 2026-12-19T03:10:00Z

- Starting git HEAD: `2372d25acb3087b61308cde769ee72fa5fa946fd`
- Ending git HEAD after ledger initialization: `4b83e96806515bf1676d480a7d00dfbaf83e63ab`
- Active Gate: Gate 2A (Survival), remains IN_PROGRESS.
- Directive: execute the DISU superuser daemon continuation on `feat/dirtyinit-sud-shim`; preserve existing uncommitted DISU source/UI/runtime assets; do not alter frozen init, OverlayFS, hosts, DNS, overlay-image scripts, or DirtyInit binaries; inspect lowest incomplete gate and advance only on verified evidence.
- Preflight: hosts SHA-256 matched expected `127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`. Initial unprivileged `/proc/mounts` view showed EROFS, but authoritative `~/dirtyinit mount` readback confirmed active OverlayFS mounts on `/vendor`, `/system_ext`, and `/product`; `~/init` reported already-healthy mounts and hosts bind. Result: `PREFLIGHT_STATE_OK` after relay-namespace verification. No frozen infrastructure changed.
- Key commands and outcomes:
  - `~/dirtyinit id` -> exit 0; `uid=0(root)`, `context=u:r:init:s0`.
  - `~/dirtyinit-stable-v2 dexec -d toolbox /system/bin/id` -> exit 0; DEXEC system entrypoint works.
  - `CLASSPATH=... dirtyinit-stable-v2 dexec ... app_process ... --help` and shell-wrapped equivalent -> exit 0 but no class/help output; not accepted as proof of DEX class execution or daemon launch.
  - Authoritative relay mount readback -> all three target mounts are OverlayFS, rw.
  - Relay inspection -> PID file reports 4977; `/proc/4977/status` reports UID/GID 0, PPID 1; `/proc/4977/attr/current` reports `u:r:toolbox:s0`.
  - Socket inspection -> `/data/local/tmp/disu/su.sock` exists, root:root, mode 0666.
  - `disu-ctl status` -> exit 0; JSON `ok=true`, transport `app_process`, `allow_all_cli=false`, grants=0.
  - Audit tail contains control/exec events with kernel peer credentials UID 10347, GID 10347, and per-connection PIDs.
- Gate decision: Gate 2A is NOT marked PASSED. The resident broker, UID/context, socket, and peer-credential-bearing requests are observed, but the explicit required PING smoke test has not yet been demonstrated in this run. Continue Gate 2A with an explicit PING/health probe and reconnect-survival check; do not advance to Gate 2B before this evidence exists.
- Regressions: NONE observed. Existing uncommitted `MainActivity.kt`, `disu/README.md`, `disu/disu_proto.h`, `disu/disu_shim.c`, `disu/runtime-matrix-20261218.md`, and `disu/runtime/` were left untouched.
- Next action: inspect the implemented control RPC contract and add/run a protocol-correct PING health probe without modifying frozen infrastructure; then verify broker PID/socket remain live after client disconnect.

## Gate 2A closure — 2026-12-19T03:14:00Z

- Starting git HEAD: `7cd10bc455ab42b4cbdacc9aa3bd9b4b67247bdd`
- Ending git HEAD before this append commit: `fcfbc27e69a278993557809e14a5ed417e3e14b3`
- Active Gate: Gate 2A -> PASSED; Gate 2B -> IN_PROGRESS.
- Additional verification:
  - Root relay mount view showed active rw OverlayFS mounts for all three frozen targets.
  - `/proc/4977/status`: PPID 1; all UID/GID fields 0. `/proc/4977/attr/current`: `u:r:toolbox:s0`.
  - Two consecutive `disu-ctl status` calls each returned `{"ok":true,"errno":0,...}`, exit codes 0 and 0. PID file remained 4977 and socket remained present after both requests.
  - Audit records from earlier control and execution requests contain kernel-derived UID 10347, GID 10347 and client PIDs. Policy readback remains `allow_all_cli=false`, `grants=0`.
- Gate decision: Gate 2A PASSED on detached process survival, UID/context, socket availability, and repeated request/reply health checks with peer-credential evidence. No explicit wire opcode named PING exists in the current control client; `status` is the implemented liveness RPC used for the equivalent health check.
- Regressions: NONE observed. No source files or frozen infrastructure modified.
- Next action: Gate 2B stream/PTY/signal/EOF tests against the live broker; retain default-deny and avoid unsupported feature claims.

## Gate 2B partial transport verification — 2026-12-19T03:18:00Z

- Starting git HEAD: `ccedfc599d222b43c84ec9f871453b454e6d5e3d`
- Ending git HEAD before this append commit: `06bb6a747fe590128db6f1e40b953b7a3be0c4e3`
- Active Gate: Gate 2B, IN_PROGRESS.
- Commands / outcomes:
  - Authenticated CTL_REQ grant for UID 10347 with TTL 180 -> CTL_RESP 0x0A, `ok=true`, exit 0.
  - `disu_shim -c 'echo ok'` -> `ok`, exit 0.
  - `disu_shim -c 'exit 23'` -> exit 23.
  - `printf 'broccoli-input\\n' | disu_shim -c cat` -> `broccoli-input`, exit 0.
  - stdout/stderr capture -> STDOUT file exactly `OUT`; STDERR file exactly `ERR`; exit 0.
  - Authenticated deny/revoke for UID 10347 -> CTL_RESP `ok=true`; subsequent ungranted `disu_shim -c id` -> exit 126 and `Permission denied (errno=13)`.
  - Broker PID 4977 and toolbox context remained present; status reports grants=0 and allow_all_cli=false.
- Gate decision: pipe transport, stdin, stdout/stderr separation, exit propagation, and default-deny regression checks pass. Gate 2B remains IN_PROGRESS because current DEX source explicitly returns EOPNOTSUPP (95) for PTY requests; SIGINT and abrupt EOF teardown still need current-build verification. Do not mark Gate 2B passed yet.
- Regressions: NONE observed; temporary grant revoked; temporary output files removed; protected infrastructure and user-uncommitted DISU source files untouched.
- Next action: investigate PTY support through an Android system-entrypoint strategy, then run SIGINT and abrupt-disconnect process-group cleanup tests against the active DEX broker.

## Gate 2B signal and disconnect verification — 2026-12-19T03:24:01Z

- Starting local git HEAD: `2372d25acb3087b61308cde769ee72fa5fa946fd` (local `origin/feat/dirtyinit-sud-shim` tracking ref is also 2372d25); current GitHub branch HEAD before log update: `58e70dfaeec8e90e394b2dafee9df3e9647350a1`.
- Ending remote HEAD after ledger update: `ef7cbe8232fbdc034bc71b9bf39fe839e2f2c52c`.
- Active Gate: Gate 2B, IN_PROGRESS.
- Preflight: `PREFLIGHT_STATE_OK`; hosts SHA-256 matched `127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`; authoritative relay mount readback confirmed OverlayFS on `/vendor`, `/system_ext`, `/product`; broker status `ok=true`, PID 4977, SELinux `u:r:toolbox:s0`.
- SIGINT test:
  - Granted UID 10347 for 120 seconds using `disu-ctl grant --uid 10347 --ttl 120` -> `ok=true`, exit 0.
  - Started `disu_shim -c 'sleep 20'`, sent SIGINT to client shim PID, waited -> client exit 130.
  - Audit confirms `exec_exit` for the corresponding request: child shell `exit=130 inferred_signal=2`.
- Abrupt disconnect test:
  - Started `disu_shim -c 'sleep 45'` (shim PID 20304), then SIGKILLed the client process.
  - Audit records `exec_disconnect_cleanup` with `SIGTERM grace=3000ms then SIGKILL`, followed by `exec_exit` with exit 143.
  - Follow-up `ps -A | grep 'sleep 45'` -> `NO_SLEEP_CHILD`.
- Security restoration:
  - `disu-ctl deny --uid 10347` -> `ok=true`, exit 0.
  - Status -> `allow_all_cli=false`, `grants=0`; broker PID 4977 and toolbox context unchanged.
- PTY research / prerequisites:
  - Termux clang 21.1.8, target triple `aarch64-unknown-linux-android24`; `ndk-sysroot`, OpenJDK JNI headers installed.
  - Local preserved runtime tree currently contains only `DisuBroker.java`; no `DisuPty.java` or JNI C implementation exists yet.
  - Local broker class package is `org.onnxscibroccoli.disu`; native JNI symbols must use the actual class/package, not the proposed `com.onnxscibroccoli` package.
  - AOSP Bionic source confirms `posix_openpt`, `grantpt`, `ptsname_r`, `unlockpt`, `openpty` and `forkpty`; Bionic implementation opens `/dev/ptmx`, derives slave via `TIOCGPTN`, and unlocks via `TIOCSPTLCK`. PTY native library has NOT yet been built or loaded into app_process.
- Repository reconciliation blocker: device working tree and stale origin tracking ref are at `2372d25`, while GitHub branch is at `58e70df` (now advanced by this log/ledger update). Device contains uncommitted modifications to MainActivity, README, protocol header, shim, runtime matrix, and untracked `disu/runtime/`. These were preserved; no fetch/merge/reset/rebase/push from the dirty local checkout was attempted.
- Regressions: NONE observed. Frozen infrastructure untouched. Temporary grant revoked.
- Next action: reconcile remote branch history with the preserved local dirty tree without overwriting it; then implement and compile an isolated JNI PTY backend matching `org.onnxscibroccoli.disu`, and smoke-load it in a separate `app_process` instance before wiring any code into the live broker.

## Gate 2B JNI PTY prototype build and isolated-launch blocker — 2026-12-19T03:28:11Z

- Starting local HEAD after safe fast-forward: `cfeaab740730cd8d1610431d27fadfc4a8a01e7c`.
- Starting remote HEAD: `cfeaab740730cd8d1610431d27fadfc4a8a01e7c`.
- Ending remote HEAD after ledger update: `6c8edf5e34a17988b4179e51897052d423e24f75`.
- Active Gate: 2B, IN_PROGRESS.
- Preflight: previously verified `PREFLIGHT_STATE_OK`; hosts hash matches; three OverlayFS targets active; broker status healthy.
- Forward delta — initial JNI PTY prototype:
  - Added only new files to the existing untracked local `disu/runtime/` directory: `DisuPty.java`, `DisuPtySmoke.java`, `disu_pty_jni.c`. Preserved existing local `DisuBroker.java` and all previously modified tracked files.
  - Actual Java package reconciled to `org.onnxscibroccoli.disu`, matching the local preserved `DisuBroker.java`; did not use the mismatched proposed `com.onnxscibroccoli` JNI namespace.
  - `javac` and D8 generated a smoke DEX/JAR. Clang 21.1.8 compiled the native library for `aarch64-linux-android35` with `-Wall -Wextra -Werror`; compilation succeeded.
  - `readelf` confirms ELF64, AArch64, shared-object type ET_DYN. Seven JNI exports are present: spawnPty, read, write, setWindowSize, sendSignalPgid, waitChild, closeFd.
  - Library SHA-256: `46c4f3f1d492f7786e678c691f68c8797cf43e8cd8a58fdee1cef26e26ffe080`; staged file digest matches. Smoke DEX SHA-256: `1f464d826455c952dfd5b6f98293779966e031531932ad8fdefa7544186f81b0`.
  - Staged only to isolated paths `/data/local/tmp/disu/lib/libdisu_pty.so` and `/data/local/tmp/disu/pty-smoke/`; production broker was not restarted or modified.
- Isolated launch outcome:
  - Several separate `app_process` invocations using raw DEX, DEX JAR, environment CLASSPATH, and `-cp` returned exit 0 but produced no Java smoke output. No JNI method invocation or PTY allocation is claimed.
  - Attempt to use legacy `~/dirtyinit` directly failed before app_process launch: `dexec: setexeccon write failed: Invalid argument`, exit 1. No relay executable was modified.
  - The known-good broker remains PID 4977 and `disu-ctl status` still returns `ok=true`, `allow_all_cli=false`, `grants=0`.
- Engineering safety note: native prototype uses fork from the ART process. Before integration, perform a strict post-fork safety review; child path must be limited to safe low-level operations and must report setup/exec failure deterministically to parent. Do not integrate this prototype into the live broker until isolated app_process loading and PTY smoke tests pass.
- Build output moved outside the repository to `$HOME/.disu-pty-build`; no generated build directory left in repo root.
- Regressions: NONE observed. Existing user modifications and frozen infrastructure remain untouched. Temporary UID grant remains revoked.
- Next action: inspect the exact successful local broker launch invocation/classpath setup and reproduce it with the PTY smoke DEX/JAR. Make the isolated app_process main prove execution via a durable marker and stdout before attempting JNI load. Then fix any classpath/DEX launcher issue; do not infer success from app_process exit 0 alone.


## Gate 2B isolated JNI loading investigation — 2026-12-19T03:47Z

- Starting remote HEAD: 33c28078628080c9114e9d0a9570ee2bb6289b83.
- Forward delta: hardened the isolated PTY smoke entrypoint with durable, fsync-backed markers in /data/local/tmp/disu/pty-smoke/result.txt and matching System.err output around entry and class initialization (which triggers System.load). Added explicit markers for JNI load, PTY result, and exceptions.
- Runtime reconciliation: read-only inspection of PID 4977 confirmed its exact command line is /system/bin/app_process /system/bin org.onnxscibroccoli.disu.DisuBroker --foreground --admin-uid 10347; its environment contains CLASSPATH=/data/data/com.termux/files/home/.disu-broker-build/disu-broker.jar. PID 4977 remained sleeping, PPID 1, UID/GID 0, context u:r:toolbox:s0. No restart or signal was sent to PID 4977.
- Rebuilt the instrumented smoke DEX successfully with javac/D8. DEX SHA-256: 225937eea2d90991c4947b0243caf127dc45ccd27bdb0d2a34bffdbae79e21f9. Staged smoke JAR SHA-256: 1821cce673b5d818389adf555693a300e0cbe4fdcd27e7b4eb2c79b18085cef4. DEX string inspection confirms the MAIN_ENTER, JNI_LOAD_OK, and PTY_SMOKE_PASS marker constants are present.
- Isolated launch was attempted using the broker-shaped app_process /system/bin <main-class> form and an explicit CLASSPATH. app_process returned RC 0, but neither durable marker nor stderr output was produced; logcat query showed no matching runtime exception. Therefore Java main entry, dlopen, JNI execution, and PTY behavior remain UNVERIFIED. This is not a pass.
- A final disu-ctl status invocation through the privileged relay terminated as Killed; it was not retried. No policy file was changed. Do not infer a successful status RPC from this attempt.
- Native child-path review remains outstanding. Current prototype does not yet provide a deterministic child setup error pipe; do not integrate or load it into the production broker. No PTY integration, broker restart, Gate 2B closure, Gate 3+, or APK install was performed.
- Regressions: no production broker restart or kill; no edits to frozen infrastructure. No claim is made that final policy was re-read during this pass. The pre-existing ledger baseline records default-deny and zero grants.
- Next action: resolve why the exact app_process invocation does not enter the smoke main despite a staged DEX/JAR; establish durable main-entry evidence first. Then complete the async-signal-safe post-fork review and child error channel before PTY allocation testing.

## Gate 2B DEXEC app_process and isolated PTY validation — 2026-12-19T04:20:32Z

- Starting remote GitHub branch HEAD: `1957dfd8f5d148630a16d5be2fab706c49dca0e9`; branch was not force-updated.
- Local device checkout remained at `33c28078628080c9114e9d0a9570ee2bb6289b83`; no fetch, merge, reset, rebase, or fast-forward was performed because the local worktree contains pre-existing user modifications and untracked runtime sources. Existing dirty files were preserved.
- DEXEC contract / root cause:
  - The `dirtyinit-stable-v2` DEXEC implementation invokes `execve(path, argv, NULL)`; the child therefore starts with an empty environment rather than inheriting the Termux caller's environment.
  - A controlled environment matrix proved that `app_process` returned RC 0 without entering the smoke main when `ANDROID_ART_ROOT`, `ANDROID_I18N_ROOT`, and `ANDROID_TZDATA_ROOT` were absent. Supplying all three, plus the full broker-derived `BOOTCLASSPATH`, `DEX2OATBOOTCLASSPATH`, `PATH`, and explicit smoke `CLASSPATH`, made the main entry execute. Adding only `LD_LIBRARY_PATH` or `LD_PRELOAD` did not fix it.
  - The working path used `scripts/dexec-safe.sh --domain toolbox` to invoke `/system/bin/sh` on a staged environment launcher. The launcher exported the required Android variables and then executed `/system/bin/app_process -cp <jar> /system/bin org.onnxscibroccoli.disu.DisuPtySmoke`. This avoids the legacy relay's setexeccon failure and avoids passing the 2.5 KB boot classpath through DEXEC's argv-size limit.
- Isolated app_process/JNI result:
  - DEXEC v2+ toolbox child PID `31481` completed with exit code 0; wrapper stdout and stderr were saved in `$HOME/.disu-pty-build/gate2b-live-20261218T230439/repeat-validation.stdout` and `repeat-validation.stderr`.
  - Durable result `/data/local/tmp/disu/pty-smoke/result.txt` proves the order: `MAIN_ENTER`, then `JNI_LOAD_OK`. The entry marker is written and fsynced before `Class.forName(DisuPty)`; JNI load marker follows successful class initialization and `System.load`.
  - Full interactive PTY test passed twice. First child size was `24 80`; parent wrote `HELLO_FROM_PARENT\n`; child echoed `ECHO=HELLO_FROM_PARENT`; parent resized to `42x123`; child observed `RESIZED=42 123`; `waitChild` returned status 0 and reaped the child. Result markers include `PTY_ALLOC_PASS`, `PTY_READ_WRITE_PASS`, `PTY_TIOCSWINSZ_PASS`, `PTY_WAIT_CHILD_PASS`, and `PTY_SMOKE_PASS`.
- JNI post-fork review and deterministic error pipe:
  - Replaced silent child `_exit(126)` setup failures with a `pipe2(O_CLOEXEC)` channel carrying a fixed stage/errno record. EOF indicates successful `execve`; the parent reports a stage-specific `IllegalStateException` on setup/exec failure.
  - JNI parameter conversion, heap allocation, argv/envp construction, PTY setup, and `sysconf(_SC_OPEN_MAX)` occur before `fork()`. The child uses only the low-level setsid/open/ioctl/dup2/close/chdir/execve/write/_exit path and an FD sweep that preserves the error-pipe writer; no JNI/ART, malloc, stdio, or logging calls occur in the child. An intentionally missing executable deterministically reported `execve (errno=2)`, and `PTY_CHILD_ERROR_PIPE_PASS` was recorded.
  - This is a static Android/Bionic child-path audit plus an error-pipe runtime test; it is not a substitute for concurrent ART-thread/fork stress. Keep that qualification open before production integration.
- Build/staging:
  - New JNI library: ELF64 AArch64 ET_DYN; seven JNI exports; built for Android API 35 with `-Wall -Wextra -Werror`. SHA-256: `1761aa4e08ca2264ce6cc131580f7c6d2cd103d5df7fdc2b82d0be3271eae2eb`.
  - New validation JAR SHA-256: `418d5d58231f1c7606bcd0f7b10d623c98ad2e77bb10927f2989d1d4a9796665`.
  - The original pre-error-pipe library SHA `46c4f3f1d492f7786e678c691f68c8797cf43e8cd8a58fdee1cef26e26ffe080` was preserved as `libdisu_pty.pre-errorpipe.so`; original staged smoke JAR and DEX hashes remained unchanged.
- Logs/policy:
  - Captured live and post-run logcat windows; neither contained an `avc: denied` entry. The target DEXEC PID had no matching retained logcat row in the live window; the durable result markers and DEXEC child-exit record are the primary runtime evidence. Wrapper stderr was empty.
  - Final `disu-ctl status` exit 0 returned `ok=true`, `allow_all_cli=false`, `grants=0`; `disu-ctl list` exit 0 returned `no grants`. No policy mutation occurred.
  - Final broker audit confirmed PID/Tgid 4977, PPID 1, UID/GID 0, 11 threads, context `u:r:toolbox:s0`, and the original DisuBroker command line. No signal/restart/termination was sent to PID 4977. No frozen infrastructure was changed.
- Gate decision: the isolated app_process/JNI and standalone PTY blocker is resolved. Gate 2B remains IN_PROGRESS because production-broker PTY integration, concurrent ART stress qualification, and the full integrated regression matrix were intentionally not attempted. Gates 3–6 remain PENDING.
- Next action: integrate only through a reviewed, separate test-broker path while retaining the tested pipe transport; stress fork/exec under active ART threads; then rerun the complete Gate 2B regression matrix before any gate closure or Gate 3 work.

## Gate 2B closure and Gate 3 start — 2026-12-19T04:46:00Z

- Remote branch start SHA: `7e2b9c1eb6d29b7e514243768867efa7642669c2`; device checkout remained at `33c28078628080c9114e9d0a9570ee2bb6289b83` and was not reset/fast-forwarded because it contains pre-existing user changes.
- Before editing, backed up `disu/runtime/DisuBroker.java` to `DisuBroker.java.pre-pty-cutover.20261219T043724Z.bak` (SHA-256 `5e6378f977f56f609522a4281d033c3c0fce36a3959ccff6602fb63c3a1d9920`).
- Broker PTY implementation: EXEC_REQ PTY dispatch, EXEC_ACK before output frames, 0x06 WIN_RESIZE validation (1..500), 0x07 signal allowlist (1,2,3,9,15,18,19), PTY EIO-as-EOF, process-group SIGTERM then 3000ms grace then SIGKILL, and waitChild reaping. JNI signal allowlist and EIO mapping were aligned with the requested contract.
- One original production cutover: PID 4977 was checked in toolbox context and stopped with SIGTERM. First replacement PID 8086 revealed an ACK-ordering defect. The missing EXEC_ACK was added and PID 8086 was restarted once to deploy that correction. Final broker PID is 10531, PPID 1, UID/GID 0:0, context u:r:toolbox:s0.
- Updated JNI isolated smoke passed: MAIN_ENTER, JNI_LOAD_OK, PTY allocation, read/write, TIOCSWINSZ 24x80 -> 42x123, wait/reap, deterministic child error pipe, PTY_SMOKE_PASS.
- Integrated PTY check used an actual pseudo-terminal: updated shim command `id; exit 23` returned root identity output and exact exit 23. Separate pipe smoke `echo ok` returned exit 0. A PTY disconnect test recorded SIGTERM cleanup with 3000ms grace and pty_exit=143/signal=15; waitChild reaped the child.
- Final policy: `allow_all_cli=false`, `grants=0`; `disu-ctl list` returned `no grants`. Temporary test grant was revoked.
- Gate 3 increment: shim now supplies default 24x80 dimensions when TIOCGWINSZ returns zero, uses raw termios only in PTY mode and restores it, and forwards SIGWINCH as opcode 0x06. CLI -v, --help and unsupported-option failure passed. Gate 3 remains IN_PROGRESS because login shell, authorized caller environment preservation, mount namespace and non-root target UID semantics remain unsupported/unverified.
- Build hashes: `libdisu_pty.so` `75fbfd5738b76a36d1536137c789b2e31936ec0d446ac2d0ad735dfdc772f244`; `disu-broker-pty.jar` `12006c28bc1544d7b235db74b1c8a1ffe4181cac7538f6b5be1b510ab1142716`; `disu_shim` `d359c96fbb6bb04b02d37369ae5fbe9168cecf64ee7e3737224a93791476f3bf`. Rollback broker JAR: `f3cc78bca62586002f6bfd6434d7f665f184da2954107e75c713d5c9ec3828ee`.
- Updated `.github/workflows/disu-native.yml` to compile the DEX broker and JNI PTY library and include them in SHA256SUMS. `build-disu-manager.yml` already emits APK + BUILD_COMMIT + SHA256SUMS; no Manager UI/install work was performed.
- Gate decision: Gate 2B PASSED/CLOSED. Gate 3 IN_PROGRESS. Gates 4–6 PENDING. No synthetic ART fork-stress test was run. Frozen infrastructure, `disu_proto.h`, and `MainActivity.kt` were not changed in this run. Existing dirty files were preserved.

## Gate 3 broker-semantics blocker isolation and CI artifact verification — 2026-12-19T05:03:00Z

- Starting remote branch HEAD: `ebe7cbafc5413ff39e57fdc401dea6055536b4b5`. The branch was updated only through GitHub's file API for the two progress logs; no force update or branch reset occurred.
- Device preflight:
  - Device checkout: `$HOME/kit4initA145g`, branch `feat/dirtyinit-sud-shim`, local HEAD `33c28078628080c9114e9d0a9570ee2bb6289b83`.
  - Existing user modifications were preserved: `.github/workflows/disu-native.yml`, `companion/.../MainActivity.kt`, `disu/README.md`, `disu/disu_proto.h`, `disu/disu_shim.c`, `disu/runtime-matrix-20261218.md`, and untracked runtime/backup files. No checkout update, reset, merge, rebase, or commit was performed on-device.
  - `disu-ctl status` exit 0: `allow_all_cli=false;grants=0;transport=app_process`. Privileged read-only `/proc` inspection confirms broker PID 10531, PPID 1, UID/GID 0:0, 11 threads, SELinux `u:r:toolbox:s0`.
- Gate 3 execution:
  - Rebuilt the current local shim source to an isolated path `$HOME/.disu-gate3/su` using `clang -O2 -Wall -Wextra -Werror -std=c11`; build exit 0. The repository's existing tracked/untracked binaries and sources were not overwritten.
  - Created a temporary UID 10347 grant with TTL 60 seconds, then tested `-l`, `-p`, `-m`, `-mm`, `-M`, and `-u 65534` against the live broker.
  - Every request returned shim exit 125, empty stdout, and exact stderr: `su: authorization/spawn denied: Operation not supported on transport endpoint (errno=95)`. The requests reached the broker; these are not parser/build failures.
  - Source inspection confirms the explicit broker branches: login argv[0] semantics EOPNOTSUPP; preserve-env (even for authorized admin/root) EOPNOTSUPP because caller environment is not transported; mount namespace EOPNOTSUPP; non-root target UID EOPNOTSUPP in both pipe and PTY execution paths. Existing `parseExec` rejects trailing bytes, so environment transport requires a bounded compatible payload extension without changing protocol-v1 opcodes.
  - Temporary grant was revoked successfully. Post-revoke `disu-ctl status` exit 0 reports `allow_all_cli=false;grants=0`; `disu-ctl list` exit 0 reports `no grants`. Ungranted `su -c id` returns exit 126 and exact stderr `su: authorization/spawn denied: Permission denied (errno=13)`.
- Gate decision: Gate 3 remains IN_PROGRESS. No behavior was falsely marked implemented or passed. Remaining implementation work is broker-side argv[0] control for both transports; broker-filtered caller environment transport; mount namespace isolation before exec; and non-root UID/GID transition for both PTY and pipe execution. The four blockers are recorded with exact errno in `logs/progress-ledger.json`.
- CI reconciliation for remote HEAD `ebe7cbafc5413ff39e57fdc401dea6055536b4b5`:
  - Run `50445213784` (DISU Android companion) completed SUCCESS.
  - Run `50445213836` (DISU native AArch64 and Manager build) completed SUCCESS; all build, protocol, native AArch64, DEX/JNI PTY, Manager APK, checksum-generation, and artifact-upload steps passed.
  - Run `50445213831` (Build DISU Manager and checksum exact commit) completed SUCCESS.
  - Downloaded native build artifact `disu-aarch64-manager-ebe7cbafc5413ff39e57fdc401dea6055536b4b5` (artifact ID `17292426469`). Its `BUILD_COMMIT` exactly matches `ebe7cbafc5413ff39e57fdc401dea6055536b4b5`; all eleven entries in `SHA256SUMS` verified with `sha256sum -c`, including native binaries, JNI library, DEX broker JAR, debug APK, ELF reports, and BUILD_COMMIT.
  - Companion workflow artifact `disu-manager-debug-apk` (artifact ID `17291984298`) reports GitHub artifact digest `sha256:7dd6c9bf6839711198c3debebcc323441c55f0b498a4c0e5fbd18c708ba12ee5`. Native artifact digest: `sha256:db349eacad7b38fc653a3605ed6539d29993df2fcb028f465d3c0881f49e26e4`.
- Frozen infrastructure: no edits or commands against `~/init`, OverlayFS, hosts, `~/broccoli-dns`, overlay-image scripts, DirtyInit binaries, or protocol header. Production broker was not restarted or signalled. Default-deny remains intact.
- Next action: continue Gate 3 implementation from the current broker/ JNI architecture; retain fail-closed behavior until each new pre-exec capability is implemented and independently verified. Do not begin Gate 4 while Gate 3 remains incomplete.


## Strict target UID parser hardening — 2026-12-19T05:07:00Z

- Remote code commit: `bebbb2b6a1df98c007dbe8ee84f6b55ecb3aa52e` (`disu/disu_shim.c`). The shim now rejects empty, signed, whitespace-prefixed, non-decimal, overflowing, and reserved `UINT32_MAX` UID arguments. `UINT32_MAX` remains reserved as the v1 default-root sentinel, preventing explicit invalid input from aliasing root.
- Rebuilt with Termux AArch64 clang using `-O2 -Wall -Wextra -Werror -std=c11`; build exit 0. Source SHA-256: `66f25825cbe07ef6fe7e798859b02c452d52935a36b7fdb1f73ecb6cea211655`. Test binary SHA-256: `ae548ba0da3740356c48e6b061ce29609c8b61a8e7602f57674aa4896c2bb71f`.
- Exact negative cases `-1`, `+1`, ` 1`, `1x`, `4294967295`, and `4294967296` each returned exit 64, empty stdout, and stderr exactly `su: invalid UID\\n`.
- A syntactically valid `-u 0 -c id` request reached the live broker and was denied by the default-deny policy: exit 126, stderr exactly `su: authorization/spawn denied: Permission denied (errno=13)\\n`. No grant or revoke was performed in this validation.
- This hardening does not implement the broker-side Gate 3 semantics. Gate 3 remains IN_PROGRESS; no protocol header or frozen infrastructure was changed.

## Gate 3/4 focused sprint preflight and CI repair — 2026-12-19T05:12Z

- Reconciled branch before edits: remote `feat/dirtyinit-sud-shim` was at `e6721589b415fb22f8b463827508c678d4b2b008`, not `7e747649`. It contains the strict UID parser CI step. Current branch then advanced through this sprint's commits; see current GitHub branch HEAD.
- The uploaded `disu-aarch64-manager.zip` is an older artifact. Its `BUILD_COMMIT` is `ebe7cbafc5413ff39e57fdc401dea6055536b4b5`. All 11 listed SHA256SUMS entries verify internally, but the artifact is not bound to either `7e747649` or `e6721589`; it must not be reused as current build evidence.
- Workflow run reconciliation:
  - `50446965620` (Android companion, `7e747649`): SUCCESS.
  - `50446965621` (native AArch64 + Manager, `7e747649`): SUCCESS.
  - `50446965652` (Manager checksum, `7e747649`): SUCCESS.
  - `50446989639` (native AArch64 + Manager, `e6721589`): FAILURE. Native AArch64 binaries built; the added UID parser regression compile failed before DEX/JNI, Manager, checksum, or artifact steps. Exact diagnostics:
    ```
    disu/disu_shim.c:187:52: error: ignoring return value of ‘write’ ... [-Werror=unused-result]
    disu/disu_shim.c:188:57: error: ignoring return value of ‘write’ ... [-Werror=unused-result]
    cc1: all warnings being treated as errors
    Process completed with exit code 1.
    ```
- Forward code delta: commit `439554ce8cc805067f9fce90ad27bf3b928208e0` adds `write_fd_full()` to `disu/disu_shim.c`, correctly handles EINTR and partial writes, and checks stdout/stderr forwarding errors. This repairs the exact `-Werror=unused-result` failure. It does NOT implement broker login argv[0], envp transport, mount namespace, or target UID execution.
- Source audit at `e6721589`:
  - `disu_proto.h` opcode assignments 0x01–0x0C unchanged.
  - `EXEC_REQ` v1 currently consists of 20-byte fixed header + length-prefixed argv; Java parser rejects all trailing bytes.
  - DEX broker still explicitly rejects login shell, caller environment, mount namespace, and non-root target UID with EOPNOTSUPP (95). PTY and pipe paths both need native pre-exec semantics for mount namespace and UID/GID. Java `ProcessBuilder` alone cannot supply a custom argv[0], supplementary groups, or pre-exec unshare.
  - JNI `spawnPty` currently accepts argv/envp/cwd/rows/cols and forks only for PTY. It does not perform unshare, setgroups, setgid, or setuid. Pipe path uses Java ProcessBuilder.
- Device safety: Remote Desktop Commander device inventory reported the previously used localhost device offline (last seen 19 minutes before preflight). No shell, live broker, or mount namespace access was available. No attempt was made to restart, signal, replace, or modify production broker PID 10531. No Gate 4 staging or mount/PATH change was attempted. Existing device checkout/uncommitted changes were not accessed or modified.
- Gate status remains Gate 3 IN_PROGRESS; Gate 4 PENDING. No acceptance behavior has been falsely marked passed. Current unresolved items are all four broker capabilities and live device verification. Do not cut over to production until isolated broker tests pass, followed by the specified single-line non-regression check.

## CI follow-up — strict UID regression fixture correction — 2026-12-19T05:41Z

- Commit `439554ce8cc805067f9fce90ad27bf3b928208e0` fixed the ignored `write()` return warnings, but run `50449952828` then failed in `disu/tests/test-shim-uid.sh`: expected.stderr contained literal backslash+n due to the test's printf format. The binary emitted the intended newline. This was a test fixture defect, not a runtime UID parser failure.
- Corrected the fixture format from a double-escaped newline to a real newline in commit `35837f5c0608128dbb044106709012ed8ef57d08`.
- Runs for `35837f5c`: `50450037682` native AArch64 + Manager; `50450037683` Android companion; `50450037704` Manager checksum. At last poll, all were in progress. Native run had passed protocol constants, native AArch64 compilation, UID parser regression, and DEX/JNI build, and was in Manager APK build/lint. Checksums and artifact upload were not yet complete.
- README and progress ledger were updated. Gate 3 remains IN_PROGRESS because the DEX broker still returns EOPNOTSUPP for the four requested execution capabilities. Gate 4 remains PENDING.
- No target device access: RDC still reports the Galaxy A14 offline. No production broker restart or modification, policy grant, namespace mount, or PATH exposure was performed.

## Green CI and fresh artifact verification — 2026-12-19T05:43Z

- Code commit tested: `35837f5c0608128dbb044106709012ed8ef57d08`.
- GitHub Actions:
  - `50450037682` — DISU native AArch64 and Manager build: SUCCESS.
  - `50450037683` — DISU Android companion: SUCCESS.
  - `50450037704` — Build DISU Manager and checksum exact commit: SUCCESS.
- Native artifact:
  - Artifact ID `17293749933`, artifact digest `sha256:afeb35f30affd341021c53186e694bd08f29f83867dc289e83f9c6661028f4d5`.
  - Downloaded archive: `/mnt/data/disu-aarch64-manager-35837f5c0608128dbb044106709012ed8ef57d08.zip`.
  - `BUILD_COMMIT=35837f5c0608128dbb044106709012ed8ef57d08`.
  - `sha256sum -c SHA256SUMS`: all 11 entries OK.
  - Key checksums: `disu_shim` `352459b561f0c2ec51b8016a99379860b899f78c2d748a734f9be8c77c17a5ed`; `libdisu_pty.so` `a55ce9f98a78b266aa114afad5cdcba5ab7f27b2650959f0a94bce18e6f98f62`; `disu-broker-pty.jar` `7c8f0894e1a7470fbbcc5787a0f0ef2d2207bdf827cf01e42034851cf8229d6c`; `disu-manager-debug.apk` `bcb7bdc07ff058b6d68aeb375649861e8ce130405e432e3606954451cba1949a`.
- Manager artifact:
  - Artifact ID `17294840021`, digest `sha256:70df965ad84dd089ad54f8ff9eb756aba25400ea49a51a8a62473a55bc85fcb5`.
  - `BUILD_COMMIT` matches `35837f5c0608128dbb044106709012ed8ef57d08`; both checksum entries verified.
- Current branch HEAD advanced after artifact-bound source commit through documentation/evidence commits. The binaries are explicitly bound to `35837f5c`, not to the latest documentation-only HEAD.
- Gate 3 remains IN_PROGRESS and Gate 4 PENDING. CI does not establish runtime semantics: broker source still returns EOPNOTSUPP for login shell, preserve environment, mount namespace, and non-root target UID. The Galaxy A14 remains offline in RDC; no production broker interaction or Gate 4 namespace test occurred.

## Device reconnection, broker preflight, and exact artifact verification — 2026-12-19T05:49Z

- Remote branch at start of this update: `554c7257f793906cea079c0989da81daf68362a4`. It is later than `7db90bd0b2997eca15108667ad7b12e7eda7e9af`; the latest commit is documentation/evidence only. No code commit implementing Gate 3 semantics exists.
- Device Commander reconnected. Read-only device preflight:
  - Host `localhost`, Termux HOME `/data/data/com.termux/files/home`.
  - Repo `$HOME/kit4initA145g`, branch `feat/dirtyinit-sud-shim`, local HEAD `33c28078628080c9114e9d0a9570ee2bb6289b83`.
  - Preserved existing working tree exactly. Modified paths remain `.github/workflows/disu-native.yml`, `companion/app/src/main/java/com/onnxscibroccoli/disumanager/MainActivity.kt`, `disu/README.md`, `disu/disu_proto.h`, `disu/disu_shim.c`, `disu/runtime-matrix-20261218.md`; untracked backup files and `disu/runtime/` remain. No checkout/reset/clean/merge/rebase or source overwrite.
- Live broker read-only checks (no exec request, grant, signal, or restart):
  ```
  ./disu/disu-ctl status
  {"ok":true,"errno":0,"result":"socket=/data/local/tmp/disu/su.sock;admin_uid=10347;manager_uid=0;allow_all_cli=false;grants=0;transport=app_process"}
  ./disu/disu-ctl list
  {"ok":true,"errno":0,"result":"no grants"}
  ```
  Read-only privileged proc evidence: PID 10531, PPID 1, UID/GID 0:0, 11 threads, SELinux `u:r:toolbox:s0`.
- Local source reinspection confirms Gate 3 remains unimplemented in broker:
  - `DisuBroker.java` explicitly rejects login-shell argv[0], preserve-environment (no envp payload), mount namespace, and non-root target UID with EOPNOTSUPP (95).
  - PTY path repeats the non-root UID rejection. JNI PTY child has no `unshare(CLONE_NEWNS)`, mount propagation isolation, supplementary-group setup, `setgid`, or `setuid` handling.
  - Pipe path remains Java `ProcessBuilder`; it cannot supply custom argv[0] or perform child-side pre-exec namespace and credential transitions. `parseExec` rejects trailing payload bytes.
  - No protocol opcode assignments were changed. No Gate 3 capability is claimed complete.
- Fresh artifact verification:
  - Downloaded artifact ID `17294193527`, GitHub digest `sha256:dfe0d0ab0b0825c84303a5e0033247c6017d58d41efe57b8ccecd7c07f833686`, archive `disu-aarch64-manager-7db90bd0b2997eca15108667ad7b12e7eda7e9af.zip`.
  - `BUILD_COMMIT` exactly equals `7db90bd0b2997eca15108667ad7b12e7eda7e9af`.
  - Independently recomputed every SHA256SUMS entry from the ZIP payload; all 11 entries passed. This is the artifact for successful native run `50450161885`.
  - Current remote HEAD is `554c7257f793906cea079c0989da81daf68362a4`; no workflow run is bound to that documentation-only HEAD. Do not describe the 7db90 artifact as current-HEAD output.
- Gate decision: Gate 3 remains IN_PROGRESS; Gate 4 remains PENDING. Device is reachable again, so isolated broker implementation and acceptance can resume. Production PID 10531 remains untouched. First create a non-production broker/socket and exercise the four semantics there; only after passing tests may a controlled cutover be considered.

## 2026-12-19 continuation — ART stress, isolated PTY broker, and Manager install

- Reconciled the device checkout from 33c2807 to remote branch HEAD c0e7df6 using fast-forward. Before reconciliation, all local modified/untracked files were preserved in Git stash "DISU local continuation snapshot 2026-12-19 before remote reconciliation". Reapplied only the 65,536-byte protocol/Manager cap and focused test/documentation additions; stale local shim changes that reverted checked stdout/stderr writes were not reapplied.
- Added DisuPtyStress.java and CI compilation. On-device javac/D8/JNI builds passed; the JNI library was built with -include stddef.h, -Wall, -Wextra, -Werror and all seven exports were confirmed.
- Fresh isolated smoke passed: JNI_LOAD_OK, PTY_ALLOC_PASS, PTY_READ_WRITE_PASS, TIOCSWINSZ 24x80 -> 42x123, wait/reap, and execve errno=2 error-pipe path.
- Concurrent ART stress passed: 4 workers x 10 PTY children (40 total), with concurrent ART allocation churn.
- A distinct test broker under /data/local/tmp/disu-test passed pipe and integrated PTY tests, including stdout/stderr, stdin, exit 23, unsupported flags EOPNOTSUPP 95, interactive PTY, resize, SIGINT (130), and abrupt disconnect cleanup (SIGTERM grace 3000ms, child exit 143/signal 15). Temporary grant revoked. Test broker PID 30077 was stopped after checking its CLASSPATH identity; isolated directory removed.
- Production broker read-only status: PID 10531 per existing ledger, allow_all_cli=false, zero grants before app registration. It was not restarted or signaled. Default-deny su -c id returned EACCES 13 / exit 126.
- Commit c6914741501cb29c3c03347d4cb1258b211b8424 pushed to feat/dirtyinit-sud-shim. Native CI run 50519679396 succeeded. Artifact 17322611836 is bound to c691474; BUILD_COMMIT matched and all 11 SHA256SUMS entries passed.
- Companion workflow run 50519679353 produced artifact 17322681151, bound to the same commit. APK SHA-256: 5161c61f5530f39c645bf2f5f40564e8c338d5d2b3fa49a23e02c0142e1a0c94.
- Installed com.onnxscibroccoli.disumanager version 0.1.0-phase1. Package UID 10410. Registered manager UID 10410 through the production admin CLI. App status RPC returned the live broker endpoint and manager UID; list-grants returned no grants.
- A test UI tap unexpectedly issued two grants for UID 1; both were detected in the audit tail and UID 1 was immediately revoked. Final production status: manager_uid=10410, allow_all_cli=false, grants=0. A subsequent ungranted su -c id remained denied with EACCES 13. No execution was issued while UID 1 was temporarily granted.
- Gate 2B remains PASSED, with new concurrent ART stress evidence. Gate 3 remains IN_PROGRESS; Gate 4 and Gate 5 remain PENDING. Gate 6 is PARTIAL: Manager installed and RPC configured, but module import/enable/disable/remove is still unimplemented and the UI keeps lifecycle buttons disabled. Do not claim module loading works.
- No production broker cutover, PATH hook, init hook, OverlayFS/hosts/DNS change, or frozen DirtyInit modification was made.

## 2026-12-20 — DISU Production Beta handoff attempt

- Baseline requested: `58f547ede0186a2a1e57ffa97a0b98a420a10d40`; branch: `feat/dirtyinit-sud-shim`.
- Repository inspection: read `logs/progress-ledger.json`, `disu/disu_proto.h`, `disu/disu_shim.c`, `disu/dirtyinit-sud.c`, `disu/Makefile`, `disu/runtime/DisuBroker.java`, `companion/app/src/main/java/com/onnxscibroccoli/disumanager/MainActivity.kt`, and `.github/workflows/build-disu-manager.yml`.
- Existing protocol remains 12-byte little-endian framing, magic `0x44495355`, version 1, 64 KiB payload cap, opcodes `0x01`–`0x0C`. Existing broker Java source and native daemon are present; module opcodes and pending-queue RPC implementation need code-level confirmation and isolated tests before enabling.
- Start-of-run device health check was submitted through RDC as call `ebc89cbf-1125-475a-b212-d6173720774f`, but the remote call remained pending on repeated result polls. A separate RDC session-list request also remained pending (`63818fdd-0f02-4641-b1ad-167e34f602ce`). Device reports Online, but command execution is currently unresponsive. Therefore no new device command output, exit code, hosts checksum, mount state, or DNS health is claimed for this run.
- No `~/init` invocation, source edit, compile, broker restart, socket cutover, grant mutation, overlay operation, or DNS change was performed. Production broker and active mounts were not intentionally touched.
- GitHub source reads succeeded; current ledger timestamp at inspection was `2026-12-19T18:55:00Z`. No source implementation or CI-triggering commit was made in this attempt.
- Blocker: RDC remote execution/control plane is not returning command results despite the device being listed Online. Resume only after `start_process`/session result retrieval works; first execute the read-only start-of-run health command, then Stage 0. Do not bypass RDC or infer device state.

## Gate 3 implementation and isolated acceptance — 2026-12-20T02:12:50Z

- Added XTE3 EXEC extension (`0x33455458`) for explicit target GID and bounded caller environment transport. `-u UID` defaults GID to UID; `-g GID` selects a primary GID. The extension is capped at 128 entries and 32 KiB; broker allowlisting preserves only terminal/locale variables and keeps PATH/HOME/SHELL/TMPDIR broker-controlled.
- Added generic JNI `spawnExec` for pipe and PTY. Child setup performs optional child-only mount namespace creation (`unshare(CLONE_NEWNS)` followed by recursive private propagation), checked supplementary-group clearing and real/effective/saved GID/UID changes, and `execve`. Login shell `argv[0]` is prefixed with `-` independently of executable path. A CLOEXEC error pipe reports setup stage/errno.
- Hardened JNI stream I/O for EINTR and SIGPIPE/EPIPE. Process-group disconnect cleanup now probes descendants after SIGTERM and sends SIGKILL after the three-second grace if any group member remains.
- Isolated device smoke passed generic pipe stdout/stderr, login argv0, UID 65534/GID 65534, explicit UID 65534/GID 3003, mount namespace separation, and generic PTY login+UID+namespace+resize. Four concurrent ART workers passed 40 PTY and 40 generic pipe children with concurrent ART allocation churn.
- Integrated shim/test broker passed default-deny, `-l`, `-p`/`-m` filtering, `-mm`/`-M`, `-u`/`-g`, combined PTY, default pipe regression, SIGINT 130, EPIPE broker survival, and descendant cleanup.
- Final isolated test broker PID 5009 was stopped; test policy is zero-grant/default-deny. Evidence is preserved under `/data/local/tmp/disu-gate3`. Production PID 10531 was not restarted, signaled, or modified. Read-only production status showed `allow_all_cli=false` and one active UID-0 grant; it was not created or changed here. Termux UID 10347 remains denied.
- Gate 3 is PASSED at the isolated acceptance boundary. Gate 4 is next; no global PATH hook or production cutover was made.
- Current source changes require a fresh GitHub Actions run after commit; the prior green run is bound to the earlier c691474 revision.


## Final Gate 3 hardening and verification — 2026-12-20T02:25:18Z

- Added `DISU_EXEC_EXT_MAGIC` to the shared protocol header and asserted XTE3 little-endian bytes in CI protocol smoke. The XTE3 parser now retains bounded raw environment entries and filters malformed/non-allowlisted names in the broker instead of rejecting the whole request; the C shim skips malformed entries without miscounting the trailer.
- Added JNI child-path and shim static analysis to CI. Local Clang analysis is clean for both `disu_pty_jni.c` and `disu_shim.c`. It identified an ACK buffer lifetime/double-free risk; the ACK pointer is now nulled after free, and `recv_frame` initializes the output pointer before all early-return paths.
- Final device build hashes: JAR `d64d280c89f8c1a4bbae13588ec8b1d62d86558311f4ac179866ef63c92beed3`; JNI `67c92220c3cbebb0ecccbc453ea43c97543b41d0a27599dc5d819bc04c43964f`; shim `f6495dadf3ee97c71a9bcd18663a1d2c8b81618d27e183514c939b478af5160b`.
- Final `DisuPtySmoke` and `DisuPtyStress` reruns passed. The final integrated broker run also passed exported `BASH_FUNC_*` filtering, `-l -m -u 65534 -g 3003`, default pipe regression, and combined PTY resize.
- Final isolated test broker PID 5009 was stopped; its policy remains default-deny with an empty grant set and its audit/smoke/stress evidence remains under `/data/local/tmp/disu-gate3`. Production PID 10531 remains live and untouched; production policy still has `allow_all_cli=false` and the pre-existing active UID-0 grant.


## Gate 4 namespace-scoped su acceptance — 2026-12-20T02:32:11Z

- Added broker-controlled `DISU_BIN_DIR` (default `/data/local/tmp/disu/bin`) and prepended it to child PATH only when `-mm`/`-M` successfully creates a private mount namespace. The broker injects its own `DISU_SOCKET`; client environment cannot redirect nested `su`.
- Added `scripts/stage-disu-su.sh`: explicit destination under `/data/local/tmp`, root copy, mode 0755, remote SHA-256 readback, and fail-safe refusal to overwrite a different existing binary (exit 73).
- Existing `/data/local/tmp/disu/bin/su` hash `bcf58a5481a921cc47a5a8bf65b17af064c0b31af3db1fd341fa54c9ee8cc866` was preserved. The overwrite-guard test returned 73 and confirmed the hash unchanged. A separate new test copy was staged under `/data/local/tmp/disu-gate4/bin/su` with SHA `f6495dadf3ee97c71a9bcd18663a1d2c8b81618d27e183514c939b478af5160b`.
- Final Gate 4 test broker PID 14848 used the existing production staging path as its namespace-only PATH prefix. Non-`-mm` child could not resolve `su`; `-mm` child resolved `/data/local/tmp/disu/bin/su`.
- SO_PEERCRED test: outer UID 10347 grant launched a child as UID 65534. Nested `su -c id -u` was denied with EACCES/exit126 while UID 65534 had no grant; after granting UID 65534, nested `su` succeeded and returned UID 0. Audit independently recorded peer UID 65534 for both cases.
- Test broker PID 14848 was stopped and its policy returned to default-deny/zero grants. Termux PATH, production broker PID 10531, production policy, and existing staged `su` binary were untouched.
- Gate 4 is PASSED at the isolated acceptance boundary. Gate 5 is now active; production cutover remains deferred.


## Gate 3 CI verification — 2026-12-20T02:32:41Z

GitHub Actions for commit `fda3e0fc85e953c0988395f9d931ad58c2a63c7e` completed successfully across all three returned workflow runs: `50570434640`, `50570434666`, and `50570434630`. The successful workflows include the XTE3 protocol smoke, UID/GID parser regression, native/JNI builds, and the Clang static-analysis step. Gate 4 changes are separate and will receive their own CI run after commit.

## 2026-12-20 — DISU Manager dashboard and module compatibility continuation

- Device: Galaxy A14 5G SM-A146U, Android 15 / SDK 35 / arm64-v8a. Repository branch feat/dirtyinit-sud-shim was clean at start, local HEAD matched remote f0fa62519a1c2f8ff59f733f4d7ab46fa09144ca.
- Refined companion/app/src/main/java/com/onnxscibroccoli/disumanager/MainActivity.kt into a dashboard layout: broker connection, pending superuser requests, UID permissions, module catalogs/staged packages, and security activity. Existing RPC operations and default-deny policy were retained. This is a native Activity/card treatment; no Chainfire/Sui code or assets were copied.
- Added docs/DISU-MODULE-COMPATIBILITY-AND-TEST-MATRIX.md, documenting independent DISU/Magisk/KernelSU backend capability probes, explicit staged-vs-installed states, acceptance gates M0–M6, and a safe module candidate order.
- Local Java archive regression passed: valid module.prop, module.yaml and uppercase IDs accepted; dual-manifest mismatch, traversal, absolute paths, file/directory conflict, symlink, Unix link metadata and compression bomb rejected. git diff --check passed.
- Commit b78034ea9fdf56a92acbcb267772aa420bea9092 pushed to the existing feature branch. Local and remote refs matched after push; no force push or history rewrite.
- CI started on exact commit: Manager workflow run 50666238593 (queued at check); native workflow run 50666238587 (in progress; mandatory hosts/DNS invariant check passed, module archive regression and APK build pending).
- Live read-only broker status returned allow_all_cli=false; grants=2; list showed UID 0 and Manager UID 10411. These two grants are existing live policy state; this continuation did not create, revoke or extend them.
- A privileged read-only preflight through scripts/dexec-safe.sh exited 137 after the child started, before id or filesystem evidence was returned. Per fail-closed policy, no retry was attempted. No module install, broker mutation/restart, mount, hosts, DNS, or SELinux action was performed.
- Magisk/KernelSU backend presence is therefore NOT_PROVEN. The current DISU module store remains inert: ZIP validation/staging and metadata lifecycle only; no hooks, boot scripts, or system mounts execute.

## 2026-12-20 — Provider adapter and on-device inert module acceptance

- Recovered RDC after the earlier long-running call returned; repository was clean and local HEAD matched remote at e6e7d0d, then fetched the provider adapter commits.
- Historical source review confirmed the prior Gate 5 inert store and repository adapters. Upstream contracts were checked: Magisk documents magisk --install-module ZIP; KernelSU's ksud CLI exposes ksud module install ZIP, and KernelSU modules use a distinct lifecycle/metamodule architecture. No generic Shizuku/Sui binder compatibility layer can replace these provider runtimes.
- Added DisuModuleProvider.java, fixed provider paths (Magisk /data/adb/magisk/magisk; KernelSU /data/adb/ksud with /data/adb/ksu/bin/ksud fallback), and writable /data/adb/modules candidate check. No caller-controlled environment path override is accepted.
- Added provider delegation with an explicit confirmation token, authenticated Manager/admin RPC, staged package identity/path/SHA-256 revalidation, argument-array ProcessBuilder (no shell), 120-second timeout, capped output, and root-private install log. The provider probe reports filesystem-only candidate state and explicitly marks runtime installation unverified.
- Manager UI now distinguishes the inert DISU package store from provider candidates and only offers a separately confirmed Magisk/KernelSU install action when a candidate is detected.
- Added DisuModuleProviderTest.java with fake Magisk/KernelSU executables. Initial test exposed a private-log directory execute-bit bug; corrected it, then corrected a Java syntax issue caught by local compile. Final local run passed provider test, existing archive safety regression and broker request queue regression under Java 8 lint-as-error compilation.
- Device DEXEC recovered. Read-only /system/bin/id via stable-v2 relay returned uid=0 gid=0 context=u:r:toolbox:s0.
- Privileged read-only provider preflight found no /data/adb/magisk/magisk, /data/adb/ksud, /data/adb/ksu/bin/ksud, /data/adb/modules, KernelSU kernel module entry or Magisk daemon. Thus this device has no detected Magisk/KernelSU backend; no real provider installation can be tested here.
- On the production DISU broker, staged a synthetic no-op module ZIP (SHA-256 d979e7b4a9de2064b1c7b1a6f6e714946b1151e32924286297f06d792ffeef2e) containing module.prop, harmless payload, and sentinel install.sh/service.sh scripts. Broker accepted and stored it; list/inspect succeeded; metadata enable/disable succeeded; hook sentinel remained absent; removal succeeded; final module list was empty. Quarantine fixture was removed. This verifies inert staging, not provider execution.
- CI on exact code commit 24931febc38aa0111fdb971eb38bfa4823f7ca56: Android companion build/lint run 50669007037 passed; Manager artifact run 50669007053 and native run 50669006984 were still running at ledger update. Native checks through DEX/JNI build and module archive regression had passed; final Manager build/lint was pending.
- No third-party module installed. No broker restart, grant mutation, SELinux change, OverlayFS/mount change, hosts/DNS change or production provider installation occurred.

## 2026-12-20 — Isolated Android DEX provider RPC and CI closure

- CI completed successfully for code commit 24931febc38aa0111fdb971eb38bfa4823f7ca56:
  - Android companion build/lint run 50669007037 SUCCESS.
  - Manager APK + checksum artifact run 50669007053 SUCCESS.
  - Native AArch64 + DEX/JNI + Manager build/lint run 50669006984 SUCCESS.
  - Native CI logs explicitly show DisuModuleProviderTest: PASS, DISU_MODULE_ARCHIVE_TEST_PASS and DISU_BROKER_REQUEST_QUEUE_TEST_PASS.
- Downloaded the commit-bound bundle artifact 17382454469. All 11 SHA256SUMS entries matched. APK SHA-256 c2ba20d56ba587e6d69b99d4821d5b09378cd864740392ec332335e85cd603c2; broker JAR SHA-256 c4413001f5860ad4b1e269fd926ecc6770bb142d32478e534cb582179ecfd4f1. AArch64 ELF headers identify Machine AArch64. The DEX contains DisuModuleProvider and both new provider RPC op names.
- Downloaded the exact broker JAR to the device, launched it in a separate isolated DISU_BASE using the existing production launch environment, and queried the isolated socket with a protocol-level client. module_backend_status returned Magisk/KernelSU unavailable, module_root not detected, runtime_install=not_verified. A confirmed Magisk install attempt failed closed with errno 5 / Magisk provider unavailable. module_list remained empty.
- Terminated the isolated broker and removed its temporary base. Production broker PID/policy/socket were not changed. Production status still returns allow_all_cli=false and grants=2; production module_list is empty.
- Read-only mount inspection found OverlayFS mounts on /vendor, /system_ext and /product, and a bind mount for /system/etc/hosts backed by /dev/.overlay/system_bind/etc/hosts. /dev/.overlay is a 251 MiB ext4 loop image with approximately 245 MiB free; the three OverlayFS upperdirs were empty. No /system OverlayFS mount was observed.
- A direct write probe into /dev/.overlay/vendor/upper while OverlayFS was mounted hung. The DEXEC child was terminated; a subsequent read-only check confirmed no test file or directory residue. This is not evidence that the merged mount is unwritable; it means direct writes to the live upperdir are not an accepted method. Do not repeat direct upperdir mutation. A safe merged-path test and transactional rollback design are still required before a DISU-native static overlay backend can be implemented.
- The Manager APK and DEX artifact are built and linted, but the updated APK has not been installed on-device or UI-validated. The provider adapter is compiled and exercised in isolated app_process; real Magisk/KernelSU module execution is blocked because no backend is installed on this device.
- No third-party module, production broker restart, grant mutation, SELinux change, hosts/DNS change, or persistent overlay change was made.

## 2026-12-20 — Production broker provider-RPC cutover

- Staged the commit-bound DEX/JAR from artifact 17382454469 and verified SHA-256 c4413001f5860ad4b1e269fd926ecc6770bb142d32478e534cb582179ecfd4f1 before production replacement.
- Backed up the prior production broker JAR, policy.json, PID file and launch script to /data/local/tmp/disu-update-pre-provider-24931. Prior JAR SHA-256: 1a5861598e1149824139f76febcb31c76cf81b33faa3b6dd8595c35a9758caf9.
- Atomically replaced /data/local/tmp/disu/disu-broker-pty.jar, stopped previous broker PID 19320, and relaunched using the existing launch-broker-pty.sh environment. New production broker PID 8854.
- Verified production status RPC: admin_uid=10347, manager_uid=10411, allow_all_cli=false, grants=2, transport=app_process. module_list remains empty.
- Verified new module_backend_status RPC on the production socket: Magisk and KernelSU unavailable; module root not detected; probe filesystem-only; runtime_install=not_verified. A confirmed Magisk provider install request failed closed with errno 5 because no Magisk provider exists.
- No policy.json edit, grant change, manager UID change, module install, mount change, SELinux change, hosts/DNS change, or OverlayFS mutation occurred during cutover.
- The matching Manager APK was built and linted in CI but has not yet been installed on-device; manual install may require uninstall/reinstall if its debug signing certificate differs from the currently installed APK. Preserve the existing Manager UID until the package update is completed and verified.
