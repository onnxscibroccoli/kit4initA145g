# Android RustDesk and process-supervision follow-up — 2026-12-26

**Repository:** `onnxscibroccoli/kit4initA145g`
**Branch:** `feat/nethunter-rustdesk-local`
**Device:** Samsung Galaxy A14 5G, SM-A146U, Android 15 / SDK 35 / ARM64
**Status (latest checkpoint 2026-12-26, fast ARM64 artifact verified):** Kali XFCE remains healthy on localhost-only TigerVNC display :1; the 30/30 XFCE/VNC soak passed. RustDesk server, main IPC, password mode, loopback rendezvous/relay, and X11 are healthy. The primary failure remains the Android kernel's SysV shmget ENOSYS in RustDesk's X11 capturer; the XCB GetImage fallback patch has now compiled successfully in fast ARM64 build #52001396327. Its 44,437,680-byte AArch64 librustdesk.so artifact has SHA-256 c1b2dfc5b1523648fc7ea159d10c2384375d208eeebe7bad24839ce7fdfe464d; manifest pins RustDesk 1.5.5 source c8fcee54fa301850cbe22190e0c2dc38ba4f67bf, XCB GetImage symbols are present, and dynamic codec SONAMEs are absent. Full independent build #52001396332 is still compiling. The target-rootfs ldd check and guarded library-only deployment are not yet run because the phone RDC endpoint has stopped responding; the stock library remains unchanged. Grok's review confirms the active-UID debug message is non-blocking; HWCODEC=N and AV1_TEST=N are already set. The host peer ID is verified locally but intentionally omitted from GitHub. Android first-frame/input/reconnect acceptance remains NOT_PROVEN; PR #10 remains draft.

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

`startxfce4`, `dbus-launch`, `dbus-run-session`, `Xvnc`, `tigervncserver` and `vncserver` are present. Thunar 4.20.11-1 is installed. The additional desktop dependencies (Adwaita/hicolor icon themes, librsvg, shared-mime data, GdkPixbuf tools, xfonts-base and desktop-base) are also installed; dpkg --audit returned no incomplete-package entries.

The existing `/root/.config/tigervnc/xstartup` launches XFCE and RustDesk. However, `vncserver -list` currently shows no active display.

### Previous VNC/XFCE failure evidence

The previous display :1 log shows:
- Xvnc started and listened on the local interface at TCP 5901.
- A local VNC connection was accepted and then closed cleanly.
- `dbus-run-session` rejected `XDG_RUNTIME_DIR=/tmp/runtime-root` because the directory was owned by UID 10347 while the guest session ran as UID 0.
- XFCE could not launch Thunar.
- Missing desktop-base wallpaper/icon/pixbuf resources generated warnings; xfdesktop later aborted in libwnck after icon-loading errors.
- The X server/session ended; no display remains active.

A custom xstartup-rustdesk is staged with a root-owned /tmp/runtime-root-rustdesk runtime directory, XFWM, panel, xterm and RustDesk startup. The earlier XDG runtime-directory ownership error is resolved. Display :1 is active on 127.0.0.1:5901 with -localhost yes; SecurityTypes None is used only on loopback and the IPv4/IPv6 firewall drops non-loopback ingress. The RustDesk GUI process is present in the display and has registered a peer with hbbs. However, XFWM/panel still emit GTK errors loading Adwaita SVG assets. libpixbufloader_svg.so and its cache entry exist and ldd -r shows no missing dependencies, but gdk-pixbuf-thumbnailer still cannot decode an SVG. Stable XFCE/window-manager behavior is therefore NOT_PROVEN. RustDesk's first launch also reported a missing Documents directory; /root/Documents has since been created, but that warning must be rechecked after a clean client restart.

Do not assume the VNC packages were installed by the last client installer: the apt run reported RustDesk already installed and made no package changes. The VNC/XFCE packages were already present in the fresh inventory.

## 6. Android RustDesk host consent and registration

- The Android app's RustDesk2.toml now has rendezvous 127.0.0.1:21116, relay 127.0.0.1:21117, and a server public key that matches the running hbbs key. The original app config was backed up before changing only the key field; owner/mode were preserved.
- key_confirmed = false remains unchanged. Do not set it true programmatically; the device owner must accept any app-level server-key confirmation in the RustDesk UI.
- dumpsys activity services com.carriez.flutter_hbb previously showed no Share Screen/Input service; Android Accessibility was empty at an earlier inspection. No Android-host registration is proven.
- The Kali desktop client has registered one peer row in the hbbs database (update_pk logged). This proves Kali peer registration, not an end-to-end connection.
- For the current direction (Android app acting as the controller to Kali), Android Share Screen/MediaProjection/Input permissions are not needed. Those consent steps are required only if Android itself is to be the hosted endpoint.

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
| Active VNC display :1 bound to localhost only | VERIFIED_BY_EXECUTION |
| RustDesk GUI process present in Kali display | VERIFIED_BY_EXECUTION |
| Minimal TWM window manager + xterm | VERIFIED_BY_EXECUTION |
| XFCE/GdkPixbuf SVG rendering | NOT_PROVEN |
| Kali client peer registration in hbbs | VERIFIED_BY_EXECUTION |
| Android app loopback endpoints and server key match | VERIFIED_BY_EXECUTION |
| Android app server-key confirmation in UI | NOT_PROVEN |
| Android app foreground/MainActivity | VERIFIED_BY_EXECUTION |
| Android-to-Kali UI connection attempt | NOT_PROVEN |
| Android Share Screen service | NOT_PROVEN |
| Android MediaProjection consent | NOT_PROVEN |
| RustDesk Input Accessibility | NOT_PROVEN |
| Android host registered in hbbs | NOT_PROVEN |
| Android-to-Kali end-to-end RustDesk session | NOT_PROVEN |
| PRoot default DNS resolver (127.0.0.1) | NOT_PROVEN |
| Rootless Termux-app PRoot execution of Kali rootfs | NOT_PROVEN |
| RDC single-instance cleanup | NOT_PROVEN |
| Reboot persistence | NOT_TESTED |

## 10. Next execution order

1. Reconcile the RustDesk LOW_MEMORY exit at 11:27:57 against guard and LMKD logs; verify whether the process was at -900 or whether the memory safety gates had restored its original priority.
2. Resolve the remaining GTK/GdkPixbuf SVG decode failure; verify XFWM/panel stability for at least 5 minutes and recheck RustDesk's Documents-directory warning.
3. Keep TigerVNC display :1 bound to localhost only; verify the RFB listener and session survive a clean stop/start.
4. Confirm the Android app's server-key prompt in the UI, then enter the locally registered Kali peer ID and complete an Android-to-Kali session. Do not store the peer ID in GitHub.
5. Test relay fallback, reconnect, and graceful client/server stop/start.
6. If Android is also intended to be a hosted endpoint, separately complete Share Screen, MediaProjection and Accessibility consent with the device owner.
7. Reconcile RDC endpoints without terminating the active transport.
8. Only after acceptance, consider guarded ~/init integration. No reboot or Termux:Boot hook is part of this feature.

Never commit private keys, app config, peer IDs, peer database, passwords, tokens, or raw credential-bearing logs.

## 11. Live continuation checkpoint — 2026-12-26 16:47 local

This checkpoint supersedes earlier statements that no VNC display or Kali GUI process was active.

### Verified in this continuation

- RDC localhost reconnected and remote command execution passed. The RDC shell itself runs as Termux UID 10347; it is not root. Privileged checks were explicitly run through KernelSU su -M.
- KernelSU-context PRoot rootfs preflight passes. No --apply operation was run, and the existing rootfs permission/restore manifest was not modified.
- RustDesk Server OSS hbbs and hbbr remain runit-supervised. TCP 21116/21117 pass. Direct KSU firewall check reports FIREWALL_LOCAL_ONLY=PASS; both IPv4 and IPv6 BROCCOLI_RD_LOCAL chains accept loopback and drop other ingress.
- The server manager's ordinary status output reports DISU root bridge unavailable. This is distinct from the direct KSU-root firewall check, which passes; do not report the DISU bridge itself as healthy.
- The desktop dependency install completed. dpkg --audit is empty, and RustDesk 1.5.5, Thunar, Adwaita/hicolor icon themes, librsvg, shared-mime data, GdkPixbuf tools, xfonts-base and desktop-base report installed.
- Android RustDesk config was backed up before setting its server-key field. The resulting key matches the server public key; the existing loopback rendezvous/relay values were preserved. key_confirmed=false remains untouched.
- Kali RustDesk config key matches the same server public key; rendezvous and relay are both loopback.
- TigerVNC display :1 is active, bound to localhost, with TCP 5901 loopback connect passing. It is configured with no VNC password only because it is localhost-only and non-loopback ingress is dropped by the verified firewall.
- Kali RustDesk GUI launched in the VNC display and registered one peer in hbbs. The server database has one peer row and hbbs logged update_pk. No peer ID, key, password, database, or raw config was added to this repository.
- The Android app still requires the device owner's UI trust confirmation and manual connection initiation. No end-to-end session has been claimed.

### Remaining blocker

The minimal XFCE startup no longer hits the earlier XDG runtime-directory ownership error, but GTK still cannot decode Adwaita SVG assets even though the SVG loader shared object and cache entry are present and ldd -r reports no missing dependencies. A direct GdkPixbuf thumbnail test also fails. The RustDesk GUI process is present, but the desktop should not be marked stable until the SVG/GTK issue and a five-minute session soak pass.

### Resource sample

At the latest check, MemAvailable was approximately 1.0 GiB, SwapFree approximately 1.1 GiB, and internal free space approximately 1.9 GiB. No reboot, SELinux mode change, or broad process cleanup was performed.

## 12. TWM fallback and Android app handoff — 2026-12-26 17:02 local

- Installed TWM 1:1.0.10-1+b4 and menu 2.1.51; dpkg --audit is clean. TWM starts without the XFWM GTK crash. Current display :1 remains localhost-only on 127.0.0.1:5901; TWM, xterm and the RustDesk GUI process are present. The stale XFCE D-Bus/session processes were terminated.
- RustDesk GUI still logs a GTK warning that the pixbuf/icon loader cannot load an icon theme. This is non-fatal for process startup, but full desktop rendering and a five-minute soak are not yet proven.
- PRoot's default DNS_SERVER remains 127.0.0.1, but no DNS listener on port 53 or 5353 was observed. Kali apt could not resolve through that default. A temporary KIT_NH_DNS_SERVER=1.1.1.1 override was used only for apt update/TWM installation; the launcher default was not changed. DNS overlay/default-on behavior remains a separate NOT_PROVEN gate.
- A rootless Termux-app PRoot attempt could not execute the Kali rootfs /usr/bin/env. A KSU-context PRoot process dropped to host UID 10347 and ran guest commands, but GdkPixbuf decoding still failed. Do not claim fully rootless NetHunter GUI execution.
- Android RustDesk package com.carriez.flutter_hbb is now foreground on MainActivity. The app config still points to 127.0.0.1:21116 and 127.0.0.1:21117; its server key matches hbbs and key_confirmed=false remains untouched.
- UI hierarchy inspection identified the remote-ID field and adjacent connect control. No ID entry or connect tap has been executed. The exact Android UI action is awaiting explicit approval through the Desktop Commander review prompt. Do not accept any server-key trust prompt on the user's behalf.
- The registered Kali peer ID is intentionally omitted from this repository. No private key, password, server key, database, or raw app config was committed.

## 13. PRoot IPC daemon and permanent-password correction — 2026-12-26 18:00 local

This checkpoint supersedes the earlier password-setup claim and the earlier statement that the Android app was foregrounded. The password was **not** set by the first helper.

### Root cause (verified)

- Kali is running inside PRoot, without a usable systemd-logind active-seat session. The RustDesk CLI `--password` command is an IPC client; the previous startup had only the ordinary GUI process and no per-user `rustdesk --server` process.
- RustDesk's root CLI therefore had no discoverable `--server` main-IPC target. The old helper did not validate the CLI acknowledgement and printed a completion message even though the password had not persisted.
- Direct config inspection confirmed `RustDesk.toml` password field was empty. The earlier "password configured" statement was incorrect and is withdrawn.
- The exact server/relay endpoints and key are correct: Kali config uses `127.0.0.1:21116` and `127.0.0.1:21117`; the Kali server key is confirmed. Android and Kali client config key values both match the local hbbs public key.

### Implemented on device

- Added `scripts/nethunter-rustdesk-xstartup.sh`. It sets `DISPLAY=:1`, `XAUTHORITY=/root/.Xauthority`, and the RustDesk library path; starts `rustdesk --server` before the GUI; waits for the kernel-visible UNIX IPC listener; then starts the GUI.
- Stale IPC cleanup is fail-closed: it only removes `/tmp/RustDesk-0/ipc` when no RustDesk process exists and `/proc/net/unix` has no matching socket entry. It never unlinks a live IPC socket.
- Added `scripts/nethunter-rustdesk-set-password.sh` and a Termux wrapper at `~/set-rustdesk-password.sh`. The helper verifies KSU root, the per-user daemon, and the IPC listener before prompting. Password input is read locally without echo, piped through KSU/PRoot stdin, and not written to a plaintext file or shell history. It requires RustDesk's exact `Done!` acknowledgement and a nonempty persisted config field before reporting PASS.
- The password briefly appears in the RustDesk CLI process arguments while the CLI executes; it is not logged or committed.
- `~/set-rustdesk-password.sh --status` passes and reports daemon RUNNING, IPC READY, password NOT configured, approval mode `password`, and verification method `use-permanent-password`.
- A synthetic stdin-forwarding test through `su -M` and the kit PRoot launcher passed. No test password was installed.

### Current observed state

| Gate | Status |
|---|---|
| RustDesk 1.5.5 client installed in Kali | VERIFIED_BY_EXECUTION |
| RustDesk `--server` process running | VERIFIED_BY_EXECUTION |
| RustDesk main IPC listener present in `/proc/net/unix` | VERIFIED_BY_EXECUTION |
| RustDesk GUI process launched on display :1 | VERIFIED_BY_EXECUTION |
| Explicit XAUTHORITY in xstartup | VERIFIED_BY_EXECUTION |
| Approval mode = password | VERIFIED_BY_EXECUTION |
| Verification method = permanent password | VERIFIED_BY_EXECUTION |
| Kali rendezvous/relay = loopback 21116/21117 | VERIFIED_BY_EXECUTION |
| Android and Kali config key match hbbs public key | VERIFIED_BY_EXECUTION |
| Android app key confirmation | NOT_PROVEN; `key_confirmed=false`, confirmed-key list empty |
| Permanent password configured | NOT_PROVEN; currently NO |
| Android app → Kali session | NOT_PROVEN |
| Five-minute desktop soak / reconnect | NOT_PROVEN |

- RustDesk Server OSS hbbs/hbbr 1.1.16 remain runit-managed. From Kali PRoot, TCP connect checks to 21115/21116/21117/21118 and UDP send to 21116 pass.
- Client logs show UDP rendezvous/NAT response from 127.0.0.1:21116. The optional API endpoint 21114 is not running; the client's TCP-proxy fallback attempt times out. Treat API fallback as NOT_PROVEN, not as proof that the base rendezvous path is broken.
- The RustDesk tray child still reports missing Ayatana AppIndicator libraries, and GTK reports icon-loader warnings. The main GUI process starts; full desktop polish and session soak remain NOT_PROVEN.
- Android app's configured server key matches hbbs, but Android `key_confirmed=false` and its confirmed-key list is empty. This is an explicit trust/consent gate. Do not write the confirmation directly into app config or bypass the UI prompt.

### Required human acceptance

1. Run `chmod 700 ~/set-rustdesk-password.sh && ~/set-rustdesk-password.sh` in Termux. Enter the desired password locally at the hidden prompt; do not send it in chat.
2. Open RustDesk Android. If the app presents the local server-key confirmation, inspect and accept it yourself.
3. Connect to the Kali peer using the already displayed peer ID and the password just set. The ID is intentionally omitted from repository artifacts.
4. Once the connection attempt is made, collect Android/Kali logs and hbbs/hbbr state to prove an authenticated session. Do not mark end-to-end complete before that evidence exists.

### Architecture reference

Grasshopper's `IMPLEMENTATION_SEED.md`, control-plane/store/executor modules, and concurrency baseline were reviewed as a reference for desired-versus-observed state, explicit transition markers, fail-closed cleanup, and evidence-backed completion. No Grasshopper code was copied and no direct runtime dependency was introduced. Broccoli Core remains the accessibility/event-bus owner; this RustDesk desktop transport remains isolated in kit4initA145g.

## 14. PRoot executable-identity blocker resolved with chroot supervisor (2026-12-26)

### Root cause

The RustDesk root CLI's Linux IPC routing compares the canonical executable path of the CLI with each running --server process. In this PRoot environment, /proc/<pid>/exe for the RustDesk guest process resolves to the PRoot launcher wrapper (prooted-*), not the guest RustDesk executable. This explains the repeatable "No --server process found for user main IPC" even though the guest daemon and IPC socket were present. RustDesk's current IPC implementation documents this process executable-path comparison; see the upstream RustDesk IPC implementation: https://github.com/rustdesk/rustdesk/blob/master/src/ipc.rs

### Corrected process architecture

- TigerVNC remains in the Kali PRoot guest; nethunter-rustdesk-xstartup.sh now starts only TWM and xterm.
- nethunter-rustdesk-chroot-supervisor.sh starts/stops/status-checks RustDesk through KernelSU and a real chroot, after binding host /proc into the Kali rootfs.
- The chroot daemon and root CLI resolve to the same /usr/share/rustdesk/rustdesk executable identity, restoring RustDesk's intended IPC selection.
- nethunter-rustdesk-set-password.sh now copies its guest-side helper into the rootfs and executes it through the same chroot path; it still reads the password from a hidden Termux prompt, checks the exact Done! acknowledgement, and verifies persisted nonempty config without printing the password.
- nethunter-rustdesk-start.sh coordinates VNC display startup and the chroot supervisor.

### Runtime evidence

- RUSTDESK_SERVER=RUNNING (chroot PID 9742 at last check).
- RUSTDESK_MAIN_IPC=READY.
- RUSTDESK_GUI=RUNNING (chroot PID 9782 at last check; tray child reports missing Ayatana AppIndicator libraries, which is not yet proven to block sessions).
- RustDesk CLI IPC reads succeeded for custom-rendezvous-server=127.0.0.1:21116, relay-server=127.0.0.1:21117, approve-mode=password, and verification-method=use-permanent-password.
- Android RustDesk reached the peer's Password required dialog, showing that the rendezvous path reached the peer. This is not authentication evidence.
- Permanent password remains unconfigured; authenticated Android-to-Kali desktop session, input, reconnect, soak, and reboot persistence remain NOT_PROVEN.

### Validation

bash -n for the new supervisor, password helper, and start wrapper; sh -n for xstartup; tests/nethunter-rustdesk-session-static.sh; tests/nethunter-rustdesk-static.sh; and git diff --check all pass locally.

### Operator commands

- Start: ~/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-start.sh start
- Status: ~/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-start.sh status
- Password: ~/set-rustdesk-password.sh (hidden local prompt; never share the password in chat)
- Stop: ~/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-start.sh stop

Keep PR #10 draft until a successful authenticated Android session and the reconnect/soak acceptance checks are recorded.


## RustDesk authentication checkpoint — 2026-12-26

**Authentication configuration: VERIFIED_BY_EXECUTION. End-to-end Android client login: NOT_YET_VERIFIED.**

After the RustDesk IPC daemon was confirmed ready, the permanent-password helper completed its configuration path. A fresh read-only status check returned `RUSTDESK_PASSWORD_CONFIGURED=YES`, `RUSTDESK_APPROVE_MODE=password`, and `RUSTDESK_VERIFICATION_METHOD=use-permanent-password`; the helper exited 0. The supervisor status independently confirmed the RustDesk server daemon and GUI running, IPC ready, KSU UID 0 verified for PRoot host operations, and TigerVNC display `:1` / RFB port `5901` running. Rendezvous and relay remain loopback-only at `127.0.0.1:21116` and `127.0.0.1:21117`.

The Android screenshots showing `Wrong password` were captured before this successful password-configuration verification. Retry the existing Android RustDesk peer connection and enter the operator-selected temporary password in the RustDesk password dialog. Do not place the password in shell history, logs, Git, or this document. A successful server-side configuration check does not prove that the Android app has authenticated; that final interactive test and remote keyboard/mouse/rendering test remain pending operator confirmation.

No RustDesk keys, rendezvous/relay settings, firewall policy, Android app data, or unrelated working-tree changes were modified by this authentication checkpoint. Existing unrelated modified scripts and generated files on `feat/nethunter-rustdesk-local` were left untouched.


## Live desktop / Android image-delivery checkpoint — 2026-12-26 13:45 EST

**Host stack: VERIFIED_BY_EXECUTION. Android live-frame delivery: USER_REPORTED_CONNECTED / NOT_PROVEN.** This section supersedes earlier stale statements in this report that the permanent password was unset or that the service was stopped.

### Current host evidence

- `~/rust-init status` exits 0 and reports `RUSTDESK_AUTHORIZED_THIS_BOOT=YES`; Termux runit reports the `rustdesk-desktop` service running.
- The supervised startup path exits 0 with `RUSTDESK_INIT=READY`.
- The chroot RustDesk daemon is running; `/tmp/RustDesk-0/ipc` is present and verified in `/proc/net/unix`.
- TigerVNC display `:1` is listening on loopback port `5901`; `xdpyinfo` succeeds against the display.
- `xwininfo -root -tree` confirms the X11 root window and live TWM/xterm desktop windows, plus RustDesk tray windows. This proves that the X server has a desktop/window tree; it does **not** prove that RustDesk has delivered a video frame to the Android controller.
- RustDesk configuration readback reports `RUSTDESK_PASSWORD_CONFIGURED=YES`, `RUSTDESK_APPROVE_MODE=password`, and `RUSTDESK_VERIFICATION_METHOD=use-permanent-password`. The password itself is intentionally excluded from logs and repository artifacts.
- Rendezvous and relay remain `127.0.0.1:21116` and `127.0.0.1:21117`; the host services and desktop ports are loopback-only.

### Android observation and remaining gate

The operator reports the Android RustDesk client displays `Connected, waiting for image...` and then hangs. Treat this as evidence that the client reached a connected/waiting state, not as proof that the first framebuffer update or authenticated interactive session completed. No Android screenshot or RustDesk client-side frame telemetry was available to this RDC session. Therefore:

| Acceptance gate | Status |
|---|---|
| Current-boot KSU authorization and runit supervision | `VERIFIED_BY_EXECUTION` |
| RustDesk daemon and main IPC | `VERIFIED_BY_EXECUTION` |
| Password-mode configuration | `VERIFIED_BY_EXECUTION` |
| TigerVNC listener and X11 display/window tree | `VERIFIED_BY_EXECUTION` |
| Android client reports connected / waiting for image | `USER_REPORTED` |
| First remote video frame rendered on Android | `NOT_PROVEN` |
| Mouse/keyboard input round-trip | `NOT_PROVEN` |
| Disconnect/reconnect | `NOT_PROVEN` |
| Five-minute soak | `NOT_PROVEN` |
| Reboot persistence | `NOT_PROVEN` |

### Regression checks

The following all passed on-device at this checkpoint: `tests/rust-init-static.sh`, `tests/nethunter-rustdesk-session-static.sh`, `tests/nethunter-rustdesk-static.sh`, `tests/nethunter-rustdesk-proot-permissions.test.py`, Bash syntax checks for the chroot supervisor, desktop start wrapper, `rust-init`, and runit service launcher, plus `git diff --check`. Both `~/rust-init status` and `scripts/nethunter-rustdesk-start.sh status` exited 0.

### Next engineering target

Investigate the capture/first-frame path without changing the working rendezvous, relay, password, or Android trust configuration. Correlate RustDesk server/GUI logs with X11 capture initialization and Android client logs; verify a framebuffer update arrives before attempting input tests. Do not disable authentication, expose listeners beyond loopback, rewrite app trust state, or mark the PR ready until Android visibly renders the desktop and the reconnect/soak checks pass.


## Confirmed first-frame failure root cause — 2026-12-26

**Root cause: VERIFIED_BY_EXECUTION. Workaround build: PROPOSED / NOT_YET_BUILT.**

The Android client message `Connected, waiting for image...` is caused by host-side screen capture initialization, not by the rendezvous, relay, password, or X11 display startup:

1. The RustDesk 1.5.5 server log records `Create capturer from scrap` followed by `Failed to create capturer` for the active display. The upstream 1.5.5 video service calls `Capturer::new(display)` for the non-Windows capture path.
2. The pinned RustDesk 1.5.5 `libs/scrap/src/x11/capturer.rs` unconditionally calls `libc::shmget(IPC_PRIVATE, size, IPC_CREAT | 0o777)` and then `shmat` before attaching the segment to XCB.
3. A direct `shmget` probe executed as UID 0 inside the Kali chroot returned `shmget=-1`, `errno=38`, `ENOSYS` (`Function not implemented`). The live RustDesk process and the root probe both report `Seccomp=0` and `Seccomp_filters=0`, ruling out a seccomp denial. SysV shared memory is unavailable to this Android kernel process context.
4. X11 itself is healthy: `xdpyinfo`, `xrandr`, and the RustDesk XCB display enumeration report the live `:1` / `VNC-0` 1280×720 display. The relevant X11 extensions are present. This isolates the failure to the RustDesk MIT-SHM capturer allocation path.
5. The Android RustDesk app was brought to the foreground and the saved peer was opened. A device screenshot reproduced the exact `Successful` / `Connected, waiting for image...` dialog over a blank canvas. The stuck attempt was canceled after capture to stop repeated retries and log growth.

### Targeted workaround added to this branch

- `patches/rustdesk-1.5.5-android-no-sysv-shm.patch` adds a fallback to the XCB core `GetImage` request when SysV `shmget` or `shmat` fails. The existing MIT-SHM fast path remains unchanged on kernels where allocation succeeds.
- The fallback copies each returned X11 scanline using the server-reported row stride, preserving pixel layout where scanline padding exists.
- `.github/workflows/rustdesk-android-no-sysv-capture.yml` pins upstream RustDesk 1.5.5 at commit `c8fcee54fa301850cbe22190e0c2dc38ba4f67bf`, generates the matching Flutter Rust bridge, and builds only the ARM64 `liblibrustdesk.so`. It does not rebuild or replace the Flutter runner, Dart assets, server keys, password, or rendezvous configuration.
- `tests/rustdesk-no-sysv-patch-static.sh` verifies the patch and build workflow declarations. A local `git apply --check` against the pinned original source files passes.

### Deployment safety gate

The first ARM64 build attempt stopped at package installation because unused GStreamer/PipeWire Wayland dependencies could not resolve `libunwind-dev`; the X11-only dependency fix removed that chain. Fast build run #2 (`51995932867`) then reached `scrap` compilation and showed that Ubuntu Jammy `libyuv-dev` does not ship `libyuv.pc`. The workflows now create the missing ARM64 pkg-config metadata using the same workaround present in upstream RustDesk build automation, and set `LIBYUV_STATIC=1` only when `libyuv.a` exists. The stock rootfs library has no libyuv entry in `ldd`; if the candidate uses dynamic libyuv, the guarded installer will block until the matching runtime library is available. Fast run #3 (`51997428235`) has passed source checkout, bridge download/normalization, patch application, ARM64 dependency installation, and the new `libyuv.pc` metadata step; Rust 1.75 installation is in progress. Full run #5 (`51995932753`) has generated its bridge and is compiling with the pre-shim workflow; full run #6 (`51997428282`) is pending with the shim correction. `scripts/install-rustdesk-no-sysv-library.sh` is staged as the guarded deployment path. It requires explicit `ALLOW_RUSTDESK_LIBRARY_REPLACE=YES`, checks the artifact SHA-256 and AArch64 ELF header, checks runtime dependencies with `ldd`, confirms the stock target and backup hashes, atomically replaces only `librustdesk.so`, restarts only the RustDesk chroot supervisor, and restores the stock backup if the server does not return healthy. The first-frame check remains a separate acceptance gate. The custom `.so` has **not** yet been built, downloaded, installed, or executed. The current installed `/usr/share/rustdesk/lib/librustdesk.so` baseline is 49,014,064 bytes, ELF64 AArch64, SHA-256 `53c70c2e9f470ac4411cf340097e861f145504d7d1f6fe2024579b7bb623dc5c`. A byte-for-byte stock backup is verified at `~/.local/share/rustdesk-backups/librustdesk.so.stock-1.5.5-20261226`; `cmp` and SHA-256 both match the installed library. The live app library remains untouched. Install only after the ARM64 build completes and its ELF machine type and SHA-256 are verified. Restart the supervised RustDesk server, then require a new log without `Failed to create capturer` and a visibly rendered first frame in the Android app. Do not alter the permanent password, trust state, hbbs/hbbr keys, or loopback-only ports during this test.

### Updated acceptance status

| Gate | Status |
|---|---|
| Host runit, RustDesk daemon/IPC, password mode, rendezvous/relay | `VERIFIED_BY_EXECUTION` |
| X11 display and window tree | `VERIFIED_BY_EXECUTION` |
| Android-kernel SysV `shmget` failure (`ENOSYS`) | `VERIFIED_BY_EXECUTION` |
| Android app waiting dialog and blank canvas reproduced by screenshot | `VERIFIED_BY_EXECUTION` |
| RustDesk 1.5.5 capture failure correlated to `scrap` | `VERIFIED_BY_EXECUTION` |
| XCB GetImage fallback patch applies to pinned 1.5.5 source | `VERIFIED_BY_EXECUTION` |
| Patched ARM64 library build | `NOT_PROVEN` |
| Patched library deployment / runtime capture | `NOT_PROVEN` |
| Android first frame, input, reconnect, soak, reboot persistence | `NOT_PROVEN` |


## Android X11 capture blocker — SysV IPC unavailable (2026-12-26)

**Current state: ROOT CAUSE VERIFIED_BY_EXECUTION; patched ARM64 library build PROPOSED; end-to-end image delivery NOT_PROVEN.**

The Android RustDesk app now reaches Connected, waiting for image... after a fresh peer retry. The rendezvous/relay configuration is correct: Android app and Kali RustDesk2.toml both point to 127.0.0.1:21116 / 127.0.0.1:21117, and their configured public-key fingerprints match the local hbbs public key. The BROCCOLI_RD_LOCAL firewall chain accepts loopback and drops non-loopback traffic. The earlier one-off rendezvous error occurred during the service restart; a subsequent fresh peer attempt connected.

The remaining failure is the Linux screen-capture backend, not authentication, relay, or hardware codec selection:

- RustDesk server log repeatedly reports Failed to create capturer while starting monitor0 video service.
- Direct SysV IPC probe from the same KSU/chroot execution context: shmget(IPC_PRIVATE, 3686400, IPC_CREAT|0777) returns ENOSYS (Function not implemented). The Android kernel does not provide the SysV shared-memory syscall required by RustDesk 1.5.5's X11 scrap capturer.
- The X server itself is healthy: xdpyinfo succeeds, MIT-SHM extension is advertised, X11 windows are present, and xwd -root successfully captured the 1280×720 root window.
- A separate direct XCB core xcb_get_image probe succeeded without SysV IPC and returned 3,686,400 bytes of nonzero framebuffer data. This proves a non-SysV X11 capture path is available.
- Hardware codec and AV1 testing are disabled in RustDesk2.toml (enable-hwcodec=N, av1-test=N); RustDesk selected VP8. The capturer fails before video encoding, so changing codecs alone cannot fix the blank session.

### Targeted compatibility patch

The committed compatibility patch is patches/rustdesk-1.5.5-android-no-sysv-shm.patch. It adds an XCB core GetImage fallback when shmget/shmat are unavailable, including per-row stride handling, while preserving the existing MIT-SHM fast path on normal Linux hosts. The exact upstream RustDesk 1.5.5 source commit c8fcee54fa301850cbe22190e0c2dc38ba4f67bf is pinned in .github/workflows/rustdesk-android-no-sysv-capture.yml.

The workflow uses a bridge-generation job followed by a native ARM64 build job. It rebuilds only librustdesk.so, leaving the installed Flutter runner and Dart bridge unchanged. Static assertions are in tests/rustdesk-no-sysv-patch-static.sh. GitHub Actions run 51994781660 is currently pending; build success, artifact download, and runtime deployment are not yet verified. The existing installed librustdesk.so remains untouched.

### Separate findings

- The earlier desktop-offline/restart loop was caused by a supervisor health-check false negative: the tray process was excluded from GUI detection, so the supervisor repeatedly reconciled the desktop and killed/recreated VNC display :1. The process matcher now counts the RustDesk --tray process; rust-init status reports server, IPC, GUI, X11 display, VNC, and local ports ready.
- The previous five-minute soak harness used unprivileged ps, which cannot enumerate the KSU-owned processes. That run is INVALID_TEST_HARNESS, not evidence of an OOM kill. tests/nethunter-rustdesk-soak.py now queries process IDs through su -M; a corrected soak is running separately.
- /dev/fuse is present on the Android host but is not accessible from the Kali chroot under the current SELinux label while SELinux is Enforcing. This is a separate clipboard/file-transfer limitation, not the screen-capture root cause. No global SELinux mode change was made, and no inaccessible device node is reported as ready.

### Remaining acceptance

- GitHub Actions patch test and ARM64 library build: NOT_PROVEN.
- Atomic deployment with stock-library backup and ldd/symbol verification: NOT_PROVEN.
- Android desktop image, mouse, keyboard, reconnect, and post-reboot ~/rust-init acceptance: NOT_PROVEN.


## Kali XFCE desktop restoration — 2026-12-26

The active TigerVNC xstartup was found to start only TWM + xterm, not XFCE. Supporting packages were restored (12 new packages, 17.0 MB): xfce4-appfinder, Tango icon theme, GTK2 pixbuf engine, Thunar volume/archive plugins, libxfce4ui utilities, MATE PolicyKit, and dependencies. The startup now creates a D-Bus-backed XFCE session, selects Adwaita GTK/icon theme, and sets a known-present wallpaper. On-device X11 window-tree verification now shows xfce4-session, xfwm4, xfce4-panel, xfdesktop, Thunar, xfsettingsd, and RustDesk tray on the 1280x720 :1 display. RustDesk server/IPC/password mode and localhost-only VNC/rendezvous/relay remain healthy.

This resolves the missing/incomplete desktop-session layer; it does not resolve the separate RustDesk capture failure. The Android-kernel SysV shmget ENOSYS defect remains the first-frame blocker. Fast ARM64 build run [#51995932867](https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51995932867) failed because Ubuntu 22.04 libyuv-dev ships no pkg-config metadata. Both fast and full workflows now create an ARM64 libyuv.pc and export PKG_CONFIG_PATH, following the packaging workaround documented by upstream RustDesk CI. New Actions build and Android first-frame acceptance remain NOT_PROVEN. See [the dedicated restoration report](KALI-XFCE-RUSTDESK-DESKTOP-20261226.md).


## Live desktop soak and Grok build correction — 2026-12-26 14:57 EST

### Current device state

The active Termux runit desktop service and RustDesk chroot host are healthy:

- RUSTDESK_SERVER=RUNNING
- RUSTDESK_MAIN_IPC=READY
- RUSTDESK_APPINDICATOR=READY
- RUSTDESK_DISPLAY=READY
- RUSTDESK_GUI=RUNNING
- RUSTDESK_VNC=READY port=5901 X11=READY proot_count=1
- Local-only TCP ports 5901, 21116 and 21117 remain reachable.
- Exactly one VNC PRoot launcher is present. XFCE, xfwm4, panel, desktop manager, settings daemon, Thunar and D-Bus retained stable PIDs during the soak.

### Corrected desktop soak

tests/nethunter-rustdesk-soak.py completed 30/30 samples over five minutes:

RUSTDESK_XFCE_SOAK_SAMPLES=30
RUSTDESK_XFCE_SOAK_FAILURES=0
RUSTDESK_XFCE_SOAK_RESULT=PASS
RUSTDESK_XFCE_SOAK_END=2026-12-26T14:57:28-05:00

Three sampled XWD root-window captures each produced 3,689,579 bytes. This proves the XFCE desktop is drawing and that the VNC/X11 service remained stable; it is not a RustDesk video-session soak and does not prove a frame was transmitted to the Android client.


### Additional XFCE and lifecycle verification

The live panel configuration had a dangling plugin ID 6 without a corresponding plugin definition. The managed xstartup removes that stale reference; the “Plugin loading failure” dialog is absent. The GdkPixbuf loader cache, MIME database, and GTK icon caches are regenerated at startup; an SVG thumbnail smoke test passes and Adwaita is selected for GTK and icon themes. The rootfs default session did not launch its core clients, so the xstartup explicitly starts xfwm4, xfsettingsd, xfce4-panel, xfdesktop, and Thunar inside the private D-Bus session. A separate xfce4-terminal smoke window rendered on display :1.

A fresh actual-XFCE XWD capture measured 1280x720 at depth 24: 3,689,579 total bytes, 3,689,472 pixel bytes, and 2,747,795 nonzero pixel bytes across 256 byte values. The earlier 504,215-nonzero-byte capture was from the TWM fallback and is superseded.

Controlled runit lifecycle verification passed: `sv down` reached `down:`, VNC port 5901 refused connections, the VNC PRoot count reached zero, and XFCE session processes exited. `sv up` restored the VNC display, XFCE components, RustDesk server, main IPC, GUI/tray, and loopback ports with exactly one VNC PRoot launcher.

### Transport versus capture diagnosis

The existing Android Connected, waiting for image state and matching Android/Kali rendezvous, relay and public-key fingerprints show the local rendezvous/relay path is not the first-frame failure. The root cause remains host-side X11 capture initialization: RustDesk 1.5.5 scrap calls SysV shmget/shmat, while the same KSU/chroot execution context returns shmget=-1, errno=38, ENOSYS. X11 display enumeration and XWD framebuffer capture work. The stock librustdesk.so remains installed with SHA-256 53c70c2e9f470ac4411cf340097e861f145504d7d1f6fe2024579b7bb623dc5c.

### Grok Bot CI correction

Grok Bot commit 8cb3fda6fdd089d3ed77ad974695896324ff7c60 fixed:
- Fast build's missing vpx.pc and accidental dynamic codec linkage by staging PIC static libyuv/libvpx/libaom/libopus archives under /opt/rustdesk-static-codecs.
- Full build's ARM64 codec metadata step being placed in the x86_64 bridge-generation job rather than build-arm64.

Fast run 51999396288 and full run 51999396334 have passed source checkout, capture patch application, dependency/codec setup and Rust installation; native ARM64 compilation is still in progress. Static validation run 51999401274 passed. The custom library has not been built, downloaded, installed or executed at this checkpoint.

### Updated acceptance

| Gate | Status |
|---|---|
| Local-only rendezvous/relay and peer handshake | VERIFIED_BY_EXECUTION |
| RustDesk daemon/IPC/password mode | VERIFIED_BY_EXECUTION |
| XFCE/VNC desktop and framebuffer | VERIFIED_BY_EXECUTION |
| Five-minute desktop soak | VERIFIED_BY_EXECUTION |
| SysV shmget ENOSYS capture root cause | VERIFIED_BY_EXECUTION |
| Patched ARM64 library build | NOT_PROVEN |
| Guarded library deployment and native capture | NOT_PROVEN |
| Android first frame | NOT_PROVEN |
| Mouse/keyboard, reconnect, RustDesk video soak, reboot persistence | NOT_PROVEN |

Next: complete CI, inspect artifact checksum, AArch64 ELF, DT_NEEDED and XCB GetImage linkage, then use the existing guarded library-only installer and stock rollback. Keep PR #10 draft until the Android app visibly renders the Kali desktop. Do not change transport, password, peer trust, server keys, firewall exposure or SELinux mode to work around the capture defect.


## Second-stage native-build diagnosis — 2026-12-26

### Why the codec-corrected build still failed

Both first native ARM64 builds failed at Rust compilation, not at transport, X11, or codec linking. The workflow removed the scrap dependency's wayland feature to avoid GStreamer/PipeWire build dependencies. In RustDesk 1.5.5 this is not a valid compile-time optimization: multiple Linux modules unconditionally reference scrap::wayland, even when the active runtime display is X11. The compiler reported 28 E0433/E0432 errors including unresolved scrap::wayland and scrap::set_map_err.

The feature is restored in the corrected workflow. The ARM64 job now installs libgstreamer1.0-dev, libgstreamer-plugins-base1.0-dev, libdbus-1-dev, libwayland-dev, libxkbcommon-dev and libunwind-dev, then verifies pkg-config metadata before Cargo. The artifact step also runs ldd and rejects unresolved dependencies. On-device ldd of the untouched stock library confirms the Kali rootfs already contains GStreamer, gstapp, gstvideo, gstallocators, DBus and Wayland runtime libraries.

### Runner correction

The Jammy ARM64 runner reproduced the libunwind-dev dependency conflict seen in other GitHub-hosted Ubuntu 22.04 runner reports. The native build jobs now use ubuntu-24.04-arm and explicitly install libunwind-dev. The x86_64 bridge-generation job remains on ubuntu-22.04 because it does not build the Linux capture library. Related runner issue: https://github.com/openframeworks/openFrameworks/issues/8543.

### Current gate

- First fast native build #51999396288: FAILED — 28 Wayland feature-gating compile errors.
- First full native build #51999396334: FAILED — same compile-time feature-gating errors.
- Static validation #51999401274: success.
- Follow-up static validation #52000941715: success.
- Corrected workflows pushed in commit 0332ee5; fresh fast/full native Actions runs pending.
- Installed library: still stock SHA-256 53c70c2e9f470ac4411cf340097e861f145504d7d1f6fe2024579b7bb623dc5c.

The Android app's Connected, waiting for image state remains a capture failure after peer connection. Do not change rendezvous/relay, password, peer trust, server keys, firewall policy or SELinux mode. Next gate is a successful corrected ARM64 build, artifact inspection, guarded library-only deployment, and a visible Android first frame.
