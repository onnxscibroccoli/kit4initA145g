# KernelSU device-readiness reconnaissance — 2026-12-21

## Evidence scope

Read-only reconnaissance on the connected SM-A146U. No kernel module was built, copied to a load path, inserted, removed, or otherwise tested. No boot, mount, SELinux, KDP, DEFEX, or module-signing state was changed.

Evidence labels:
- Device identity and reported kernel: `VERIFIED_ON_DEVICE`
- Kernel configuration symbols: `VERIFIED_ON_DEVICE` via readable `/proc/config.gz`
- Vendor module vermagic: `VERIFIED_ON_DEVICE` from `/vendor/lib/modules/A96T376.ko`
- KSU module/daemon active state: `NOT_PROVEN` (no KSU module in `/proc/modules`; no ksud path found in inspected locations)
- KSU load compatibility: `NOT_PROVEN`

## Device facts

- Model: Samsung SM-A146U; product `a14xm`; device `a14xmsq`
- Fingerprint: `samsung/a14xmsq/a14xm:15/AP3A.240905.015.A2/A146USQUKEZJ3:user/release-keys`
- Android SDK: 35
- Kernel: `6.6.127-android15-8-abA146USQUKEZJ3-4k`
- Architecture: aarch64
- Compiler string in kernel release: Android clang 18.0.0, LLD 18.0.0
- DirtyInit relay identity: `uid=0(root) gid=0(root) context=u:r:init:s0`
- RDC-launched Termux shell identity: `uid=10347`, `u:r:untrusted_app_27:s0:...`; root inspection used the existing DirtyInit built-in relay, not an assumed root RDC shell.

## Kernel configuration and module ABI

Observed in `/proc/config.gz`:
- `# CONFIG_SHADOW_CALL_STACK is not set`
- `# CONFIG_CFI_CLANG is not set`
- `CONFIG_MODULES=y`
- `CONFIG_MODVERSIONS=y`
- `CONFIG_MODULE_SIG=y`
- `CONFIG_MODULE_SIG_PROTECT=y`
- `CONFIG_MODULE_SIG_SHA1=y`
- `CONFIG_MODULE_SIG_KEY="$(DEVICE_MODULES_REL_DIR)/certs/mtk_signing_key.pem"`

Observed vendor module vermagic:
`6.6.127-android15-8-abA146USQUKEZJ3-4k SMP preempt mod_unload modversions aarch64`

The vermagic string is only one compatibility condition. Because `CONFIG_MODVERSIONS=y`, exact symbol CRCs from the matching kernel build (normally its `Module.symvers`) are required. The vendor module directory inspection did not find `modules.symbols` or a kernel build tree/Module.symvers. The configured module-signing key is not available from this inspection. Therefore a locally compiled unsigned or merely vermagic-matched module cannot be considered loadable or safe.

## Samsung security and crash evidence

- `defex_*` and `task_defex_*` symbols were visible in `/proc/kallsyms` (addresses are masked as zero).
- KDP implementation/active state was not established by this read-only probe.
- `/sys/fs/pstore` contained no `console-ramoops` or `dmesg-ramoops` entries at inspection time.
- No prior crash evidence was obtained from pstore; this is not proof that no crash occurred.

## Existing KernelSU footprint

- No `kernelsu`/KSU module was listed in `/proc/modules`.
- Inspected `/data/adb` contains `dfroot/` and `late-load.d/`; the latter contains `99_dfroot_sr.sh`. No `ksud` binary or `kernelsu.ko` was found in the inspected `/data/adb` and `/data/local/tmp` locations.
- `/vendor/lib/modules` contains stock vendor modules and module metadata, but no KernelSU module.
- This does not rule out an asset staged elsewhere or a KernelSU manager APK installed without a loaded kernel module.

## Repository inspection

The current repository branch is `feat/disu-kali-production-rc1`, HEAD `28a9426471110483ed4f999e64042d04eb9b26c9`. The tracked repository has KernelSU notes and DISU's provider detection/delegation code, but no matching Linux kernel source tree, kernel build configuration, generated headers, `Module.symvers`, or KSU kernel source/build workflow.

Existing repository documentation records the SamsungRootKit multi-KMI `ksud` asset and explicitly treats the DirtyInit `ksud` execution path as constrained. These references are not proof that a packaged module matches this exact firmware's symbol CRCs or Samsung signing policy.

## Engineering decision / stop gate

Do not build or attempt `insmod` from the currently available evidence. The device config confirms SCS and CFI are disabled, but does not provide the exact symbol CRCs, matching source/build artifacts, signing key, or proven KDP/DEFEX compatibility. A vermagic match alone is insufficient and a failed module insertion can destabilize or panic the device.

The proposed `ksud` Rust `cdylib`/constructor approach is not accepted as a substitute for a verified KernelSU kernel integration. A library constructor does not establish the KSU kernel interface, module registration, or the lifecycle semantics of KSU boot-stage hooks. Keep the existing DISU/DirtyInit route intact while sourcing a reproducible, firmware-matched KernelSU artifact and validating its provenance and compatibility separately.

## Next admissible work

1. Identify a reproducible source/build for this exact Samsung MT6833 kernel release, including generated headers and `Module.symvers`, or locate an upstream-supported prebuilt explicitly matching this exact kernel build.
2. Verify the KDP/DEFEX implementation against the exact kernel source and review its credential synchronization behavior.
3. Establish the module-signing acceptance requirements from the stock kernel configuration/build metadata.
4. Build in CI and perform static ABI/signature checks before any device load test.
5. Only consider device load testing after the exact compatibility and recovery prerequisites are proven. Preserve the current DirtyInit, DISU, DNS, overlay and scratch-image state.

## Pre-reboot KSU state — 2026-12-24T02:03:23-05:00

The append-only `~/logs/kernelsu-boot-persistence.log` recorded this successful state:

- VERIFIED_BY_EXECUTION: `KSU:ALREADY_LOADED`.
- VERIFIED_BY_EXECUTION: UID 0, SELinux context `u:r:ksu:s0`.
- VERIFIED_BY_EXECUTION: `ksud samsung-v2.2 (uapi: 5)`.
- VERIFIED_BY_EXECUTION: `su --mount-master` namespace `mnt:[4026533401]`, matching PID 1.
- VERIFIED_BY_EXECUTION: preflight exit code 0.

This entry has no boot ID. The later probe at 02:13:14 reported boot ID `5de89621-363a-4a6d-9ecd-feebc27b5a8a` and uptime 513.95 seconds, placing the 02:03 success before the current boot. It is historical previous-boot evidence, not proof of current-boot persistence.

## Post-reboot post-DirtyInit KSU load — 2026-12-24T02:21 onward

After SamsungRootKit/DirtyInit were already established, the firmware-matched app_process/JNI loader ran through DirtyInit DEXEC:

- VERIFIED_BY_EXECUTION: Gate A passed exact SM-A146U vermagic, ELF64/AArch64, module_layout CRC `0x93b4d7ac`, zero kCFI symbols, and zero SCS instructions.
- VERIFIED_BY_EXECUTION: Gate B resolved all 235/235 undefined symbols to non-zero kallsyms addresses; `kptr_restrict` was restored from 2 to 2.
- VERIFIED_BY_EXECUTION: Gate C output `LOAD_RC=0` and `HAS_KSU_AFTER=1`.
- VERIFIED_BY_EXECUTION: subsequent Shizuku `rish` returned UID 0, SELinux `u:r:ksu:s0`, `kernelsu 167936 0 - Live`, `ksud samsung-v2.2 (uapi: 5)`, and KMI `android15-6.6`.
- VERIFIED_BY_EXECUTION: `rish` mount namespace `mnt:[4026533401]` equals PID 1's mount namespace. The conventional KSU `su --mount-master` binary was not found, but effective root and namespace access are verified through `rish`.
- VERIFIED_BY_EXECUTION: direct `~/dirtyinit id` from the untrusted Termux domain returned `connect(@dfi_init): Permission denied`; the `@dfi_init` socket remained present in `/proc/net/unix`. Invoking the same DirtyInit client through KSU `rish` succeeded and returned UID 0 with `u:r:init:s0`; the relay was not lost, only inaccessible from the untrusted caller domain.
- VERIFIED_BY_EXECUTION: the current mountinfo query showed stock EROFS mounts for `/vendor`, `/system_ext`, and `/product`; OverlayFS restoration was not part of this KSU load check.

The corrected `~/init` and tracked `init` now run the KSU reconcile only after all DirtyInit-dependent overlay, hosts, DNS, and DISU work. The preflight accepts the KSU root handoff only after validating UID 0, `u:r:ksu:s0`, the live module, ksud/KMI, and PID 1 namespace through `rish`.

See docs/KERNELSU-POST-DIRTYINIT.md for the corrected post-SamsungRootKit/DirtyInit workflow, loader gates, and live execution evidence.
