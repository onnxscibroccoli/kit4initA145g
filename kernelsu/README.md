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
- 2026-12-24: the tracked DirtyInit DEXEC loader completed on-device (`LOAD_RC=0`, `HAS_KSU_AFTER=1`); KSU `su -M` root, SELinux context, KMI, and PID 1 mount namespace passed.
- `ksud late-load --allow-shell --kmi android15-6.6` returned 0 and started the Sui supervisor. The supervisor still waits for current-SystemServer injection; its handoff marker is from a prior boot. SystemServer/SystemUI injection remains `NOT_PROVEN`.
- Sui SystemServer/SystemUI injection, permission prompt, Binder ping, permission callback, and shell operation remain unaccepted.
- User reports the lockscreen PIN keypad is missing. Do not reboot, clear credentials, or bypass Keyguard while this regression is unresolved.
- RDC's device heartbeat is online, but its latest command RPC timed out; no on-device changes after the last successful diagnostic are claimed.

### Canonical recovery entrypoint

After SamsungRootKit and DirtyInit are initialized for the current boot:

```bash
bash "$HOME/kit4initA145g/scripts/ksuinit"
```

The wrapper checks KSU root with `su -M` first and runs the tracked preflight if the current-boot late-load marker is absent. If KSU root is not active, it verifies UID 0 / `u:r:init:s0` from DirtyInit and runs the deployed `~/init`. The tracked `init` reconciles OverlayFS and approved hosts, then DISU broker/Manager UID (required by the Kali DNS listener), then Broccoli DNS, and runs the KernelSU preflight last.

When the LKM is absent, the preflight uses the firmware-matched JNI loader through `dirtyinit-stable-v2 dexec -d toolbox`, not raw `insmod` or direct `ksud` execution from the init domain. After KSU root is established, it runs the documented `ksud late-load --allow-shell --kmi android15-6.6` stage through `su -M`. Default module parameters include `allow_shell=1 preserve_permissive=1`.

The LKM, KSU root, Sui rish, and Sui SystemServer/SystemUI gates are separate. `KSU:ROOT_VERIFIED` proves the KernelSU shell; `KSU:SUI_RISH_RESPONDING` proves a rish command returns; neither alone proves the current SystemServer/SystemUI injection or a fresh app permission prompt.

Full procedures and evidence boundaries:
- `docs/KERNELSU-POST-DIRTYINIT.md`
- `docs/ZYGISK-RUNTIME-ACCEPTANCE.md`
