# NetHunter local RustDesk deployment

**Feature branch:** `feat/nethunter-rustdesk-local`  
**Target:** Samsung Galaxy A14 5G SM-A146U, Android 15, arm64-v8a  
**Scope:** Local-only RustDesk Server OSS + RustDesk Android client/host + optional local Kali desktop client.

## Design

- `hbbs` is the RustDesk ID/rendezvous service on TCP/UDP 21116 (with TCP 21115 NAT test and TCP 21118 WebSocket).
- `hbbr` is the relay service on TCP 21117 (with TCP 21119 WebSocket).
- Both server processes run natively in Termux on Android. They do not run in OCI, Grokbot, Grasshopper, or a remote VM.
- The Android RustDesk application is the endpoint. Its ID/relay settings point to loopback on the same phone.
- NetHunter KeX is a separate local-display path for the Kali XFCE desktop. KeX is not the RustDesk transport.
- The server identity lives under `~/.local/share/broccoli-local-remote/server/`. The private `id_ed25519` and runtime database/logs must never be committed.

## Local-only boundary

The pinned OSS 1.1.16 binaries listen on wildcard addresses; the loopback bind flag is documented as available only in 1.1.17+. The 1.1.17 source line was still marked unreleased during this implementation. To avoid exposing the service, the DISU root helper installs the dedicated `BROCCOLI_RD_LOCAL` chain in both IPv4 and IPv6 INPUT paths:

1. traffic arriving on `lo` is accepted;
2. other inbound traffic to RustDesk ports TCP 21115–21119 and UDP 21116 is dropped;
3. unrelated firewall chains and rules are not flushed or rewritten.

The rule set is a compensating control for the 1.1.16 wildcard bind. A separate negative test from another device is still required before claiming externally unreachable. Do not enable port forwarding, public DNS, a tunnel, or an external relay during this phase.

No Google OAuth, account login, permanent password, or VNC password is part of the local-only setup. The RustDesk public key is still required as the server's cryptographic trust anchor; it is not a user password. The private key stays on the phone.

## Install and operate

Run from the Kit4initA145g checkout on the phone:

```sh
sh scripts/nethunter-rustdesk-install-server.sh
```

Install the manager to the Termux user path (the installer is deliberately separate from server startup):

```sh
install -m 700 scripts/nethunter-rustdesk-local.sh "$HOME/.local/bin/broccoli-local-rustdesk"
```

Start/status/stop:

```sh
"$HOME/.local/bin/broccoli-local-rustdesk" start
"$HOME/.local/bin/broccoli-local-rustdesk" status
"$HOME/.local/bin/broccoli-local-rustdesk" logs
"$HOME/.local/bin/broccoli-local-rustdesk" stop
```

The manager requires the existing DISU bridge at `/data/local/tmp/disu/bin/su` for firewall operations and the already-installed Termux `termux-services`/runit supervisor. It creates down-marked `rustdesk-hbbs` and `rustdesk-hbbr` service directories; the down markers prevent automatic startup when Termux's service daemon starts. `start` applies the IPv4/IPv6 firewall first, starts hbbs so the persistent keypair exists, then starts hbbr with the same public key via `-k` to enable relay key validation. `stop` downs both runit services before removing the firewall. Runit supervises/restarts the processes and keeps logs under the local state directory.

No KSU `~/init` integration, Termux:Boot hook, or reboot hook is installed in this phase. Termux's existing service daemon may start runsvdir when Termux opens, but the RustDesk services remain down until the explicit manager `start` command removes their down markers. Keep startup manual until stop/start, application registration, and reconnect tests pass.

## RustDesk Android application settings

In **Settings → ID/Relay server**:

| Field | Value |
|---|---|
| ID server | `127.0.0.1:21116` |
| Relay server | `127.0.0.1:21117` |
| API server | blank (OSS) |
| Key | exact contents of server `id_ed25519.pub` |

Save the dialog in the application, force-stop/reopen RustDesk, and confirm the fields persist. The same Android app instance retains its existing device identity. Do not clear app data; the previous app configuration and peer list were backed up locally before the server settings were changed. Do not commit `RustDesk.toml`, `RustDesk2.toml`, app backups, peer files, or the private server key.

To host/control the Android screen, RustDesk still requires Android's screen-capture consent and Accessibility input service. Those are OS-level human consent gates; do not silently grant or bypass them. The app can register to the local server without those permissions, but a remote-control session cannot be accepted as proven until both are configured and a second RustDesk client connects.

## Current device checkpoint — 2026-12-25 EST

### VERIFIED_BY_EXECUTION

- Phone identity: SM-A146U / Android 15 / ARM64.
- RustDesk Android package `com.carriez.flutter_hbb`, version 1.5.0, launched successfully.
- The Connection page's `Remote ID` field showed a previously saved Grasshopper peer ID; this is **not** the phone's own RustDesk ID. The Android host ID has not yet been read from the Share screen tab.
- The app's ID/Relay dialog displayed ID server `127.0.0.1:21116`; its key field matched the server's `id_ed25519.pub`. The app config file contains relay server `127.0.0.1:21117`. The final Save/relaunch state is still NOT_PROVEN.
- RustDesk Server OSS 1.1.16 ARM64 archive SHA-256 verified:
  `6a4ae3c5ca257a4278ded72fd17eb2ca4eeb0356a5425e63a3e7fcb0ec6c155c`.
- Initial detached-process smoke test started hbbs/hbbr and TCP loopback checks passed on 21116 and 21117; a later status check found those detached processes had exited. The versioned manager was therefore changed to use the device's existing runit supervisor rather than relying on detached shells.
- The device has `termux-services` 0.13-1 installed and an active `runsvdir`.
- The versioned runit manager was downloaded from immutable Git commit `0198f643e8f8ca8b1a6c3e07e2710ac836affd24`; its Git blob SHA-1 was checked against the repository before installation.
- `rustdesk-hbbs` and `rustdesk-hbbr` are now supervised by runit. A follow-up check 258 seconds after startup reported both as `run`; loopback TCP checks passed on 21116 and 21117 after the manager command exited.
- The manager verified hbbs relay target `127.0.0.1:21117` and verified the hbbr process command line includes `-k` with the exact server public key.
- IPv4 and IPv6 `BROCCOLI_RD_LOCAL` firewall rules passed root verification: six INPUT hooks per address family, with loopback ACCEPT followed by DROP for all other ingress to RustDesk ports.
- RustDesk server identity is persisted locally; private key remains under the phone's local server directory.

### NOT_PROVEN / REMAINING GATES

- The hbbs SQLite `peer` table contained zero rows at the last check. Android app registration/heartbeat to this server is therefore **NOT_PROVEN**, even though the UI shows the intended server address and key.
- The RustDesk ID/Relay dialog's final save confirmation and post-relaunch persistence have not yet been captured as a completed test.
- The previous hbbr process was started without `-k`; it is now stopped. The runit manager requires the matching public key on relay startup, but the new runit deployment and relay-key validation are not yet verified on-device.
- External ingress rejection has not been tested from another device. Firewall structure is verified; network-level negative test is pending.
- KeX/XFCE visual connection, RustDesk Android screen-capture consent, Accessibility input service, and an actual second-client remote-control session are not yet verified.
- Reboot persistence is not tested and no reboot is requested by this feature.

## Kali ARM64 desktop client

The optional Kali-side RustDesk desktop client is pinned to official RustDesk
1.5.5 ARM64 Debian package:

- Asset: rustdesk-1.5.5-aarch64.deb
- SHA-256: 3d9e5f106b7844a306f6b7041075c47510693b62b3aff3b37d69edb99e5d2520
- Install entrypoint: scripts/nethunter-rustdesk-install-client.sh

The installer downloads into Termux's private cache, verifies the official
asset checksum and Debian package identity, then installs into the existing
Kali PRoot rootfs. It does not start the GUI or enable a system service. Launch
rustdesk from an already-running Kali KeX terminal so the client inherits the
active display environment.

### PRoot package-write prerequisite

The existing Kali rootfs is stored under /data/local/tmp/kali/rootfs and its
directories are owned by Android's shell account. PRoot guest UID 0 is
emulated; it does not bypass Android filesystem DAC. Consequently, apt-get
cannot create /var/lib/apt/lists/lock and package installation fails with
Permission denied even though id inside Kali reports UID 0.

Before installing packages, run:

    sh scripts/nethunter-rustdesk-prepare-proot.sh --check
    sh scripts/nethunter-rustdesk-prepare-proot.sh --apply
    sh scripts/nethunter-rustdesk-prepare-proot.sh --check

The explicit --apply operation uses the DISU root bridge to change only
rootfs directory group ownership to the Termux app's primary group and add
group rwx to directories. It does not change file ownership, file modes,
file contents, or symlinks. A mode/owner/group manifest is written under
~/.local/state/kit-nethunter/; --restore reverts the directory metadata.
Do not use broad recursive chown or chmod over the rootfs.

### Android memory-pressure guard

Android ApplicationExitInfo recorded repeated LOW_MEMORY exits for Termux,
ChatGPT, and the RustDesk Android app. The RustDesk server manager therefore
refuses a new server start below 500 MB MemAvailable or 1.2 GB SwapFree. The
Kali client installer uses higher thresholds (768 MB MemAvailable and 1.25 GB
SwapFree) before running apt-get. These are conservative safety gates, not
guarantees that Android will preserve any app. The GUI should be launched only
after memory pressure has recovered.

## Acceptance sequence

1. Run installer and syntax/static tests.
2. Start manager; verify process identity, ports, firewall, public/private key permissions, and logs.
3. Save Android ID/Relay settings in the app; relaunch; verify key and server addresses persisted.
4. Confirm hbbs registers the Android endpoint (server-side peer record/log evidence, not merely a displayed ID).
5. Configure Android screen capture and Accessibility through explicit OS prompts.
6. Prepare Kali PRoot directory-group access with the reversible helper, install the pinned ARM64 RustDesk 1.5.5 client, and bring up KeX/XFCE only after the memory guard passes.
7. Connect from that second client to the Android endpoint and verify screen/input behavior. If the second client cannot run on-device, use a separate device on the same local network only after a deliberately scoped local-network test.
8. Test service stop/start and app relaunch; only then consider a guarded manual `~/init` integration. No boot hook is part of this branch.

## Evidence labels

Use `VERIFIED_BY_EXECUTION`, `SOURCE_DOCUMENTED`, `MODELED`, `PROPOSED`, `NOT_PROVEN`, and `UNAVAILABLE` literally. Do not promote a UI field display, a listening socket, or a process PID into proof of a successful remote-control session.


## Cold-start resource guard and idempotent start — 2026-12-28

The manager's `start_server()` now checks whether both runit services and their expected listeners are already healthy **before** applying the cold-start resource guard. Repeating `start` against a healthy running server therefore reports status instead of returning `BLOCKED_LOW_MEMORY` merely because free swap has fallen since startup. The resource guard still applies before any cold start; its memory/swap thresholds were not lowered by this change.

The script defaults remain MemAvailable 262144 kB and SwapFree 524288 kB. The historical prose elsewhere in this document that states 500 MB / 1.2 GB is still a documentation mismatch pending a separately approved threshold decision. At the 2026-12-28 live samples, SwapFree was below both values, so a cold start may correctly fail closed. Capture live `RUSTDESK_SERVER_MIN_*` overrides, PSS, memory PSI, and a controlled start result before changing those thresholds.

Static regression test `tests/nethunter-rustdesk-static.sh` now asserts that the healthy-status check precedes the resource gate. This is a source-level idempotence fix; it does not prove the device's current cold-start overrides or a RustDesk client first-frame connection.


GitHub Actions workflow `.github/workflows/nethunter-rustdesk-static.yml` passed on commit `e56f682a41b68616fb37bf737fa7aa660b5039cb`, run `52426199235`. This validates shell syntax and static/PRoot permission regressions; it does not validate live Android memory overrides or the RustDesk client first frame.
