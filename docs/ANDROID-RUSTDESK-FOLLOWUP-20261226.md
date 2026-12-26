# Android RustDesk and process-supervision follow-up — 2026-12-26

**Repository:** `onnxscibroccoli/kit4initA145g`  
**Branch:** `feat/nethunter-rustdesk-local`  
**Device:** Samsung Galaxy A14 5G, SM-A146U, Android 15 / SDK 35 / ARM64  
**RDC device ID:** intentionally omitted from durable documentation  
**Status:** RustDesk server is live and loopback checks pass. Android host sharing and Kali client are not yet accepted. RDC duplicate cleanup caused a disconnect and remains unverified.

## 1. Current live device facts

A fresh RDC session verified:
- `getprop ro.product.model` → SM-A146U; Android release 15.
- KernelSU command returned UID/GID 0 and SELinux context `u:r:ksu:s0`.
- SELinux was Enforcing.
- KernelSU OOM monitor PID 7403 existed and returned its status successfully.
- The device has 3,688,564 kB MemTotal and 3,145,724 kB SwapTotal.
- Samples during the session:
  - MemAvailable: 523,300 → 964,232 → 869,240 kB.
  - SwapFree: 691,624 → 1,189,956 → 1,248,340 kB.
- Internal storage was approximately 96% used, with about 2.4 GB free.

These are time-stamped samples, not a claim that memory pressure has permanently resolved.

## 2. OOM guard

The active monitor reported:
- PID 7403.
- Targets: ChatGPT, Termux, RustDesk Android, Chrome.
- Minimum MemAvailable: 196,608 kB.
- Minimum SwapFree: 524,288 kB.
- Maximum target RSS: 524,288 kB.
- Target score: `oom_score_adj=-100`.
- Five-second scan interval.

Termux was verified at `oom_score_adj=-100`; Chrome was also observed at -100 in one scan. The ChatGPT process's score was not independently verified in this session. RustDesk Android was not shown as protected in the initial target scan because it had not yet been launched. The monitor is bounded and reversible; it does not make processes unkillable and does not disable LMKD.

The hardened guard source and tests were being developed on a separate local worktree. Do not assume it has been merged into the baseline init or made reboot-persistent.

## 3. RustDesk Server OSS

**VERIFIED_BY_EXECUTION during the live session:**
- runit reports `rustdesk-hbbs` and `rustdesk-hbbr` running.
- Manager status: `FIREWALL_LOCAL_ONLY=PASS`.
- TCP 21116 (hbbs) and TCP 21117 (hbbr) checks pass.
- Server public and private key files are present locally.
- The manager's IPv4 and IPv6 `BROCCOLI_RD_LOCAL` chains contain loopback ACCEPT followed by DROP for other ingress.
- Listener inspection showed hbbs TCP 21115, 21116 and 21118, UDP 21116; hbbr TCP 21117.
- Android RustDesk config's public key matched the server public key.
- Kali RustDesk config's public key also matched the server public key.
- Android and Kali ID/rendezvous setting was `127.0.0.1:21116`; relay was `127.0.0.1:21117`.

A listening socket and matching key are not proof of Android registration or a completed session.

## 4. Android RustDesk host

- Package: `com.carriez.flutter_hbb`.
- Installed version: 1.5.0 (versionCode 2068).
- App was launched into its main activity and its process appeared.
- No RustDesk Android Share Screen/Input foreground service was running at inspection.
- `enabled_accessibility_services` was empty.
- No Android host registration/heartbeat was proven from hbbs.

The Android app requires explicit user interaction:
1. Open **Share Screen**.
2. Start the service and accept Android's MediaProjection screen-capture prompt.
3. If Android blocks RustDesk Input as a restricted setting, allow restricted settings from App info, then enable RustDesk Input in Accessibility.
4. Read the device's RustDesk ID from the Share Screen page.
5. Verify hbbs registration and then complete a client session.

Do not write secure settings or bypass MediaProjection/Accessibility consent programmatically.

Official Android guide: https://rustdesk.com/docs/en/client/android/

## 5. Kali PRoot / KeX client

Read-only root inspection found:
- Existing Kali rootfs: `/data/local/tmp/kali/rootfs`.
- XFCE startup binary exists.
- RustDesk client package/binary is absent.
- VNC server/Xvnc binary is absent.
- Thus no runnable Kali RustDesk desktop client currently exists.

The official RustDesk 1.5.5 ARM64 .deb remains pinned in the feature installer:
- SHA-256: `3d9e5f106b7844a306f6b7041075c47510693b62b3aff3b37d69edb99e5d2520`.

The installer gate requires at least 768 MiB MemAvailable and 1.25 GiB SwapFree. At the latest pre-disconnect sample, RAM passed but swap was approximately 1,248,340 kB, slightly below the configured 1,280,000 kB threshold. The install was not run. Re-measure immediately before installation. Storage was nearly full; inspect package dependency/disk requirements before apt/dpkg writes.

## 6. RDC duplicate-process finding

The fresh session showed three Desktop Commander trees initially: one runit-managed tree and two manually launched trees. After the device reconnected, two trees remained. `get_config` reported processInfo PID 14359 for the runit-managed instance.

A SIGTERM was attempted against the separately launched tree while preserving the reported runit-managed PID. The RDC connection closed during that call. Subsequent inventory showed the device offline. On a later reconnect, the runit-managed tree and a newly launched unsupervised tree were both visible. Therefore the attempt did not establish a stable single-instance state.

**Current classification:**
- Multiple concurrent RDC trees existed: VERIFIED_BY_EXECUTION.
- Runit-managed process identity returned by `get_config`: VERIFIED_BY_EXECUTION at that point in time.
- Removal of all duplicate trees: NOT_PROVEN.
- A stable one-instance lifecycle after reconnect: NOT_PROVEN.

Do not kill a Commander process solely from a stale PID. Before cleanup:
1. Read `get_config` and record its process PID.
2. Capture each tree's PID, PPID, PGID, SID, start time, and established sockets.
3. Correlate the active transport's PID with `get_config`.
4. Preserve that active process and the canonical runit-managed service.
5. Terminate only a positively identified unsupervised duplicate.
6. Verify a harmless read-only round trip, device online status, runit state, and exactly one intended server tree after reconnect.

Official Desktop Commander Android setup says the remote agent works only while its Termux command is running; keep Termux open, acquire the Termux notification wakelock, and disable battery optimization for Termux. Android support is described as experimental:
https://desktopcommander.app/help/devices/connect-android-phone

## 7. External RustDesk architecture research

RustDesk's official self-host documentation describes:
- `hbbs` as rendezvous/signaling (TCP/UDP 21116; TCP 21115; optional WebSocket 21118).
- `hbbr` as relay (TCP 21117; optional WebSocket 21119).
- Clients register/heartbeat with hbbs; hbbs coordinates direct peer connections and hbbr relays when direct connectivity fails.

Official source: https://rustdesk.com/docs/en/self-host/

The official Android guide states that screen capture permission is requested on each start, and that Input Control is an Accessibility special permission. After the host service starts, the app obtains a unique ID and password. This supports the explicit-consent acceptance sequence above.

## 8. Acceptance gates — not complete

| Gate | Status |
|---|---|
| KernelSU root / Enforcing state | VERIFIED_BY_EXECUTION |
| OOM guard process exists | VERIFIED_BY_EXECUTION |
| Termux priority at -100 | VERIFIED_BY_EXECUTION |
| RustDesk hbbs/hbbr runit services | VERIFIED_BY_EXECUTION |
| Local TCP 21116/21117 | VERIFIED_BY_EXECUTION |
| Local-only IPv4/IPv6 firewall rules | VERIFIED_BY_EXECUTION |
| Android public key matches server | VERIFIED_BY_EXECUTION |
| Kali config public key matches server | VERIFIED_BY_EXECUTION |
| Android host Share Screen service | NOT_PROVEN |
| Android MediaProjection consent | NOT_PROVEN |
| RustDesk Input Accessibility | NOT_PROVEN |
| Android host registered in hbbs | NOT_PROVEN |
| Kali RustDesk client installed | NOT_PROVEN |
| Kali VNC/KeX desktop session | NOT_PROVEN |
| End-to-end RustDesk session | NOT_PROVEN |
| Duplicate RDC cleanup / one-instance stability | NOT_PROVEN |
| Reboot persistence | NOT_TESTED |

## 9. Next execution order

1. Reconnect RDC and verify current process trees; preserve the active transport.
2. Confirm the Android RustDesk app is foregrounded and complete user-controlled Share Screen, MediaProjection, Restricted Settings and Accessibility steps.
3. Verify hbbs registration and obtain the Android host ID.
4. Capture a fresh memory, swap, PSI, PSS, CPU and disk snapshot.
5. Verify Kali PRoot writable directories and the existing restore manifest; do not repeat the permission mutation if already applied.
6. Check the pinned .deb cache and dependency sizes. Install RustDesk and the lightest compatible VNC/X11 stack only after both memory gates and disk checks pass.
7. Start one supervised KeX/XFCE session and launch RustDesk from that same display environment.
8. Test Android host registration, connection, screen capture, input, relay fallback, stop/start and app relaunch.
9. Only after manual acceptance, design any guarded integration with `~/init`. Do not add a boot hook in this feature branch yet.

Never commit private keys, app config, peer IDs, peer database, passwords, tokens, or raw credential-bearing logs.
