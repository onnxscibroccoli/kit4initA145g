# Android Termux / Kali storage and browser audit — 2026-12-26

## Status

- RDC was responsive for the initial inventory, then stopped returning commands. The device registration still reports Online, but its last check-in is stale.
- Internal `/data`: 98% used, approximately 1.3 GiB free at the latest RDC read-only query (2026-12-26).
- External SD `/storage/3639-6563`: approximately 92 GiB free.
- Canonical Kali rootfs: `/data/local/tmp/kali/rootfs`, Kali Rolling 2025.4.
- Nested duplicate candidate: `/data/local/tmp/kali/rootfs/kali-arm64`, measured 844 MiB. Not moved or deleted.
- Chromium is installed in the canonical rootfs: `143.0.7499.109-1`.
- Firefox ESR, Node.js/npm, and Playwright Core are not installed; existing Chromium 143 is available.
- No package installation, rootfs deletion, backup deletion, or server auto-start was performed.

## Filesystem contract

The machine-readable setup contract (`docs/AGENT-SETUP.md`) identifies:

| Purpose | Canonical location |
|---|---|
| Termux home | `/data/data/com.termux/files/home` |
| Termux prefix | `/data/data/com.termux/files/usr` |
| Project checkout | `$HOME/kit4initA145g` |
| Main manual bootstrap | `$HOME/init` |
| Kali rootfs | `/data/local/tmp/kali/rootfs` |
| Optional rootfs override | `$HOME/kali-arm64` via `KIT_NH_ROOTFS` |
| PRoot | `/data/local/tmp/kali/bin/proot` |
| PRoot private library | `$HOME/.local/lib/kali-proot/libtalloc.so.2` |
| PRoot temp/cache | `$HOME/.cache/kali-proot` |
| DISU socket | `/data/local/tmp/disu/su.sock` |

The human quickstart warns not to move/delete the only rootfs copy until a staged path is validated. PRoot guest UID 0 is not Android host root. The runtime split is deliberate: XFCE/Xvnc in PRoot; RustDesk host in the KernelSU-authorized chroot.

Historical evidence: `broccoli-core/reports/FS_DISCOVERY.md` (2026-07-07) recorded a 2.4 GiB Termux prefix, 6.4 GiB Termux home, a `$HOME/kali-arm64` directory, and a 2,304,021,600-byte rootfs tarball. These are historical values only and must not be assumed to exist in the December 26 filesystem.

## Duplicate-rootfs finding

A complete Kali 2025.4 tree exists nested at `/data/local/tmp/kali/rootfs/kali-arm64` (844 MiB). The active `scripts/kit-nethunter` resolver selects `/data/local/tmp/kali/rootfs` when that canonical rootfs exists and has an executable shell. The nested tree is a duplicate candidate, not proof of an unused directory.

Before reclaiming it:

1. Verify no live process command line, `/proc/<pid>/root`, cwd, or executable references it.
2. Verify no mount, bind mount, symlink, PRoot environment, `KIT_NH_ROOTFS`, runit service, startup script, or config points into it.
3. Compare package manifests, configuration, timestamps and unique data with the canonical rootfs.
4. Create a metadata-preserving tar archive on external SD, verify listing and scratch extraction, and record SHA-256.
5. Rename/quarantine the nested tree and run RustDesk/Kali acceptance. Delete only after quarantine survives a reboot and manual recovery.

The first action is archive-and-quarantine, not deletion. No cleanup has been executed.

## Storage recovery gate

The RustDesk healthcheck requires at least 2 GiB free and utilization below 90% before low-memory remediation. Latest `/data` is 98% used with approximately 1.3 GiB free, so the gate is not met.

On a 48 GiB filesystem, reducing utilization below 90% requires roughly 4.8 GiB free. From the latest measurement, reclaiming roughly 3.6 GiB more is needed to get safely below 90% use. The nested 844 MiB tree is not enough by itself.

When RDC returns, measure these targets individually, excluding mounted `proc`, `sys`, and `dev`:

- nested `rootfs/kali-arm64`;
- Kali `/var/cache/apt/archives` and `/var/lib/apt/lists`;
- Kali `/root/.cache`, `/root/captures`, and log directories;
- Termux `$HOME/.cache`, npm/pip caches, and project bootstrap caches;
- rootfs tarballs and duplicate checkout/worktree directories.

Never remove working Git repositories, active rootfs data, RustDesk stock-library backups, KSU/DirtyInit/DISU payloads, hosts/DNS artifacts, rollback manifests, private keys, or user files based only on directory names. Archive candidate worktrees and backups before removal. Do not run broad `rm -rf`, `apt autoremove`, or cache deletion until each target is classified.

## Firefox and browser automation plan

### Firefox

Kali Rolling publishes `firefox-esr`; it is not installed. Install it only after storage recovery and a fresh simulated dependency-size calculation, using Kali's package manager rather than an arbitrary browser tarball.

### Playwright / Grasshopper

Grasshopper `docs/APPLICATION_INTELLIGENCE.md` defines observe/model/plan/act/verify and semantic Playwright locators. However, its `package.json` exposes scripts but does not declare Playwright dependencies, and repository code search did not locate a Playwright adapter implementation. The documentation claim that an adapter is included is not yet reconciled with source/package evidence.

`broccoli-core/docs/TERMUX_LIVE_SCRAPE.md` documents Chromium + CDP and a one-browser resource policy. The canonical Kali rootfs already has Chromium 143. The low-footprint path is:

1. Install Node `playwright-core` in Termux after verifying Node/npm and storage.
2. Launch existing Kali Chromium as one headed browser under XFCE, with CDP bound only to `127.0.0.1`.
3. Connect Playwright over loopback CDP; keep one instance and stop it after 60 seconds idle.
4. Implement/verify the Grasshopper adapter and dependency manifest before claiming end-to-end integration.

Firefox ESR is for normal GUI browsing. Playwright's Firefox build is patched; do not assume distro Firefox ESR is a compatible Playwright-managed Firefox executable. Use Chromium/CDP for initial automation.

## Manual startup contract

`scripts/initrdknh` is present on the active branch and installed as `~/initrdknh`. After an actual phone reboot, `BROCCOLI_INIT_PROFILE=ksu-only ~/initrdknh start`, `~/rust-init start/status`, and `~/initrdknh check` passed. The current-boot authorization gate is enforced; `AUTOSTART=DISABLED_BY_DESIGN`. Manual post-reboot initialization is VERIFIED_BY_EXECUTION; automatic startup is intentionally not configured.

## Next device-side sequence when RDC reconnects

1. Re-establish responsive RDC without killing its transport process.
2. Run targeted rootfs/home size inventory with pseudo-filesystems excluded.
3. Verify no process/mount/config references to nested `kali-arm64`.
4. Archive and verify the nested rootfs on external SD; quarantine it; re-run RustDesk/Kali.
5. Audit tarballs, caches and duplicate checkout trees with file-level manifests; archive before removal.
6. Reach <90% `/data` use and >=2 GiB free, then repeat the resource baseline.
7. Firefox ESR 153.8.0esr is installed and running in the existing Kali XFCE display. Install Playwright Core and websocket-client using the corrected Grasshopper route; verify one loopback-only Chromium/CDP instance and semantic adapter. The attempted Kali Python binding install is blocked by an outstanding dpkg frontend lock; do not remove lock files or interrupt RustDesk services.
8. Install `~/initrdknh`, run it manually, verify service stays inactive before manual invocation after reboot, then verify live screen/input and reconnection.

No step above should auto-start RustDesk at Android boot.


Documentation correction: the existing `broccoli-core/docs/TERMUX_LIVE_SCRAPE.md` contained an invalid Python install command (`pip install playwright-core`). A draft documentation correction is tracked in [broccoli-core PR #137](https://github.com/onnxscibroccoli/broccoli-core/pull/137): Node uses `playwright-core`; Python uses `playwright`. The PR documents loopback-only CDP to the existing Chromium instance and avoids downloading another browser bundle.

## 2026-12-26 recovery update

- Termux directional extra keys restored: `extra-keys-style = arrows-all` and explicit `LEFT`, `DOWN`, `UP`, `RIGHT` buttons. `termux-reload-settings` completed.
- Firefox ESR `153.8.0esr-2` is installed and running in Kali on the existing XFCE display `:1`; the Firefox window is mapped at 1280x669.
- RustDesk `rustdesk-desktop`, `rustdesk-hbbs`, and `rustdesk-hbbr` services remained up during this recovery. No RustDesk service restart/kill was issued.
- Browser automation bindings are NOT_PROVEN: the Python Playwright/WebSocket apt transaction is incomplete and dpkg reports frontend lock PID 3414. Lock files were not removed. Resolve the live lock owner safely before retrying package configuration.
- External RustDesk peer first-frame and input round-trip remain NOT_PROVEN; device-side server/GUI/XFCE/Firefox are running.
