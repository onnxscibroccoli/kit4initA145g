# DISU single-pass runtime differential — 2026-12-18

## Scope and preservation

- Repository: `onnxscibroccoli/kit4initA145g`
- Branch: `feat/dirtyinit-sud-shim`
- Starting HEAD: `f9938fe5c473d8013fcc878919daddc80670270f`
- Device: Samsung Galaxy A14 5G SM-A146U, Android 15 / SDK 35.
- RDC device: `localhost`, ID `566d623e-df45-4b16-b2be-4cbd08567a49`.
- No protected asset was modified: `~/dirtyinit`, `~/dirtyinit-stable-v2`, `~/dexec-safe.sh`, `~/init`, DNS/TLS, hosts, OverlayFS, and backing partitions were not changed.
- The existing DISU staged binaries were rebuilt and copied to the already-authorized `/data/local/tmp/disu/bin`; temporary probe binaries and JAR were removed after testing. No PATH hook or startup change was made.

## Correct DEXEC entrypoint

The original `~/dirtyinit` binary is not the DEXEC runtime currently used by `~/init`. Invoking its DEXEC command caused the relay client itself to segfault after the transition banner:

```
$HOME/dirtyinit dexec -d toolbox /system/bin/id
[*] dexec: /system/bin/id -> u:r:toolbox:s0
CLIENT_RC=139
```

A separate non-DEXEC `dirtyinit id` check returned UID 0 / `u:r:init:s0`, so the relay remained available. Use the already-installed `~/dirtyinit-stable-v2` for DEXEC tests; it was not modified.

Stable-v2 baseline proof:

```
$HOME/dirtyinit-stable-v2 dexec -d toolbox /system/bin/id
[*] dexec: /system/bin/id -> u:r:toolbox:s0
[19961] /system/bin/id [toolbox]
[19961] exited 0
CLIENT_RC=0
```

Exit-status proof:

```
$HOME/dirtyinit-stable-v2 dexec -d toolbox /system/bin/sh -c 'exit 23'
[*] dexec: /system/bin/sh -> u:r:toolbox:s0
[19981] /system/bin/sh [toolbox]
[19981] exited 23
CLIENT_RC=23
```

The DEXEC command path is therefore functional through stable-v2 for system entrypoints. The earlier exit-139 observations are attributable to using the stale `~/dirtyinit` executable, not evidence that stable-v2 itself crashes.

## Controlled custom-ELF differential matrix

Termux clang reports:

```
clang version 21.1.8
Target: aarch64-unknown-linux-android24
```

Built and staged the broker with:

```
clang -O2 -Wall -Wextra -Werror -std=c11 -fPIE -pie
```

The staged broker is AArch64 ELF64 ET_DYN with interpreter `/system/bin/linker64`. Its staged SELinux label is `u:object_r:shell_data_file:s0`.

Tested three distinct executable layouts via stable-v2 DEXEC in `u:r:toolbox:s0`:

| Probe | ELF layout | Observed child status |
|---|---|---:|
| Termux clang default | dynamically linked AArch64 ELF | 137 / SIGKILL |
| Termux clang explicit `-fPIE -pie` | dynamically linked AArch64 ELF, same program-header output as default | 137 / SIGKILL |
| AArch64 `-nostdlib -static` syscall-only `_start` | ELF64 ET_EXEC, no PT_INTERP / no dynamic section | 137 / SIGKILL |

The dynamic probe was a minimal C program that writes `PROBE_OK`, sleeps one second, then exits 0. The static probe performs only the AArch64 `exit(0)` syscall. The system binary `/system/bin/toybox true` returned 0 in the same shell.

Direct broker launch:

```
$HOME/dirtyinit-stable-v2 dexec -d toolbox /data/local/tmp/disu/bin/dirtyinit-sud --daemon
[*] dexec: /data/local/tmp/disu/bin/dirtyinit-sud -> u:r:toolbox:s0
[23105] /data/local/tmp/disu/bin/dirtyinit-sud [toolbox]
[23105] killed by signal 9
BROKER_DEXEC_RC=137
```

### Root-cause conclusion

This is not explained by PIE, the Android dynamic linker, or Bionic startup alone: the static no-interpreter ELF is also killed. It is an execution-boundary failure affecting custom ELF files launched from the staged data-file location under the toolbox DEXEC context, while system-labelled executables work.

The exact kernel enforcement source is **not yet proven**. The current logcat query returned no matching AVC or process-kill record. A direct `dmesg` attempt is itself blocked by the caller's seccomp filter (logcat records `Fatal signal 31 (SIGSYS), code 1 (SYS_SECCOMP), syscall 116` for the `dmesg` process); that SIGSYS is not evidence about the broker. Do not claim a confirmed SELinux AVC, Bionic defect, or DEXEC reaper defect from this data.

## Final live state

A root-toolbox readback after the failed launch and cleanup reported:

```
MISSING /data/local/tmp/disu/dirtyinit-sud.pid
MISSING /data/local/tmp/disu/su.sock
MISSING /data/local/tmp/disu/policy.json
MISSING /data/local/tmp/disu/audit.log
```

No `dirtyinit-sud` process remained. The parent directory remains root-owned mode 0711; `bin` remains root-owned mode 0755. Staged files are:

- `dirtyinit-sud` — 41096 bytes, root:root, mode 0755, `shell_data_file`.
- `disu-ctl` — 11120 bytes, root:root, mode 0755, `shell_data_file`.
- `su` — 13272 bytes, root:root, mode 0755, `shell_data_file`.

The temporary `probe-default`, `probe-pie`, `probe-static`, and `probe.jar` files were removed from the staging directory. The broker socket, PID, policy, and audit file are absent.

## Shim-only checks

- `disu_shim --help`: exit 0; usage printed.
- `disu_shim -V`: exit 0; prints `DISU su 0.2.0`.
- `disu_shim -M -c id`: parser proceeds to broker connection and returns 125 with `ENOENT (2)` because no socket exists. This does **not** verify the broker's required `EOPNOTSUPP (95)` response for namespace flags.

## Phase / Gate status

| Gate | Result | Evidence |
|---|---|---|
| DEXEC system-binary launch | PASS | `/system/bin/id` exit 0 under stable-v2 |
| DEXEC exit-status propagation | PASS | `exit 23` returned 23 |
| Custom ELF execution | FAIL | Dynamic, explicit PIE, and static probes all 137 |
| Broker daemon / socket | FAIL | Broker killed 9; socket and PID absent |
| Protocol 0x01–0x08 live stream | NOT VERIFIED | No broker process |
| Control RPC 0x09–0x0A / policy | NOT VERIFIED | No socket, policy or audit file |
| Module RPC 0x0B–0x0C | NOT IMPLEMENTED | Existing code reserves opcodes only |
| Shim parsing | PARTIAL | Help/version pass; broker-backed flags cannot be tested |
| Manager live RPC / module lifecycle | NOT VERIFIED / NOT IMPLEMENTED | Client-side UI only; no privileged backend |
| Phase 1–6 / Gate 2 overall | NOT PASSED | Runtime broker launch prerequisite remains unmet |

## Next viable architectural investigation

The custom-ELF tests eliminate linker-flag changes as a responsible fix. The next alternative to test is a system-entrypoint runtime (for example `/system/bin/app_process`) loading DEX code from a staged JAR/APK, with Android's `LocalSocket`/native `Os` APIs used to bind the filesystem socket and enforce peer credentials. This is only a design candidate: the brief app_process smoke test did not produce proof that the Java main class ran, so it is not claimed as a working broker. A proper implementation must prove class loading, UID/context, socket bind, `SO_PEERCRED`, persistent lifecycle, and end-to-end frames before any phase is marked passed.

No blind retry loop, SELinux policy weakening, PATH integration, or production authorization was performed.

---

## 2026-12-19 continuation verification — isolated non-production broker

The on-device checkout was fast-forwarded to remote branch HEAD c0e7df6ac2ca5fd6836d55526801c08928c361e4. Prior local edits and backup files were preserved in Git stash "DISU local continuation snapshot 2026-12-19 before remote reconciliation"; only the protocol payload cap, Manager frame cap, and focused test additions were reapplied.

### Build evidence

- DisuBroker.java, DisuPty.java, DisuPtySmoke.java, and DisuPtyStress.java compile with Java 8 source/target and -Xlint:all -Werror.
- D8 build succeeds for API 35.
- JNI library builds for AArch64 with -Wall -Wextra -Werror; readelf confirms ET_DYN and all seven JNI exports.
- JNI source build required an explicit -include stddef.h on the Termux toolchain. The native CI workflow now applies the same explicit include.
- C su, disu-ctl, and native broker clients compile with -Wall -Wextra -Werror.
- Current local validation artifacts: DEX JAR SHA-256 43c0a90fd7ce46e7bc9f752f149445b78556f80b266074440b6ad0e077af2733; JNI .so SHA-256 ef7cce7aae904492c02db0a455655a25d6f8add8c56a1f01836e7bae8f899d02.

### Isolated JNI/PTY qualification

- Fresh DEX/JNI artifacts were staged only to the existing isolated smoke paths; production broker process was not restarted or modified by this test.
- DisuPtySmoke passed against the fresh artifacts: JNI load, PTY allocation, initial 24x80 size, bidirectional stream, resize to 42x123, child wait/reap, and deterministic execve errno=2 error pipe.
- DisuPtyStress passed with 4 concurrent ART worker threads x 10 PTY children (40 children), while a separate thread exercised concurrent ART allocation/GC pressure.
- A separately compiled test broker used /data/local/tmp/disu-test and a distinct socket. It was launched and verified without touching the production socket or production PID.
- Test broker pipe regression passed: root identity, separated stdout/stderr, exact exit 23, stdin round-trip, -p and -mm fail closed with EOPNOTSUPP (95), grant revoke, and default-deny restoration.
- Integrated broker PTY regression passed through the real C shim in a pseudo-terminal: initial 24x80, interactive input/output, resize to 42x123, and exact exit status 0.
- Integrated PTY SIGINT test passed: shell trap observed SIGINT and client exited 130.
- Abrupt PTY client death triggered broker SIGTERM cleanup with a 3000ms grace and recorded child exit 143/signal 15. The test grant was revoked; test broker policy returned grants=0, allow_all_cli=false.

### Scope and residual gates

- All live PTY integration tests above ran against the isolated test broker at /data/local/tmp/disu-test/su.sock, not the production broker.
- Production broker and frozen infrastructure were not changed during this continuation. Do not infer production PTY availability from the isolated broker test.
- Companion APK remains not installed/configured on-device. Manager build, install, live SO_PEERCRED identity registration, and app RPC checks remain pending.
- Module import/enable/disable/remove backend remains unimplemented; do not claim module loading support.
- Gate 3 compatibility semantics (login-shell argv0, caller environment allowlist, mount namespace isolation, non-root UID/group transition) remain pending and fail closed.
- CI must be rerun after this commit; older artifact checksums are not bound to the new source revision.


## Gate 3 runtime matrix — 2026-12-20T02:12:50Z

| Capability | Isolated result | Verification |
|---|---|---|
| Login shell argv0 | PASS | `-l -c 'printf ... "$0"'` returned `-sh`; executable path remained `/system/bin/sh`. |
| Environment preservation | PASS | `-p`/`-m` retained allowlisted TERM/LANG; broker-controlled PATH/HOME remained fixed; PYTHONPATH/ANDROID_ROOT/ENV were absent. |
| Mount namespace | PASS | `-mm`/`-M` child namespace inode differed from broker namespace; mount propagation set recursively private. |
| UID/GID | PASS | UID 65534/GID 65534 default; explicit UID 65534/GID 3003; supplementary groups cleared. |
| Pipe transport | PASS | Native pipe stdout/stderr separation, input close, exit status and EPIPE handling. |
| PTY transport | PASS | Combined login, env, mount namespace, UID/GID, interactive input, and 24x80 to 42x123 resize. |
| Signal forwarding | PASS | Native-path SIGINT returned client exit 130. |
| Disconnect cleanup | PASS | Abrupt client death; process group probed, TERM grace 3 seconds, KILL of surviving descendant. |
| ART concurrency | PASS | Four workers, 40 PTY plus 40 native pipe children under concurrent allocation churn. |

All above device tests used a distinct non-production broker under `/data/local/tmp/disu-gate3`. Final isolated test broker PID 5009 was stopped and its zero-grant policy and logs were preserved. Production PID 10531 was not restarted, signaled, or modified. The production broker has not received the Gate 3 code; isolated acceptance is not a production cutover.


## Gate 4 runtime matrix — 2026-12-20T02:32:11Z

| Check | Result | Evidence |
|---|---|---|
| Existing staged `su` preserved | PASS | `/data/local/tmp/disu/bin/su` hash `bcf58a...`; overwrite guard exit 73, hash unchanged. |
| Namespace-scoped PATH | PASS | Non-`-mm` child did not resolve `su`; `-mm` child resolved `/data/local/tmp/disu/bin/su`. |
| Broker socket injection | PASS | Child received `DISU_SOCKET=/data/local/tmp/disu-gate4/su.sock`; caller cannot override it. |
| SO_PEERCRED default deny | PASS | Nested peer UID 65534 denied EACCES 13 / exit 126 without grant. |
| SO_PEERCRED explicit grant | PASS | Grant UID 65534; nested `su -c id -u` returned UID 0. Audit logged peer UID 65534. |
| No global PATH mutation | PASS | Termux PATH unchanged; no global shell/init hook installed. |

Test broker PID 14848 was stopped and its policy returned to zero grants. Production PID 10531 and the existing staged `su` binary were not modified.


## Gate 5/6 implementation delta — 2026-12-19

- Added `DisuModuleManager` inert package store with bounded ZIP validation, `module.prop`/`module.yaml` parsing, Android/kernel/architecture constraints, conflict metadata, copied-archive SHA recheck, atomic private staging, and metadata-only lifecycle operations.
- Added broker control handlers for `module_install`, `module_enable`, `module_disable`, `module_remove`, `module_list`, `module_inspect`, and `modules_disable_all`; authorization is based on authenticated peer UID and the registered admin/Manager UID.
- Added a manager-private source path under `/data/user/0/com.onnxscibroccoli.disumanager/cache/disu-quarantine`; source directory and archive owner/mode/type/link-count checks bind the upload to the broker-authenticated peer UID. Root-owned CLI quarantine remains supported.
- Added archive regression tests for valid property/YAML manifests, dual-manifest mismatch, traversal/absolute paths, path conflicts, symlink/link metadata, and decompression bombs. On-device archive suite output ended with `DISU_MODULE_ARCHIVE_TEST_PASS`.
- Added Manager repository adapters and UI for KernelSU Modules, Magisk MMRL JSON v2, custom JSON v1, repository settings, catalog search, release metadata, bounded HTTPS downloads, digest checks, and inert staging.
- Gate 5 passed isolated runtime acceptance: the authenticated manager-cache path was accepted only when the archive owner matched the peer UID; a mismatched owner returned EACCES; module conflict, Android API, and kernel incompatibilities were rejected; install/list/inspect/enable/disable/remove passed; and embedded install/service scripts were never executed. The isolated test broker was stopped. Gate 6 remains PARTIAL pending exact APK build/lint and installed-app catalog/RPC checks; the pending superuser-request queue is not implemented. Production broker PID 10531 remains untouched.


## Pending request queue delta — 2026-12-19

- Added a bounded in-memory pending queue (32 requests) for default-denied execution attempts. The broker captures SO_PEERCRED UID/GID/PID and a sanitized command summary; password/token/secret/API-key values are redacted.
- The requesting client waits up to 45 seconds. Authenticated admin/Manager control can allow the current request once, deny it, or add a bounded grant (60 seconds to one year); the Manager UI exposes allow-once, deny, and one-hour grant. Allow-once does not create a persistent grant.
- Added JVM queue regression coverage for command redaction, list visibility, waiter wakeup/removal, and capacity enforcement. Added and executed an Android `app_process` control-plane test harness for manager/admin authorization, allow-once, deny, grant persistence, unauthorized-peer EACCES, and queue drain. Evidence is retained under `/data/local/tmp/disu-gate6-requests-test/` (`audit.log`, `policy.json`).
- A live `EXEC_REQ` waiting for a human decision was not exercised because the device execution safety gate blocked that command. The queue therefore remains unverified end-to-end at the live command boundary. Requests are in-memory and expire/default-deny after 45 seconds or broker restart.


## Final CI and delivery status — 2026-12-19

- Exact branch HEAD: `425f86660c7cda30c08101a1ad65d5e5841a880a` (`feat/dirtyinit-sud-shim`).
- GitHub Actions passed: DISU Android companion run `50576944532`; Manager build/checksum run `50576944670`; native/AArch64 + regression + Manager build run `50576944584`.
- Commit-bound native artifact: `disu-aarch64-manager-425f866.zip`, SHA-256 `e745bf335c26be6fe04954c5a138748201d95999768793023afc4ac09ea725ce`. `SHA256SUMS` and `BUILD_COMMIT` both verified.
- Extracted Manager APK SHA-256: `8ec9b8274c88a424a7bb1297dd6b8ee7a62d7a389725d8993e7cefe83b86cabe`.
- Final `425f866` APK is checksum-verified and staged at `/data/local/tmp/disu-manager-debug-425f866.apk`. A prior `ca801b3` APK install attempt was killed by the RDC execution guard (SIGKILL); no retry or bypass was attempted. The final app remains staged but not installed. The production Manager package remains UID 10410 and the production broker PID 10531 was not restarted.
- No production DISU cutover, live EXEC_REQ approval, reboot, or module hook execution was performed. Gate 5 remains PASS (isolated); Gate 6 remains PARTIAL pending on-device Manager install/UI/RPC and live request-resume acceptance.


## Production Manager/broker cutover and request acceptance — 2026-12-20

Target: Galaxy A14 5G SM-A146U, Android 15. Branch: `feat/dirtyinit-sud-shim`.

- Phone download `disu-aarch64-manager-425f866.zip` SHA-256: `e745bf335c26be6fe04954c5a138748201d95999768793023afc4ac09ea725ce`; all internal `SHA256SUMS` entries and `BUILD_COMMIT=425f86660c7cda30c08101a1ad65d5e5841a880a` verified.
- Installed APK SHA-256: `8ec9b8274c88a424a7bb1297dd6b8ee7a62d7a389725d8993e7cefe83b86cabe`; package UID `10411`. Reinstall changed UID from `10410`, so the admin updated broker `manager_uid` to `10411`.
- Production artifacts now match the bundle: DEX `1a5861598e1149824139f76febcb31c76cf81b33faa3b6dd8595c35a9758caf9`; JNI `f2bb0e539d65af52e38672151d8a9545745be77df5f6a64fcb1b5259490d5869`; `su` `c90507b5b53db27415a1fa6e39378defdbe0c4401866fab83e5b50e162e4839b`; `disu-ctl` `f0675fc8fde6c1cd97edb426b1242dfa14b60ce9ed234d4619bfc5cd2406b461`. Prior versions are backed up under `/data/local/tmp/disu-update-425f866/`.
- New production broker PID `19320`, PPID 1, UID/GID 0:0, listening on `/data/local/tmp/disu/su.sock`. `status`: admin UID 10347, manager UID 10411, `allow_all_cli=false`, one pre-existing UID-0 grant.
- Production control RPC `module_list` returned `no modules`; `request_list` returned `no pending requests`. The package backend is an inert private store, not a Magisk/KernelSU system loader. No module was installed or activated.
- Live `su` request from UID 10347 queued. `allow_once` resumed `/system/bin/id` as UID 0 in `u:r:toolbox:s0`, exit 0. A second request was denied with EACCES 13 / exit 126. Queue drained; no UID-10347 grant was added.
- Manager package UID is registered, but its direct app-process RPC was not independently captured after re-registration. Reopen the app to refresh its startup module-backend probe.
- Manifest requests INTERNET only; no `SYSTEM_ALERT_WINDOW` permission is declared. The current UI uses an Activity/dialog flow, so no overlay permission was granted.
- Remote Desktop Commander process remains Termux UID 10347. Privileged operations used the stable DirtyInit relay and verified root context `u:r:init:s0`; no global PATH hook, boot hook, reboot, OverlayFS, hosts, DNS, or DirtyInit binary changes were made.
- Gate 6 remains PARTIAL until the Manager app's own post-reinstall UI/RPC refresh is observed. Boot/reboot persistence and real Magisk/KernelSU activation remain unverified/out of scope for the inert package store.
