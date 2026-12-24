# Incident: recovery boot and Termux:Boot ART noise — 2026-12-24

## Evidence classification

- Recovery entry trigger: NOT_PROVEN. The phone entered recovery once, then booted normally on a subsequent attempt. Recovery logs and pstore were not readable from the unprivileged Termux session. A root-only collection request is awaiting explicit approval.
- Termux:Boot directly invoking a JAR: NOT_SUPPORTED by the inspected launcher contents. The three current launchers are Bash scripts. 20-dirtyinit-watchdog starts dirtyinit-watchdog.sh --daemon; 20-overlay-image-backup starts runsvdir and the overlay backup service; core-automation starts a Python automation service. None directly invokes app_process or a JAR.
- Current boot ID: ec50fed3-cff5-4ffd-b487-19e641ce13cb.
- Device build: Samsung SM-A146U, Android 15 / SDK 35, fingerprint samsung/a14xmsq/a14xm:15/AP3A.240905.015.A2/A146USQUKEZJ3:user/release-keys, bootloader A146USQUKEZJ3, security patch 2026-09-05.
- Boot properties observed without root: verifiedbootstate=green, vbmeta device_state=locked, flash.locked=1; bootmode=unknown; bootreason properties were blank.
- pstore, last_kmsg, recovery logs and /data/misc/recovery were inaccessible in the unprivileged session.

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

## Next diagnostic gate

After explicit root-log collection approval:
1. Save readable pstore/last_kmsg and recovery last_log/last_kmsg if present.
2. Collect boot-control/bootreason properties and kernel panic/watchdog markers.
3. Inspect /data/system/dropbox, tombstones, and previous-boot shutdown logs for fatal system_server, init, watchdog, or kernel evidence.
4. Correlate exact timestamps with Termux:Boot and service logs.
5. Do not reboot during collection. No bootloader, vbmeta, recovery, or Samsung firmware partitions are to be modified as part of this investigation.


## Post-fix current-boot confirmation — 2026-12-24 17:33 EST

- The updated Termux:Boot launcher was run manually in the recovered normal boot. It reclaimed the legacy empty lock directory and started a new watcher process.
- Watcher log: DAEMON_STARTED interval_seconds=30 boot_id=ec50fed3-cff5-4ffd-b487-19e641ce13cb pid=21162, followed by WAITING_FOR_DIRTYINIT at 17:32:30 and 17:33:02.
- Lock owner file matches current boot ID and PID 21162. This verifies stale-lock recovery and live daemon startup in the current boot.
- DirtyInit still returns no valid identity from its relay, so KSUINIT has not been dispatched.
- SELinux mode could not be read from the unprivileged Termux shell. The explicit privileged setenforce 0 + log collection command was presented for approval; it has not executed unless the user approves it in the device prompt.
- GitHub Actions incident run: https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51679000935 (running at time of update).


## Additional recovery candidate to correlate

The KernelSU post-fs-data auto-enable hook was installed before the incident boot. It only processes directories in /data/adb/modules_update and removes a staged disable marker when the corresponding installed module was not already user-disabled. If modules_update contained a newly staged module or update, that module could have become active on that boot. This is a candidate requiring evidence, not a conclusion. The next privileged collection must include /data/adb/broccoli-auto-enable-modules.log, a listing of modules_update and modules (module IDs/status only), and KernelSU boot logs. Do not disable the policy globally or mass-enable/disable modules without identifying what was staged.
