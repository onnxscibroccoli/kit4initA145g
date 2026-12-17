# kit4initA145g

Device-specific tooling, notes, and experiments for **DirtyInit** (u:r:init:s0 temporary root) on Samsung Galaxy A14 series, focused on **SM-A146U** (Galaxy A14 5G Verizon) and related **A145G** variants.

## Upstream

- **DirtyInit**: https://github.com/combeng6th/DirtyInit (forked to https://github.com/onnxscibroccoli/DirtyInit)
- **SamsungRootKit**: https://github.com/shangu2003/SamsungRootKit (forked to https://github.com/onnxscibroccoli/SamsungRootKit)
- XDA Thread: https://xdaforums.com/t/root-dirtyinit-universal-no-config-u-r-init-s0-root-for-all-samsung-devices.4802242/

## Instructions

See **[instructions.md](instructions.md)** for copy-pasteable single-command steps (DirtyInit shell does not accept multi-line paste). The executable [init](init) script provides a Termux entrypoint to reactivate the existing OverlayFS after reboot.

See **[agent.md](agent.md)** for the hosts-file updater specification, candidate source list, safety policy, and staged approval workflow. No blocklist has been installed by that specification.

Covers:
- Working full OverlayFS on `/vendor`, `/system_ext`, `/product`
- Safe file-level bind-mount workaround for `/system/etc/hosts` (recovered and verified active)
- Hosts updater source review and safe installation requirements
- Experimental notes for placing a ksu/ksud binary via the same bind method
- 2026-12-16 reconciliation log, including verified active mounts, recovered hosts bind, and pending SD mirror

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
|---------|---------|------|---------|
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

## Current Reconciliation — 2026-12-16

Latest device evidence confirms `/dev/.overlay` is ext4 RW and OverlayFS is mounted RW on `/vendor`, `/system_ext`, and `/product`, using their dedicated upper/work directories. Full `/system` OverlayFS remains blocked by the root mount propagation limitation. The hosts-file workaround has been restored with a file-level bind from `/dev/.overlay/system_bind/etc/hosts` to `/system/etc/hosts`; `/proc/mounts` confirmed the target mount and `cat` returned the stock localhost entries. The older directory-level bind recipe was corrected because it would hide the rest of `/system/etc`. External SD upper/work mirroring remains pending; the SD is exFAT/noexec, so use an ext4 image and do not raw-copy a mounted live filesystem.

## Goals

- Persistent system OverlayFS using DirtyInit temporary root.
- Support for upcoming hooking engine (system_server / ART / AbxOverflow path).
- Device-specific notes, scripts, and modules for A14 5G family.
- Testing and contribution back to upstream where possible.

**Disclaimer**: For security research and educational purposes only. Temporary root on locked bootloader. Use at your own risk.


## DNS Resolver / Interception Work — 2026-12-17 (updated 18:10 local)

The earlier 17:44 entry documented dexec failures and no firewall baseline. Subsequent work supersedes that checkpoint:

- Rebuilt DirtyInit from source in a separate dynamic binary; the new bounded dexec wrapper now executes and verifies netd-domain scripts. The original installed binary was preserved.
- Captured IPv4 and IPv6 firewall baselines. Post-test snapshots are identical after packet counters/comments are normalized.
- Proved IPv4 UDP/53 REDIRECT end-to-end using a temporary, destination-scoped test rule and local dnsmasq. The test rule was removed and rollback verified.
- IPv6 TPROXY rule parsing succeeds in dry-run mode, but a transparent socket helper is not yet validated. No IPv6 interception is active.
- Read-only Android DnsResolver Binder inspection found configured TLS server endpoints on the active default network. Port-53 redirection does not intercept DoT on port 853; preserve Android Private DNS.
- Production dnsmasq, IPv4 apply/rollback scripts, and an empty `approved.hosts` placeholder are staged but **not activated**. The review-only hosts candidate remains unapproved and uninstalled.

No production firewall rule or dnsmasq process is active. No system hosts content, Private DNS, IPv6 enablement, or system partition was changed.

See the [detailed breakthrough log](notes/dns-resolver-breakthrough-20261217.md), the [39-file audit bundle](artifacts/dns-resolver-20261217.tar.gz), and its [SHA-256 manifest](artifacts/dns-resolver-20261217.manifest.sha256).
