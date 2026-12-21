# Termux CLI, reboot restoration, BusyBox and Kali NetHunter

**Status:** documentation and integration blueprint. No current device inspection was performed.

## 1. Operating model

Kit is designed to be usable from Termux, not only through the Android Manager. The primary operator interface is shell scripts and commands. DISU Manager is an optional approval/management UI; it does not replace the CLI or override broker authorization.

Three layers must remain distinct:
1. **External app / manual DirtyInit activation:** operator launches the supported SamsungRootKit/DirtyInit workflow and initializes the temporary init-context relay after reboot. Termux:Boot cannot create this privilege.
2. **Termux bootstrap:** after the relay is live, `~/init` reconciles the scratch filesystem, overlays, hosts bind, DNS and safe backup.
3. **DISU broker:** app_process DEX broker plus JNI pipe/PTY backend, `su` shim and `disu-ctl`. It remains default-deny and independently enforces peer credentials and grants.

Important: the committed `init` script currently reconciles OverlayFS, hosts, DNS and image backup, but does not start or health-check the detached DISU broker. Production broker deployment was performed separately. Full one-command restoration is a target, not a verified current behavior.

## 2. Termux CLI command map

### DirtyInit and mount diagnostics
```bash
"$HOME/dirtyinit" id
"$HOME/dirtyinit" mount
"$HOME/dirtyinit" overlay status
"$HOME/dirtyinit" overlay setup /vendor
"$HOME/dirtyinit" overlay setup /system_ext
"$HOME/dirtyinit" overlay setup /product
```

Do not attempt a full `overlay setup /system`: the shared-root mount propagation failure is documented. The approved hosts path uses a file-level bind at `/system/etc/hosts`, not a directory bind over `/system/etc`.

### Bootstrap, DNS and backup
```bash
cd "$HOME/kit4initA145g"
"$HOME/init"
"$HOME/kit4initA145g/scripts/start-broccoli-dns.sh"
"$HOME/kit4initA145g/scripts/stop-broccoli-dns.sh"
"$HOME/bin/overlay-image-backup"
"$HOME/bin/overlay-image-restore" --confirm I_ACCEPT_OVERLAY_RESTORE
```

Path mismatch to resolve: current `init` defaults `BROCCOLI_DNS_START` to `$HOME/broccoli-dns/start.sh`, while the repository tree contains `scripts/start-broccoli-dns.sh`. The deployed path must be aligned or explicitly exported; do not assume the default path is correct without checking.

### DISU CLI (after broker startup)
```bash
disu-ctl status
disu-ctl list
disu-ctl log --tail 50
su -c 'id'
```

CLI use does not bypass policy. A request without a valid grant is denied or queued for explicit Manager approval. Never enable allow-all for convenience.

## 3. Reboot restoration and staged files

| Component | Survives reboot? | Required action |
|---|---|---|
| Git checkout and source | Yes, if in persistent Termux storage | Verify branch/commit and integrity |
| DirtyInit and stable DEXEC files | Files persist; relay does not | Verify executable bit and SHA-256; manually initialize relay |
| DISU DEX/JAR, JNI, `su`, `disu-ctl` | Files persist only if staged in persistent storage | Verify manifest/checksums and ABI/API |
| Hosts backing file / DNS configs | Persistent if stored in image or persistent storage | Reattach/reconcile after relay |
| SD LKG image and manifest | Yes, subject to SD availability | Verify hash and offline ext4 consistency |
| DirtyInit relay and init context | No | Launch external app workflow after reboot |
| Loop attachment, `/dev/.overlay`, overlays and hosts bind | No | Recreate through `~/init` |
| DNS processes and firewall rules | No | Start and verify through bootstrap |
| Detached DISU broker/socket | No | Start and verify through future bootstrap integration |

Required sequence:
1. Operator launches the external SamsungRootKit / DirtyInit app and manually initializes the relay.
2. Operator opens Termux and runs `~/init`.
3. Bootstrap verifies `uid=0` and `u:r:init:s0` before privileged operations.
4. Bootstrap reconciles the existing image and mounts without formatting or replacing the image.
5. Bootstrap verifies the three OverlayFS targets, approved hosts hash/bind, DNS listeners and query behavior.
6. **Required future step:** verify staged DISU artifact manifest; start the broker only if no healthy broker is listening; verify socket/PID ownership and policy; verify `disu-ctl status`. Never kill/restart a healthy broker on repeated init.
7. Termux backup service may take a freeze-safe LKG snapshot. On freeze failure, defer and preserve the previous LKG.

Termux:Boot is unprivileged. The current hook starts the Termux runsv supervisor and requests a backup; it does not initialize DirtyInit or DISU.

### Artifact manifest
Stage DISU runtime under a persistent private Termux path, not solely under volatile `/data/local/tmp`. Record source repo/branch/commit, CI run, ABI/API, artifact names, SHA-256, owner/mode, destination paths, protocol version, socket path and rollback identity. Verify all digests before launch. Do not replace a healthy production broker.

## 4. Existing tools and toolchain

- Termux shell and package manager.
- Shizuku / rish bridge as a separate tool; the proven DirtyInit flow launches the extracted CLI from Termux, not through rish.
- DirtyInit commands: identity, mount inspection, OverlayFS setup/status, bind mount, sync/freeze and hash operations as documented in `instructions.md`.
- Stable DEXEC wrapper for system-binary invocation, argv preservation and child exit/signal propagation.
- Android Toybox baseline.
- dnsmasq + dnsproxy with DNS-over-TLS; IPv4 interception verified; IPv6 loopback resolver verified; arbitrary external IPv6 interception not proven.
- DISU `su` shim, broker RPC and `disu-ctl` CLI.

## 5. BusyBox integration

**Status: PROPOSED / NOT YET INTEGRATED in Kit.** Toybox is Android's built-in toolbox, but is not a complete substitute for BusyBox compatibility.

Target design:
- Provide a pinned ARM64 BusyBox binary as an optional CLI tool.
- Prefer reproducible source build or verifiable upstream release; record source commit/version, config, toolchain and SHA-256.
- Stage first in a persistent Termux-owned tools directory. Use an explicit private PATH prefix; do not replace `/system/bin/toybox` or globally alter Android PATH.
- Validate `busybox --list` and a curated applet suite (ash, awk, sed, grep, find, xargs, tar, gzip, sha256sum and supported mount-related applets).
- Test applets separately in Termux user context and intended DISU context. BusyBox does not grant root or bypass SELinux/Android restrictions.
- Consider privileged path exposure only after tests, with file-level bind or DISU-scoped PATH. Never overwrite Toybox.

Acceptance:
- [ ] Build/pin trusted ARM64 artifact and record provenance/checksum.
- [ ] Add Termux install/stage script with overwrite guard and rollback.
- [ ] Test applets in user and DISU contexts.
- [ ] Add BusyBox version/hash and supported applets to README and artifact manifest.

## 6. Kali NetHunter / chroot integration

**Status: SOURCE_DOCUMENTED historical installation assets; NOT YET integrated into Kit.**

The Broccoli Core filesystem discovery report (`broccoli-core/reports/FS_DISCOVERY.md`) historically recorded these Termux-home artifacts:
- `~/install-nethunter-termux`
- `~/kali-nethunter-rootfs-full-arm64.tar.xz` (about 2.30 GB in that historical inventory)
- `~/kali-arm64/`
- `~/kali-tty`

This is historical filesystem evidence, not a current device audit and not proof that the chroot remains complete or boots. Recover and inspect the installer/rootfs before claiming support.

### Intended architecture
- NetHunter is a separate optional chroot integration, not part of mandatory DirtyInit/DISU startup.
- A launcher preflights the manually initialized relay, DISU authorization, rootfs path and required mounts.
- Provide an unprivileged Termux mode where possible. Privileged Android-wide access requires an explicit audited DISU grant.
- UID 0 inside the chroot does not by itself prove full Android root. Verify UID/GID, capabilities, mount namespace and visible Android paths.
- Bind only documented paths required by a task; never bind all of Android `/` by default.
- Keep setup reversible; preserve rootfs contents and verify archive/rootfs hashes.
- Do not run the NetHunter installer or modify the rootfs during normal `~/init`.

### Planned CLI surface (not shipped)
```bash
kit-nethunter status
kit-nethunter check
kit-nethunter start --mode user
kit-nethunter start --mode disu-root --grant-id <explicit-grant>
kit-nethunter stop
kit-nethunter mounts
```

Acceptance:
- [ ] Inspect preserved installer, rootfs archive, extracted `kali-arm64` and `kali-tty`.
- [ ] Record hashes, version, architecture, path and provenance.
- [ ] Implement read-only preflight/status first.
- [ ] Implement reversible unprivileged chroot launch.
- [ ] Design DISU-authorized root launch with strict command/path scope.
- [ ] Validate proc/sys/dev mounts, Android path visibility, DNS and cleanup.
- [ ] Add CI tests and device acceptance log.
- [ ] Update README, instructions and progress ledger before marking complete.

## 7. Engineering priority

1. Correct Termux CLI and boot lifecycle documentation.
2. Persistent DISU artifact staging and manifest verification.
3. Idempotent DISU broker start/health check in `~/init`, after external relay activation.
4. Resolve the DNS startup path mismatch.
5. BusyBox provenance, staging and CLI tests.
6. NetHunter rootfs inventory and safe preflight.
7. Reversible chroot launcher and explicit DISU authorization.
8. Device acceptance only after the operator initializes DirtyInit through the external app.

No reboot persistence, BusyBox deployment or NetHunter launcher is complete until its acceptance tests pass.