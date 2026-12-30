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


## Firefox online-state and automatic launch correction — 2026-12-29

### Root cause — verified by A/B execution

- Kali PRoot DNS and outbound HTTPS were healthy for the same Kali account Firefox uses: getent resolved example.com, and curl -4 https://example.com returned HTTP 200.
- The existing Firefox profile had direct proxy mode (network.proxy.type=0) and DNS-over-HTTPS disabled (network.trr.mode=5), but did not pin Firefox's online state.
- A separate Firefox profile using the same PRoot resolver and display loaded Example Domain successfully when network.manage-offline-status=false and network.online=true were set. This isolates the browser-specific failure to Firefox's offline/link-state handling in the minimal PRoot desktop, rather than Android routing, DNS resolution, or TLS.
- The existing profile is retained. The startup reconciler now appends the two online-state preferences idempotently; bookmarks, cookies, passwords, extensions, and profile databases remain untouched.

### Startup and launcher changes

- firefox-kali searches all Firefox windows, including unmapped/iconic windows, selects a browser-sized window, and maps/raises/focuses it before sending a requested URL.
- The canonical nethunter-rustdesk-start.sh start now runs a certificate-verified HTTPS preflight as Kali UID 100000, opens Firefox at https://example.com, and waits for the Example Domain window title before reporting desktop startup complete.
- Firefox is therefore started as part of the normal manual sequence ~/init followed by ~/krdnh; no separate launcher click, network toggle, proxy setting, or browser reconfiguration is required.
- The static fixture test now verifies the online-state preferences, minimized-window restoration, automatic Firefox launch, and rendered-page readiness gate.

### Verification

- A fresh profile with the online-state preferences rendered Example Domain — Mozilla Firefox in the live :1 X11 desktop.
- PRoot DNS and HTTPS were independently verified as Kali UID 100000; curl returned HTTP 200 for example.com and www.google.com.
- The existing profile's post-patch restart and normal ~/krdnh page-load gate are the final live acceptance checks; do not claim them passed until the browser window title is observed after the canonical start.

### Independent DNS-service qualification

The current kernel boot ID did not match ~/broccoli-dns/run/authorized_boot_id; the runit wrappers were supervised but the dnsproxy/dnsmasq child daemons were waiting for current-boot authorization. getenforce was Enforcing, and the existing integrated-init safety gate intentionally refuses the hosts/DISU attach unless the operator opts into the documented Permissive transition. This Firefox correction does not change SELinux, bypass the approved hosts file, or claim the Broccoli filtering DNS stack is active. The PRoot resolver's documented public failover was used for the browser HTTPS preflight. Full default-on filtering restoration remains a separate gated task.


## Final online-browser acceptance and CI regression repair — 2026-12-30

### Firefox network and rendered-page acceptance

**VERIFIED_BY_EXECUTION on the live SM-A146U desktop (2026-12-30).**

- The original browser failure was Firefox's online/link-state in the minimal PRoot desktop. The same Kali UID (100000), resolver and display could resolve names and complete certificate-verified HTTPS requests while the existing Firefox profile still reported offline/not connected.
- The existing Firefox profile now pins network.manage-offline-status=false and network.online=true. It also pins network.proxy.type=0 (direct connection) and network.trr.mode=5 (use the system resolver rather than Firefox DoH). These settings are appended idempotently to user.js; the existing user profile is preserved.
- The canonical desktop start runs an HTTPS preflight as Kali UID 100000 and then starts/restores Firefox at https://example.com. The launcher does not report a ready page until the visible browser window title contains Example Domain.
- Live ~/krdnh output reported KALI_FIREFOX_NETWORK_PREFLIGHT=PASS, FIREFOX_NETWORK=READY title=Example_Domain, FIREFOX_WINDOW=RESTORED, KALI_FIREFOX_NETWORK=READY page=Example_Domain, RUSTDESK_DESKTOP_START=PASS, and KRDNH_STATUS=READY.
- A subsequent read-only PRoot inspection, after the startup process had exited, confirmed Firefox was still running as Kali UID 100000 and the X11 tree contained live Firefox content windows (including Google — Mozilla Firefox). Kali's Xauthority/display probe passed.
- Independent resolver/TLS tests for Kali UID 100000 returned HTTP 200 from https://example.com and https://www.google.com. No Android routing, system proxy, Private DNS, hosts, firewall, or SELinux change was needed for Firefox.

The normal manual sequence remains ~/init followed by ~/krdnh. Firefox is left open and able to navigate; no separate browser start, connectivity toggle, or manual proxy change is required.

### Devpts test and CI repair

The previous PR validation run 52638852533 failed because the hermetic krdnh fake-mount fixture did not model devpts mount options or replace an existing mount record on remount. The fixture has been corrected to represent valid mode=620,ptmxmode=666,gid=5 mount options and an in-place remount.

The BIST now exercises a synthetic inherited mode=600,ptmxmode=000 mount and asserts that krdnh repairs it with mount -o remount, keeps exactly one devpts mount, and returns KRDNH_STATUS=READY. It separately verifies cold start, warm/idempotent start, read-only status, dry-run, restart, low-storage warning, and the boot-authorization safety gate.

**Local execution in Kali PRoot:**
- KRDNH_BIST=PASS
- tests/test-kali-desktop-launchers.sh: ALL_TESTS_PASSED
- Shell syntax checks for the edited scripts passed.
- The GitHub workflow must be rerun against the pushed commit before CI is marked passed; the failed run above predates this fixture correction.

### Explicit remaining boundaries

- NOT_PROVEN: physical Android reboot acceptance. The controlled VNC/desktop cold-start and normal ~/krdnh path were tested without rebooting the handset.
- UNAVAILABLE / separate task: the current-boot DISU broker socket was not listening (connection refused), while SELinux was Enforcing. The Android Root Terminal remains broker/approval-mediated and is not claimed to work in this acceptance. No SELinux weakening, grant widening, broker bypass, or raw-root shortcut was used.
- The Broccoli filtering DNS service authorization marker also did not match the current kernel boot. This Firefox work used the Kali PRoot resolver's functioning public failover and did not claim that the Broccoli DNS filtering stack was active.


## Final GitHub and real-site acceptance — 2026-12-30

- GitHub Actions workflow NetHunter RustDesk static validation run 52653974756 (run number 216) completed SUCCESS for commit c7ea4768bf6020f560f368892d031256ff6540fa.
- All workflow steps passed, including manual initrdknh boot-authorization contract, krdnh BIST, existing RustDesk/local-only policy checks, PRoot IPC/password workflow, KX-v1 validation, installer/relay capture checks, Kali chroot health/low-memory checks, and the unified syntax/ShellCheck/leak-guard/BIST validation.
- Live Firefox GUI navigation used the existing browser window as Kali UID 100000: Wikipedia rendered a WM_NAME title containing Wikipedia; the same window then navigated back to Example Domain. The Wikipedia HTTPS HEAD request returned HTTP/2 200. The test process exited 0 with FIREFOX_REAL_SITE_NAVIGATION=PASS.
- Firefox was intentionally left on Example Domain. No continuous open connection is required; the browser performed separate normal HTTPS navigations.
- PR #22 remains open for review. Physical Android reboot acceptance remains NOT_PROVEN and was not simulated by stopping the only remote-control channel.
