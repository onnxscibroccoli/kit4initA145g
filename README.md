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


## DNS Resolver / Interception Work — 2026-12-17

Android's existing `/system/bin/dnsmasq` passed an isolated loopback test on `127.0.0.1:5353`: a local test domain returned `0.0.0.0`, and an external domain resolved through configured upstream DNS servers. This validates the resolver binary and basic configuration only; it does **not** establish system-wide DNS interception or persistence.

RDC/DirtyInit investigation and the exact resume sequence are recorded in [notes/dns-resolver-rdc-20261217.md](notes/dns-resolver-rdc-20261217.md). The read-only on-device audit is now complete: no dnsmasq process or test-port listener remains, and both iptables binaries exist in /system/bin. Firewall inspection remains blocked: automatic SELinux transition to system_file fails, and explicit netd/init domain execution suppresses child output/status; the follow-up snapshot probes produced no files. The latest RDC recheck confirmed no dnsmasq process or DNS test-port listener remains. A harmless init-domain shell write probe also failed to create output, so the current `exec`/`dexec` path cannot yet serve as a file-writing shim. No rules were changed. The next step is to establish a supported, observable netd execution path before writing the reversible IPv4 shim. The 16:32–16:34 local RDC continuation is recorded in the linked session log: the diagnostic batch completed, the relay identity/context was verified, no dnsmasq process or listener on DNS test ports was found, and IPv4/IPv6 netfilter table names were rechecked. The active ruleset is still unavailable, and no firewall changes were made. The 16:36 RDC continuation reconfirmed the relay identity and absence of dnsmasq / DNS test listeners. Termux `cmd netd` reported no such service, `/dev/socket/netd` was absent, `/dev/socket/dnsproxyd` was empty, and legacy `ndc` read probes exited 1 without output. `ip6tables` reports v1.8.10 (legacy); an IPv4 iptables version query is awaiting the device approval panel and has not run. No ruleset snapshot or firewall mutation occurred. The 16:38 service inventory found `connectivity`, `connectivity_native`, `network_management`, and `tethering` Binder services plus `fwmarkd`/`dnsproxyd` sockets, but no `netd` service/socket; their `cmd ... help` probes returned no usable grammar. The 16:40 Binder inventory then exposed registered `android.system.net.netd.INetd/default`, `netd`, `netd_listener`, and `network_management` services via `/system/bin/service list` (375 services). Legacy `service check` and `dumpsys netd` still fail to resolve them; `dumpsys network_management` is denied to the Termux UID, and the harmless `dexec`→logcat probe did not establish a child-output channel. The next investigation is a supported, read-only Binder inspection route; do not guess transaction IDs. The IPv4 version query remains pending user approval. IPv6 requires a separately validated path; IPv6 NAT REDIRECT support was absent in the prior kernel audit. Android Private DNS, the existing hosts file, the pending unapproved hosts candidate, and unrelated firewall rules remain unchanged.

### RDC resume checkpoint — 2026-12-17 17:05 local

The current resume attempt reconnected to the localhost RDC device, but both the first read-only device probe and a harmless shell liveness probe remained pending without output. They are not treated as completed. The last verified device investigation remains the 16:40 Binder inventory documented in [the RDC session log](notes/dns-resolver-rdc-20261217-continuation-1705.md). No firewall baseline or supported Binder inspection route has been established. No resolver, firewall, Private DNS, IPv6, or hosts configuration was changed. Recover pending RDC call results before issuing new device commands; keep all deployment gated on observable command status, a captured firewall baseline, and a tested rollback path.


### RDC execution recovery — 2026-12-17 17:20 local

The two previously pending RDC calls completed. RDC connectivity is restored. A direct DirtyInit invocation re-established UID 0 / `u:r:init:s0` with SELinux permissive. No dnsmasq process was present; no listener on UDP/TCP 5353 was observed.

Firewall inspection is still blocked at the DirtyInit execution layer. Default `exec` attempted an invalid transition to `u:r:system_file:s0`; explicit init-domain `exec` calls segfaulted; and `dexec -d netd` with a shell redirection segfaulted before creating its output files. These were read-only attempts. No firewall mutation was performed. The RDC execution channel is responsive; the remaining blocker is obtaining a supported, observable privileged execution path with stdout/stderr and exit status.

No firewall rules, DNS settings, Private DNS, hosts file, or IPv6 settings were changed. The hosts candidate remains unapproved and uninstalled. Do not proceed to interception until the active IPv4/IPv6 ruleset and policy-routing baseline are captured and rollback is tested. Full details: [RDC execution recovery log](notes/dns-resolver-rdc-20261217-continuation-1705.md).


### DNS / dexec status — 2026-12-17 17:44

The latest RDC continuation created bounded 12-attempt dexec wrappers, but both tested paths (tee-domain shell/log marker and netd-domain iptables version query) segfaulted on every attempt (exit 139). A direct netd-domain toybox probe also segfaulted. Read-only inspection identified the existing `/system/bin/netd` process (PID 836) and its sleeping `/system/bin/iptables-restore --noflush -w -v` child (PID 860, `u:r:netd:s0`, waiting on `pipe_read`). Neither process was started or modified by this work; do not signal or write to the child's pipe. dnsmasq remains stopped, DNS test ports 53/5353/5354 have no listener, and no firewall/hosts/Private DNS/IPv6 state was changed. See [the detailed RDC session log](notes/dns-resolver-rdc-20261217.md).


### RDC dexec diagnosis — 2026-12-17

The current bounded follow-up confirms the experimental DirtyInit `dexec` path is failing across both explicit-domain and automatic toolbox-domain probes (exit 139 after the transition banner). The same result occurred with a direct logging probe and the documented `dexec /system/bin/toybox true` pattern. The exact native crash cause is not yet established; the unrelated older tombstone must not be misattributed. SELinux labels, IPv4/IPv6 netfilter table names, Binder service discovery, and preservation checks are documented in [the focused dexec investigation](notes/dexec-failure-investigation-20261217.md) and the [chronological RDC log](notes/dns-resolver-rdc-20261217.md).

No DNS interception or firewall mutation has occurred. No dnsmasq process or listener on ports 53/5353/5354 was found. Android Private DNS, IPv6 enablement, hosts, and existing firewall rules remain unchanged. Do not launch a duplicate netd daemon or write to netd's existing iptables-restore pipe. Next work is diagnosis of the DirtyInit dexec implementation and a supported, observable Binder route; obtain a retrievable v4/v6 ruleset baseline and test rollback before any interception change.


A final matching-domain control test (`dexec -d toolbox /system/bin/toybox id`) also selected the correct `toolbox` context but exited 139. The two bounded retry wrappers exhausted 12 attempts each; later materially different single-shot variants failed as well. Upstream DirtyInit documentation characterizes dexec as an experimental, unreliable fork/grandchild workaround. Further retries are paused pending binary/source-level diagnosis; no firewall changes are permitted without a retrievable baseline and tested rollback.
