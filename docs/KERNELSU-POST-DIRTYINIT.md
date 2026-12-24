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