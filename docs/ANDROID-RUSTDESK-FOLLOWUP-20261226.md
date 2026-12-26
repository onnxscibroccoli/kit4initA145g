# Android RustDesk and process-supervision follow-up — 2026-12-26

**Repository:** `onnxscibroccoli/kit4initA145g`  
**Branch:** `feat/nethunter-rustdesk-local`  
**Device:** Samsung Galaxy A14 5G, SM-A146U, Android 15 / SDK 35 / ARM64  
**Status:** RustDesk Server OSS is running, local-only firewall passes, the Kali RustDesk 1.5.5 client is installed, and the XFCE/TigerVNC stack is installed. The VNC desktop currently has no active display because the previous XFCE startup crashed. Android host sharing/consent and end-to-end RustDesk remain unaccepted.

## 1. Live device and root

A fresh RDC session verified:
- SM-A146U / Android 15.
- KernelSU `su -M` returns UID/GID 0 in `u:r:ksu:s0`.
- SELinux is Enforcing.
- Device totals: 3,688,564 kB RAM and 3,145,724 kB swap.
- Latest memory samples during the session varied; before Kali package inspection, MemAvailable was about 905,460 kB and SwapFree about 1,176,344 kB.
- Internal storage was about 96% used, with roughly 2.36 GB free.

No reboot, SELinux mode change, Zygote restart, or baseline `~/init` execution was performed.

## 2. LMKD and bounded app protection

Android `dumpsys activity exit-info com.carriez.flutter_hbb` showed repeated `LOW_MEMORY` exits, including:
- 11:19:59 — PID 24679, RSS 80 MB.
- 11:27:57 — PID 32499, RSS 97 MB.

The 11:19:59 exit occurred after the old monitor had reapplied `oom_score_adj=-100`; that policy was insufficient. The later 11:27:57 exit occurred after the stronger guard was installed, but the exact per-PID priority/resource-gate state at the instant of that kill is still being reconciled from the guard and LMKD logs. Do not claim that the stronger guard has eliminated all LMKD kills.

### Current runit-supervised guard — VERIFIED_BY_EXECUTION

| Setting | Value |
|---|---:|
| Targets | ChatGPT, Termux, RustDesk Android |
| Target `oom_score_adj` | `-900` |
| Monitor `oom_score_adj` | `-1000` |
| Minimum MemAvailable | 393,216 kB (384 MiB) |
| Minimum SwapFree | 786,432 kB (768 MiB) |
| Maximum target RSS | 524,288 kB (512 MiB) |
| Poll interval | 2 seconds |

- Runit service: `broccoli-app-oom-guard`.
- Last verified guard PID: 16446.
- Status reports `APP_OOM_GUARD_ACTIVE=YES`.
- ChatGPT, Termux and RustDesk were each observed at `oom_score_adj=-900`.
- Sampled `oom_score` values after the change fell below 110, versus roughly 600+ under the old `-100` policy.
- Chrome is no longer in the target list.
- When resource gates fail or a target exceeds 512 MiB RSS, the guard restores the original score for that exact process identity. State is tied to boot ID, PID starttime, UID and process comm.

**Tests:** `OOM_GUARD_TESTS=PASS`; `KSU_SERVICES_INIT_TEST_PASS` passes with runit supervision and boot authorization.

### Manual-init authorization

The runit service checks a current-boot authorization marker before invoking KernelSU. After reboot the marker is stale, so the service waits without root. Manual KSU services initialization authorizes the current boot. No Termux:Boot root-reattach hook is installed.

The KSU services initializer starts this guard service after the KSU UID/context and disabled-module gates, before the full hosts/OverlayFS SELinux-mode gate. The full services initializer was not run on this Enforcing boot.

## 3. RustDesk Server OSS

**VERIFIED_BY_EXECUTION:**
- runit reports `rustdesk-hbbs` and `rustdesk-hbbr` running.
- Local manager reports `FIREWALL_LOCAL_ONLY=PASS`.
- TCP 21116 (hbbs) and TCP 21117 (hbbr) checks pass.
- Server key files are present.
- IPv4 and IPv6 `BROCCOLI_RD_LOCAL` chains accept loopback and drop other ingress.
- Listener inspection showed hbbs TCP 21115, 21116 and 21118, UDP 21116; hbbr TCP 21117.

## 4. RustDesk clients and server configuration

- Android package: `com.carriez.flutter_hbb`, version 1.5.0 (versionCode 2068).
- Kali package: `rustdesk` version 1.5.5, ARM64.
- PRoot launch reports `rustdesk --version` → `1.5.5`.
- The pinned .deb SHA-256 is `3d9e5f106b7844a306f6b7041075c47510693b62b3aff3b37d69edb99e5d2520`; checksum verification passes.
- Android and Kali RustDesk config public keys both match the running server public key.
- Both clients use rendezvous `127.0.0.1:21116` and relay `127.0.0.1:21117`.
- Kali config is stored at `/root/.config/rustdesk/RustDesk2.toml`; do not publish its contents.
- Running the binary through the configured PRoot environment succeeds. A direct `chroot /usr/bin/rustdesk` without the package's plugin library path failed to find `libdesktop_drop_plugin.so`; setting `LD_LIBRARY_PATH=/usr/share/rustdesk/lib` resolves the version check.

## 5. Kali PRoot, XFCE and TigerVNC

Fresh package inventory confirms these packages are installed:
- `rustdesk 1.5.5`
- `tigervnc-standalone-server 1.16.2+dfsg-1`
- `tigervnc-common 1.16.2+dfsg-1`
- `tigervnc-tools 1.16.2+dfsg-1`
- `dbus-x11 1.16.4-1`
- `xfce4-session 4.20.4-1`
- `xfce4-panel 4.20.8-2`
- `xfwm4 4.20.0-1+b1`

`startxfce4`, `dbus-launch`, `dbus-run-session`, `Xvnc`, `tigervncserver` and `vncserver` are present. Thunar is absent.

The existing `/root/.config/tigervnc/xstartup` launches XFCE and RustDesk. However, `vncserver -list` currently shows no active display.

### Previous VNC/XFCE failure evidence

The previous display :1 log shows:
- Xvnc started and listened on the local interface at TCP 5901.
- A local VNC connection was accepted and then closed cleanly.
- `dbus-run-session` rejected `XDG_RUNTIME_DIR=/tmp/runtime-root` because the directory was owned by UID 10347 while the guest session ran as UID 0.
- XFCE could not launch Thunar.
- Missing desktop-base wallpaper/icon/pixbuf resources generated warnings; xfdesktop later aborted in libwnck after icon-loading errors.
- The X server/session ended; no display remains active.

The xstartup needs a root-owned runtime directory, a valid minimal icon/pixbuf theme and a file-manager fallback (or disable xfdesktop file-manager integration). RustDesk should be launched with `LD_LIBRARY_PATH=/usr/share/rustdesk/lib`.

Do not assume the VNC packages were installed by the last client installer: the apt run reported RustDesk already installed and made no package changes. The VNC/XFCE packages were already present in the fresh inventory.

## 6. Android RustDesk host consent and registration

- The Android app process was present during the latest inspection.
- `dumpsys activity services com.carriez.flutter_hbb` showed no Share Screen/Input service.
- Android's enabled Accessibility service list was empty at an earlier inspection.
- No host registration/heartbeat or host ID was proven.

Required device-owner actions:
1. Open **Share Screen** in RustDesk.
2. Start the service and accept Android's MediaProjection screen-capture prompt.
3. If Android blocks RustDesk Input as a restricted setting, allow restricted settings from App info, then enable RustDesk Input in Accessibility.
4. Read the host ID from the Share Screen page.
5. Verify registration at hbbs and complete an actual connection.

Do not write secure settings or bypass MediaProjection/Accessibility consent.

Official Android guide: https://rustdesk.com/docs/en/client/android/

## 7. PRoot permission and installer corrections

The rootfs directory group/mode helper had been applied earlier, but unprivileged Termux checks failed because SELinux denies `u:r:untrusted_app_27:s0` access to `/data/local/tmp/kali/rootfs`. The installer now validates required rootfs directories in the same KSU `su -M` context used by the PRoot command.

The client installer also:
- Handles a missing `/usr/bin/ischroot` by creating a temporary shim and removes it on exit, or backs up/restores an existing original.
- Checks active apt/dpkg processes and removes stale lock files only through KSU root.
- Supports a one-run `KIT_NH_DNS_SERVER=1.1.1.1` override for package installation. This does not change persistent DNS or the rootfs's stored resolver file.

Live KSU-context PRoot write check passes. The pinned RustDesk package install path completes and reports version 1.5.5. No raw keys or config files are published.

## 8. RDC process supervision

Multiple Desktop Commander process trees were observed. A runit-managed service and a separate interactive tree have both appeared. The device owner indicated that different endpoints may connect to the same physical device. A targeted SIGTERM against a separately launched tree caused RDC to disconnect; do not kill either remaining tree without positively identifying the active transport and user intent.

- Multiple Commander trees: VERIFIED_BY_EXECUTION.
- Runit-managed service exists: VERIFIED_BY_EXECUTION.
- Stable one-instance cleanup: NOT_PROVEN.
- Keep the user's distinct endpoints intact until ownership is confirmed.

## 9. Acceptance gates

| Gate | Status |
|---|---|
| KernelSU root / Enforcing state | VERIFIED_BY_EXECUTION |
| Runit-supervised bounded OOM guard | VERIFIED_BY_EXECUTION |
| ChatGPT, Termux, RustDesk at -900 | VERIFIED_BY_EXECUTION |
| No repeat RustDesk LOW_MEMORY exit after stronger guard | NOT_PROVEN |
| OOM guard and KSU-init fixture tests | PASS |
| RustDesk hbbs/hbbr runit services | VERIFIED_BY_EXECUTION |
| Local TCP 21116/21117 | VERIFIED_BY_EXECUTION |
| Local-only IPv4/IPv6 firewall | VERIFIED_BY_EXECUTION |
| Android and Kali public keys match server | VERIFIED_BY_EXECUTION |
| Kali RustDesk 1.5.5 installed | VERIFIED_BY_EXECUTION |
| TigerVNC/XFCE packages installed | VERIFIED_BY_EXECUTION |
| Active VNC display / stable XFCE | NOT_PROVEN |
| RustDesk GUI running in Kali display | NOT_PROVEN |
| Android Share Screen service | NOT_PROVEN |
| Android MediaProjection consent | NOT_PROVEN |
| RustDesk Input Accessibility | NOT_PROVEN |
| Android host registered in hbbs | NOT_PROVEN |
| End-to-end RustDesk session | NOT_PROVEN |
| RDC single-instance cleanup | NOT_PROVEN |
| Reboot persistence | NOT_TESTED |

## 10. Next execution order

1. Reconcile the RustDesk LOW_MEMORY exit at 11:27:57 against guard and LMKD logs; verify whether the process was at -900 or whether the memory safety gates had restored its original priority.
2. Repair XFCE runtime directory ownership and minimal icon/pixbuf resources; add a safe Thunar fallback or disable missing desktop file-manager integration.
3. Start TigerVNC on display :1 bound to localhost only; verify port 5901 is loopback-only and XFCE remains stable for at least 5 minutes.
4. Ensure RustDesk launches with `LD_LIBRARY_PATH=/usr/share/rustdesk/lib` and reads the existing loopback server config.
5. Complete Android Share Screen, MediaProjection and Accessibility consent with the device owner.
6. Verify hbbs registration, host ID, and an actual Kali-to-Android session; test relay fallback and stop/start.
7. Reconcile RDC endpoints without terminating the active transport.
8. Only after acceptance, consider guarded `~/init` integration. No reboot or Termux:Boot hook is part of this feature.

Never commit private keys, app config, peer IDs, peer database, passwords, tokens, or raw credential-bearing logs.
