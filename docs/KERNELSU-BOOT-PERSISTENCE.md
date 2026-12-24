# KernelSU boot persistence and mount-namespace verification

**Target:** Samsung Galaxy A14 5G SM-A146U, Android 15 / API 35, arm64
**Kernel:** 6.6.127-android15-8-abA146USQUKEZJ3-4k
**Repository branch at implementation:** feat/disu-kali-production-rc1
**Evidence date:** 2026-12-24

## Terminology: loaded is not mounted

KernelSU is a kernel-resident LKM plus userspace components. The kernelsu driver is **loaded** into the running kernel; it is not a filesystem mountpoint. The command:

    su --mount-master -c '...'

(or the equivalent su -M) runs a command in PID 1's mount namespace. It does not mount the KernelSU driver. A KernelSU metamodule may separately mount system overlays, but this device currently has no /data/adb/modules directory and no installed KernelSU metamodule evidenced.

KernelSU's documented LKM late-load entry point is ksud late-load. Upstream documents that it loads the matching embedded kernelsu.ko, initializes KSU userspace features, switches to init's mount namespace, runs late-load scripts, and executes a metamodule mount script if one is installed. Late-load mode does not provide early initrc injection or preinit. References:
- https://kernelsu.org/guide/module.html#late-load-mode
- https://github.com/tiann/KernelSU/blob/main/userspace/ksud/src/late_load.rs
- https://kernelsu.org/guide/installation.html

## Device evidence — live session, before reboot

Labels: VERIFIED_BY_EXECUTION means observed directly on the connected device; NOT_PROVEN means no post-change cold-boot test has yet occurred.

| Check | Result |
|---|---|
| Device / Android | VERIFIED_BY_EXECUTION: SM-A146U, Android 15 |
| Kernel | VERIFIED_BY_EXECUTION: 6.6.127-android15-8-abA146USQUKEZJ3-4k |
| KernelSU module | VERIFIED_BY_EXECUTION: kernelsu 167936 2 - Live in /proc/modules |
| KernelSU root | VERIFIED_BY_EXECUTION: uid=0 |
| SELinux domain | VERIFIED_BY_EXECUTION: u:r:ksu:s0 |
| ksud | VERIFIED_BY_EXECUTION: ksud samsung-v2.2 (uapi: 5) |
| KMI | VERIFIED_BY_EXECUTION: android15-6.6 |
| Mount namespace | VERIFIED_BY_EXECUTION: su --mount-master namespace equals PID 1: mnt:[4026533401] |
| KernelSU metamodule | NOT_PROVEN / absent: /data/adb/modules does not exist |
| Cold-boot persistence | NOT_PROVEN: reboot test pending |

The default su -c shell has a different mount namespace from PID 1. This is expected; the helper explicitly tests the --mount-master path and requires that command's namespace to equal PID 1.

The active /dev/.overlay, /vendor, /system_ext, and /product mounts observed in this session are the existing DirtyInit OverlayFS configuration. They must not be described as KernelSU metamodule mounts.

## Implementation

### scripts/kernelsu-preflight.sh

The helper supports:

- --check-only: inspect state and fail if the KSU LKM is absent.
- --ensure: perform the same checks; if the LKM is absent, attempt ksud late-load only when an independent existing root provider already grants UID 0.

It verifies:
1. kernelsu in /proc/modules (or the corresponding sysfs module directory).
2. root UID 0 through the Termux su client.
3. SELinux context u:r:ksu:s0.
4. executable /data/adb/ksud and a valid version response.
5. su --mount-master enters the same mount namespace as PID 1.
6. /data/adb/ksu userspace files are accessible in that namespace.

The helper never performs raw insmod, never changes boot partitions, and never executes ksud through the DirtyInit u:r:init:s0 relay. The latter is deliberately excluded because the repository's notes/ksud-execution-limits.md records SELinux transition failures and relay crashes when foreign binaries are executed there. If the KSU LKM is absent and no independent privileged executor exists, a Termux process cannot create kernel privilege; the helper fails closed.

### ~/init

The live bootstrap and the repository's tracked init now call the shared preflight before continuing. A failed KSU check stops the bootstrap before overlay, hosts, DNS, or DISU reconciliation.

### Termux:Boot probe

scripts/termux-boot/10-kernelsu-persistence-check is installed at:

    ~/.termux/boot/10-kernelsu-persistence-check

After Android reports sys.boot_completed=1, it runs the helper in --ensure mode and appends the result to:

    ~/logs/kernelsu-boot-persistence.log

It does not start DirtyInit, run ~/init, alter overlays, bind hosts, change DNS, or touch boot images. The existing manual DirtyInit relay remains a separate prerequisite for the current overlay/hosts/DNS bootstrap.

## Reboot acceptance criteria

A cold boot passes only when the boot log contains:

- KSU:ALREADY_LOADED or KSU:INITIALIZED
- KSU:VERIFIED with UID 0 and u:r:ksu:s0
- master_ns equal to pid1_ns
- KERNELSU_BOOT_CHECK_EXIT=0

Repeat for **two cold boots** before declaring KernelSU persistence established or removing the previous known-good initialization/recovery path. A successful live-session preflight is not a reboot test.

Even after KSU persistence passes, this does not establish automatic persistence of the separate DirtyInit relay, loop-backed overlay image, OverlayFS mounts, hosts bind, DNS processes/firewall rules, or DISU broker. Those have their own restoration gates in the main README.
