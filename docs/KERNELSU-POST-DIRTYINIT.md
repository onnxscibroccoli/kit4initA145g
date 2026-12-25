# KernelSU post-SamsungRootKit / DirtyInit initialization

Target: Samsung Galaxy A14 5G SM-A146U / A145G project family, Android 15 / SDK 35.
Firmware/kernel evidence: `A146USQUKEZJ3`, `6.6.127-android15-8-abA146USQUKEZJ3-4k`.

## Canonical current-boot chain

```text
Android boot
  -> SamsungRootKit (manual, current boot)
  -> DirtyInit relay (UID 0, u:r:init:s0)
  -> Termux ~/init
       -> overlay recovery and mount reconciliation
       -> approved hosts bind
       -> DISU broker reconciliation and Manager UID registration
       -> Broccoli DNS and Kali DNS listener (depends on DISU)
       -> KernelSU preflight / DEXEC JNI LKM load
  -> optional KSU root handoff through Sui/rish
```

The init-context relay is the bootstrap privilege provider. Termux's `su` command is not assumed and must not be used as the prerequisite for this workflow.

## Why the DEXEC loader is required

The device-specific KernelSU loader must not execute `/data/adb/ksud` directly from DirtyInit's `u:r:init:s0` domain, and must not use raw `insmod`. The firmware-matched module is loaded in-process by the JNI bridge:

1. Verify the DirtyInit relay returns UID 0 and `u:r:init:s0`.
2. Verify the exact SM-A146U `kernelsu.ko`, `libksud.so`, and DEX JAR SHA-256 manifests.
3. Run Gate A (ARM64 ELF, exact vermagic, module_layout CRC, kCFI/SCS checks).
4. Run Gate B through DirtyInit DEXEC; temporarily set `kptr_restrict=1`, resolve all required symbols to non-zero addresses, and restore the original value on every exit path.
5. Run stock `/system/bin/app_process` through `dirtyinit-stable-v2 dexec -d toolbox`.
6. Load `libksud.so` in-process; call `ksuinit::load_module`; verify `HAS_KSU_AFTER=1`.
7. Use `preserve_permissive=1` by default so this temporary chain does not unexpectedly change the device's existing SELinux mode.

The loader is `scripts/kernelsu-a146u-load.sh`; orchestration is `scripts/kernelsu-preflight.sh`. The native result is the LKM gate. KSU root-manager handoff is a separate gate.

## Entrypoints

After the external SamsungRootKit and DirtyInit steps for the current boot:

```bash
bash "$HOME/ksuinit"
# The script self-syncs from the tracked repository implementation.
# Reuse the generated Termux environment in later shells:
source "$HOME/.ksu-env.sh"
```

The tracked `scripts/ksuinit` first probes real KernelSU `su -M` candidates (`/data/adb/ksu/bin/su`, `/system/bin/su`, `/system/xbin/su`, `/debug_ramdisk/su`, then the Termux PATH candidate). A candidate is accepted only if it returns UID 0 and `u:r:ksu:s0`; Termux's placeholder `su` is ignored. If no KSU shell is available, it probes both installed DirtyInit clients by live identity and selects the one returning UID 0 in `u:r:init:s0`. The stable DEXEC client is selected separately.

If KSU `su -M` is unavailable but DirtyInit is healthy, `ksuinit` exports the selected relay and DEXEC paths and invokes the canonical `$HOME/init`. The deployed `~/init` reconciles existing OverlayFS, approved hosts, DISU, and Broccoli DNS before invoking the tracked KernelSU preflight. The preflight performs a non-mutating native LKM probe first, avoids duplicate insertion when the LKM is already active, and loads it through the documented firmware-matched JNI/DEXEC route only when absent.

The preflight distinguishes:
- `KSU:ROOT_VERIFIED`: a discovered KSU `su -M` returns UID 0, `u:r:ksu:s0`, live module, expected KMI, and PID 1 mount namespace.
- `KSU:LKM_ALREADY_ACTIVE`: native probe found the LKM already loaded; no duplicate insertion is attempted.
- `KSU:ROOT_SHELL_PENDING`: LKM is verified, but no usable KSU `su -M` entrypoint is exposed. DirtyInit remains the verified root vector; KSU module late-load is not claimed complete.
- `KSU:INITIALIZED_PARTIAL`: the safe LKM state is recorded separately from the missing root shell and late-load lifecycle.
- `KSU:SUI_HANDOFF_NOT_PROVEN`: Sui/rish is unavailable. This is independent of KSU root.

## Non-negotiable safety rules

- Do not manually move or rename directories under `/data/adb/modules_update`.
- Do not run staged `post-fs-data.sh` or `service.sh` as a substitute for KernelSU's module lifecycle.
- Do not invoke raw `insmod`, patch boot partitions, or use recovery/TWRP.
- Do not run a soft reboot as a substitute for Android's real boot lifecycle.
- Do not disable SELinux or change DEFEX to bypass a failed gate.
- Do not reboot unattended while the SamsungRootKit/DirtyInit recovery chain is temporary.
- Do not mark Sui healthy until SystemServer and SystemUI injection plus an actual Shizuku-compatible Binder permission round-trip pass.

## State-aware bootstrap correction — 2026-12-24

The device's Termux `command -v su` resolves to Termux's non-root placeholder. Live DirtyInit probes for both `~/dirtyinit` and `~/dirtyinit-stable-v2` returned `uid=0(root)` and `context=u:r:init:s0`. Root-side inspection also found no `/data/adb/ksu/bin/su`, `/system/bin/su`, or `/debug_ramdisk/su` at the time of the check. The previous wrapper incorrectly treated the Termux `su` path as the only KSU shell candidate and then required a KSU `su -M` handoff even after the native LKM load. The updated wrapper is state-aware and does not conflate an active LKM with an available KSU root shell.

`~/ksuinit` now self-syncs from `scripts/ksuinit`, selects a live DirtyInit relay, invokes the canonical `~/init`, and writes a reusable `~/.ksu-env.sh` profile with the verified root-provider vector, DEXEC path, KernelSU paths, and PATH. Source that profile in later Termux sessions. This profile configures the environment; it does not itself grant root.

## Device checkpoint — 2026-12-24

VERIFIED_BY_EXECUTION:
- DirtyInit returns `uid=0(root)` and `context=u:r:init:s0`.
- DirtyInit DEXEC can launch stock `/system/bin/id` in `u:r:toolbox:s0` as UID 0.
- Android userspace is boot-complete; zygote64, zygote, system_server, and SystemUI are running.
- NeoZygisk v2.4 module status reports `monitor: tracing`, `zygote64: injected`, `daemon64: running`, `Root: KernelSU`, and Sui listed as its active Zygisk module.
- The complete NeoZygisk and Sui payloads have been promoted into `/data/adb/modules`; `/data/adb/modules_update` is empty.

NOT_PROVEN / BLOCKED:
- The new init-context `ksuinit`/JNI loader has not yet been re-run after the soft reboot.
- Sui supervisor reports that the SystemServer handoff changed from the old process to no current injected SystemServer and is waiting for Zygisk injection.
- Sui permission prompt, app callback, Binder ping, and shell API are not proven.
- The user reports the lockscreen PIN keypad is missing. Do not reboot or attempt to bypass credentials until the lockscreen UI is recovered.
- RDC's device heartbeat remained online, but the command RPC timed out; no further on-device mutation was confirmed after the last successful diagnostic session.

## Upstream references

- KernelSU module / late-load lifecycle: https://kernelsu.org/guide/module.html
- KernelSU late-load implementation: https://github.com/tiann/KernelSU/blob/main/userspace/ksud/src/late_load.rs
- NeoZygisk: https://github.com/JingMatrix/NeoZygisk
- Sui architecture and API: https://github.com/XiaoTong6666/zygisk-sui

## On-device acceptance — 2026-12-24 15:12 EST

The corrected entrypoint was exercised on the SM-A146U after the live DirtyInit relay was verified.

Observed sequence:
- The first current-boot `su -M` probe failed, while DirtyInit returned UID 0 / `u:r:init:s0`; `ksuinit` selected `~/dirtyinit` and `~/dirtyinit-stable-v2` as relay/DEXEC vectors and created `~/.ksu-env.sh`.
- Canonical `~/init` confirmed existing OverlayFS, hosts, DISU, and DNS state and did not rebuild healthy mounts or replace the DNS configuration.
- The firmware-matched loader reported `HAS_KSU_BEFORE=0`, then `LOAD_RC=0` and `HAS_KSU_AFTER=1`. Gate B returned `rc=0` and `restore.rc=0`; `kptr_restrict` remained at its original value `2`.
- After LKM activation, KernelSU `su -M` became available. A direct full verification returned UID 0, `u:r:ksu:s0`, a live `kernelsu` module, matching PID 1 mount namespace, `ksud samsung-v2.2 (uapi: 5)`, and KMI `android15-6.6`.
- A subsequent `~/ksuinit` run used the KSU fast path and reported `KSU:LATE_LOAD_VERIFIED`; the current-boot late-load marker was created. A further repeat reported `KSU:LATE_LOAD_ALREADY_RUN`; the marker SHA-256 was unchanged, proving the completed late-load stage is not repeated.
- Sourcing `~/.ksu-env.sh` in a clean Bash process returned `KSU_ROOT_VECTOR=kernelsu`, the KSU `su` path, and the retained DirtyInit/DEXEC recovery paths.
- Sui rish/SystemServer API verification remains separate and currently reports `SUI_PENDING`; this does not invalidate the verified KSU root/bootstrap path.

Automated on-device tests after the state-aware changes:
- `KERNELSU_PREFLIGHT_TESTS_PASS`
- `KSUINIT_TESTS_PASS`
- Shell syntax checks passed for `scripts/ksuinit`, `scripts/kernelsu-preflight.sh`, `init`, and both test scripts.

Current-boot result: **KernelSU LKM + root shell + late-load lifecycle VERIFIED. Sui bridge NOT_PROVEN.**
CI portability follow-up:
- `scripts/ksuinit` now handles an unset `PREFIX` safely, so the same candidate-discovery code works in Termux and GitHub's Ubuntu runner.
- On-device tests with `env -u PREFIX` passed for both `tests/ksuinit.test.sh` and `tests/kernelsu-preflight.test.sh`.
- GitHub Actions Run #73 (`51660509063`) completed successfully with all four jobs green, including shell/Python syntax, Gate B pipeline, LKM build, DEX loader build, and libksud build.
Final exit semantics:
- KSU root + live LKM + completed late-load is a successful `ksuinit` result (exit 0), even if Sui's rish/SystemServer API remains pending. `KSUINIT:SUI_PENDING` is a separate non-fatal status.
- Exit 2 is reserved for the incomplete state where the LKM is active but no usable KSU `su -M` root shell is exposed. This keeps shell callers from treating a healthy KSU bootstrap as a failure merely because Sui has not been granted.
- Final live invocation: `KSUINIT_EXIT=0`, `KSUINIT:KSU_ROOT_VERIFIED`, `KSUINIT:LATE_LOAD_ALREADY_RUN`, and `KSUINIT:SUI_PENDING`; current-boot marker hash unchanged.
- Final GitHub Actions Run #76 (`51660891832`) completed successfully.
## Sui / NeoZygisk integration investigation — 2026-12-24 18:20 EST

### Current evidence

- Installed Sui module: v13.5.4.3, build 619. Its supervisor process is alive, but its log repeatedly reports: `waiting for Zygisk injection in current system_server; not starting servers`.
- `/data/adb/sui/system_server_zygisk` still contains the previous boot ID `5de89621-363a-4a6d-9ecd-feebc27b5a8a`, SystemServer PID 2851 and prior process start ticks. Current boot ID is `ec50fed3-cff5-4ffd-b487-19e641ce13cb`, with current SystemServer PID 1518. Therefore Sui injection into the current SystemServer is NOT_VERIFIED.
- Installed provider is NeoZygisk v2.4-289 (`zygisk-ptrace64`). Before the targeted recovery, no monitor process was running. Running the installed NeoZygisk `post-fs-data.sh` directly created `/data/adb/neozygisk/init_monitor` and started monitor PID 3136.
- `zygisk-ptrace64 ctl start` returned success but Zygote64 PID 842 still reported `TracerPid: 0`; command success is not evidence of Zygote attachment.
- A foreground `zygisk-ptrace64 trace 842` request was issued to test late attachment. It remained running and subsequent RDC process-control calls stopped returning results. The device listing still reported the phone online, but the final tracer state and command result are NOT_VERIFIED. Do not infer that injection succeeded.
- KernelSU driver queries were run as the registered manager UID. UID 1000 resolves to profile key `com.sec.sve`; UID 10061 resolves to `com.android.systemui`. Both return `should_umount=false`, with explicit `umount_modules=0`. The global default and both per-UID profiles were left unchanged.
- Manager identity is valid: when queried as manager UID 10407, KernelSU reports `flags=0x7`, UAPI 5 and `manager_appid=10407`. The earlier `flags=0x5` result came from running the same diagnostic as root UID 0, not from the manager app. The earlier suspicion that manager registration was missing was incorrect; no manager registration change was made.

### Root-cause direction and code correction

The existing bootstrap ran `ksud late-load` but did not explicitly trigger KernelSU's `post-fs-data` module event. NeoZygisk starts its monitor from its `post-fs-data.sh` hook. In the current late-loaded KernelSU path, the service/supervisor can be running while the NeoZygisk monitor initialization was skipped. This is the strongest current explanation for the stale Sui injection marker; it is a lifecycle blocker, not an Umount-modules policy issue.

The existing branch now includes:
- `scripts/kernelsu-preflight.sh`: run `ksud post-fs-data` once per boot before `ksud late-load`, with a boot-scoped marker and a guard that recognizes an already-running NeoZygisk monitor plus its socket to avoid duplicate monitor creation.
- `scripts/ksuinit`: re-enter preflight when the post-fs-data marker is missing even if the late-load marker already exists.
- Sui health diagnostics: report module presence, NeoZygisk monitor/socket state, whether the Sui injection marker matches the current boot and SystemServer PID, and the separate `rish -c 'id -u'` result.
- Regression tests: cover post-fs-data ordering, once-per-boot behavior, current-SystemServer injection-marker matching and the existing late-load fast/fallback paths.

These repository changes are IMPLEMENTED but not yet device-verified. GitHub Actions run #51685262212 is queued for the latest test commit.

### Remaining acceptance gates

1. Reconnect RDC and determine whether the outstanding `trace 842` process attached to Zygote64; inspect `TracerPid`, monitor PID, sockets and current Sui marker.
2. If Zygote attachment is healthy, perform a controlled Android framework/Zygote restart only when the device is responsive and recovery is understood; this is needed for a newly forked SystemServer to receive Zygisk injection. No full device reboot is required for the test.
3. Verify the Sui marker's boot ID and SystemServer PID match the current values.
4. Verify Sui Binder service publication and `rish -c 'id -u'` from Termux.
5. Verify a Shizuku-compatible client can request and use the Sui Binder service, then test persistence on a later controlled boot.

Do not change global Umount-modules defaults, either target UID profile, NeoZygisk binaries, Sui binaries, vendor libraries, boot images or module enablement as an exploratory workaround.

 
### CI and RDC follow-up — 2026-12-24 18:25 EST

- Workflow run #51685262212 checked out commit `cca43202500b7aa1a6d7acbf589a5386b4e6bc4c`. Its Shell/Python job failed inside the combined syntax/unit-test step after the Zygisk verifier test passed. The failure was in the new preflight test fixture: its generic root-shell stub returned success for the negative `pidof zygisk-ptrace64` probe, incorrectly simulating an already-running monitor.
- Corrected the fixture in commit `73c6ed1ff21e0002bef98522d486beb6327a094a` so the pre-post-fs-data monitor probe returns failure; added the lifecycle comment in `1840720d26fac81055d2ab17aba543055d847de3`. The corrected commits have not yet produced a new workflow run in the Actions query. Therefore the new shell test is NOT_YET_CI_VERIFIED. The other jobs from #51685262212 were still running at the last status query.
- A foreground `zygisk-ptrace64 trace 842` process remains the last RDC command issued. The RDC process-control and kill requests are pending; device inventory still lists the phone Online but its last-seen timestamp is stale. No device reboot was confirmed or requested. The tracer state, SystemServer health and Sui marker must be re-read after RDC reconnects.
- Do not report Sui operational until the current-boot marker matches the current SystemServer PID, the Sui Binder endpoint is published, and `rish -c 'id -u'` succeeds.

 
### CI validation correction — 2026-12-24 18:28 EST

- The corrected test fixture and post-fs-data bootstrap passed GitHub Actions run #51685500426 (run 112) with all four jobs successful: Shell/Python + regression suite, SM-A146U DEX loader JAR, KernelSU LKM, and libksud.so C ABI/JNI build.
- The Shell/Python job explicitly ran `bash -n` over the KernelSU scripts and all unit suites, including `tests/kernelsu-preflight.test.sh` and `tests/ksuinit.test.sh`; it completed successfully.
- This proves repository build/test health for the updated branch. It does not prove the live phone's Sui injection, Binder service or rish path; those remain pending RDC reconnection and device-side acceptance.

### NeoZygisk control-plane clarification — 2026-12-24 18:32 EST

Upstream NeoZygisk documentation adds important distinctions:

- The monitor is intended to ptrace-seize init and inject the loader into every Zygote it forks. Its status command reports monitor/daemon state. A monitor sleeping in its epoll loop is normal; it is not evidence of a hang.
- The tracer supports trace <pid> --system_server for injecting a running SystemServer. The earlier trace 842 request targeted Zygote64 without an explicit mode; it was not a valid Sui acceptance test and its final state remains unknown. The next direct target is the current SystemServer PID (1518), using the documented --system_server mode, after RDC reconnects and the outstanding session is reconciled.
- NeoZygisk requires KernelSU's global kernel_umount feature to be disabled because NeoZygisk performs module unmounting itself. This is distinct from the per-app umount_modules profile bit. The per-app bit is already false for UID 1000 and 10061. The KernelSU Manager UI previously showed the separate global “Kernel umount” toggle enabled before the monitor was started; its current value after monitor initialization is NOT_VERIFIED. Do not confuse this with “Umount modules by default,” and do not change the per-app profiles.
- The current post-fs-data bootstrap correction is still the right lifecycle fix: NeoZygisk's monitor is a post-fs-data stage. After reconnect, query zygisk-ptrace64 status and ksud feature list to verify the monitor, Zygote/daemon state and global kernel_umount value before attempting the direct SystemServer injection.

Upstream references:
- NeoZygisk control/status/trace modes and kernel_umount requirement: https://context7.com/jingmatrix/neozygisk
- NeoZygisk source: https://github.com/jingmatrix/neozygisk
- KernelSU boot-stage order (post-fs-data runs module post-fs-data.sh before Zygote starts): https://github.com/tiann/KernelSU/blob/main/website/docs/guide/module.md
### Latest CI — 2026-12-24 18:40 EST

- Run #51685971542 completed 4/4 green: Shell/Python regression suite, SM-A146U KernelSU LKM, DEX loader JAR and libksud.so.
- Added a negative regression case proving that an enabled global kernel_umount feature prevents Sui injection acceptance. The test and script-comment commits are included in run #51686171903, queued at the last query; the negative case is not yet CI-verified.
- The device-side Sui injection and Binder/rish acceptance remain pending RDC reconnection.
### Device transport state and reconnect plan — 2026-12-24 18:45 EST

- RDC now reports the SM-A146U device Offline, last seen approximately 16 minutes ago. There is no fresh boot ID, recovery report or device log, so an unexpected reboot cannot be confirmed or ruled out.
- The last command issued before RDC stopped responding was the foreground NeoZygisk trace request targeting Zygote64 PID 842 without an explicit mode. It was not the correct direct Sui injection target; its final state is unknown. No further device command or reboot was issued after RDC stopped responding.
- On reconnect, first establish whether Android completed a new boot and collect the current boot ID, SystemServer PID and recovery reason. Then reconcile/terminate any stale trace client, run zygisk-ptrace64 status, and read ksud feature list/get/check kernel_umount.
- Only if the monitor is healthy and kernel_umount is disabled, use the documented direct mode against the current SystemServer PID: TMP_PATH=/data/adb/neozygisk zygisk-ptrace64 trace <current-system_server-pid> --system_server. This must be bounded and followed by checking that the Sui marker matches the current boot ID and SystemServer PID.
- Final acceptance remains: Sui Binder service published, rish -c 'id -u' succeeds, and a Shizuku-compatible client can request/use the service. Do not call Sui production-ready before these device checks pass.
### Latest regression/build run — 2026-12-24 18:52 EST

- Run #51686349055 (run 127) has passed the Shell/Python regression suite, including the new negative test that rejects Sui readiness when global kernel_umount is enabled, and the DEX loader JAR build.
- The SM-A146U KernelSU LKM and libksud.so build jobs remain in progress at this query. The preceding run #51686302275 also passed Shell/Python and DEX; its remaining native build jobs were still running.
- The test fixture path typo found in run #51686171903 was corrected before run 127. The ksud executable path fallback ( /data/adb/ksu/bin/ksud, then /data/adb/ksud ) is included in the latest preflight script and is under run 127 validation.
### Full validation confirmation — 2026-12-24 18:58 EST

- GitHub Actions run #51686349055 completed 4/4 green: Shell/Python regression suite, SM-A146U KernelSU LKM, DEX loader JAR and libksud.so C ABI/JNI.
- The Shell/Python suite includes the post-fs-data-before-late-load ordering, missing-marker repair, current SystemServer marker checks, and the negative case that rejects Sui readiness while global kernel_umount is enabled.
- This is complete repository-side validation. It does not substitute for the still-pending live device injection, Binder and rish acceptance.

## Historical pre-rollback observation preserved during main reconciliation

The 2026-12-24 main-branch diagnostic recorded a transient pre-restart state in
which WindowManager reported `mKeyguardShowing=false` and `inputRestricted=false`,
while TrustManager reported `deviceLocked=0`. A targeted `ctl.restart zygote`
request returned 0, but post-restart PID, marker, Binder-service, and keypad
verification were not captured. This is historical evidence only; it is not a
current lockscreen acceptance and does not authorize a reboot. The missing PIN
keypad remains a reboot safety gate until normal credential entry is visibly
available and confirmed by the device owner.
