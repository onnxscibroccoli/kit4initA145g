# Kali XFCE and RustDesk desktop restoration — 2026-12-26

## Executive status

- Kali XFCE desktop: `VERIFIED_BY_EXECUTION`.
- XFCE window manager, panel, desktop manager, Thunar, and RustDesk tray on VNC display :1: `VERIFIED_BY_EXECUTION`.
- RustDesk server, main IPC, password mode, local rendezvous/relay, and VNC listener: `VERIFIED_BY_EXECUTION`.
- RustDesk Android first video frame: `NOT_PROVEN`.
- Patched RustDesk ARM64 library build and deployment: `NOT_PROVEN`.

The GUI is now running on the device. The Android app's blank/waiting-image symptom is a separate RustDesk capture-backend defect and is not evidence that XFCE failed to start.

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

1. Establishes the X11 display and Xauthority environment.
2. Sets the XFCE desktop/session variables and Adwaita GTK theme.
3. Starts a private D-Bus session and runs `startxfce4`.
4. Sets the XFCE icon and theme names to Adwaita.
5. Sets a known-present XFCE wallpaper for the VNC-0 monitor.
6. Falls back to TWM + xterm only if the XFCE session exits unsuccessfully.

The RustDesk daemon and tray remain separately supervised through the KernelSU-backed chroot supervisor. The xstartup script does not start a second RustDesk daemon.

### Live verification

The desktop restart completed and the following checks passed:

- `RUSTDESK_SERVER=RUNNING`
- `RUSTDESK_MAIN_IPC=READY`
- `RUSTDESK_APPINDICATOR=READY`
- `RUSTDESK_DISPLAY=READY`
- `RUSTDESK_GUI=RUNNING`
- `RUSTDESK_PASSWORD_CONFIGURED=YES`
- `RUSTDESK_APPROVE_MODE=password`
- Rendezvous: `127.0.0.1:21116`
- Relay: `127.0.0.1:21117`
- VNC: `127.0.0.1:5901`

The X11 window tree now contains `xfce4-session`, `xfwm4`, `xfce4-panel`, `xfdesktop`, `xfsettingsd`, `Thunar`, and the RustDesk tray. `xfconf-query` reads back `Adwaita` for both the GTK theme and icon theme. Display :1 remains 1280x720. A fresh `xwd -root` capture from the live :1 display produced a 1280x720 framebuffer (3,689,472 pixel bytes); 504,215 bytes were nonzero and all 256 byte values were present. This verifies that the XFCE session is drawing pixels in the X server, independently of RustDesk's failing capture backend.

No SELinux mode change was made. The RustDesk password, peer trust state, hbbs/hbbr keys, rendezvous/relay configuration, and loopback-only firewall policy were not changed.

## Capture-build correction

The fast ARM64 build run [#51995932867](https://github.com/onnxscibroccoli/kit4initA145g/actions/runs/51995932867) reached Rust compilation but failed because Ubuntu 22.04's `libyuv-dev` package does not ship a `libyuv.pc` pkg-config file. The failure is explicit in the Cargo build output; adding `libyuv-dev` alone is insufficient.

The upstream RustDesk CI workflow independently documents this packaging gap and creates a minimal `libyuv.pc` file for its RISC-V build. This branch now applies the same packaging workaround for ARM64 in both the fast and full workflows:

- Creates `/usr/lib/aarch64-linux-gnu/pkgconfig/libyuv.pc`.
- Exports that directory through `GITHUB_ENV` as `PKG_CONFIG_PATH`.
- Verifies `pkg-config --modversion libyuv` and static linker flags before Cargo.
- Sets `LIBYUV_STATIC=1` and `CARGO_BUILD_JOBS=3` in the full ARM64 build as well.

The workflows were YAML-parsed and the static patch/deployment guard suite passed locally after this change. New Actions runs must complete before the patched library is considered built.

## Acceptance matrix

| Gate | Status |
|---|---|
| XFCE startup script selects XFCE instead of TWM | `VERIFIED_BY_EXECUTION` |
| Required supporting XFCE/icon/Thunar/Polkit packages installed | `VERIFIED_BY_EXECUTION` |
| XFCE session, panel, desktop manager, WM, Thunar and RustDesk tray visible in X11 tree | `VERIFIED_BY_EXECUTION` |
| XWD 1280x720 framebuffer contains nonzero pixel data | `VERIFIED_BY_EXECUTION` |
| Adwaita GTK/icon theme selected | `VERIFIED_BY_EXECUTION` |
| VNC :1 / X11 1280x720 | `VERIFIED_BY_EXECUTION` |
| RustDesk daemon/IPC/password mode/local ports | `VERIFIED_BY_EXECUTION` |
| Android RustDesk first frame | `NOT_PROVEN` |
| Patched ARM64 `librustdesk.so` build | `NOT_PROVEN` |
| Guarded library deployment and runtime capture | `NOT_PROVEN` |
| Mouse/keyboard round-trip, reconnect, five-minute soak | `NOT_PROVEN` |
| Reboot persistence | `NOT_PROVEN` |

## Next engineering steps

1. Wait for the new full and fast ARM64 Actions runs after the libyuv metadata correction.
2. Inspect artifact manifest, SHA-256, AArch64 ELF header, and `ldd`; verify no unintended new runtime libyuv dependency.
3. Use `scripts/install-rustdesk-no-sysv-library.sh` with its explicit replacement guard and stock-library rollback to deploy only the verified `librustdesk.so`.
4. Restart only the RustDesk chroot supervisor and verify the new server log no longer reports `Failed to create capturer`.
5. Open the saved peer in the Android RustDesk app and require a visible first frame before testing input, reconnect, and soak.
6. Keep PR #10 in draft until end-to-end acceptance passes.
