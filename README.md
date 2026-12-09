# kit4initA145g

Device-specific tooling, notes, and experiments for **DirtyInit** (u:r:init:s0 temporary root) on Samsung Galaxy A14 series, focused on **SM-A146U** (Galaxy A14 5G Verizon) and related **A145G** variants.

## Upstream

- **DirtyInit**: https://github.com/combeng6th/DirtyInit (forked to https://github.com/onnxscibroccoli/DirtyInit)
- **SamsungRootKit**: https://github.com/shangu2003/SamsungRootKit (forked to https://github.com/onnxscibroccoli/SamsungRootKit)
- XDA Thread: https://xdaforums.com/t/root-dirtyinit-universal-no-config-u-r-init-s0-root-for-all-samsung-devices.4802242/

## Instructions

See **[instructions.md](instructions.md)** for copy-pasteable single-command steps (DirtyInit shell does not accept multi-line paste).

Covers:
- Working full OverlayFS on `/vendor`, `/system_ext`, `/product`
- Bind-mount workaround for `/system` paths (proven on `/system/etc/hosts`)
- Experimental notes for placing a ksu/ksud binary via the same bind method

## Confirmed Working (from XDA)

**Device**: SM-A146U (Galaxy A14 5G, Verizon - A146USQUKEZJ3)

- **Build Fingerprint**: `samsung/a14xmsq/a14xm:15/AP3A.240905.015.A2/A146USQUKEZJ3:user/release-keys`
- **Android / Kernel**: Android 15 (SDK 35), `6.6.127-android15-8-abA146USQUKEZJ3-4k`
- **SoC**: MediaTek mt6833

### Working Procedure

1. Enable Shizuku and run **SamsungRootKit v1.0.0** first.
2. Run DirtyInit → Extract CLI to `/data/data/com.termux/files/home/dirtyinit`.
3. Launch from inside Termux (not via rish):
   ```bash
   ~/dirtyinit
   ```

Result:
```
uid=0(root) gid=0(root) groups=3009(readproc) context=u:r:init:s0
Permissive
```

### Proper KernelSU Versions (from SamsungRootKit)

SamsungRootKit v1.0.0 (used in the confirmed working procedure) embeds the proper dual-variant KernelSU support for late-load / persistence paths:

| Variant | Manager APK | ksud | Package |
|---------|-------------|------|---------|
| **KernelSU** | `KernelSU_Manager_v3.3.0_32601.apk` | `ksud-samsung-multi-kdp` (unified multi-KMI, embeds kernelsu.ko for android13-5.15 through android16-6.12) | `me.weishu.kernelsu` |
| **KernelSU-Next** | `KernelSU_Next_v3.4.0_33294.apk` | `ksud-samsung-multi-kdp-next` | `com.rifsxd.ksunext` |

These are the versions packaged in the forked SamsungRootKit. For pure DirtyInit (u:r:init:s0) the primary path is user-space OverlayFS rather than kernel-level KernelSU, but the SamsungRootKit-first procedure is what provided stable sessions on this firmware.

### Key Observations

- OverlayFS present in `/proc/filesystems` (`nodev overlay`).
- Permissive SELinux — successful overlay of super partition folders is possible.
- `/system/lib64/libbase.so`:
  - Size: 202544 bytes
  - MD5: `4661de35b96e072bf0266913ccd1faff`
  - SHA-256: `3d246de9bc608a5aba14af2a32dff5615feb54a291dda4a9121f87c753518f3b`
- Stability improved by running SamsungRootKit first (avoids ~1-minute reboot behavior).

## Goals

- Persistent system OverlayFS using DirtyInit temporary root.
- Support for upcoming hooking engine (system_server / ART / AbxOverflow path).
- Device-specific notes, scripts, and modules for A14 5G family.
- Testing and contribution back to upstream where possible.

## Status

Early setup. Forks of upstream repos are in place. Further tooling and scripts will be added as testing progresses on hardware.

**Disclaimer**: For security research and educational purposes only. Temporary root on locked bootloader. Use at your own risk.
