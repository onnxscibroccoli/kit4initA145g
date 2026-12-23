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
