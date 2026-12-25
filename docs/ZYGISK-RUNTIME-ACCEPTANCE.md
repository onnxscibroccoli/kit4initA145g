# KernelSU + NeoZygisk + Sui runtime acceptance

Device: Samsung Galaxy A14 5G SM-A146U / A145G project family, Android 15 / SDK 35.
Target kernel: `6.6.127-android15-8-abA146USQUKEZJ3-4k`.

## Evidence labels

- `VERIFIED_BY_EXECUTION`: command output observed on the device.
- `INSTALLED`: package metadata exists.
- `INJECTED`: runtime status or process callback confirms injection.
- `NOT_PROVEN`: the required functional test has not passed.
- A running zygote, SystemServer, or SystemUI process is not injection proof.
- An installed module or APK is not runtime proof.

## 1. Current-boot initialization

Use the documented manual chain:

1. Run SamsungRootKit for this boot.
2. Initialize the DirtyInit relay.
3. Confirm `~/dirtyinit id` returns UID 0 and `u:r:init:s0`.
4. Run `bash "$HOME/kit4initA145g/scripts/ksuinit"`.
5. The wrapper checks an existing KSU/rish root handoff first. If not healthy, it verifies DirtyInit and invokes `~/init`.
6. `~/init` reconciles OverlayFS and approved hosts first; DISU broker/Manager UID next (the Kali DNS listener depends on DISU); Broccoli DNS after that; KernelSU preflight last.
7. The preflight uses the firmware-matched JNI loader through DirtyInit DEXEC; it does not require Termux `su`, raw `insmod`, or a direct `ksud` exec from the init domain.

Use `bash scripts/kernelsu-preflight.sh --check-only` for a non-mutating native probe. Use `--ensure` only after the current-boot SamsungRootKit and DirtyInit stages are complete.

## 2. KernelSU acceptance

LKM gate:
- DirtyInit identity: UID 0, `u:r:init:s0`.
- Gate A: exact SHA-256, ARM64 ELF, vermagic, module_layout CRC, kCFI/SCS.
- Gate B: all manifest symbols resolve to non-zero addresses; original `kptr_restrict` restored.
- Gate C: `/system/bin/app_process` JNI loader reports `LOAD_RC=0` and `HAS_KSU_AFTER=1`.

Root handoff gate (separate):
- `rish` returns UID 0 and `u:r:ksu:s0`.
- `/proc/modules` contains the live `kernelsu` entry.
- `/data/adb/ksud -V` reports the expected Samsung KSU version.
- KMI is `android15-6.6`.
- `readlink /proc/self/ns/mnt` equals `readlink /proc/1/ns/mnt`.

If rish is unavailable, report LKM verified / root handoff not proven. Do not conflate the two.

## 3. NeoZygisk acceptance

Check installed metadata:

```sh
cat /data/adb/modules/zygisksu/module.prop
```

Required runtime evidence:
- NeoZygisk monitor is tracing.
- Zygote64 reports injected.
- daemon64 is running.
- The Sui Zygisk module is listed as loaded.
- SystemServer, SystemUI, and Settings are not excluded by the active denylist.
- The current SystemServer instance receives the Zygisk module callback.

An empty `/proc/<pid>/maps` grep is not automatically a failure because NeoZygisk may clean up transient injection traces. Prefer its status output and the Sui runtime handoff.

## 4. Sui acceptance

Sui is not a standalone root provider. It requires KernelSU plus a compatible Zygisk implementation. SystemUI and Settings must not be in the Zygisk DenyList, and a reboot after module installation/update is normally required.

Required stages:
1. NeoZygisk loads Sui into the current SystemServer.
2. Sui supervisor recognizes the current SystemServer PID/start-time handoff and starts its root/shell servers.
3. Sui injects SystemUI and Settings.
4. A Shizuku-compatible test app calls `Shizuku.pingBinder()` and `Shizuku.requestPermission()`.
5. The SystemUI permission dialog appears.
6. Approve: callback reports `PERMISSION_GRANTED`; execute harmless `id` through Sui and confirm the expected backend UID (2000 for shell, 0 only for explicit root grant).
7. Deny: callback reports denial and the app cannot execute the privileged operation.

A Sui toast, manager UI, service log, or Binder availability alone does not prove the permission dialog and API round-trip.

## 5. Lock-screen recovery gate

After the soft reboot, the user reported that the PIN keypad is missing. This is a user-visible SystemUI/Keyguard regression. Do not:
- clear credential or lock-settings data;
- use `wm dismiss-keyguard` or other lockscreen bypasses;
- change PIN/password settings;
- restart or kill SystemUI without a captured diagnosis;
- reboot until the recovery chain and user-visible keypad state are understood.

Acceptance requires the normal PIN keypad to be visible and responsive, followed by a normal credential unlock by the device owner.

## 6. Device evidence checkpoint — 2026-12-24

VERIFIED_BY_EXECUTION:
- DirtyInit: UID 0, `u:r:init:s0`.
- DirtyInit DEXEC: stock `/system/bin/id` executes as UID 0 in `u:r:toolbox:s0`.
- Android userspace is boot-complete; zygote64, zygote, system_server, and SystemUI are running.
- NeoZygisk v2.4 status: `monitor: tracing`, `zygote64: injected`, `daemon64: running`, `Root: KernelSU`, Sui listed as the active Zygisk module.
- Module payload promotion completed: `/data/adb/modules_update` is empty and the full payloads are in `/data/adb/modules`.

NOT_PROVEN / BLOCKED:
- KernelSU JNI fallback has not yet been re-run through the new tracked `ksuinit` entrypoint.
- Sui log: supervisor detected the old SystemServer handoff disappear and is waiting for Zygisk injection into the current SystemServer; it stopped its previous servers.
- Sui SystemServer/SystemUI injection, permission prompt, callback, Binder ping, and shell execution are not accepted.
- User reports missing PIN keypad after soft reboot.
- RDC device heartbeat is online, but the last command RPC timed out; no subsequent on-device changes are claimed.

## Upstream references

- KernelSU: https://kernelsu.org/guide/module.html
- NeoZygisk: https://github.com/JingMatrix/NeoZygisk
- Sui: https://github.com/XiaoTong6666/zygisk-sui
- Sui Shizuku API integration and permission flow: https://github.com/RikkaApps/Shizuku-API


## Current-boot Sui diagnosis — 2026-12-24 15:46 EST

VERIFIED_BY_EXECUTION:
- `ksud module list` reports NeoZygisk `zygisksu` v2.4 and Sui `zygisk-sui` v13.5.4.3 as `enabled=true`; neither has a pending update.
- NeoZygisk runtime metadata reports `monitor: tracing`, `zygote64: injected`, `daemon64: running`, Root=KernelSU, and one Zygisk module: `zygisk-sui`.
- Sui's active module directory contains `module.prop`, `zygisk/arm64-v8a.so`, `bin/sui_supervisor`, `system_ui`, and `settings`.
- Sui supervisor PID 28931 is alive but repeatedly logs: `waiting for Zygisk injection in current system_server; not starting servers`.
- Current Android SystemServer PID is 1498.
- Current kernel boot ID is `a9fc41a6-3efc-4231-a3c3-783bb30ebe30`; both `/data/adb/sui/install_boot_id` and the boot ID in `/data/adb/sui/system_server_zygisk` are `5de89621-363a-4a6d-9ecd-feebc27b5a8a`. The Sui handoff marker is therefore from a different boot and is not current-boot injection evidence.
- The Termux `rish` executable resolves to the Broccoli local KSU bridge and returns UID 0 / `u:r:ksu:s0`; it is not evidence that Sui's SystemServer service or Shizuku-compatible Binder API is working.

Historical log evidence (not current-boot acceptance):
- The previous Sui install boot logged missing `system_ui` and `settings` files during an early Zygisk callback; the Sui installer populated those files later after PackageManager became ready. The files exist now. This is a timing clue, not yet a proven cause of the current-boot injection miss.

NOT_PROVEN:
- Sui Zygisk callback into the current SystemServer.
- Sui supervisor starting current-boot root/shell servers.
- SystemUI permission dialog, Shizuku Binder ping, allow/deny callback, or shell execution.
- Whether NeoZygisk's per-app exclusion/Umount configuration is suppressing any required target process.

Safety boundary:
- No module enable/disable operation, denylist change, service restart, SystemServer restart, soft reboot, or hard reboot was performed during this diagnosis.
- Continue with read-only NeoZygisk/KernelSU process-exclusion inspection. If the remaining recovery path requires a framework restart, obtain explicit user authorization first. The previously reported missing lock-screen PIN keypad remains a reboot safety gate until normal keypad visibility and credential unlock are confirmed.


Next non-mutating configuration check:
- KernelSU's documented global "Umount modules by default" setting defaults to enabled. Apps without an explicit profile can therefore receive a clean mount view; Zygisk implementations may use this state as their per-app denylist signal.
- The current kernel feature list reports `kernel_umount` enabled. This does not reveal the global default or per-UID profile values.
- Sui's installer recorded Settings as UID 1000 and SystemUI as UID 10061. SystemServer also runs as UID 1000 on this device. Inspect the KernelSU global default and the per-UID Umount Modules profiles for UID 1000 and UID 10061 before changing anything.
- Do not globally disable Umount Modules merely to make Sui inject; that would broaden module visibility to unrelated apps. Prefer the narrowest supported per-UID exceptions if the effective profile confirms these targets are excluded.
- References: KernelSU App Profile guide (https://kernelsu.org/guide/app-profile.html); NeoZygisk DenyList guidance (https://github.com/JingMatrix/NeoZygisk#configuration); Sui install requirements (https://github.com/XiaoTong6666/zygisk-sui#install).


## KernelSU mount-policy finding — 2026-12-24

SOURCE_DOCUMENTED (matching the device's KernelSU Manager source branch `samsung-v2.2`):
- `kernel/policy/allowlist.c` initializes the non-root default profile with `umount_modules = true`.
- `Natives.kt` models the special default non-root profile as key `$`, UID 9999; the global setting is separate from `kernel_umount`.
- The supercall dispatch marks `GET_APP_PROFILE` and `SET_APP_PROFILE` as `only_manager`; `UID_SHOULD_UMOUNT` is available to manager-or-root callers.
- Device `ksud debug info` reports version 32687 / UAPI 5 and `kernel_umount` enabled. The persisted `/data/adb/ksu/.allowlist` is 2360 bytes; a string scan shows only `com.termux`, `moe.shizuku.privileged.api`, and `com.hamondev.shevery` profile keys. No SystemServer/SystemUI profile key was observed.

HIGH-CONFIDENCE CANDIDATE, NOT YET VERIFIED BY EFFECTIVE-UID QUERY:
- SystemServer and Settings use UID 1000; SystemUI uses UID 10061.
- With the source default enabled and no explicit target profile observed, these processes likely inherit the non-root module-unmount policy. This can prevent Zygisk modules from seeing their module payloads and is consistent with Sui's missing current-SystemServer injection.
- A read-only UAPI probe was attempted from the Termux root shell, but the KSU driver FD install returned EINVAL; no profile or policy was changed. Effective `uid_should_umount(1000)` and `uid_should_umount(10061)` remain NOT_PROVEN.

Least-privilege correction to apply through the authorized KernelSU Manager:
- Set the non-root App Profile for UID 1000 (Android System / Settings / SystemServer shared UID) to **Umount modules = OFF**.
- Set the non-root App Profile for UID 10061 (SystemUI) to **Umount modules = OFF**.
- Keep the global "Umount modules by default" setting ON; do not broaden module visibility to unrelated applications.
- KernelSU's SET_APP_PROFILE is manager-only, so do not attempt to edit `.allowlist` or bypass manager identity from a root shell.

After those profiles are confirmed, current SystemServer still needs a new Zygisk fork to receive Sui. Any framework/soft reboot remains gated on separate explicit user approval and confirmation that lock-screen PIN entry is visible and usable.


## KernelSU per-UID mount profiles applied — 2026-12-24 16:38 EST

VERIFIED_BY_EXECUTION through the signed KernelSU Manager App Profile UI (manager-only profile API; no direct allowlist edit):
- UID 10061 (android.uid.systemui, 3 packages including com.android.systemui): App Profile = Custom; Umount modules = OFF; Superuser = OFF.
- UID 1000 (android.uid.system, 43 packages including Settings and the Android system process group): App Profile = Custom; Umount modules = OFF; Superuser = OFF.
- Global "Umount modules by default" remains ON. No global policy was relaxed.
- Both profile screens showed the Umount modules switch OFF after saving. The group profile labels changed to CUSTOM in the app list.
- The shared UID scopes are important: UID 10061 covers 3 packages; UID 1000 covers 43 packages. The UID 1000 exception is therefore broader than Settings alone, but is the smallest available profile boundary that also covers SystemServer. This trade-off is recorded rather than hidden.
- No root grant was left enabled for either UID. A transient accidental toggle of the SystemUI Superuser switch was immediately reverted; final saved state is OFF and the Superuser grant count returned to its prior value.

CURRENT BOOT (after profile save):
- SystemServer PID remains 1498; /proc/1498/maps contains no Sui/Zygisk mapping.
- Sui supervisor PID 28931 still logs "waiting for Zygisk injection in current system_server; not starting servers".
- The current kernel boot ID remains different from the Sui persisted handoff/install boot ID.
- Termux rish is now verified from the Termux app UID: it receives the Shizuku Binder, reports serverUid=0 / Shizuku version 14, and executes id as UID 0 with context u:r:ksu:s0. The root server process is named shizuku_server and runs as UID 0 in u:r:ksu:s0.
- Profile changes do not retroactively inject into an already-running SystemServer. A new Zygisk fork is still required.

NEXT ACCEPTANCE GATE:
1. After a separately approved soft reboot, verify the new SystemServer PID and current boot ID.
2. Confirm Sui's current-boot handoff marker matches that boot ID and the supervisor starts its servers.
3. Confirm rish returns the expected Shizuku shell identity, then verify Binder ping, permission dialog, allow/deny behavior, and shell execution.
4. Keep global Umount modules by default ON; do not grant root to SystemServer or SystemUI.

No module/profile setting was changed outside the two per-UID App Profile exceptions. No framework restart, soft reboot, or hard reboot was performed.


## Sui Binder / root-shell acceptance update — 2026-12-24 16:52 EST

VERIFIED_BY_EXECUTION:
- A direct Termux-side rish invocation (not nested from the root shell) succeeded: UID 0, context u:r:ksu:s0, exit 0, and printed SHIZUKU_RISH_API_OK.
- Sui/Shizuku client logs show Termux receiving the server Binder; the attached server reports UID 0 and Shizuku version 14.
- Root-side process inspection identifies the service process as shizuku_server, UID 0, context u:r:ksu:s0.
- The Sui database schema is uid_configs(uid, flags). Its only current row is UID 10207 with flags 8. Sui source defines FLAG_HIDDEN = 1<<3, and package-manager mapping identifies UID 10207 as Google Play services / GSF. No explicit Termux UID rule is stored.
- This proves the Sui/Shizuku root-shell path works. It does not prove the SystemServer permission interception/UI path.

STILL NOT_PROVEN:
- Sui's SystemServer injection into the current system_server (PID 1498); the process maps contain no Sui/Zygisk mapping.
- Sui supervisor's current-boot injection acceptance; it continues to log that it is waiting for injection into the current system_server.
- The persisted system_server handoff marker still belongs to the prior boot.
- SystemUI permission dialog rendering, Settings management surface, allow/deny persistence, and Binder API permission enforcement.
- The Sui provider log includes "Initialize Sui: false"; this is consistent with the Sui-specific SystemServer integration not yet being accepted, despite the root shell Binder being available.

Interpretation:
- Sui's root/shizuku_server backend is running and can serve rish.
- The SystemServer Zygisk hook is the remaining missing layer for Sui's integrated permission flow. The KernelSU per-UID mount exceptions have now been saved, but they cannot inject into the already-running SystemServer. A new Zygote/SystemServer fork is required.

No reboot or framework restart has been performed.


## Provider-generation correction — 2026-12-24 (latest live check)

The current installed provider is NeoZygisk v2.4 build 289 / commit `08080ef`. It has no `late-load.sh` and its tracer CLI does not expose `stage late-load`; therefore any older runbook instruction that assumes that interface does not apply to the installed binary. The current upstream source at `cc0bbba7c2e0215b0f3fe1fb27e2ee88ade9e688` includes that late-load entrypoint. A pinned GitHub Actions build is being validated separately; no live module has been replaced.

Current live observation: boot ID `c88374ad-3507-441b-a3d2-6781bd37913c`, SystemServer PID `1532`, SELinux Enforcing, monitor PID `26945`, Sui supervisor PID `26946`. Sui's correct wrapper is `/data/adb/modules/zygisk-sui/rish`; invoking it from the root diagnostic shell currently returns `Unable to acquire the binder of Sui`. This is consistent with the supervisor waiting for current-SystemServer injection. It is not proof that Sui is incompatible with the device. The previous reboot was manual, initiated by the device owner after the PIN was entered but the blurred lock screen did not transition to the home screen.

Do not reboot or restart SystemServer as part of the build workflow. Preserve the installed Sui and NeoZygisk modules until the candidate is built, verified, staged through KernelSU's supported module-update path, and a separate activation window is safe.

## Separate KSU-root and Sui-bridge acceptance gates

The main-branch acceptance criteria are retained here explicitly:

- KSU root: `su -M` returns UID 0 and `u:r:ksu:s0`; `/proc/modules` contains
  `kernelsu`; `ksud -V` and `boot-info current-kmi` match the target build; and
  the `su -M` mount namespace matches PID 1.
- Sui shell bridge: `rish -c 'id -u'` responds within its timeout.
- A successful KSU root gate does not prove Sui's SystemServer/SystemUI
  injection, a permission prompt, Binder ping, allow/deny callback, or shell
  authorization. Report those as separate gates; never infer them from KSU
  root or from the Broccoli local root bridge.

The current rollback baseline deliberately leaves Sui and NeoZygisk disabled;
these criteria remain diagnostic/acceptance definitions, not instructions to
enable either module.
