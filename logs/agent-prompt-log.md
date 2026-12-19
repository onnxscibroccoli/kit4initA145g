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
