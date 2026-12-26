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

The initial build attempts exposed two separate workflow problems: a hard-coded ARM64 libyuv path in the amd64 bridge-generation job and missing libvpx pkg-config metadata. Grok Bot addressed these in pushed commit `8cb3fda6fdd089d3ed77ad974695896324ff7c60`.

The corrected fast and full workflows stage position-independent static codec archives for `libyuv`, `libvpx`, `libaom`, and `libopus` under `/opt/rustdesk-static-codecs`, provide pkg-config metadata from that prefix, set the corresponding static-link environment flags, and reject unintended dynamic codec sonames in `DT_NEEDED`. The ARM64 codec setup now runs in the actual `build-arm64` job rather than the x86_64 bridge-generation job.

Current GitHub evidence:

- Fast ARM64 build #51999396288: FAILED (28 E0433/E0432 errors after scrap/wayland was disabled).
- Full ARM64 build #51999396334: FAILED (same upstream-required scrap/wayland feature-gating errors).
- Static validation [#51999401274](https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51999401274): `VERIFIED_BY_EXECUTION` (success).

The custom ARM64 library is not yet built, downloaded, installed, or executed. Keep its build/deployment status `NOT_PROVEN` until both native compilation and artifact SHA-256, AArch64 ELF, `DT_NEEDED`, and XCB GetImage linkage checks pass.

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
| Static codec validation | `VERIFIED_BY_EXECUTION` (Actions run #51999401274) |
| Fast/full ARM64 native library builds | `NOT_PROVEN` (Actions runs #51999396288 and #51999396334 still running) |
| Patched ARM64 `librustdesk.so` build | `NOT_PROVEN` |
| Guarded library deployment and Android first frame | `NOT_PROVEN` |
| Mouse/keyboard round-trip and reconnect | `NOT_PROVEN` |
| Reboot persistence | `NOT_PROVEN` |

## Next engineering steps

1. Monitor fast ARM64 build #51999396288 and full ARM64 build #51999396334; inspect any new failing step without changing the already-verified desktop/runtime configuration.
2. Inspect the completed artifact manifest, SHA-256, AArch64 ELF header, `DT_NEEDED`, and XCB GetImage linkage; confirm no unintended dynamic codec sonames.
3. Deploy only through `scripts/install-rustdesk-no-sysv-library.sh` with its explicit replacement guard and stock-library rollback.
4. Restart only the RustDesk chroot supervisor and verify the server log no longer reports `shmget ENOSYS`; require a visible first frame in the Android RustDesk app.
5. After first-frame success, test mouse/keyboard input, reconnect, a RustDesk video-session soak, and reboot persistence.
6. Keep PR #10 in draft until all end-to-end acceptance gates pass.


## Second-stage CI correction — 2026-12-26

The first fast and full native builds both reached Rust compilation and failed with 28 E0433/E0432 errors because the workflow removed the upstream scrap/wayland feature. RustDesk 1.5.5's Linux source unconditionally references scrap/wayland from flutter_ffi.rs, server/wayland.rs, ipc.rs, display_service.rs, uinput.rs, rdp_input.rs and input_service.rs. X11 remains the runtime display backend, but the Wayland module is still part of the upstream compile surface.

The revised workflow preserves scrap's upstream wayland feature, installs GStreamer and Wayland development dependencies, verifies pkg-config metadata, and checks the built library with ldd. The stock library's on-device DT_NEEDED list confirms the Kali rootfs already provides GStreamer, gstapp, gstvideo, gstallocators, DBus and Wayland runtime libraries.

The native build runner also moves from ubuntu-22.04-arm to ubuntu-24.04-arm and explicitly installs libunwind-dev. The Jammy runner's libunwind dependency conflict is independently documented in openFrameworks issue #8543: https://github.com/openframeworks/openFrameworks/issues/8543. The x86_64 bridge-generation job remains unchanged.

The first native builds #51999396288 and #51999396334 failed. Static validation #51999401274 and follow-up static validation #52000941715 passed. The corrected native builds have not yet run. The stock RustDesk library remains unchanged; no deployment has been attempted. First-frame delivery remains NOT_PROVEN.
