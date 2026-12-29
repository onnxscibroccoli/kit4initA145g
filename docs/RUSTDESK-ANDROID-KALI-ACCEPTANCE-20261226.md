# RustDesk Android ↔ Kali acceptance report — 2026-12-26

## Current status — post-reboot revalidation (2026-12-26)

- **KALI/XFCE: VERIFIED_BY_EXECUTION.** After the phone rebooted, the canonical `~/initrdknh` entrypoint was run manually with `BROCCOLI_INIT_PROFILE=ksu-only`. `~/initrdknh status`, `~/rust-init start`, and `~/rust-init status` return 0. Full XFCE is active on X11 display `:1`; `xfce4-session`, `xfwm4`, `xfsettingsd`, `xfce4-panel`, and `xfdesktop` are running. The supervisor reports `RUSTDESK_DESKTOP=READY profile=full`. TigerVNC is ready on port 5901 and the single PRoot launcher is present.
- **RUSTDESK HOST: VERIFIED_BY_EXECUTION.** Current-boot authorization is valid; HBBS/HBBR services and ports 21116/21117 are ready; the host server, main IPC, appindicator, display service, and GUI process are running (`RUSTDESK_GUI=RUNNING`). Permanent-password mode is configured. No password, peer ID, or server key is recorded here.
- **SUPERVISOR SAFETY/READINESS: VERIFIED_BY_EXECUTION.** Restored the canonical GitHub supervisor's mount/PRoot guards after detecting a reduced local copy. Added a profile-aware wait gate: the host server and GUI cannot start until X11 and the selected desktop are ready; the `full` profile requires the XFCE session, window manager, settings daemon, panel, desktop process, and panel/desktop windows. The GUI policy file `/root/.config/rustdesk-spawn-gui` is set to `1`; it requests the GUI but does not enable autostart. The new supervisor status and manual `~/rust-init start/status` path pass.
- **REMOTE FIRST FRAME: NOT_PROVEN.** The first peer session repeatedly reported `encode fail: no valid frame` and reset. A second peer session at 00:52:31 created `monitor0` video service and produced no further encoder errors for about three minutes before the peer reset at 00:55:20. This is positive server-side evidence that the second session may have produced frames, but there is no client-side screenshot or input round-trip evidence; do not mark rendered video/input complete yet.
- **CAPTURE/ENCODER DIAGNOSIS: PARTIALLY VERIFIED.** The current installed ARM64 library already contains the XCB GetImage fallback (SHA-256 `7a42bad48ebea0e89f8a25c644a8b4ecfe0483b222e9c4af6b4d3c1477b9f3a2`). SysV `shmget` returns `ENOSYS` in the Kali/root execution context; an independent XCB GetImage probe successfully reads the 1280×720 Xvnc root image. Correction to the initial diagnosis: RustDesk's `encode fail: no valid frame` text maps to `VpxNoOutput` in `VpxEncoder::encode_to_message`, which is returned when VPX emits zero packets after encode/flush. The video service checks `frame.valid()` before encoding, so this log is not proof that the XCB capture buffer is empty. The runtime XCB fallback result and VPX input/output remain NOT_PROVEN. One-shot diagnostics were added to the pinned capture patch to distinguish these stages.
- **CI: IN_PROGRESS.** Earlier PR static validation run `52034588419` passed. The new supervisor/readiness static workflows `52036330179` and `52036388581` are in progress; all relevant static tests pass locally. Instrumented ARM64 build `52034584300` and full bridge build `52034475485` remain in progress. No new library artifact has been installed yet.
- **BOOT POLICY: VERIFIED.** Startup remains manual after SamsungRootKit/DirtyInit authorization. `~/initrdknh check` reports `AUTOSTART=DISABLED_BY_DESIGN`. No Termux:Boot hook or Android boot receiver was added. The recovery used the KSU-only profile because the SamsungRootKit and DirtyInit stages were already complete; it intentionally did not reapply hosts, DNS, OverlayFS, or DISU changes.
- **STORAGE: UNCHANGED.** The prior read-only baseline found `/data` at 98% used with approximately 1.39 GiB free. No cleanup or low-memory mode was enabled during this recovery.

The pre-reboot live-session evidence below is historical and does not satisfy current-boot first-frame acceptance.

## Prior-session end-to-end behavior (before current reboot)

- Android RustDesk was force-stopped and relaunched, then connected using the saved local peer.
- The Android client displayed the remote XFCE desktop, including live terminal windows.
- A remote touch opened the XFCE Applications menu.
- A remote keyboard command, `echo rustdesk-keyboard-ok`, executed in the Kali root terminal and its output appeared.
- The live frame remained visible after a 20-second foreground hold.
- The root terminal reported UID/GID 0.

## Transport resolution

The working Android client setting is **Use WebSocket = OFF**.

With WebSocket enabled, the client had remained at “Connecting / waiting for image.” With WebSocket disabled, the Android app established a direct loopback TCP peer connection to the local RustDesk host. The configured ID server remains `127.0.0.1:21116`; relay remains `127.0.0.1:21117`; the server key was not changed. `ALWAYS_USE_RELAY=N`. This same-device session did not need hbbr relay transport.

The Android RustDesk process was foreground and focused. Its observed `oom_score_adj` was 0, not the requested -900; this is OS-managed and was not changed.

## Capture and host diagnostics

- The foreground capture report identified the Android app process (UID 10393) and obtained root socket/proc visibility.
- The report recorded MemAvailable around 593 MB at start and 564 MB at end; SwapFree around 426 MB.
- Android logcat showed continuing SurfaceView frame delivery during the session.
- The diagnostic script emitted only one socket snapshot during its 25-second run. Its broad process/PSS scan is too slow for the requested sampling interval; the report's sampling logic should be optimized before relying on gap analysis.
- `dumpsys activity exit-info` access was unavailable to the diagnostic script.
- RustDesk host logs showed the monitor0 video service and VP8. A transient “no valid frame” encode message occurred during reconnect; no persistent public-key or relay-authentication failure was observed.
- The optional audit API on loopback port 21114 is unavailable and falls back. `/dev/fuse` is absent, so the optional file-clipboard FUSE mount is unavailable. The logind wakelock inhibitor is also unavailable. None prevented display or input.

## Android root and Kali root layout

- Android host root: `/` (KernelSU/Android root context).
- Kali rootfs: `/data/local/tmp/kali/rootfs`.
- RustDesk host/server and the verified root terminal execute inside the Kali kernel chroot.
- Xvnc/XFCE desktop remains in the supported PRoot guest. The existing `kit-nethunter` implementation documents Samsung DEFEX SafePlace terminating the chroot desktop child; forcing that path or bypassing SafePlace is not an acceptable workaround.
- The deliberate runtime split is therefore: PRoot for Xvnc/XFCE; kernel chroot for RustDesk host and root terminal.

## PTY repair applied live

The Kali rootfs lacked `/dev/ptmx` and a devpts mount. The following repair was applied in the active mount namespace:

- Created `/data/local/tmp/kali/rootfs/dev/ptmx -> pts/ptmx`.
- Mounted devpts at `/data/local/tmp/kali/rootfs/dev/pts` with `newinstance,mode=620,ptmxmode=666,gid=5`.
- Reopened the Kali root terminal and verified UID/GID 0.

This mount is currently live but has **not** yet been added to the desktop startup path. It may be lost on reboot.

## Guarded baseline and stop condition

The exact `kali-chroot-healthcheck-remediate.sh --phase before` from commit `8a214e7227957c68bf4a9b06200497c1f54e44d9` was run read-only from an isolated cache copy. Current on-device supervisor and xstartup scripts were backed up first; existing local working-tree modifications were preserved.

Baseline:

| Metric | Result |
|---|---:|
| `/data` used | 98% |
| `/data` available | 1,457,160 KB (~1.39 GiB) |
| MemTotal | 3,688,564 KB |
| MemAvailable | 592,724 KB |
| SwapTotal | 3,145,724 KB |
| SwapFree | 425,824 KB |

Mount/status observations: `/proc=OK`, `devpts=OK`, `/sys=MISSING`, `/dev=SKIPPED_NO_BIND`, `/dev/shm=INFORMATIONAL_MISSING`; XDG runtime and loopback bind were OK. DBus/X11 socket checks from the chroot view were absent because the GUI is deliberately PRoot. A stale `.X1-lock` PID was reported but not removed because the process-namespace view can produce a false positive.

**Stop rule applied:** usage is at least 90% and free space is below 2 GiB. No low-memory enable/status, `RUSTDESK_LOW_MEM=1` supervisor start, post-remediation phase, process kill, or storage cleanup was performed.

## Remaining acceptance gates

1. Free at least 2 GiB on `/data` and reduce usage below 90%; rerun the read-only preflight.
2. Add the idempotent PTY/devpts repair to the authorized startup path without changing the supported PRoot/chroot split.
3. Verify a controlled service restart, then reboot persistence and reconnect.
4. Run a five-minute Android foreground session soak after storage permits.
5. Optimize the diagnostic script so socket sampling is bounded and repeatable.
6. Optionally resolve `/dev/fuse`, logind/wakelock, and screen-blanking warnings without weakening authentication or exposing non-loopback listeners.

No RustDesk IDs, passwords, server keys, or private tokens are included in this report.

## Post-boot reinit command

`scripts/krdnh` (installed as `~/krdnh`) applies the PTY/devpts repair above idempotently and starts hbbs, hbbr, the PRoot Xvnc :1 desktop and the kernel-chroot `rustdesk --server` only when they are not already running. `--status` and `--dry-run` are read-only. Device reboot acceptance is still NOT_PROVEN until it is run after a real reboot.


## 2026-12-26 Firefox and Termux recovery

- **TERMUX ARROW KEYS: VERIFIED_BY_EXECUTION.** Restored the full directional extra-key row (`LEFT`, `DOWN`, `UP`, `RIGHT`) with `extra-keys-style = arrows-all`; `termux-reload-settings` completed. Original properties file backed up as `~/.termux/termux.properties.pre-arrow-restore-20261226`.
- **FIREFOX ESR: VERIFIED_BY_EXECUTION.** Installed Kali package `firefox-esr` version `153.8.0esr-2` with `libvpx12` and updated `libnss3`. Launched Firefox in the existing X11 display `:1`; `xwininfo` confirms a mapped 1280x669 `Mozilla Firefox` window and the process tree includes Firefox content processes. Firefox profile is at `/tmp/firefox-root-home/profile`.
- **RUSTDESK PRESERVATION: VERIFIED_BY_EXECUTION.** `rustdesk-desktop`, `rustdesk-hbbs`, and `rustdesk-hbbr` remained `run` throughout the recovery. No RustDesk service restart or server process termination was issued. Device-side GUI and server remain active. External peer first-frame/input acceptance remains NOT_PROVEN.
- **BROWSER AUTOMATION: NOT_PROVEN.** Followed `broccoli-core/docs/TERMUX_LIVE_SCRAPE.md` for Playwright/CDP. The attempted Kali Python binding install is incomplete: dpkg reports an outstanding frontend lock attributed to PID 3414, and `python3-playwright` is half-configured. No lock file was removed; do not retry package operations until the lock owner is safely identified and package state is recovered. Firefox itself is installed and running.
