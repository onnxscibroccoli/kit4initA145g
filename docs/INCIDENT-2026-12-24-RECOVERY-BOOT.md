# Incident: recovery boot and Termux:Boot ART noise — 2026-12-24

## Evidence classification

- Recovery entry trigger: PARTIALLY ESTABLISHED. Samsung recovery recorded prompt_and_wipe_app_data with reason RescueParty by bootchecker; Dropbox recorded a fatal system_server exception in FlashNotificationThread immediately beforehand. The complete bootchecker decision chain is not yet proven.
- Termux:Boot directly invoking a JAR: NOT_SUPPORTED by the inspected launcher contents. The three current launchers are Bash scripts. 20-dirtyinit-watchdog starts dirtyinit-watchdog.sh --daemon; 20-overlay-image-backup starts runsvdir and the overlay backup service; core-automation starts a Python automation service. None directly invokes app_process or a JAR.
- Current boot ID: ec50fed3-cff5-4ffd-b487-19e641ce13cb.
- Device build: Samsung SM-A146U, Android 15 / SDK 35, fingerprint samsung/a14xmsq/a14xm:15/AP3A.240905.015.A2/A146USQUKEZJ3:user/release-keys, bootloader A146USQUKEZJ3, security patch 2026-09-05.
- Boot properties observed without root: verifiedbootstate=green, vbmeta device_state=locked, flash.locked=1; bootmode=unknown; bootreason properties were blank.
- Privileged RDC collection is now available through KernelSU su (UID 0, u:r:ksu:s0). /proc/last_kmsg, recovery logs, Dropbox and tombstones were inspected.

## ART / app_process observations

Between 17:25:37 and 17:28:16 local time, logcat contained repeated short-lived app_process instances. Each reported:
- Samsung framework OAT mismatch: expected 0x32373900, found 0x32373500 in /system/framework/arm64/boot.oat.
- ART warning: ART APEX data files are untrusted.
- ART attempted an imageless fallback after rejecting the boot image/OAT pairing.
- Each observed instance ended with System.exit called, status: 0.

This is an ART runtime compatibility/performance warning, not a demonstrated fatal exception. The instances are short-lived and their timestamps overlap this diagnostic session's repeated RDC/rish calls. The evidence does not establish that Termux:Boot caused them or that they caused recovery. Do not replace Samsung framework/OAT files or delete ART/APEX data to suppress this warning.

## Termux:Boot launchers inspected

20-dirtyinit-watchdog:
- Starts only the Bash watchdog daemon with nohup.
- Does not load a JAR, DEX, or app_process.

20-overlay-image-backup:
- Starts Termux runsvdir if not already running.
- Brings up overlay-image-backup and takes one checkpoint.
- runsvdir also starts configured commander, sshd, ssh-agent, and overlay backup services.

core-automation:
- Executes ~/broccoli-core/tools/core_automation_service.sh, which supervises a Python automation loop. It does not directly invoke a JAR or app_process.

## Defect found and fixed

The DirtyInit watchdog lock was a directory-only lock. A reboot can kill the process before its EXIT trap removes that directory. The next Termux:Boot invocation then sees the stale directory and exits as ALREADY_RUNNING, leaving no watcher in the new boot.

The watcher now stores its boot ID and PID in the lock owner file, detects a prior-boot/dead-PID/legacy-empty lock, atomically renames and removes stale locks, and records its PID. A regression test covers recovery from a legacy lock directory without an owner file.

Validation on device:
- bash -n scripts/dirtyinit-watchdog.sh tests/dirtyinit-watchdog.test.sh — PASS.
- bash tests/dirtyinit-watchdog.test.sh — PASS: identity gate, init gate, one-shot marker, idempotency, stale-lock recovery, invalid mode.
- This fixes the watcher not restarting after reboot. It does not establish the cause of the recovery entry.

## Android developer verification / 24-hour delay

The reported allow-apps-from-unverified-developers 24-hour delay matches Android Developer Verification's documented advanced-flow safety delay. It is separate from SELinux and KernelSU. setenforce 0 does not disable or bypass that Android verification state. Android documentation says ADB installs are not subject to this delay; use the normal ADB install route for engineering APKs where applicable. Do not patch verification state, manipulate system settings databases, or bypass the one-day anti-coercion safeguard.

## Initial diagnostic gate (superseded)

The initial unprivileged collection gate is complete. Privileged RDC root collection and the recovered evidence are documented in the later section, “Privileged recovery evidence update.” No reboot is required for the next investigation steps. No bootloader, vbmeta, recovery, or Samsung firmware partitions are to be modified.


## Post-fix current-boot confirmation — 2026-12-24 17:33 EST

- The updated Termux:Boot launcher was run manually in the recovered normal boot. It reclaimed the legacy empty lock directory and started a new watcher process.
- Watcher log: DAEMON_STARTED interval_seconds=30 boot_id=ec50fed3-cff5-4ffd-b487-19e641ce13cb pid=21162, followed by WAITING_FOR_DIRTYINIT at 17:32:30 and 17:33:02.
- Lock owner file matches current boot ID and PID 21162. This verifies stale-lock recovery and live daemon startup in the current boot.
- The watcher subsequently verified DirtyInit UID 0 / u:r:init:s0, dispatched ksuinit once, verified KernelSU LKM/root and ksud late-load, and exited with rc=0.
- RDC root verified SELinux is already Permissive; no additional setenforce action was needed.
- GitHub Actions run #51679268162 completed with all 4 jobs successful: shell/Python, SM-A146U KernelSU LKM, DEX loader JAR, and libksud.so build/ABI verification.


## Additional recovery candidate to correlate

Privileged inspection found /data/adb/modules_update empty. The installed modules are zygisksu (NeoZygisk) and zygisk-sui, both enabled; no disable, remove, or update marker was found in their module directories. The installed auto-enable hook exists, but /data/adb/broccoli-auto-enable-modules.log does not. A staged-module activation is not supported by the current evidence. Do not mass-disable or mass-enable modules.

## Privileged recovery evidence update — 2026-12-24 17:55 EST

### Recovery reason and chronology

- Recovery last_log and SYSTEM_RECOVERY_LOG show prompt_and_wipe_app_data, reason=RescueParty by bootchecker, and reboot_reason=UNKNOWN. The recovery UI showed the RescueParty menu. The recorded operator path selected Try again, then Power Off; recovery cleared the BCB command. The inspected log does not show a completed data-wipe operation.
- Dropbox system_server_crash at 2026-12-24 16:54:17.126 EST records a fatal system process exception in FlashNotificationThread. The failing component is com.android.server.accessibility.FlashNotificationsController.doCameraFlashNotification(); setTorchMode rejected camera ID 0 as invalid. The exception was uncaught.
- Dropbox tombstone 17 records /vendor/bin/hw/camerahalserver crashing at 16:44:50.469 EST with SIGSEGV/null pointer dereference. Its stack traverses MediaTek proprietary camera ISP/NVRAM/pipeline libraries.
- The recovery rescueparty_log contains repeated linker errors claiming camerahalserver cannot find libudf.so. The live filesystem contains /vendor/lib64/libudf.so (60,192 bytes, vendor_file label), and the current linker configuration includes vendor library search paths. Why the previous-boot linker could not resolve it remains NOT_PROVEN.
- Current camera service is healthy: camerahalserver and cameraserver are running; dumpsys media.camera reports two normal camera devices, including camera ID 0. This is current-state evidence, not proof the prior boot was healthy.
- Five Samsung Routines system-app crash records show a recurring null SemUnionManager.getSemSystemService() failure between 14:40 and 16:43 EST. This is a secondary Samsung framework defect; direct causation of the bootchecker recovery flow is NOT_PROVEN.
- Tombstones 11–16 are screencap processes aborting in MediaTek mapper.mediatek.so with a destroyed-mutex FORTIFY failure. These are separate screen-capture process crashes, not the recorded system_server failure. Avoid further automated screencap attempts while investigating the mapper defect.

### Causal assessment

- VERIFIED_BY_EXECUTION: a MediaTek camera HAL native crash occurred at 16:44:50.
- VERIFIED_BY_EXECUTION: Android system_server fatally crashed at 16:54:17 because the accessibility camera-flash notification thread attempted to set the torch for invalid camera ID 0.
- SOURCE_DOCUMENTED_IN_DEVICE_LOG: Samsung recovery was entered with RescueParty by bootchecker.
- LIKELY_PRIMARY_TRIGGER: the camera HAL outage made camera ID 0 unavailable; camera-flash notification handling then threw an uncaught exception in system_server, followed by Samsung bootchecker RescueParty recovery.
- NOT_PROVEN: whether the HAL linker failures, HAL native null dereference, Samsung framework bug, or a combination initiated the complete failure chain. No kernel panic/watchdog cause has been established.
- The earlier ART/OAT and Termux:Boot JAR hypothesis is not supported as the primary trigger by the newly recovered evidence.

### Reversible accessibility mitigation

- Before mitigation, Settings.System reported camera_flash_notification=1 and screen_flash_notification=0.
- Notification feedback was switched from camera flash to screen flash: camera_flash_notification=0 and screen_flash_notification=1.
- Original values are backed up at $HOME/.cache/kit4initA145g/flash-notification-settings.20261224-175650.env with mode 0600.
- No reboot was requested. Current camera HAL and camera service remain running.
- Restore the original preference only after the camera HAL/SystemServer issue is fixed and accepted: su -c 'settings put system camera_flash_notification 1; settings put system screen_flash_notification 0'.

### Current boot and validation

- Current boot ID remains ec50fed3-cff5-4ffd-b487-19e641ce13cb; no reboot was initiated during this investigation.
- RDC is online; su -c id verifies UID 0, context u:r:ksu:s0; SELinux is already Permissive.
- KernelSU reports samsung-v2.2, KMI android15-6.6, live LKM and verified su -M root. NeoZygisk and Sui are enabled. Sui current-SystemServer integration remains a separate acceptance item.
- DirtyInit watcher completed ksuinit with rc=0; its attempt marker prevents repeated dispatch in this boot.
- Device tests passed: ksuinit.test.sh, dirtyinit-watchdog.test.sh, kernelsu-preflight.test.sh, ksu-auto-enable-modules.test.sh, init-order.test.sh, and test-zygisk-runtime-verifier.sh.
- /data/adb/modules_update is empty. The two installed modules are enabled; no module state was changed.
- Next work: establish why the previous-boot linker could not resolve the existing vendor libudf.so, inspect camera HAL restart history and MediaTek ISP crash context, and observe stability without reboot. Do not modify vendor libraries, framework binaries, boot images, or module enablement as an exploratory step.
### Follow-up observation — 2026-12-24 17:58 EST

- The current camerahalserver process (PID 1179) shares PID 1's mount namespace and has /vendor/lib64/libudf.so mapped in its address space. This confirms the library is available to the current HAL process; the previous-boot linker errors remain a transient/namespace-resolution anomaly, not proof the file is absent from the vendor image.
- After the reversible notification-setting change, Settings.System reads camera_flash_notification=0 and screen_flash_notification=1. Camera HAL and cameraserver remain running. The only system_server_crash Dropbox record remains the 16:54:17 incident record; this short observation window is not a reboot-stability acceptance test.
- Separate resource anomaly: dnsmasq PID 21076 was observed in a running state at approximately 95% of one CPU core, with about 51 minutes accumulated CPU time and no new dnsmasq query log entries after 17:04. Device-wide CPU remained mostly idle. This is NOT_PROVEN to be related to the recovery incident; preserve the resolver and investigate the busy-loop separately before restarting or changing DNS/firewall state.
### Additional process sampling — 2026-12-24 17:59 EST

- A second read-only check confirmed dnsmasq PID 21076 remains in R state and has accumulated approximately 52 minutes CPU time over 55 minutes elapsed. A debuggerd backtrace sampled its main thread in libc read() from dnsmasq main(); fd 8 is a nonblocking self-pipe. This is consistent with a userspace busy-loop/event-loop anomaly, but the exact loop and trigger are NOT_PROVEN. It is not attributed to the recovery incident. No DNS process, firewall rule, or resolver configuration was changed.
- The current camerahalserver maps /vendor/lib64/libudf.so and shares PID 1's mount namespace. This narrows the earlier repeated linker errors to a previous-boot/transient linker-resolution problem rather than a missing vendor file.
- At 17:59, Dropbox still contained only the single system_server crash record from 16:54:17. This short no-reboot observation after switching to screen-flash notifications is preliminary, not a long-duration stability certification.
 
## Sui integration follow-up — 2026-12-24 18:20 EST

The current recovery investigation is now focused on Sui. Sui v13.5.4.3 build 619 supervisor remains alive but waits for Zygisk injection into current SystemServer. Its marker still references previous boot ID 5de89621-363a-4a6d-9ecd-feebc27b5a8a / PID 2851; current boot ID is ec50fed3-cff5-4ffd-b487-19e641ce13cb / SystemServer PID 1518.

KernelSU manager-authorized queries show UID 1000 (profile key com.sec.sve) and UID 10061 (com.android.systemui) both have should_umount=false and explicit umount_modules=0. No profile or global default was changed. Manager identity is valid when queried as UID 10407 (flags 0x7, manager_appid=10407); the earlier flags=0x5 from a root-context query was misinterpreted and did not indicate missing manager registration.

NeoZygisk v2.4-289 monitor was absent before manual post-fs-data initialization. Running the installed post-fs-data hook directly created init_monitor and started monitor PID 3136. ctl start returned success but Zygote64 TracerPid remained 0. A foreground trace 842 request was issued; it remained running and RDC process-control calls stopped returning results. Final tracer state is NOT_VERIFIED. No Sui injection or Binder/rish success is claimed.

The repository bootstrap has been updated to run ksud post-fs-data once per boot before late-load, independently repair a missing post-fs-data marker even when late-load is already marked complete, and verify NeoZygisk monitor/socket plus current SystemServer marker and rish separately. Regression tests were updated and corrected. GitHub Actions run #51685971542 completed successfully with all four jobs green (Shell/Python regression suite, SM-A146U LKM, DEX loader JAR, and libksud.so). A further negative kernel_umount-gate test is queued in run #51686171903. This is repository validation only; live Sui injection, Binder publication and rish remain NOT_VERIFIED pending RDC recovery. See docs/KERNELSU-POST-DIRTYINIT.md for the full Sui acceptance sequence.


NeoZygisk additionally requires the separate global KernelSU `kernel_umount` feature to be disabled; this is not the per-app `umount_modules` profile setting. Per-app unmount remains false for UID 1000 and 10061. The preflight now records `zygisk-ptrace64 status`, `ksud feature list`, `feature get kernel_umount`, and `feature check kernel_umount` so module ownership and runtime value are observed before any change. The current global feature value after monitor initialization is NOT_VERIFIED; no manual feature toggle has been applied. The supported direct-injection mode for the current SystemServer is `zygisk-ptrace64 trace <system_server_pid> --system_server`; the earlier trace request targeted Zygote64 and is not acceptance evidence.


Device transport note: RDC currently reports the SM-A146U Offline with a stale last-seen timestamp. No new boot ID or recovery record is available, so a reboot is not confirmed. The outstanding foreground trace 842 command has an unknown final state. The next device session must reconcile that process, inspect NeoZygisk status and the global kernel_umount feature, then use the documented trace <current-SystemServer-PID> --system_server mode only after prerequisites pass.


Latest CI run [#51686349055](https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51686349055): Shell/Python regressions (including the kernel_umount negative gate) and DEX loader build passed; KernelSU LKM and libksud builds are still running. RDC is Offline with stale last-seen; no new boot or recovery record has been confirmed.
