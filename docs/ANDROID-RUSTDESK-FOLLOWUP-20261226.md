# Android RustDesk and process-supervision follow-up — 2026-12-26

**Repository:** `onnxscibroccoli/kit4initA145g`  
**Branch:** `feat/nethunter-rustdesk-local`  
**Device:** Samsung Galaxy A14 5G, SM-A146U, Android 15 / SDK 35 / ARM64  
**Status:** RustDesk server is live and local-only firewall checks pass. Android host sharing, Kali client installation, KeX/VNC, and end-to-end control are not yet accepted. The bounded OOM guard has been strengthened and is live.

## 1. Live device and root

A fresh RDC session verified:
- SM-A146U / Android 15.
- KernelSU `su -M` returns UID/GID 0 in `u:r:ksu:s0`.
- SELinux is Enforcing.
- The device has 3,688,564 kB MemTotal and 3,145,724 kB SwapTotal.
- Memory samples during the session varied; latest captured before the PRoot permission failure was approximately 906,956 kB MemAvailable and 1,178,380 kB SwapFree.
- Internal storage was approximately 96% used, with about 2.36 GB free.

No reboot, SELinux mode change, Zygote restart, or baseline `~/init` execution was performed.

## 2. LMKD and stronger bounded app protection

A fresh Android `dumpsys activity exit-info com.carriez.flutter_hbb` recorded another RustDesk Android process exit at 11:19:59 with `reason=3 (LOW_MEMORY)`. The prior monitor had reapplied `oom_score_adj=-100` to that process at 11:19:56. Therefore the previous `-100` policy was not strong enough to prevent LMKD reclaim.

The monitor was then upgraded and restarted under KSU root.

**Current monitor policy — VERIFIED_BY_EXECUTION:**

| Setting | Value |
|---|---:|
| Targets | ChatGPT, Termux, RustDesk Android |
| Target `oom_score_adj` | `-900` |
| Monitor `oom_score_adj` | `-1000` |
| Minimum MemAvailable | 393,216 kB (384 MiB) |
| Minimum SwapFree | 786,432 kB (768 MiB) |
| Maximum target RSS | 524,288 kB (512 MiB) |
| Poll interval | 2 seconds |

- Live guard PID: 4294 at the last check.
- Live status reports `APP_OOM_GUARD_ACTIVE=YES`.
- ChatGPT, Termux and RustDesk were each observed at `oom_score_adj=-900`.
- Their sampled `oom_score` values after the change were approximately 100, 78 and 85 respectively, compared with 634, 611 and 618 under the previous `-100` policy.
- The guard removes Chrome from its target set so LMKD may reclaim it if needed.
- If memory or swap drops below the configured safety gates, or a target exceeds 512 MiB RSS, the guard restores the original score for that exact process identity.
- Process state is tied to boot ID, PID starttime, UID and `comm`; stale PID reuse is not allowed to restore a score onto another process.

**Tests:** `OOM_GUARD_TESTS=PASS` on-device. The KSU services initializer fixture test also passes with the new idempotent guard-start wiring.

This is a strong, bounded priority adjustment, not an unconditional immunity guarantee. LMKD remains enabled. No target is set to `-1000`.

### Manual KSU init integration

The feature branch adds guarded startup to `scripts/ksu-services-init.sh`, after KSU UID/context, disabled-module and SELinux gates pass. It uses Termux's `nohup` and verifies `APP_OOM_GUARD_ACTIVE=YES`. No Termux:Boot root-reattach hook is introduced.

The unit fixture confirms the guard launch is wired. The full services initializer has not been run on this boot because SELinux is Enforcing and the full hosts/OverlayFS path has a separate explicit opt-in requirement.

## 3. RustDesk Server OSS

**VERIFIED_BY_EXECUTION:**
- runit reports `rustdesk-hbbs` and `rustdesk-hbbr` running.
- Local manager reports `FIREWALL_LOCAL_ONLY=PASS`.
- TCP 21116 (hbbs) and TCP 21117 (hbbr) checks pass.
- Server public/private key files are present locally.
- IPv4 and IPv6 `BROCCOLI_RD_LOCAL` chains accept loopback and drop other ingress.
- Listener inspection showed hbbs TCP 21115, 21116 and 21118, UDP 21116; hbbr TCP 21117.
- Android RustDesk config uses rendezvous `127.0.0.1:21116`, relay `127.0.0.1:21117`, and a public key matching the server.
- Kali RustDesk config contains the same public key and loopback rendezvous/relay values.

A listening socket and matching key do not prove host registration or a completed session.

## 4. Android RustDesk host

- Package: `com.carriez.flutter_hbb`.
- Installed version: 1.5.0 (versionCode 2068).
- The app was launched and its process was visible.
- No RustDesk Android Share Screen/Input service was running at inspection.
- Android's `enabled_accessibility_services` setting was empty at inspection.
- No hbbs registration/heartbeat or host ID was proven.

Required user-controlled steps:
1. Open **Share Screen** in RustDesk.
2. Start the service and accept Android's MediaProjection screen-capture prompt.
3. If Android blocks RustDesk Input as a restricted setting, allow restricted settings from App info, then enable RustDesk Input in Accessibility.
4. Read the host ID from the Share Screen page.
5. Verify registration at hbbs and complete an actual connection.

Do not write secure settings or bypass MediaProjection/Accessibility consent.

Official Android guide: https://rustdesk.com/docs/en/client/android/

## 5. Kali PRoot / KeX client

- Kali rootfs: `/data/local/tmp/kali/rootfs`.
- XFCE startup binary exists.
- RustDesk client package/binary is absent.
- TigerVNC/Xvnc server binaries/packages are absent.
- No Kali GUI/client session is currently available.

The official RustDesk 1.5.5 ARM64 .deb is cached and checksum-pinned:
- Asset: `rustdesk-1.5.5-aarch64.deb`.
- SHA-256: `3d9e5f106b7844a306f6b7041075c47510693b62b3aff3b37d69edb99e5d2520`.
- Cached size: 23,932,356 bytes.

### PRoot write-access blocker

The existing reversible directory-group helper had previously applied group 10347 and mode 0775 to the required rootfs directories. A new unprivileged `--check` nevertheless failed because the Termux process runs as `u:r:untrusted_app_27:s0` and SELinux denies access to `/data/local/tmp/kali/rootfs`, despite the POSIX group bits.

The DISU broker socket currently refuses connections (`Connection refused`). KernelSU root works.

The helper is being corrected to perform check/apply/restore operations through verified KSU `su -M` first, with DISU as fallback. The RustDesk client installer itself already launches the Kali PRoot command through KSU `su -M`, so the correct validation context is the same KSU root context, not the unprivileged Termux shell.

**Status:** helper source and fixture tests were updated; live KSU-context `--check` has not yet returned a result. The installer stopped at the permission preflight; no apt/dpkg package installation was attempted.

The client installer enforces:
- MemAvailable >= 262,144 kB (256 MiB).
- SwapFree >= 524,288 kB (512 MiB).

The last measured memory sample exceeded both thresholds, but disk usage is high (96%); inspect dependency and disk requirements before installation. Do not repeat a directory permission apply if the existing recovery manifest is present; the Python helper deliberately refuses to overwrite it.

## 6. RDC process supervision

Three Desktop Commander process trees were initially observed. After reconnect, the runit-managed tree and a separate interactive tree were both present. `get_config` reported the runit-managed server process PID 14359 at that point.

A targeted SIGTERM against the other tree caused the RDC connection to close. The subsequent reconnect showed a newly launched interactive tree alongside the runit-managed tree. The device owner had warned that the same physical device might connect through a different endpoint. Therefore do not kill either remaining tree without positively identifying its active transport and user intent.

**Classification:**
- Multiple concurrent Commander trees: VERIFIED_BY_EXECUTION.
- Runit-managed service exists: VERIFIED_BY_EXECUTION.
- Stable single-instance cleanup: NOT_PROVEN.
- The OOM guard protects ChatGPT, Termux and RustDesk; it does not replace correct RDC endpoint supervision.

## 7. External RustDesk architecture

RustDesk's official self-host documentation describes `hbbs` as the rendezvous/signaling server and `hbbr` as the relay server. Clients register/heartbeat with hbbs; hbbs coordinates direct peer connections and hbbr relays when direct connectivity fails.

Official source: https://rustdesk.com/docs/en/self-host/

The official Android guide states that screen capture requires explicit MediaProjection consent and Input Control uses an Accessibility special permission. The host receives a unique ID after the Share Screen service starts.

## 8. Acceptance gates

| Gate | Status |
|---|---|
| KernelSU root / Enforcing state | VERIFIED_BY_EXECUTION |
| Strong bounded OOM guard active | VERIFIED_BY_EXECUTION |
| ChatGPT, Termux and RustDesk at -900 | VERIFIED_BY_EXECUTION |
| OOM guard regression tests | PASS |
| KSU services init guard-start fixture | PASS |
| RustDesk hbbs/hbbr runit services | VERIFIED_BY_EXECUTION |
| Local TCP 21116/21117 | VERIFIED_BY_EXECUTION |
| Local-only IPv4/IPv6 firewall rules | VERIFIED_BY_EXECUTION |
| Android public key matches server | VERIFIED_BY_EXECUTION |
| Kali config public key matches server | VERIFIED_BY_EXECUTION |
| Android Share Screen service | NOT_PROVEN |
| Android MediaProjection consent | NOT_PROVEN |
| RustDesk Input Accessibility | NOT_PROVEN |
| Android host registered in hbbs | NOT_PROVEN |
| Kali RustDesk client installed | NOT_PROVEN |
| PRoot KSU-context write check | PENDING |
| TigerVNC/Xvnc installed | NOT_PROVEN |
| KeX/XFCE RustDesk session | NOT_PROVEN |
| End-to-end RustDesk session | NOT_PROVEN |
| RDC single-instance cleanup | NOT_PROVEN |
| Reboot persistence | NOT_TESTED |

## 9. Next execution order

1. Resolve the KSU-context PRoot permission check and prove it against the existing rootfs without overwriting the recovery manifest.
2. Inspect RustDesk .deb dependencies and available disk space; install the pinned ARM64 client only after preflight passes.
3. Install the lightest compatible TigerVNC/X11 stack, then launch one KeX/XFCE session.
4. Complete Android Share Screen, MediaProjection and Accessibility consent with the device owner.
5. Verify hbbs registration, host ID, and an actual client-to-Android session.
6. Test relay fallback, stop/start, app relaunch and server restart while confirming the local-only firewall remains active.
7. Reconcile RDC endpoints without terminating the active transport.
8. Only after manual acceptance, consider guarded `~/init` integration. No boot hook or reboot is part of this feature branch.

Never commit private keys, app config, peer IDs, peer database, passwords, tokens, or raw credential-bearing logs.
