# KernelSU + NeoZygisk + Sui runtime acceptance

Device target: Samsung Galaxy A14 5G SM-A146U / Android 15 / SDK 35.
This procedure is read-only until the explicit reboot gate.

## Evidence model

- VERIFIED_BY_EXECUTION: command output observed on the device.
- STAGED_NOT_ACTIVE: KernelSU has an update in /data/adb/modules_update; it is not the active module payload.
- NOT_PROVEN: a runtime claim that has not passed its functional test.
- A running zygote, zygote64, system_server, or SystemUI process does not prove Zygisk injection.
- A Sui APK or native library in a staged directory does not prove Sui injection or Binder service availability.

## Read-only preflight

Run from Termux:

    su -c 'sh /data/data/com.termux/files/home/kit4initA145g/scripts/verify-zygisk-runtime.sh'

The verifier checks:
- KernelSU in /proc/modules or /sys/module/kernelsu.
- ksud module list registry state.
- active versus staged module payloads and update markers.
- expected Android process PIDs.
- NeoZygisk monitor/daemon and Sui supervisor visibility.
- recent Zygisk/Sui log records.

It does not move directories, invoke module scripts, install packages, change SELinux, alter grants, or reboot.

## KernelSU update semantics

KernelSU stages a normal module install/update in /data/adb/modules_update/<id>. The new version becomes active through the normal boot update path. A hot install is a separate opt-in supported only when the module installer requests it. The current KernelSU registry reports update=true and retains update markers, proving that these installs were not hot-applied. The extracted module payload alone is not used to infer what an installer-time customize.sh requested.

Do not manually copy or rename module directories between modules_update and modules. Do not run post-fs-data.sh or service.sh from a staged directory as a substitute for KernelSU's update transaction. That would bypass the provider lifecycle and can leave stale policy, labels, or module state.

mount=false in ksud module list is not by itself proof that a Zygisk module is broken. KernelSU's metamodule requirement concerns system-file mounting; these two staged modules do not ship a system/ tree. The decisive pending-update indicator is update=true plus the update marker and staged payload.

## Activation gate

A full reboot is required to apply these normal staged updates. This device's root chain is temporary and reboot recovery requires the operator to manually initialize SamsungRootKit/DirtyInit before running the documented ~/init workflow. Therefore do not reboot unattended or claim post-reboot activation before that manual prerequisite is completed.

After the operator has restored the documented root relay, rerun the verifier. Confirm:
- update markers and staged directories are gone;
- active NeoZygisk tracer/injector payloads exist;
- active Sui zygisk/arm64-v8a.so, sui.apk, and supervisor exist;
- NeoZygisk monitor/daemon starts and reports successful Zygote attachment;
- Sui root/shell server and SystemServer/SystemUI injection initialize without fatal errors.

## Functional acceptance

Process presence and /proc/<pid>/maps alone are insufficient. NeoZygisk intentionally cleans up injection traces after module unload, so an empty maps grep is not an automatic failure.

Sui acceptance requires an actual test app using the Shizuku-compatible API:
1. Set the app UID to Ask/default in Sui.
2. Call Shizuku.pingBinder() and request permission.
3. Confirm SystemUI displays the prompt.
4. Approve and verify the callback plus Shizuku.checkSelfPermission() == PERMISSION_GRANTED.
5. Execute a harmless shell command through the API and verify the returned identity is the intended backend (shell UID 2000 for Allow Shell, or root only when explicitly granted).
6. Repeat with Deny and verify the request is rejected.

A shell-only inspection cannot prove the visible prompt, user decision callback, or app-side Binder round trip. Record those as NOT_PROVEN until tested in the app.

## Device checkpoint — 2026-12-24

VERIFIED_BY_EXECUTION:
- SM-A146U, Android 15 / SDK 35, kernel 6.6.127-android15-8-abA146USQUKEZJ3-4k.
- Root shell is UID 0 in u:r:ksu:s0; SELinux is Enforcing.
- kernelsu appears Live in /proc/modules.
- zygote, zygote64, system_server, and com.android.systemui are running.

STAGED_NOT_ACTIVE:
- NeoZygisk v2.4 (289-08080ef-release), versionCode 289.
- Zygisk - Sui v13.5.4.3 (619-51e13db-release), versionCode 619.
- Both appear in ksud module list with enabled=true, update=true, and mount=false.
- Both have a module.prop and update marker in /data/adb/modules; complete payloads are in /data/adb/modules_update.
- The active NeoZygisk tracer/library and active Sui Zygisk payload/supervisor are absent.
- No NeoZygisk monitor/daemon or Sui supervisor process was observed.

NOT_PROVEN:
- NeoZygisk attachment to running Zygote processes.
- Sui injection into system_server and SystemUI.
- Sui visible permission prompt, permission callback, and Binder shell API.

No module directory was manually promoted, no module boot script was run, no SELinux change was made, and no reboot was issued during this checkpoint.

## Upstream references

- KernelSU module structure and staged-update / hot-install semantics: https://kernelsu.org/guide/module.html
- KernelSU versus Magisk module lifecycle and metamodule mounting distinction: https://kernelsu.org/guide/difference-with-magisk.html
- NeoZygisk source and documented ptrace Zygote injector: https://github.com/JingMatrix/NeoZygisk
- Sui architecture, permission modes, and Shizuku-compatible API: https://github.com/XiaoTong6666/zygisk-sui
