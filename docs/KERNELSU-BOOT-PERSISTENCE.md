# KernelSU boot persistence and mount-namespace verification

**Target:** Samsung Galaxy A14 5G SM-A146U, Android 15 / API 35, arm64
**Kernel:** 6.6.127-android15-8-abA146USQUKEZJ3-4k
**Repository branch at implementation:** feat/disu-kali-production-rc1
**Evidence date:** 2026-12-24

## Terminology: loaded is not mounted

KernelSU is a kernel-resident LKM plus userspace components. The kernelsu driver is **loaded** into the running kernel; it is not a filesystem mountpoint. The command:

    su --mount-master -c '...'

(or the equivalent su -M) runs a command in PID 1's mount namespace. It does not mount the KernelSU driver. A KernelSU metamodule may separately mount system overlays; no KernelSU metamodule mount is established by the evidence in this report.

KernelSU's documented LKM late-load entry point is `ksud late-load`. Upstream documents that it loads the matching embedded kernelsu.ko, initializes KSU userspace features, switches to init's mount namespace, runs late-load scripts, and executes a metamodule mount script if one is installed. Late-load mode does not provide early initrc injection or preinit.

References:
- https://kernelsu.org/guide/module.html#late-load-mode
- https://github.com/tiann/KernelSU/blob/main/userspace/ksud/src/late_load.rs
- https://kernelsu.org/guide/installation.html

## Current post-reboot device evidence — 2026-12-24

**Result: FAIL / NOT PERSISTENTLY VERIFIED.** This is a real post-reboot check, not an inferred success.

| Check | Result |
|---|---|
| Device / Android | VERIFIED_BY_EXECUTION: SM-A146U, Android 15 |
| Kernel | VERIFIED_BY_EXECUTION: 6.6.127-android15-8-abA146USQUKEZJ3-4k |
| Current boot ID | VERIFIED_BY_EXECUTION: `5de89621-363a-4a6d-9ecd-feebc27b5a8a` |
| Current uptime at probe | VERIFIED_BY_EXECUTION: 446.03 seconds (about 7m 26s) |
| Android boot completed | VERIFIED_BY_EXECUTION: `sys.boot_completed=1` |
| KernelSU module | VERIFIED_BY_EXECUTION: absent from `/proc/modules` and `/sys/module/kernelsu` |
| Root client | VERIFIED_BY_EXECUTION: Termux `su -c id` returned “No su program found on this device” |
| Independent UID 0 executor | VERIFIED_BY_EXECUTION: unavailable from the current Termux process |
| Current preflight | VERIFIED_BY_EXECUTION: `KSU:FAILED KernelSU LKM absent and no independent uid=0 executor` |
| Current boot acceptance | FAIL: `KERNELSU_BOOT_CHECK_EXIT=1` |
| Two-cold-boot acceptance | NOT_PROVEN |

The pre-existing log contained a successful entry at `2026-12-24T02:03:23-05:00`, but it had no boot ID and therefore cannot be reliably assigned to the current boot. It must not be counted as a cold-boot pass. The manually invoked probe at 02:11:45-05:00 and repeated at 02:13:14-05:00 on boot ID `5de89621-363a-4a6d-9ecd-feebc27b5a8a` both found the LKM absent and no independent UID 0 executor.

The Termux:Boot package is installed (`pm path com.termux.boot` returned its APK path). However, the current boot did not produce a boot-hook log entry automatically before the manual probe. Automatic receiver execution for this boot is therefore NOT_PROVEN.

## Implementation

### scripts/kernelsu-preflight.sh

The helper supports:

- `--check-only`: inspect state and fail if the KSU LKM is absent.
- `--ensure`: perform the same checks; if the LKM is absent, attempt documented `ksud late-load` only when an independent existing root provider already grants UID 0.

It verifies:
1. `kernelsu` in `/proc/modules` (or the corresponding sysfs module directory).
2. Root UID 0 through the selected `su` client.
3. SELinux context `u:r:ksu:s0`.
4. Executable `/data/adb/ksud` and a valid version response.
5. `su --mount-master` enters the same mount namespace as PID 1.
6. `/data/adb/ksu` userspace files are accessible in that namespace.

The helper never performs raw `insmod`, never changes boot partitions, and never executes `ksud` through the DirtyInit `u:r:init:s0` relay. The latter is deliberately excluded because `notes/ksud-execution-limits.md` records SELinux transition failures and relay crashes when foreign binaries are executed there. If the KSU LKM is absent and no independent privileged executor exists, a Termux process cannot create kernel privilege; the helper fails closed.

### ~/init

The live bootstrap and tracked repository `init` call the shared preflight before continuing. A failed KSU check stops the bootstrap before overlay, hosts, DNS, or DISU reconciliation. This preserves the existing recovery path and prevents a false “ready” state.

### Termux:Boot probe

The hook is installed at:

    ~/.termux/boot/10-kernelsu-persistence-check

It waits up to three minutes for `sys.boot_completed=1`, then runs the helper in `--ensure` mode and appends the result to:

    ~/logs/kernelsu-boot-persistence.log

The hook now records the Android boot ID, uptime, boot-completed property, and resolved `su` path so that stale results from an earlier boot cannot be mistaken for current evidence. It does not start DirtyInit, run `~/init`, alter overlays, bind hosts, change DNS, or touch boot images.

## Engineering conclusion

The current reboot did **not** demonstrate KernelSU persistence. KernelSU is absent from the running kernel, and the unprivileged Termux process has no independent root executor with which to run `ksud late-load`. A user-space Termux:Boot script cannot insert a kernel module by itself.

The existing successful live LKM load is a runtime milestone only. It does not establish a boot-time loader. Removing the known-good manual initialization/recovery path is prohibited until a supported boot-time privilege source is implemented and two cold boots pass.

The next valid engineering path is to identify and validate an early-boot integration that is actually supported by this firmware and the installed KernelSU build (for example, a verified init/boot integration or an independently authorized root provider). Do not improvise a raw `insmod`, alter boot partitions, or run the DirtyInit init-domain relay as a substitute.

## Reboot acceptance criteria

A cold boot passes only when the log entry for that boot ID contains:

- `KSU:ALREADY_LOADED` or `KSU:INITIALIZED`
- `KSU:VERIFIED` with UID 0 and `u:r:ksu:s0`
- `master_ns` equal to `pid1_ns`
- `KERNELSU_BOOT_CHECK_EXIT=0`

Repeat for **two distinct cold-boot IDs** before declaring KernelSU persistence established or removing the previous known-good initialization/recovery path.

Even after KSU persistence passes, this does not establish automatic persistence of the separate DirtyInit relay, loop-backed overlay image, OverlayFS mounts, hosts bind, DNS processes/firewall rules, or DISU broker. Those have separate restoration gates in the main README.

[executed on device: localhost (566d623e-df45-4b16-b2be-4cbd08567a49)]
