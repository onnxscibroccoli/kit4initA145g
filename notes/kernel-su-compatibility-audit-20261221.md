# KernelSU compatibility audit — SM-A146U / A146USQUKEZJ3

Date: 2026-12-21  
Branch: `feat/dirtyinit-sud-shim`  
Device: SM-A146U / a14xm / MT6833  
Running kernel: `6.6.127-android15-8-abA146USQUKEZJ3-4k`

## Executive result

**Do not load either staged KernelSU LKM yet.** The external SD contains the exact AP firmware package for the running firmware, plus earlier KernelSU binaries/modules. It does not currently provide verified matching kernel source, `Module.symvers`, or a module proven compatible with the running kernel's full vermagic and symbol CRCs.

This audit is read-only except for copying the existing userspace binaries to `/data/local/tmp/ksu-recon` for inspection. No LKM was inserted, no boot image was modified, and no production DISU broker state was changed.

## Device facts verified by RDC

| Item | Observed |
|---|---|
| Build | `A146USQUKEZJ3` |
| Kernel release | `6.6.127-android15-8-abA146USQUKEZJ3-4k` |
| Architecture | AArch64 |
| `CONFIG_SHADOW_CALL_STACK` | Not set |
| `CONFIG_CFI_CLANG` | Not set |
| `CONFIG_MODVERSIONS` | `y` |
| SELinux | Permissive (`/sys/fs/selinux/enforce=0`) |
| Vendor module inventory | 180 module files observed |
| Pstore | Empty; no retained ramoops files |

The requested SCS and CFI constraints are already satisfied by the running kernel. The enabled `CONFIG_MODVERSIONS` makes matching symbol CRCs a separate mandatory compatibility condition; matching vermagic by itself is insufficient.

## External SD package discovery

Found:

`/storage/3639-6563/Download/AP_A146USQUKEZJ3_A146USQUKEZJ3_MQB116397887_REV00_user_low_ship_MULTI_CERT_meta_OS15.tar.md5.zip`

The extracted AP directory contains the 6.9 GB AP TAR.MD5 and `boot.img.lz4`, `init_boot.img.lz4`, and `vendor_boot.img.lz4`. This is the correct firmware/AP package for the observed build, not the Samsung Open Source kernel source package. It can provide stock boot/vendor-boot images for analysis, but it does not establish source-tree provenance or provide `Module.symvers`.

A filename scan of the Download tree did not identify a kernel-source archive or `Module.symvers`. This is a scan result, not proof that no opaque or differently named archive exists elsewhere on the SD card.

## Existing LKM artifacts

Two AArch64 modules were found:

| Artifact | SHA-256 | vermagic |
|---|---|---|
| `aarch64_android15-6.6_kernelsu.ko` | `8d610b3070d4aa6fb116008c2e2caf4e3972aa73744d9106dc257a50e9bda66d` | `6.6.127-4k-g46a034eca005-dirty SMP preempt mod_unload modversions aarch64` |
| `lkm-aarch64-android15-6.6_kernelsu.ko` | `07127a9f635665cd3fb48e8f32ad36ca512656ea5b3d375e74164aab73cedc7f` | `6.6.127-4k-g46a034eca005-dirty SMP preempt mod_unload modversions aarch64` |

Both vermagic strings differ from the running kernel release. The second artifact contains strings indicating Samsung KDP/DEFEX handling (including KDP credential-install and DEFEX-detection/patch paths). That is useful provenance evidence, but it does **not** prove the required `ksu_samsung_kdp_init`, `ksu_samsung_defex_init`, and `ksu_samsung_defex_sync_current` implementations are present or correct. No module-load attempt was made.

The generic first module did not expose corresponding KDP/DEFEX strings in the inspected string scan.

## Existing userspace artifacts

Found on the SD:

- `ksud-aarch64-linux-android` — AArch64 ET_DYN Rust userspace binary, SHA-256 `3934878b5d01ab9f1dfdadbbb67505c7524090de1574719308211b26f0988f72`.
- `ksuinit-aarch64` — AArch64 static executable, SHA-256 `f6a9a439fae04e729eeb94464fd6256fe9111d7cd9b40dc4f512001fb6c514de`.
- `ksud-a14xm/ksud-a14xm` — AArch64 ET_DYN, built by NDK r30.

The multi-KDP `ksud` binary contains strings for Samsung KDP and multiple KMI-specific embedded modules, including `android15-6.6_kernelsu.ko`. This supports treating it as a useful existing Samsung-oriented userspace artifact, not as a newly built, reproducible `libksud.so` with a verified exported `ksud_init()` ABI.

A read-only `-V`/help execution probe of the staged `ksud` and `ksuinit` binaries returned SIGKILL / exit 137 even after copying them to `/data/local/tmp`. The failure domain is not yet isolated. The documented DirtyInit limitation remains relevant: executing foreign binaries directly from its `u:r:init:s0` relay is not a supported assumption; the SamsungRootKit/DirtyFrag UMH handoff is a distinct execution path.

## Build/load gate

| Gate | Status |
|---|---|
| Exact running firmware/kernel identity | VERIFIED |
| SCS disabled | VERIFIED |
| CFI disabled | VERIFIED |
| MODVERSIONS enabled | VERIFIED |
| Exact AP firmware package on SD | VERIFIED |
| Matching Samsung kernel source tree | NOT FOUND IN CURRENT SCAN |
| Matching `Module.symvers` | NOT FOUND |
| Existing KDP/DEFEX candidate artifact | FOUND; implementation details NOT PROVEN |
| Existing LKM vermagic match | FAIL |
| Existing LKM CRC compatibility | NOT VERIFIED |
| Safe LKM insertion | NOT ATTEMPTED |
| Multi-KDP userspace binary execution | BLOCKED; exit 137 |
| `libksud.so` with exported C ABI | NOT BUILT / NOT VERIFIED |
| `kit4initA145g` boot-stage integration | NOT IMPLEMENTED |

## Required next steps

1. Obtain the Samsung Open Source kernel package matching model SM-A146U and build A146USQUKEZJ3, or a source/build artifact with demonstrable identity to the running kernel. The AP firmware TAR.MD5 is not a substitute.
2. Obtain the matching generated configuration, build scripts/toolchain metadata, `Module.symvers`, and relevant vendor module build artifacts.
3. Compare the source/build identity and stock module symbol CRCs before building an LKM. Do not patch vermagic alone.
4. Audit the Samsung KDP/DEFEX hooks in source and test their credential synchronization logic. Symbol strings in a prebuilt module are insufficient.
5. Qualify the existing Samsung multi-KDP userspace binary through its supported SamsungRootKit/DirtyFrag execution path before attempting a custom FFI wrapper. Do not assume a Rust CLI binary is already a loadable `cdylib`.
6. Keep module insertion, boot-image patching, and boot-stage activation disabled until all static compatibility gates pass and a recoverable test plan exists.

## Preservation

- No kernel module was inserted.
- No boot/init_boot/vendor_boot image was modified or flashed.
- No OverlayFS, DNS, hosts, DISU broker, or authorization policy was changed.
- Existing SD firmware and KernelSU artifacts were left in place.
