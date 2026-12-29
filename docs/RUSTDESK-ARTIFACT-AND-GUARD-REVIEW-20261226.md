# RustDesk artifact and install-guard review — 2026-12-26

**Branch:** `feat/nethunter-rustdesk-local`  
**Current implementation commits:** `172dac9` (installer guard), `b04524b` (main-GUI PID filter), `637591c` (static assertions), `10176bd` (PID extraction correction).  
**Device deployment:** NOT PERFORMED. **First frame:** NOT_PROVEN.

## Corrected ARM64 artifact — run #52001936055

Artifact `rustdesk-1.5.5-aarch64-no-sysv-shm-fast` (artifact ID `17934360654`) downloaded and inspected locally.

- ZIP size: 19,470,464 bytes.
- ZIP SHA-256: `44d9cd380e57c431f395831af0144588630f3553d22766250a2341fed5a78be3`.
- `librustdesk.so`: 44,437,680 bytes.
- Library SHA-256: `7a42bad48ebea0e89f8a25c644a8b4ecfe0483b222e9c4af6b4d3c1477b9f3a2`; matches the embedded `librustdesk.so.sha256`.
- ELF: ELF64, little-endian, AArch64.
- Undefined XCB symbols verified with `readelf -Ws`: `xcb_get_image`, `xcb_get_image_reply`, `xcb_get_image_data`, `xcb_get_image_data_length`.
- `DT_NEEDED` contains `libxcb.so.1`, `libxcb-shm.so.0`, `libxcb-randr.so.0`, X11/GTK and GStreamer dependencies. Codec libraries are reported static in the build manifest; no separate libvpx/libaom/libyuv/libopus DT_NEEDED entries appear.
- Bundled `ldd.txt` has no `not found`; `libxcb.so.1` resolves to `/lib/aarch64-linux-gnu/libxcb.so.1` in the CI build environment.

**Qualification:** CI `ldd.txt` is not a substitute for the guarded installer’s `ldd` inside the phone’s actual Kali rootfs. Target-rootfs dependency resolution remains NOT_PROVEN until run on-device.

## Grok second-pass source review

Grok reviewed the XCB fallback at branch tip `219b383` and found no concrete compile/ABI/stride/null-safety/cleanup defect. The fast workflow confirms the patch compiles. Runtime capture is still NOT_PROVEN; the Android client must connect and receive a frame.

Grok identified five small installer/supervisor improvements. Implemented incrementally on the feature branch:

1. Automatic rollback calls are now guarded with `if ! rollback_stock; then`, so `set -e` cannot terminate before the rollback-incomplete diagnostic and explicit exit code.
2. The atomic swap now copies the staged `$CANDIDATE` that was actually inspected, not the original `$ARTIFACT` path.
3. The supervisor’s GUI PID filter excludes both `--server` and `--tray`; the tray child alone cannot satisfy GUI health.
4. The installer captures the pre-swap server PID, requires a different post-start server PID, and verifies `/proc/$pid/maps` contains the non-deleted `/usr/share/rustdesk/lib/librustdesk.so` mapping.
5. Corrected a generated sed capture-group escaping error before deployment.

Static assertions were extended for these controls. The prior static run #52004018541 passed the prior guard version; the new delta still requires a fresh static workflow result before device use.

## Device/RDC state

Desktop Commander’s device listing now reports `localhost` Online (device ID `5983b5e0-bb36-4296-935b-be374fa2f9af`). However, subsequent remote shell, file-read, and directory-list calls have remained pending rather than returning output. Therefore **RDC transport is listed Online but command execution is not yet VERIFIED**.

A successful read-only probe showed the local checkout at `~/kit4initA145g` is on `fix/nh-disu-home-launcher`, commit `5ceacc59e711feedc98e99cb777ed0db4bb93070`, not the RustDesk feature branch. It was not switched or modified. RustDesk hbbs/hbbr and the desktop supervisor were running at that probe. The probe did not establish Kali rootfs dependencies or GUI process health.

No library was staged or installed. No service was stopped/restarted. No XFCE/VNC/relay state was changed.

## Remaining acceptance gates

- Re-establish responsive RDC command execution; do not treat an Online listing alone as sufficient.
- Read-only verify the exact target, stock backup hash (`53c70c2e...dc5c`), supervisor path and current rootfs.
- Run candidate `ldd` and XCB symbol checks inside the target Kali rootfs.
- Run the updated static workflow and inspect its actual conclusion.
- Only then use the explicit opt-in installer. Verify all supervisor markers and the mapped library.
- Foreground the Android RustDesk client; confirm first frame, mouse/keyboard input, reconnect and reboot persistence.

PR #10 remains draft. Do not merge into protected branches.
