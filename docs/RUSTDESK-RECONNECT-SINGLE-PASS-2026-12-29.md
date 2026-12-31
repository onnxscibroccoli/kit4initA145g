# RustDesk single-pass reconnect repair — 2026-12-29

## Status

- `VERIFIED_BY_EXECUTION`: live Termux/RDC inspection found the runit `rustdesk-desktop` supervisor and `~/krdnh` both managing the same Kali VNC/RustDesk desktop.
- `VERIFIED_BY_EXECUTION`: `~/krdnh` previously launched VNC and `rustdesk --server` directly, while `nethunter-rustdesk-start.sh` already provided a serialized `START_LOCK_DIR` and the chroot supervisor's authoritative IPC/display checks.
- `VERIFIED_BY_EXECUTION`: the desktop supervisor log contained repeated `RUSTDESK_SERVICE=RECONCILING` events and `rc=137`; exit 137 is SIGKILL. Existing Android app-survival investigation records Android LOW_MEMORY exits and OOM protection requirements.
- `VERIFIED_BY_EXECUTION`: the current boot initially had a stale `authorized_boot_id`; `~/initrdknh status` reported `RUSTDESK_AUTHORIZED_THIS_BOOT=NO`, and TCP probes returned `Connection refused` on ports 21115–21119 while the Kali desktop and RustDesk IPC remained healthy.
- `VERIFIED_BY_EXECUTION`: with KSU root already verified and the live runit scripts matching their repository sources, the targeted `~/rust-init start` restored the current-boot marker, applied the local-only firewall, and brought HBBS/HBBR ports 21115–21119 online. `FIREWALL_LOCAL_ONLY=PASS`; `~/rust-init status` returned 0. No SELinux mode change was made.
- `VERIFIED_BY_EXECUTION`: after authorization was restored, a single `~/krdnh` invocation completed with `RUSTDESK_BOOT_AUTH=VALID`, both relays already running, and `RUSTDESK_DESKTOP_STACK=READY`; `~/krdnh --status` returned `KRDNH_STATUS=READY`.
- `VERIFIED_BY_EXECUTION`: Android package `com.carriez.flutter_hbb` was launched, force-stopped, and relaunched. During the closed-client interval all six TCP endpoints (21115–21119 and 5901) remained open; HBBS, HBBR, the RustDesk server, and VNC remained present.
- `VERIFIED_BY_EXECUTION`: the 5-minute closed-client soak completed 30/30 samples. Every sample verified all six TCP endpoints (21115–21119 and 5901), live RustDesk IPC, all three runit services, current-boot authorization, and the Android client remained stopped. Final marker: `RUSTDESK_CLIENT_CLOSED_SOAK=PASS duration_seconds=300 samples=30`.
- `VERIFIED_BY_EXECUTION`: after the closed-client soak, the saved Kali peer was selected in the Android RustDesk client and the remote Kali desktop rendered successfully. A screenshot was captured locally; three established loopback connections to HBBS on port 21116 were observed during the live session.

## Diagnosis

`~/krdnh` was a second desktop lifecycle manager. It independently launched `Xvnc :1` and `rustdesk --server`, while the runit `rustdesk-desktop` service concurrently invoked `scripts/nethunter-rustdesk-start.sh`, which owns the VNC and chroot RustDesk lifecycle and serializes starts with `START_LOCK_DIR`.

This created a race during recovery: one manager could be cleaning/recreating the VNC/PRoot session while the other checked only for process existence and launched the RustDesk server. A second invocation often arrived after the first manager's reconciliation had settled. The old `krdnh` status check also treated a `rustdesk --server` PID as healthy without requiring the actual `/tmp/RustDesk-0/ipc` socket.

The Android app close is not itself proof of a server shutdown. The immediate live incident was a stale current-boot authorization marker: runit correctly held HBBS/HBBR behind their authorization gate, so `127.0.0.1:21116` had no listener. The captured service logs also show a separate process-lifecycle failure mode (`rc=137` and repeated supervisor reconciliation), consistent with SIGKILL/Android memory pressure documented in the earlier OOM investigation. The repair addresses all three issues: authorization visibility, single-owner lifecycle management, and real health checks. It does not claim every `Connection refused` event has the same cause.

## Repair

### Operator sequence after reboot

1. Complete the existing SamsungRootKit/DirtyInit prerequisite and run `~/init` to establish KSU and restore the approved hosts, OverlayFS, DISU, DNS, and Kali device state.
2. Run **only `~/krdnh`** for the remaining RustDesk/Kali post-init work. It verifies KSU root, invokes `~/rust-init start` internally to refresh current-boot authorization and install/enable the runit services, checks the HBBS/HBBR listeners, repairs/verifies Kali proc/sys/devpts/ptmx mounts, and reconciles the canonical desktop supervisor.
3. Open the Android RustDesk client. `~/krdnh --status` is optional read-only verification. Do not separately run `~/rust-init start` unless diagnosing that stage.

### Lifecycle implementation

1. `scripts/krdnh` delegates VNC and chroot RustDesk startup/status to `scripts/nethunter-rustdesk-start.sh`.
2. That wrapper's existing `START_LOCK_DIR` serializes startup with the runit desktop supervisor.
3. Desktop readiness now requires the canonical supervisor's RustDesk server process, live IPC socket, display/desktop health, and VNC port—not just a matching process name.
4. Supervised `hbbs`/`hbbr` are owned exclusively by runit. `krdnh` no longer races them with detached direct launches or bypasses current-boot authorization. If runit does not bind the expected port, it reports a failure rather than starting an unmanaged duplicate.
5. `--restart` restarts the supervised relay pair and reconciles the desktop non-destructively; it no longer stops the desktop behind runit's back.
6. If the runit service is absent or not authorized for the current boot, `krdnh` fails closed instead of launching an unmanaged relay process.
6. The default readiness window was increased from 10 to 30 seconds for asynchronous VNC/IPC startup.

## Validation

- `bash -n scripts/krdnh` — required.
- `tests/krdnh-single-pass-static.sh` — passed.
- `tests/krdnh-bist.sh` — passed after updating the previous direct-launch fixture to model runit authorization and the canonical desktop supervisor.
- GitHub Actions run `52600365757` (run #208, NetHunter RustDesk static validation) — completed successfully, including shellcheck and all existing RustDesk/NetHunter validation steps.
- Live `~/krdnh --dry-run` completed with `changes=0`.
- Live post-`~/init` `~/krdnh` invocation completed its internal `~/rust-init start` handoff, refreshed current-boot authorization, verified both supervised relay ports, verified Kali mounts, and reconciled the desktop. It returned `KRDNH_STATUS=READY`; no separate `~/rust-init start` command was issued by the operator.
- A second `~/krdnh` run and `~/rust-init status` confirmed idempotency and all three runit services running.
- The canonical status check reported `RUSTDESK_SERVER=RUNNING`, `RUSTDESK_MAIN_IPC=READY`, `RUSTDESK_DISPLAY=READY`, and `RUSTDESK_VNC=READY`.
- Repeated TCP probes succeeded on loopback ports 21115–21119 and 5901 during the diagnostic window.
- Android client force-stop/relaunch test passed; the six server/desktop endpoints stayed open while the client process was stopped.

## Safety / rollback

- No RustDesk keys, IDs, passwords, peer database, firewall policy, Kali rootfs, or KSU/DirtyInit state were modified.
- Existing dirty worktrees were left untouched; this repair is isolated on `fix/rustdesk-reconnect-single-pass-20261229`.
- The live `~/krdnh` entrypoint was patched in place; a byte-for-byte pre-patch backup was not available. The repaired canonical copy is tracked at `scripts/krdnh`. To roll back the repository change, revert this branch commit; do not kill or replace the running service merely to roll back documentation.
