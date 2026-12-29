# Kali desktop launcher reboot reliability — 2026-12-29

## Status

- `VERIFIED_BY_EXECUTION`: Firefox ESR starts as the unprivileged Kali account, has a visible X11 window, and uses the live `:1` display after Xauthority reconciliation.
- `VERIFIED_BY_EXECUTION`: stale Firefox startup/crash state is archived without losing profile data; the browser remains visible with zero new minidumps after the canonical desktop start is rerun.
- `VERIFIED_BY_EXECUTION`: controlled VNC/XFCE stop followed by the normal `~/krdnh` cold-start path regenerated the desktop session; Firefox and Kali Terminal both launched visibly afterward.
- `VERIFIED_BY_EXECUTION`: Kali Terminal launcher starts XFCE Terminal and creates a visible window after devpts is remounted with usable PTY options.
- `VERIFIED_BY_EXECUTION`: Firefox, Kali Terminal, and Android Root Terminal desktop entries pass `desktop-file-validate`.
- `VERIFIED_BY_EXECUTION`: `~/krdnh --dry-run` reports devpts options verified; `~/krdnh --status` reports `KRDNH_STATUS=READY`.
- `NOT_PROVEN`: physical Android device reboot acceptance. The full `init` → `krdnh` flow is integrated; the desktop stop/start path was exercised cold, but the phone itself was not rebooted because that would interrupt the only remote control channel.

## Root causes

1. `/data/local/tmp/kali/rootfs/dev/pts` was mounted with `mode=600,ptmxmode=000`. The old `krdnh` check treated any devpts mount as healthy, so `xfce4-terminal` could not allocate a PTY after reboot. `krdnh` now validates `mode=620`, `ptmxmode=666`, and `gid=5`; if an existing mount has wrong options it remounts it in place. It does not unmount an active devpts namespace.
2. Firefox's Xauthority file was stale after the VNC/X server regenerated `/root/.Xauthority`. The Firefox profile and Xauthority were owned by Android app UID 10347 (the PRoot mapping), while `runuser -u kali` runs as guest UID 100000. A startup reconciler now copies the current Xauthority cookie and makes the Firefox runtime/profile tree accessible to UID 100000, then verifies Kali can authenticate to `DISPLAY=:1`.
3. Firefox crash metadata recorded `unable to find a usable font` / `no fonts - init: 1 fonts: 64 loader: 0`; the environment-only sandbox flags were insufficient for this ESR build. The reconciler now adds per-profile content/RDD/socket sandbox compatibility prefs and disables WebRender/acceleration for this PRoot graphics path. It also resets the stale `toolkit.startup.recent_crashes` counter.
4. The profile contained `.startup-incomplete`, stale minidumps, and cached add-on/startup state from repeated interrupted starts. Firefox entered its Troubleshoot Mode prompt and failed to start normally. The reconciler now archives those generated artifacts under `/tmp/kali-firefox-home/recovery-archive-*` and lets Firefox rebuild the caches. It does not delete or replace bookmarks, cookies, key database, extensions, or the main profile.
5. The Firefox wrapper attempted `runuser -u kali -- test ...`; `test` is a shell builtin and was not a reliable executable entrypoint (`runuser: failed to execute test: Permission denied`). The wrapper now executes the checks through `/bin/sh -c`.
6. The wrapper invoked `nohup` without a deterministic PATH; it failed with `nohup: not found`. It now calls `/usr/bin/nohup` explicitly.

## Startup integration

`nethunter-rustdesk-start.sh start` installs the versioned Firefox wrapper and launcher reconciler into the Kali rootfs and runs the reconciler after X11 is ready, including when VNC was already running. `~/krdnh` continues to invoke the canonical start script after `~/init` establishes KSU. The normal post-reboot sequence remains:

```sh
~/init
~/krdnh
```

No separate Firefox setup, desktop-file installation, Xauthority copy, or devpts repair command should be needed.

## Verification performed

- `sh -n` on Firefox wrapper and launcher reconciler; `bash -n` on desktop start and `krdnh` scripts.
- Fixture test installs all three launchers and checks the expected command targets.
- Live devpts remount succeeded: `mode=600,ptmxmode=000` → `gid=5,mode=620,ptmxmode=666`.
- Live launcher reconciler archived stale Firefox startup/minidump/cache state and reported `KALI_FIREFOX_XAUTH=READY`, `KALI_FIREFOX_PROFILE_ACCESS=READY`, and `KALI_DESKTOP_LAUNCHERS=READY`.
- Existing Firefox profile data was preserved (`places.sqlite`, `cookies.sqlite`, and `key4.db` remained in place); generated crash/cache artifacts were moved to `recovery-archive-20261229-233213`.
- `gtk-launch firefox-esr` started Firefox as UID 100000; `xwininfo` found a visible `Mozilla Firefox` window after a 12-second stability wait, with no crash reporter and no new minidumps.
- `gtk-launch kali-terminal` opened visible `xfce4-terminal` windows after the devpts remount; desktop-file validation returned 0 for Firefox ESR, Kali Terminal, and Android Root Terminal entries in both Desktop and applications directories.
- A controlled desktop cold start (`nethunter-rustdesk-start.sh stop` → `~/krdnh`) completed with `KRDNH_STATUS=READY`; it regenerated X11, restored the RustDesk server/supervisor, and then both `gtk-launch firefox-esr` and `gtk-launch kali-terminal` produced visible windows.
- `~/krdnh --status` also reported current-boot authorization, HBBS/HBBR, RustDesk server/IPC, X11, full desktop, and VNC all ready.

## Safety / preservation

The Firefox profile contents are preserved; only ownership is reconciled for the existing profile tree. Generated Firefox crash/cache state is archived before rebuilding. Existing RustDesk server, VNC session, and desktop supervisor ownership are unchanged. The devpts fix is an in-place remount, not an unmount/recreate. Android Root Terminal remains DISU-mediated; no direct root bypass is introduced.
