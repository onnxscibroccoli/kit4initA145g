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


## DNS Resolver / Interception Work — 2026-12-17 (updated 19:05 local)

This supersedes the earlier 18:10 checkpoint.

### DNS + TLS results

- The already-deployed `/system/etc/hosts` file is read directly by dnsmasq via `addn-hosts=/system/etc/hosts`. No hosts content was changed.
- dnsmasq v2.51 listens on `127.0.0.1:5353`, loaded 217,914 address records, and uses only `127.0.0.1#5354` as its upstream.
- AdGuardTeam dnsproxy v0.87.1 listens on `127.0.0.1:5354` and forwards over DoT to `tls://dns.google`, bootstrapped via `8.8.8.8:53`.
- Go initially failed TLS certificate verification because it did not discover the Termux CA bundle. Setting `SSL_CERT_FILE=$PREFIX/etc/tls/cert.pem` fixed it. A query then completed over TLS to dns.google:853 with certificate verification enabled.
- Cloudflare DoT port 853 timed out from the current carrier path; Google DoT was reachable. No plaintext fallback is configured in the current dnsmasq configuration.
- Tests passed: `adservice.google.com -> 0.0.0.0`; `example.com` resolved through the TLS proxy.
- Last confirmed PIDs: dnsmasq 11649; dnsproxy 10789. Both UDP and TCP listeners were visible on ports 5353 and 5354.
- dnsmasq emitted a nonfatal log-file chown warning; filtering and forwarding still worked.

### IPv4

The netd-domain apply shim returned success and wrote `APPLIED_AND_VERIFIED` plus `BRCL_DNS4_ACTIVE`. The existing owner-UID exception for Termux UID 10347 remains necessary to keep dnsproxy bootstrap queries from looping. Therefore Termux's own direct DNS queries bypass the redirect; other application UIDs and netd are not covered by that exception. A prior netd-domain end-to-end REDIRECT test passed. The hosts and DoT paths were separately tested after the resolver config update.

Android Private DNS was not changed. This is encrypted upstream DNS, not TLS MITM. App-owned DoT/DoH on ports 853/443 is not decrypted or intercepted.

### DEXEC stability

A separate build exists at `$HOME/dirtyinit-stable-v2`; the installed `$HOME/dirtyinit` and earlier source-build executable were preserved.

Stable-v2 SHA-256: `e2e43325bc77d21e06cfc106bfb6af11e2afc0a630b8ad325c5af8cd3f1c1205`.

Local source changes:
1. `setexeccon_relay()` now fails closed if exec-context readback does not exactly match.
2. A stale exec context must clear successfully before another DEXEC begins.
3. execve request/response I/O is checked.
4. Child wait status now propagates real exit codes, signals, and timeout 124 rather than always returning success.
5. Main command mode preserves argv boundaries for direct `dexec`, `exec`, and absolute-path execution, and propagates the return code.
6. File mode returns the last nonzero command status.

Tests passed:
- Explicit netd-domain shell wrote UID 0 and `u:r:netd:s0`, exit 0.
- Child exit 23 was reported and propagated as 23.
- A successful netd invocation after exit 23 passed, showing no stale exec context.
- Auto-label execution of `/system/bin/id` transitioned to `u:r:toolbox:s0`, exit 0.

A generic `dexec-safe.sh` wrapper was written with a hard 12-attempt cap, per-attempt logs, and no retries after a child starts. The revised netd script wrapper and optional `~/init` PATH/DNS hook were staged, but final syntax/startup verification was interrupted by an RDC no-response condition; treat those wrappers/hooks as unverified until checked.

**Kernel boundary:** DEXEC can run binaries that are valid SELinux entrypoints for the selected domain. It cannot make every arbitrary binary executable in every domain or bypass SELinux entrypoint/capability rules.

### IPv6

- Kernel IPv6 tables: mangle, raw, filter; no IPv6 NAT table.
- `ip6tables v1.8.10 (legacy)` exposes the TPROXY target.
- Existing IPv6 policy rules/routes were inspected. No new mark, policy route, or IPv6 firewall rule was installed.
- Next test: an `IPV6_TRANSPARENT` UDP socket bound to `[::]:53`, then a temporary OUTPUT mark plus dedicated local policy-routing table. The helper must capture the original IPv6 destination, forward the DNS payload to dnsmasq, and send the response from the original destination address/port. Verify reply-source preservation before production activation.
- TPROXY is conventionally used at PREROUTING; local OUTPUT interception requires a separate mark/policy-route design. See Linux kernel TPROXY documentation and nftables TPROXY reference.

### Preservation and provenance

No system hosts content, Private DNS setting, IPv6 enablement, system partition, or unrelated firewall chain was changed during this continuation. IPv6 interception is not active. The dedicated Broccoli IPv4 chain is active.

dnsproxy official release asset: `dnsproxy-linux-arm64-v0.87.1.tar.gz`  
Release archive SHA-256: `d4243c1095fc9149037de910c6a2a6a528ae87351d392298d8d96e34c6f5e0ac`  
Extracted binary SHA-256: `2ce65a76458973d8e8183b4ea5cef6b9022a45820b2c6537902c9804570c3476`

Next checkpoint: restore RDC command responsiveness, syntax-test staged wrappers and init hook, then run the IPv6 transparent-socket and local policy-routing test with temporary rules and verified rollback.

