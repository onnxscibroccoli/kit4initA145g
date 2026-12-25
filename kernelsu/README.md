# SM-A146U KernelSU LKM + libksud.so Integration (`feat/kernelsu-lkm-a146u`)

This directory contains the GitHub Actions build integration, ABI verifier, and C ABI `libksud.so` wrapper for Samsung Galaxy A14 5G (`SM-A146U`, `a14xm`, `mt6833`, Android 15).

## Verified Device Baseline (`VERIFIED_BY_EXECUTION`)

- **Kernel release:** `6.6.127-android15-8-abA146USQUKEZJ3-4k`
- **Compiler:** `Android clang 18.0.0`, `LLD 18.0.0`
- **Exact `vermagic`:** `6.6.127-android15-8-abA146USQUKEZJ3-4k SMP preempt mod_unload modversions aarch64`
- **Kernel ABI flags (from `/proc/config.gz`):**
  - `CONFIG_LTO_NONE=y`
  - `# CONFIG_CFI_CLANG is not set`
  - `# CONFIG_SHADOW_CALL_STACK is not set`
  - `# CONFIG_ARM64_BTI_KERNEL is not set`
  - `CONFIG_ARM64_PTR_AUTH=y`, `CONFIG_ARM64_PTR_AUTH_KERNEL=y`
  - `CONFIG_MODVERSIONS=y`, `# CONFIG_MODULE_SIG_FORCE is not set`
  - `CONFIG_KPROBES=y`, `CONFIG_KRETPROBES=y`, `CONFIG_KALLSYMS=y`, `CONFIG_KALLSYMS_ALL=y`
- **Live `__kcrctab` anchors (from read-only `/dev/block/by-name/boot` `Image.gz`, 16,492 symbols):**
  - `module_layout = 0x93b4d7ac`
  - `register_kprobe = 0x0472cf3b`, `unregister_kprobe = 0xeb78b1ed`
  - `prepare_creds = 0x9f420e42`, `commit_creds = 0x3fe1e894`, `override_creds = 0xc674cd09`, `revert_creds = 0x08f94d84`
  - `filp_open = 0xeac1b1fb`, `filp_close = 0x7f5183ef`, `kernel_read = 0x7e08568f`, `kernel_write = 0x9d4ceaa9`
- **Execution constraint (`VERIFIED_BY_EXECUTION`):**
  - Running `/data/local/tmp/ksud --version` as unprivileged Termux `u0_a347` succeeds (`ksud samsung-v2.2 (uapi: 5)`), whereas running it under `su -c` (`uid=0` from `/data/local/tmp`) is killed.
  - `libksud.so` (`cdylib`, C ABI `ksud_init()`, `ksud_load_module_file()`, `ksud_load_module_mem()`) enables in-process loading via `dlopen()` without `execve()` / SELinux domain transition.

## Live Load Status

- `kernelsu.ko` live `init_module` / `insmod` on `SM-A146U`: **`NOT_PROVEN`** (requires 100% CI ELF/vermagic/kCFI/SCS/CRC verification + live `/proc/kallsyms` check of all `UND` symbols + explicit user approval).
- `libksud.so` live `dlopen` on `SM-A146U`: **`NOT_PROVEN`** (not yet executed on device).

## Safety Invariants

- Does **not** modify `broccoli-core`, the DISU production broker, or the mandatory `/system/etc/hosts` SHA-256 check in `init`.
- `scripts/kernelsu-a146u-stage.sh` is read-only preflight verification and never invokes `insmod`.

## NeoZygisk + Sui runtime checkpoint (2026-12-24, after soft reboot)

The latest device audit supersedes the earlier `STAGED_NOT_ACTIVE` note above.

VERIFIED_BY_EXECUTION:
- DirtyInit relay returns UID 0 in `u:r:init:s0`.
- DirtyInit DEXEC runs stock `/system/bin/id` as UID 0 in `u:r:toolbox:s0`.
- Android userspace is boot-complete; zygote64, zygote, system_server, and SystemUI are running.
- NeoZygisk v2.4 (versionCode 289) reports `monitor: tracing`, `zygote64: injected`, `daemon64: running`, `Root: KernelSU`, and Sui as its loaded module.
- Full module payloads have been promoted to `/data/adb/modules`; `/data/adb/modules_update` is empty.

NOT_PROVEN / BLOCKED:
- The tracked DirtyInit DEXEC `ksuinit` recovery path has been implemented but not re-executed on-device after the soft reboot. NeoZygisk's root-provider label is not a substitute for the KSU JNI post-load audit.
- Sui supervisor logged a SystemServer handoff change from the previous SystemServer to no current injected SystemServer, stopped its previous servers, and is waiting for Zygisk injection into the current SystemServer.
- Sui SystemServer/SystemUI injection, permission prompt, Binder ping, permission callback, and shell operation remain unaccepted.
- User reports the lockscreen PIN keypad is missing. Do not reboot, clear credentials, or bypass Keyguard while this regression is unresolved.
- RDC's device heartbeat is online, but its latest command RPC timed out; no on-device changes after the last successful diagnostic are claimed.

### Canonical recovery entrypoint

After SamsungRootKit and DirtyInit are initialized for the current boot:

```bash
bash "$HOME/kit4initA145g/scripts/ksuinit"
```

The wrapper resolves a real KSU `su -M` binary by execution test rather than trusting `command -v su` (which may be Termux's placeholder). If KSU shell is unavailable, it probes `~/dirtyinit` and `~/dirtyinit-stable-v2` for UID 0 / `u:r:init:s0`, selects the live relay, and runs the deployed `~/init`. The tracked init invokes the preflight after OverlayFS/hosts, DISU Manager UID, and Broccoli DNS.

The preflight first uses a non-mutating JNI probe and only invokes the firmware-matched loader through `dirtyinit-stable-v2 dexec -d toolbox` when the LKM is absent. It never uses Termux `su`, raw `insmod`, or direct `ksud` execution from the init domain. If the LKM is active but no KSU `su -M` entrypoint exists, it records `ROOT_SHELL_PENDING` and completes safe initialization without claiming `ksud late-load` or a KSU root shell. Default module parameters include `allow_shell=1 preserve_permissive=1`.

The LKM gate and KSU root handoff gate are separate. If Sui/rish is unavailable, the preflight reports `KSU:LKM_VERIFIED` plus `KSU:ROOT_HANDOFF_NOT_PROVEN`; it does not claim `KSU:VERIFIED`.

Full procedures and evidence boundaries:
- `docs/KERNELSU-POST-DIRTYINIT.md`
- `docs/ZYGISK-RUNTIME-ACCEPTANCE.md`

## Baseline alpha — manual integrated init (2026-12-25)

After SamsungRootKit and DirtyInit are manually prepared, the supported
operator entrypoint is `~/init`. Its default `integrated` profile verifies an
existing KSU `su -M` root shell in check-only mode, or uses the verified
DirtyInit relay and firmware-matched ensure path if KSU `su` is not available.
It then invokes `scripts/ksu-services-init.sh` to reconcile OverlayFS, the
approved SHA-pinned hosts bind, Broccoli ad-block DNS, DISU, and the Kali PRoot
launcher. No KSU/DirtyInit auto-reattach hook is installed or required; the
previous `20-dirtyinit-watchdog` launcher was uninstalled, and its `--install`
mode is disabled. The remaining overlay-backup and Core Automation boot entries
are separate and do not initialize KSU or this services stack.
Sui and NeoZygisk remain disabled in the rollback baseline; Shizuku is an
independent service. See `docs/BASELINE-ALPHA-MANUAL-INIT.md` for the device
profile, safety gates, and validation evidence.
