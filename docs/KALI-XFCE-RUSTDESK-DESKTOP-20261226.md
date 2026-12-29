# Kali XFCE and RustDesk desktop restoration — 2026-12-26

## Executive status

- Kali XFCE desktop and core applications: `VERIFIED_BY_EXECUTION`.
- GdkPixbuf SVG loader, Adwaita theme, and clean XFCE panel: `VERIFIED_BY_EXECUTION`.
- Single-instance VNC PRoot supervision and clean stop/start: `VERIFIED_BY_EXECUTION`.
- Five-minute XFCE/VNC and host-process soak: `VERIFIED_BY_EXECUTION` (30/30 samples, zero failures).
- RustDesk server, main IPC, password mode, loopback rendezvous/relay, and VNC listener: `VERIFIED_BY_EXECUTION`.
- RustDesk Android first video frame: `NOT_PROVEN`.
- Patched RustDesk ARM64 library build and deployment: `NOT_PROVEN`.

The Kali GUI is now running and stable on VNC display :1. The Android app's reported waiting-for-image symptom remains a separate RustDesk capture-backend defect; it is not evidence that XFCE failed to start. This checkpoint supersedes the earlier TWM-only and 504,215-byte framebuffer notes below.

## Root-cause split

### 1. The configured desktop startup was not starting XFCE

The active source of truth is `scripts/nethunter-rustdesk-xstartup.sh`, copied by `scripts/nethunter-rustdesk-start.sh` to `/root/.config/tigervnc/xstartup-rustdesk-server` each time the managed VNC display starts.

The prior xstartup explicitly ran only:

- `twm`
- `xterm`

It did not run `startxfce4` or `xfce4-session`. That is why the VNC desktop could be healthy at the X11 level while presenting only a minimal TWM desktop. Restarting RustDesk repeatedly could not fix this desktop-session configuration.

### 2. Supporting XFCE packages were incomplete

The core XFCE session packages were already installed, including the session, window manager, panel, desktop manager, and Thunar. The following supporting packages were missing and were installed from the Kali rolling repository:

- `xfce4-appfinder`
- `tango-icon-theme`
- `gtk2-engines-pixbuf`
- `thunar-volman`
- `thunar-archive-plugin`
- `libxfce4ui-utils`
- `mate-polkit`
- Required dependency packages: `accountsservice`, `libaccountsservice1`, `libgtop-2.0-11`, `libgtop2-common`, and `mate-polkit-common`

APT reported 12 new packages and 17.0 MB additional disk use. No full `kali-desktop-xfce` or `xfce4` meta-package was installed; that avoids pulling an unnecessary Xorg stack into the existing TigerVNC X server.


The remaining icon failure was a stale GdkPixbuf loader cache, not a missing SVG shared object. The managed xstartup now regenerates the GdkPixbuf loader cache, MIME database, and Adwaita/Tango/hicolor icon caches before GTK starts. The SVG smoke test (`gdk-pixbuf-thumbnailer` against `image-missing.svg`) now passes. The user panel configuration also contained a dangling plugin ID 6 with no matching `plugin-6` property; the startup script removes that stale reference, and the “Plugin loading failure” dialog no longer appears.

### 3. RustDesk's first-frame failure is independent

The previously verified capture failure remains the first-frame blocker:

- RustDesk 1.5.5's X11 `scrap` capturer calls SysV `shmget` / `shmat`.
- On this Android kernel execution context, `shmget` returns `ENOSYS`.
- X11 display :1 itself is healthy and exposes the 1280x720 VNC-0 display.
- The XCB core `GetImage` path was already probed successfully without SysV IPC.
- The branch's targeted patch adds that XCB fallback while retaining MIT-SHM on kernels where SysV shared memory works.

Therefore, the GUI restoration is necessary but does not by itself make RustDesk transmit a video frame. The patched ARM64 library must build, pass ELF/runtime dependency checks, be installed through the guarded deployment script, and then pass the Android first-frame test.

## Implementation

### Live desktop startup

`scripts/nethunter-rustdesk-xstartup.sh` now:

1. Establishes the X11 display, Xauthority, XDG runtime, and XFCE session environment.
2. Regenerates GdkPixbuf loader, MIME, and GTK icon caches before GTK starts; sets `GDK_PIXBUF_MODULE_FILE` to the ARM64 loader cache.
3. Selects the Adwaita GTK and icon themes and sets a known-present XFCE wallpaper.
4. Removes the stale panel plugin-ID-6 reference that caused the plugin loading dialog.
5. Starts a private D-Bus session and `startxfce4`. The rootfs's saved/default session did not launch its core clients, so the xstartup explicitly starts `xfwm4 --replace`, `xfsettingsd`, `xfce4-panel`, `xfdesktop`, and `Thunar --daemon` inside the same D-Bus session.
6. Disables optional geoclue, pkcs11, and polkit-agent autostarts that require a system bus not provided by this root-only PRoot desktop.
7. Falls back to TWM + xterm only if the XFCE session exits unsuccessfully.

The RustDesk daemon and tray remain separately supervised through the KernelSU-backed chroot supervisor. The xstartup script does not start a second RustDesk daemon.

### Live verification

The live checks pass:

- `RUSTDESK_SERVER=RUNNING`
- `RUSTDESK_MAIN_IPC=READY`
- `RUSTDESK_APPINDICATOR=READY`
- `RUSTDESK_DISPLAY=READY`
- `RUSTDESK_GUI=RUNNING`
- `RUSTDESK_PASSWORD_CONFIGURED=YES`
- `RUSTDESK_APPROVE_MODE=password`
- Rendezvous: `127.0.0.1:21116`
- Relay: `127.0.0.1:21117`
- VNC: `127.0.0.1:5901`, display :1 at 1280x720x24.

The X11 window tree contains `xfce4-session`, `xfwm4`, `xfce4-panel`, `xfdesktop`, `xfsettingsd`, `Thunar`, and the RustDesk tray. The tree contains no “Plugin loading failure” dialog and no TWM/xterm fallback. The Adwaita GTK/icon theme reads back correctly, the SVG thumbnail test passes, and an `xfce4-terminal` smoke window appeared on display :1.

A fresh XWD capture of the live XFCE desktop measured 1280x720, depth 24, 3,689,579 total bytes, 3,689,472 pixel bytes, 2,747,795 nonzero pixel bytes, and 256 distinct byte values. The earlier 504,215-nonzero-byte capture was taken while TWM fallback was active; it proved X11 framebuffer activity only and is superseded by this actual XFCE capture.

The VNC runit service now uses a status-first health loop, a start lock, a recorded PRoot PID, a singleton PRoot count check, and host-side cleanup of XFCE/D-Bus processes. Its tracked source template is `scripts/termux-services/rustdesk-desktop/run`; the stop helper is `scripts/stop-nethunter-xfce-session.sh`. The five-minute soak completed 30/30 samples with zero failures: stable server/tray/VNC/XFCE PIDs, one VNC PRoot launcher, ports 5901/21116/21117 open, X11/window-tree checks passing, and live XWD captures passing. The log is retained locally as `~/rustdesk-xfce-soak-20261226-145207.log`.

A controlled runit stop/start also passed: `sv down` reached `down:`, VNC port 5901 refused connections, the VNC PRoot count fell to zero, and XFCE session processes exited. `sv up` restored the VNC display, XFCE components, RustDesk server, main IPC, GUI/tray, and all three loopback ports with exactly one VNC PRoot launcher.

No SELinux mode change was made. The RustDesk password, peer trust state, hbbs/hbbr keys, rendezvous/relay configuration, and loopback-only firewall policy were not changed. RustDesk's Android first video frame remains `NOT_PROVEN` until the patched capture library is built and deployed.

## Capture-build correction

Grok Bot commit `8cb3fda` corrected the earlier amd64/ARM64 libyuv path placement and missing libvpx metadata. Static codec archives for libyuv, libvpx, libaom, and libopus are staged under `/opt/rustdesk-static-codecs`; the current workflow copies the runner's own vpx/aom/opus pkg-config metadata and rewrites only the library directory, avoiding stale hard-coded codec versions. The custom library build remains separate from the verified XFCE desktop.

The first native ARM64 runs then exposed a second compile issue: the workflow had removed the upstream `scrap/wayland` feature, but RustDesk 1.5.5 unconditionally references `scrap::wayland` from Linux source modules even when X11 is the runtime display. Both first native builds failed with E0433/E0432 feature-gating errors:

- Fast build #51999396288: failed at Cargo compilation.
- Full build #51999396334: failed at Cargo compilation.
- Static validation #51999401274 and follow-up #52000941715: `VERIFIED_BY_EXECUTION`.

The committed workflow correction restores the upstream Wayland feature, adds GStreamer/Wayland development headers and pkg-config preflight checks, and runs ARM64 native builds on `ubuntu-24.04-arm` with `libunwind-dev`. Fast build #52001396327 succeeded and produced a 44,437,680-byte AArch64 `librustdesk.so` candidate (SHA-256 `c1b2dfc5b1523648fc7ea159d10c2384375d208eeebe7bad24839ce7fdfe464d`). Artifact inspection confirms the pinned RustDesk 1.5.5 source commit, XCB GetImage symbols, and no dynamic libvpx/aom/yuv/opus SONAMEs. Full independent build #52001396332 is still compiling. The Kali rootfs has the matching GStreamer, gstapp, gstvideo, DBus, Wayland, xkbcommon, and XCB runtime packages; the actual target-rootfs `ldd` check and guarded install still must run on the phone. The candidate remains undeployed and first-frame delivery remains `NOT_PROVEN`.

## Acceptance matrix

| Gate | Status |
|---|---|
| XFCE startup script selects XFCE instead of TWM | `VERIFIED_BY_EXECUTION` |
| Supporting XFCE/icon/Thunar packages installed | `VERIFIED_BY_EXECUTION` |
| GdkPixbuf SVG loader cache and SVG thumbnail smoke test | `VERIFIED_BY_EXECUTION` |
| Adwaita GTK/icon theme selected | `VERIFIED_BY_EXECUTION` |
| Stale panel plugin reference removed; no plugin failure dialog | `VERIFIED_BY_EXECUTION` |
| XFCE session, panel, desktop manager, WM, Thunar, terminal, and RustDesk tray | `VERIFIED_BY_EXECUTION` |
| Actual XFCE XWD framebuffer, 1280x720x24 | `VERIFIED_BY_EXECUTION` |
| Single VNC PRoot, status-first runit supervision, clean stop/start | `VERIFIED_BY_EXECUTION` |
| Five-minute XFCE/VNC host-process soak, 30/30 samples | `VERIFIED_BY_EXECUTION` |
| RustDesk daemon/IPC/password mode/local ports | `VERIFIED_BY_EXECUTION` |
| Static codec/workflow validation | `VERIFIED_BY_EXECUTION` (Actions runs #51999401274 and #52000941715) |
| Fast ARM64 native library build | `VERIFIED_BY_EXECUTION` (run #52001396327; artifact SHA recorded above) |
| Full independent ARM64 native library build | `NOT_PROVEN` (run #52001396332 still compiling) |
| Artifact AArch64 ELF, XCB symbols, and static codec linkage | `VERIFIED_BY_EXECUTION` |
| Target-rootfs `ldd`, guarded library deployment, and Android first frame | `NOT_PROVEN` |
| Mouse/keyboard round-trip and reconnect | `NOT_PROVEN` |
| Reboot persistence | `NOT_PROVEN` |

## Next engineering steps

1. Monitor full ARM64 build #52001396332; the fast artifact from #52001396327 is already built and statically inspected.
2. Reconnect the phone's RDC endpoint, download the fast artifact with the authenticated GitHub CLI, and verify its SHA-256 against the recorded value.
3. Run the guarded installer so it checks target-rootfs `ldd`, preserves the stock library backup, and atomically replaces only `librustdesk.so`.
4. Restart only the RustDesk chroot supervisor; keep hbbs/hbbr, XFCE, VNC, trust state, and server keys unchanged.
5. Foreground the installed Android RustDesk app, open the saved Kali peer, and require a visible first frame with no new `Failed to create capturer` errors.
6. After first-frame success, test mouse/keyboard input, reconnect, a RustDesk video-session soak, and reboot persistence. Keep PR #10 in draft until all end-to-end gates pass.


## Latest artifact and device handoff — 2026-12-26

- Fast artifact: run #52001396327, artifact ID 17934040271, name `rustdesk-1.5.5-aarch64-no-sysv-shm-fast`.
- Library SHA-256: `c1b2dfc5b1523648fc7ea159d10c2384375d208eeebe7bad24839ce7fdfe464d`; size 44,437,680 bytes.
- Artifact ZIP SHA-256: `49b9345865af17eaf0a5fd9dd4797a116f4ec4cb5e6e1e51102ef7ff903f46ba`.
- ELF target is AArch64; XCB GetImage symbols resolve through `libxcb.so.1`; dynamic codec SONAMEs are absent. Target-rootfs `ldd` remains a mandatory install-time gate.
- Full build #52001396332 is still running. The phone's RDC agent last checked in more than 10 minutes ago and is not accepting commands. No library replacement has been attempted; stock SHA remains unchanged.
- Local acceptance now records the host peer-ID retrieval as verified, but the numeric ID is deliberately kept out of GitHub. Hardware codec and AV1 tests remain disabled; software VP8 is already negotiated. The empty active-UID debug message is non-blocking for the root-owned IPC service peers.
