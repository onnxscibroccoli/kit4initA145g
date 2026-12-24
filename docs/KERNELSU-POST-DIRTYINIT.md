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
bash "$HOME/kit4initA145g/scripts/ksuinit"
```

The tracked `scripts/ksuinit` first verifies KernelSU root with `su -M`: UID 0, `u:r:ksu:s0`, live LKM, expected KMI, and PID 1 mount namespace. It does not use rish as a proxy for KSU root. Sui's rish shell bridge is a separate acceptance gate.

If the KSU fast path is not healthy, `ksuinit` verifies the DirtyInit relay is UID 0 in `u:r:init:s0`, then invokes the canonical `$HOME/init`. The deployed `~/init` reconciles existing OverlayFS, approved hosts, Broccoli DNS, and DISU before invoking the tracked KernelSU preflight at the end.

The preflight distinguishes:
- `KSU:LKM_VERIFIED`: native loader confirms the KernelSU LKM is active.
- `KSU:VERIFIED`: rish confirms UID 0, `u:r:ksu:s0`, live module, expected KMI, and PID 1 mount namespace.
- `KSU:ROOT_HANDOFF_NOT_PROVEN`: the LKM is verified but Sui/rish is unavailable. This is not reported as a healthy root handoff.

## Non-negotiable safety rules

- Do not manually move or rename directories under `/data/adb/modules_update`.
- Do not run staged `post-fs-data.sh` or `service.sh` as a substitute for KernelSU's module lifecycle.
- Do not invoke raw `insmod`, patch boot partitions, or use recovery/TWRP.
- Do not run a soft reboot as a substitute for Android's real boot lifecycle.
- Do not disable SELinux or change DEFEX to bypass a failed gate.
- Do not reboot unattended while the SamsungRootKit/DirtyInit recovery chain is temporary.
- Do not mark Sui healthy until SystemServer and SystemUI injection plus an actual Shizuku-compatible Binder permission round-trip pass.

## Device checkpoint — 2026-12-24

VERIFIED_BY_EXECUTION:
- DirtyInit returns `uid=0(root)` and `context=u:r:init:s0`.
- DirtyInit DEXEC can launch stock `/system/bin/id` in `u:r:toolbox:s0` as UID 0.
- Android userspace is boot-complete; zygote64, zygote, system_server, and SystemUI are running.
- NeoZygisk v2.4 module status reports `monitor: tracing`, `zygote64: injected`, `daemon64: running`, `Root: KernelSU`, and Sui listed as its active Zygisk module.
- The complete NeoZygisk and Sui payloads have been promoted into `/data/adb/modules`; `/data/adb/modules_update` is empty.

NOT_PROVEN / BLOCKED:
- 2026-12-24: the init-context JNI loader completed with `LOAD_RC=0` and `HAS_KSU_AFTER=1`; `su -M` verified UID 0, `u:r:ksu:s0`, KMI `android15-6.6`, and PID 1 mount namespace.
- `ksud late-load --allow-shell --kmi android15-6.6` returned 0 and started the Sui supervisor.
- DISU broker recovery and Broccoli DNS checks passed; the existing default-deny policy and two grants were preserved.
- `rish -c 'id; id -Z'` responded, but the Sui supervisor still reported waiting for current-SystemServer Zygisk injection. The `system_server_zygisk` marker remained from a prior boot; SystemServer/SystemUI injection is therefore `NOT_PROVEN`.
- Before the targeted framework restart, WindowManager reported `mKeyguardShowing=false`, `inputRestricted=false`, and TrustManager `deviceLocked=0`; the device was not logically locked at that point.
- A targeted `ctl.restart zygote` request returned 0. Post-restart PID, marker, Binder-service, and keypad verification remain pending because RDC stopped returning results.
- Sui permission prompt, app callback, Binder ping, and shell API are not proven.
- The user reports the lockscreen PIN keypad is missing. Do not reboot or attempt to bypass credentials until the lockscreen UI is recovered.
- RDC's device heartbeat remained online, but the command RPC timed out; no further on-device mutation was confirmed after the last successful diagnostic session.

## Upstream references

- KernelSU module / late-load lifecycle: https://kernelsu.org/guide/module.html
- KernelSU late-load implementation: https://github.com/tiann/KernelSU/blob/main/userspace/ksud/src/late_load.rs
- NeoZygisk: https://github.com/JingMatrix/NeoZygisk
- Sui architecture and API: https://github.com/XiaoTong6666/zygisk-sui
