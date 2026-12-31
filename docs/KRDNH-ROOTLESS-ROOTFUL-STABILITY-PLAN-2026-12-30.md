# KRDNH Rootless/Rootful Stability Plan — 2026-12-30

**Status:** IMPLEMENTED; local verification complete; GitHub CI pending
**Branch:** fix/krdnh-rootless-rustdesk-20261230
**Scope:** KRDNH, Kali RustDesk host, local RustDesk rendezvous/relay, and safe reconnect behavior. Grok autonomy coordination is tracked separately in GitHub issue #25.

## Required outcomes

1. Re-running `~/krdnh` while the current-boot stack is healthy is a fast no-op:
   - Do not rerun `~/rust-init start` when the boot authorization marker, supervised relays, and ports are already healthy.
   - Do not restart VNC, XFCE, RustDesk server, or Firefox when the desktop is healthy and already reconciled for this boot.
   - Preserve the explicit `--restart` behavior for relay-only recovery; do not tear down the desktop.
2. Startup/recovery is non-destructive:
   - Adopt an already healthy VNC/PRoot session.
   - Stop only processes owned by KRDNH and recorded by PID/command identity.
   - Never kill every process matching `vncserver :1`; never use broad process-name cleanup during normal start.
   - No Android Home/Recents/input injection.
3. Two supported execution modes:
   - **Rootful:** verified KernelSU UID 0 in the KSU domain; existing chroot supervisor and required mounts.
   - **Rootless:** PRoot guest UID 0 emulation, actual Android shell UID (not Android root), loopback-only RustDesk services, and a staged runtime payload. Attempt direct PRoot first; use Shizuku `rish` only when Android SELinux prevents the Termux app domain from executing shell-owned Kali binaries.
4. Rootless services must bind explicitly to `127.0.0.1`. Do not run wildcard-bound hbbs/hbbr without the existing root firewall policy.
5. Status must distinguish required desktop/relay readiness from optional/degraded details; no false `NOT_READY` caused solely by an optional GUI/tray policy.
6. No autonomous agent may take over the Android foreground or interrupt a manual test. Grok device-use leases, scoped consent, notifications, cancellation, rollback, and panic-stop are a separate issue (#25).

## Evidence from the current device

| Finding | Status |
|---|---|
| `su -M -c 'id -u; id -Z'` returns UID 0 and `u:r:ksu:s0` | `VERIFIED_BY_EXECUTION` |
| PRoot can execute Kali guest commands under Shizuku shell UID without Android UID 0 | `VERIFIED_BY_EXECUTION` |
| Kali rootfs contains `/etc/machine-id` | `VERIFIED_BY_EXECUTION` |
| Direct Termux-app execution of the shell-owned PRoot binary/rootfs is denied by the current SELinux context | `VERIFIED_BY_EXECUTION`; rish fallback is available |
| RustDesk server `--server` needs a ready display in the current configuration | `VERIFIED_BY_EXECUTION`; no-display smoke logged GTK `cannot open display :1` |
| Installed hbbs/hbbr report version 1.1.17 and expose `--bind <IP>` | `VERIFIED_BY_EXECUTION` |
| Existing Termux hbbs smoke did not publish its public key in the host context | `NOT_PROVEN`; test under Kali PRoot with the existing identity is pending |
| Live RustDesk ports 5901/21116/21117 were closed at inspection | `VERIFIED_BY_EXECUTION` |
| Kali `pty.openpty()` failed before rootfs devpts setup | `VERIFIED_BY_EXECUTION`; rootfs mounts need a safe post-init repair |
| Existing KRDNH per-boot desktop marker skips a healthy second desktop start | `VERIFIED_BY_EXECUTION` in the hermetic BIST |
| Existing KRDNH still invokes `rust-init start` on every call | `VERIFIED_BY_EXECUTION` in the hermetic BIST; optimize this |

## Implementation sequence

1. Make the BIST hermetic and correct its devpts fixture; no test may start or stop live services.
2. Make current-boot authorization idempotent and add an explicit rootless branch.
3. Harden the rootful VNC reconciler: adopt healthy sessions and terminate only owned PIDs gracefully.
4. Add a rootless PRoot supervisor for hbbs/hbbr, VNC, RustDesk server, and optional GUI; stage its runtime payload while KSU is available.
5. Add static/unit tests for both modes, process ownership, loopback binding, no foreground takeover, and repeat-run no-op behavior.
6. Repair and verify rootful mounts after the currently running `~/init` operation completes; then run one controlled `~/krdnh` start and read-only status.
7. Update README and operational docs; run all hermetic tests and inspect the final diff before committing/pushing.

## Safety constraints

- Do not reset, overwrite, or rewrite protected Git history or the user's existing dirty worktree.
- Work only in the isolated worktree for this branch.
- Do not print RustDesk IDs, passwords, or private keys.
- Keep private key copies mode 0600 and the rootless home mode 0700.
- Do not unmount an active devpts mount; only mount it when absent or repair it in place. Check for active Kali PTYs first.
- Do not run a long soak; use focused smoke tests and read-only verification.
- If a rootless prerequisite cannot be verified, report it as `NOT_PROVEN` rather than claiming full connectivity.

## Subsequent live verification — 2026-12-30

The earlier inspection row showing closed ports is superseded by the subsequent live checks below.

- Rootful live status: the user's KRDNH status command returned exit 0 and KRDNH_STATUS=READY. RustDesk server/main IPC, XFCE display, GUI, VNC :1/5901, HBBS :21116 and HBBR :21117 were ready. Direct loopback TCP connections to 21116 and 21117 succeeded.
- Rootless live smoke: staged helper/guest/XFCE assets under the shell-owned runtime, launched a separate PRoot session on display :2 / loopback port 5902 through Shizuku, verified ROOTLESS_SESSION=READY, X11/VNC, XFCE WM, RustDesk server and IPC, then verified ROOTLESS_SESSION=STOPPED_CLEANLY. The existing rootful session remained running.
- Rootless runtime path mismatch was corrected. The staged runtime and supervisor now share /data/local/tmp/kali/krdnh-rootless-runtime.
- Runit authorization checks no longer invoke su every two seconds. The current-boot rootful/rootless marker is the service gate.
- Rootless XFCE process checks are display-scoped; they do not adopt a window manager or panel from the other desktop.
- Rootless shutdown uses a session token to clean detached XFCE/dbus descendants and was verified to stop cleanly.
- Rootless --restart now keeps the desktop on its idempotent start path and restarts relays only.
- Hermetic BIST covers rootful/rootless authorization, relay ownership, idempotent repeat, stale-marker recovery and rootless relay-only restart. Static tests cover runtime path consistency, session cleanup, display-scoped XFCE detection and no Android foreground/input injection.
- Actual Android RustDesk client first-frame/input acceptance in rootless and rootful modes remains NOT_PROVEN; the live smoke verified server process and IPC, not a connected client session.
- Device storage reported 98% used with approximately 2.5 GB free. This is a separate performance risk; no cleanup was performed in this task.

**Status update:** IMPLEMENTED and locally verified; publication to GitHub and CI result remain pending.

- Rootless-to-rootful handoff: when a manual rootful start finds the default VNC port occupied, it now asks the canonical rootless supervisor for a positive READY identity, stops only that owned rootless session, waits for the port to close, then starts the rootful desktop. Unknown listeners remain untouched. Static regression coverage was added.
