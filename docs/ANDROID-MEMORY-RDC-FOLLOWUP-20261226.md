# Android memory-pressure remediation and RDC reconnect checkpoint — 2026-12-26

**Repository:** `onnxscibroccoli/kit4initA145g`  
**Feature branch:** `feat/nethunter-rustdesk-local`  
**Device:** Samsung SM-A146U / Android 15 / ARM64  
**Status:** GitHub evidence reconciled. RDC currently unavailable through both linked Desktop Commander accounts. No new device commands were run in this session.

## Why this follow-up exists

The earlier `ANDROID-MEMORY-RDC-INVESTIGATION-20261226.md` records the initial root-level diagnosis and correctly marks the attempted duplicate-daemon termination as NOT_PROVEN at that collection point. A later comment on Broccoli Core issue #135 records additional device-side remediation performed after that snapshot. This document preserves the later evidence without retroactively changing the original timestamped report.

## Later device-side remediation recorded in Broccolli Core issue #135

Source: https://github.com/onnxscibroccoli/broccoli-core/issues/135#issuecomment-8085627009

The follow-up states the following were performed on the SM-A146U:

1. **Duplicate RDC process tree:** a manually launched Desktop Commander `npm exec` tree was terminated while the runit-managed instance was retained. This supersedes the earlier NOT_PROVEN termination attempt, but only for the later follow-up event. Current process state has not been re-observed in this session.
2. **DNS CPU churn:** Android `/system/bin/dnsmasq 2.51`, observed consuming approximately one CPU core, was replaced with Termux root-repo dnsmasq 2.93. A/AAAA ad-block answers and ordinary upstream DNS resolution reportedly passed.
3. **Targeted OOM-score monitor:** a root monitor was started from the manual KSU init path (no Termux:Boot hook). It targets:
   - `com.termux`
   - `com.carriez.flutter_hbb` (RustDesk Android)
   - `com.openai.chatgpt`
   
   The recorded policy sets `oom_score_adj=-100` only while all gates pass: MemAvailable >= 192 MiB, SwapFree >= 512 MiB, and target RSS <= 256 MiB. It records/restores previous scores when resource gates fail. Termux and RustDesk Android were verified at -100. ChatGPT was absent during that scan; its next-launch application was NOT_YET_VERIFIED.
4. **DirtyInit relay:** the live `@dfi_init` relay was reported to have 553 zombie children. It was deliberately retained to avoid losing the only active DirtyInit bridge during that boot. Routine privileged work was routed through KSU `su -M`.

These are GitHub-recorded device observations, not fresh measurements from this session. The OOM monitor's source file, service lifecycle, boot persistence, and current runtime state were not located in the feature branch's indexed files during this review. Do not assume it is still running or install a second copy until the implementation is found and audited.

## RDC connectivity check in this session

The Desktop Commander device inventory was queried through both linked RDC accounts. The account used for the phone's prior `localhost` registration returned only offline devices (Grok bot VM, Grasshopper workstation, Kali workstation, and an EC2 host); it did not list `localhost`. The second linked account returned no connected devices. Three repeated polls at 30-second intervals produced the same result.

No process inventory, kill, root command, package installation, RustDesk configuration write, or device-state mutation was attempted because the phone was not online through RDC.

Official Desktop Commander Help Center guidance for Android states that the phone appears as `localhost` after the Termux command reports **Device ready**. It also states that the remote agent runs only while the Termux command is running, that Android may stop background apps, and recommends the Termux notification's **Acquire wakelock** control and disabling battery optimization for Termux. After a phone restart, open Termux and run the remote command again. Android support is explicitly described as experimental.

Reference: https://desktopcommander.app/help/devices/connect-android-phone

## Updated interpretation

- **Verified root cause:** Android LMKD low-watermark / low-swap memory pressure is recorded in ActivityManager/LMKD evidence. It is not proof of a Broccoli Core Governor issuing process kills.
- **Avoidable resource contributors:** duplicate RDC server process tree and Android dnsmasq CPU churn were later reported remediated. Their current absence requires a new device snapshot.
- **Targeted process protection:** a bounded, reversible `oom_score_adj=-100` monitor was reported active. It is not an unconditional unkillable policy and must not be broadened to system services or all apps.
- **Broccoli Core:** issue #135's source audit found no app-kill code in the inspected runtime path. PR #136 adds PR/ref-scoped CI concurrency to coalesce superseded cloud runs; GitHub Actions do not execute on the phone.
- **RDC:** currently unavailable. A stale/offline registration must not be treated as a live device connection.
- **RustDesk:** repository PR #10 is still draft. The server loopback listeners have been reported responding in the later device snapshot, but Android host registration, Accessibility Input restricted-setting approval, screen-capture consent, Kali GUI, and a second-client end-to-end session remain acceptance gates. No RustDesk private key, app config, peer ID, or credentials belong in Git.

## Next execution sequence when RDC reconnects

1. Verify the live device identity, current boot ID, root UID/domain, and active RDC process ancestry. Preserve the process that owns the current tool transport.
2. Capture `/proc/meminfo`, PSI, `/proc/<pid>/smaps_rollup` PSS, `oom_score_adj`, cgroup membership, CPU deltas, `dumpsys activity exit-info`, LMKD logs, and runit service state. Prefer PSS over summed RSS.
3. Locate and inspect the exact KSU OOM monitor source and its manual-init integration. Verify PID/start-time identity, resource gates, previous-score restoration, rate limiting, and that it never targets system_server, SystemUI, lmkd, netd, Shizuku, DISU, DNS/firewall, or active RDC.
4. Verify only one Desktop Commander process tree exists and that the runit service is stable. Do not kill the active transport.
5. Verify dnsmasq binary path/version, listener PID, CPU delta, config, upstream resolution, ad-block A/AAAA behavior, and firewall/redirect invariants.
6. Re-measure memory and PSI after the above corrections. Do not disable LMKD or force every app to `oom_score_adj=-1000`.
7. Re-run the RustDesk server manager status, verify hbbs/hbbr, firewall, loopback ports, and key permissions. Then install the checksum-pinned Kali ARM64 client only after measured headroom passes the installer guard.
8. Start one KeX/XFCE session, launch RustDesk in that session, and complete explicit Android Restricted Settings, Accessibility and screen-capture consent. Verify Android host registration and an actual second-client session.
9. Run stop/start and relaunch acceptance. Do not add a boot hook or modify baseline `~/init` until the manual flow passes.

## Evidence classification

| Item | Classification |
|---|---|
| Initial LMKD low-watermark / low-swap evidence | VERIFIED_BY_EXECUTION (prior collection) |
| Duplicate RDC process trees existed | VERIFIED_BY_EXECUTION (prior collection) |
| Later duplicate-tree termination | SOURCE_DOCUMENTED in issue #135 comment; current state NOT_PROVEN |
| dnsmasq 2.51 replaced by 2.93 and DNS tests passed | SOURCE_DOCUMENTED in issue #135 comment; current state NOT_PROVEN |
| Targeted OOM monitor running; Termux and RustDesk at -100 | SOURCE_DOCUMENTED in issue #135 comment; current state NOT_PROVEN |
| ChatGPT OOM-score application | NOT_YET_VERIFIED in issue #135 comment |
| RDC phone online in this session | UNAVAILABLE |
| RustDesk Android endpoint registered | NOT_PROVEN |
| Kali RustDesk GUI and end-to-end session | NOT_PROVEN |

## Preservation constraints

- Preserve baseline `~/init`, KernelSU/DirtyInit/DISU state, protected branches, rootfs contents, module payloads, hosts SHA-256, DNS/firewall policy and rollback manifests.
- Do not kill the only active DirtyInit relay or the RDC process currently carrying the tool connection.
- Do not reboot, restart Zygote/SystemServer, change SELinux mode, or add Termux:Boot automation as part of this follow-up.
- Never commit private keys, app configuration, RustDesk peer identifiers, tokens, or raw credential-bearing logs.
