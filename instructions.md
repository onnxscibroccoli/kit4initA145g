# DirtyInit Overlay / Bind-Mount Instructions for SM-A146U (A146USQUKEZJ3)

DirtyInit shell does **not** accept multi-line paste (segfaults). Copy and run **each command separately**.

> **BASELINE ALPHA — MANUAL INITIALIZATION (2026-12-25):** Run SamsungRootKit
> first, then launch DirtyInit from Termux. Once the DirtyInit relay is live,
> the supported command is simply:
>
>     ~/init
>
> The default integrated profile verifies/initializes KernelSU and then invokes
> `scripts/ksu-services-init.sh` to restore OverlayFS, the approved hosts file,
> Broccoli ad-block DNS, DISU, and Kali PRoot support. Sui and NeoZygisk remain
> disabled in this rollback baseline. The KSU/DirtyInit auto-reattach launcher
> `20-dirtyinit-watchdog` has been uninstalled, and its `--install` mode is
> disabled. The unrelated overlay-image backup and Core Automation boot entries
> remain; neither initializes KSU or the services stack. There is no automatic
> KSU reattachment. The command is intentionally manual and idempotent.
>
> On this SM-A146U profile, approved hosts SHA-256 is
> `127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`.
> If SELinux is Enforcing, initialization fails closed. Only when the operator
> explicitly chooses the permissive mode, run:
>
>     BROCCOLI_SETENFORCE_PERMISSIVE=1 ~/init
>
> Use `BROCCOLI_INIT_PROFILE=ksu-only ~/init` for KSU verification without
> starting/reconciling the optional services. Read
> [the baseline-alpha runbook](docs/BASELINE-ALPHA-MANUAL-INIT.md) before
> adapting the integrated profile to another device. Kali is launched after
> initialization with `nh-disu`.

Historical full-profile commands below assume the DirtyInit init shell (`root@init:/ #`). For the baseline-alpha integrated recovery, run the Termux entrypoint at `~/init`.

## Prerequisites

- SamsungRootKit run first (stable session).
- DirtyInit launched from Termux: `~/dirtyinit`
- Scratch partition already present at `/dev/.overlay` (loop device).

## Working Overlays (legacy full integration profile; opt-in only)

These succeed:

```bash
overlay setup /vendor
```

```bash
overlay setup /system_ext
```

```bash
overlay setup /product
```

```bash
overlay status
```

Re-run after every reboot to re-activate.

## /system (root erofs) — Bind-Mount Workaround

Full `overlay setup /system` fails with `MS_PRIVATE ... Invalid argument` because `/` is the shared root mount. Use bind-mounts of individual paths instead.

### 1. Create upper directory structure

```bash
mkdir -p /dev/.overlay/system_bind/etc
```

```bash
mkdir -p /dev/.overlay/system_bind/bin
```

```bash
mkdir -p /dev/.overlay/system_bind/lib64
```

```bash
mkdir -p /dev/.overlay/system_bind/framework
```

(Add more as needed: `priv-app`, `app`, etc.)

### 2. Recommended: bind only /system/etc/hosts

The older directory-bind example mounted a directory containing only `hosts` over all of `/system/etc`, which hides the other files in that directory. Prefer a **file-level bind mount**. This preserves every other file in `/system/etc`.

```bash
mkdir -p /dev/.overlay/system_bind/etc
```

```bash
cp -a /system/etc/hosts /dev/.overlay/system_bind/etc/hosts
```

```bash
mount --bind /dev/.overlay/system_bind/etc/hosts /system/etc/hosts
```

```bash
cat /system/etc/hosts
```

Verify the bind mount with:

```bash
cat /proc/mounts
```

Look for a mount entry whose target is `/system/etc/hosts`. Edit the staged copy under `/dev/.overlay/system_bind/etc/hosts`; changes become visible at `/system/etc/hosts`. The base hosts file is copied unchanged by this procedure. No test hostname is added.

### 3. Single binary example (toybox)

```bash
cp /system/bin/toybox /dev/.overlay/system_bind/bin/toybox
```

```bash
echo "patched" >> /dev/.overlay/system_bind/bin/toybox
```

```bash
mount --bind /dev/.overlay/system_bind/bin/toybox /system/bin/toybox
```

```bash
cat /system/bin/toybox | tail -c 20
```

### 4. Directory bind (example: bin)

After copying what you need into the upper:

```bash
mount --bind /dev/.overlay/system_bind/bin /system/bin
```

Repeat for other directories.

## KernelSU Path (experimental)

The bind-mount method can place a `ksu` / `ksud` binary under `/system/bin` (or a dedicated path) the same way toybox was overlaid.

1. Obtain the matching ksud binary from the SamsungRootKit-packaged versions (KernelSU 3.3.0 or KernelSU-Next 3.4.0 — see `notes/kernelsu-versions.md`).
2. Copy it into the upper:

```bash
cp /path/to/ksud /dev/.overlay/system_bind/bin/ksud
```

```bash
chmod 755 /dev/.overlay/system_bind/bin/ksud
```

```bash
mount --bind /dev/.overlay/system_bind/bin/ksud /system/bin/ksud
```

```bash
ls -l /system/bin/ksud
```

This does **not** load the kernel module by itself; it only makes the userspace binary visible. Full KernelSU still requires the correct module and late-load path that SamsungRootKit is designed to handle. Test carefully.

## Legacy persistence procedure — superseded by ksu-services-init.sh

Bind-mounts and overlays do **not** survive reboot. The current supported post-rollback service attach is:

```bash
bash "$HOME/kit4initA145g/scripts/ksu-services-init.sh"
```

That wrapper synchronizes the repository init to ~/init with a timestamped backup, installs the supported nh-disu wrapper with a backup if needed, and then reattaches the verified services. The manual overlay commands in this file remain historical maintenance reference.

The script checks current overlay status and skips already-active mounts. If the scratch filesystem is not mounted, the first `overlay setup /vendor` attaches the existing `/data/media/0/overlay_scratch.img` through a free loop device and mounts it at `/dev/.overlay`. It then activates `/vendor`, `/system_ext`, and `/product`. The bootstrap does not format, replace, or shrink the image; a smaller valid image may be extended to the configured size.

In the legacy full profile, the approved staged hosts candidate is mandatory default-on. `~/init` verifies SHA-256 `127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954` before file-level binding it to `/system/etc/hosts`. There is no normal opt-out or stock-hosts fallback. A missing candidate or hash mismatch fails closed while preserving any already-active filtering mount.

A periodic Termux runsv backup service maintains one verified last-known-good image at `/storage/3639-6563/overlay-backups/overlay_scratch.img.LKG` plus its `.sha256` manifest. It freezes `/dev/.overlay` through the already-running manual relay, copies, compares SHA-256, runs offline `e2fsck -fn` on the copy, thaws, and atomically replaces the LKG. The older timestamped recovery image is retained. The Termux:Boot hook only starts the unprivileged supervisor and requests a backup; it does not create root or start DirtyInit. For restore, `~/bin/overlay-image-restore --confirm I_ACCEPT_OVERLAY_RESTORE` refuses while mounted. See [the recovery and backup log](notes/overlay-image-recovery-backup-20261218.md).

The bootstrap assumes the DirtyInit CLI is available at `$HOME/dirtyinit`, SamsungRootKit has been run, and the DirtyInit exploit has been triggered so the init relay is live. It does not launch either app or exploit automatically.

## Cleanup (historical only — do not use in normal operation)

Do not unmount `/system/etc/hosts` or `/system/etc` as a cleanup step. The approved hosts bind and Broccoli DNS are required default-on services in the full integration profile. Any emergency maintenance exception must be separately authorized, audited, and followed by restoration and verification of the required defaults.

```bash
overlay teardown /vendor
```

(etc.)

## Historical Reconciliation Log — 2026-12-16 (not current state)

Device: SM-A146U, Android 15 / A146USQUKEZJ3, kernel 6.6.127.

- Re-verified DirtyInit init context: `uid=0(root)`, `context=u:r:init:s0`.
- Re-verified `/dev/.overlay` mounted from `/dev/block/loop101` as ext4 read-write.
- Re-verified active OverlayFS mounts:
  - `/vendor` upper/work: `/dev/.overlay/vendor/upper`, `/dev/.overlay/vendor/work`
  - `/system_ext` upper/work: `/dev/.overlay/system_ext/upper`, `/dev/.overlay/system_ext/work`
  - `/product` upper/work: `/dev/.overlay/product/upper`, `/dev/.overlay/product/work`
- Full `overlay setup /system` remains blocked by the root mount propagation failure (`MS_PRIVATE on /system: Invalid argument`). No root namespace change was attempted.
- Recovered the hosts-file workaround using a **file-level** bind (not the older directory-level bind): created `/dev/.overlay/system_bind/etc/hosts` from the stock file and mounted it onto `/system/etc/hosts`.
- Verified `cat /system/etc/hosts` still returns the stock localhost entries and `/proc/mounts` contains `/dev/block/loop101 /system/etc/hosts ext4 rw`. The bind is active in the current init mount namespace.
- The previous directory-level recipe is unsafe as written because a directory containing only `hosts` would hide other `/system/etc` entries. The file-level recipe above is now the recommended method.
- DirtyInit relay sessions can terminate when invoking `stat`; the successful recovery used `cat`, `cp`, `mkdir`, and `mount` built-ins instead.
- External SD mirroring is not yet established. The SD volume is exFAT (noexec); use an ext4 filesystem inside an image for live upper/work storage or metadata-preserving sync. Do not raw-`dd` a mounted live filesystem.

## Device Notes

- Confirmed: SM-A146U / A146USQUKEZJ3 / kernel 6.6.127
- OverlayFS available (`nodev overlay`)
- SELinux permissive in init shell
- Scratch already mounted at `/dev/.overlay`

## Historical Reconciliation — 2026-12-18 (superseded by the approval and mandatory default-on policy below)

- Scratch image recovered; original hash preserved as `640e08f9ebed8657677e956f0e77711fa898b36900be72d0a48e69094c73547a`.
- Clean repaired copy installed after offline validation; original retained separately.
- DirtyInit loop-node fix: loop101 is major 7, minor 808; old minor 101 caused `ENXIO`.
- Verified `/dev/.overlay` ext4 RW and OverlayFS RW on `/vendor`, `/system_ext`, and `/product`.
- Periodic frozen image backups run every 30 minutes to `/storage/3639-6563/overlay-backups`; see the recovery note for hashes and restore procedure.
- `/system/etc/hosts` remains stock; no bind mount is active. The staged candidate is not approved or installed.

**Disclaimer**: Research / educational use only. Temporary root. Use at your own risk.


## Historical full-profile default-on behavior — 2026-12-18 (temporarily bypassed by KSU-only recovery)

Run `~/init` from Termux only after the manual DirtyInit relay is live. It verifies the relay identity, checks/recoveries the unmounted scratch image from the manifest-verified SD LKG when needed, verifies the three OverlayFS targets, activates the approved hosts file as a mandatory default, starts the complete existing DNS stack, and tests blocked and upstream DNS answers. It then attempts a frozen, verified single-LKG backup. If freezing `/dev/.overlay` fails, the bootstrap reports the backup as deferred, retains the previous LKG, and still completes the already-verified filtering startup; it never copies a live mounted image. There is no `--disable-hosts` option. Do not run `e2fsck` against the mounted source image.

Recovery regression tests: `scripts/test-overlay-image-recover`. The helper uses isolated temporary ext4 fixtures and covers missing/corrupt recovery, mounted-image refusal, and invalid-manifest failure.


## Normative full-profile default-on policy — 2026-12-19

This policy applies when the full integration profile is intentionally selected. The temporary KSU-only recovery profile bypasses service startup/reconciliation while preserving any already-active filtering state. The approved hosts candidate (SHA-256 `127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954`) must be bound at `/system/etc/hosts` on every successful normal bootstrap, and Broccoli DNS must start and pass its listener/query checks. Do not remove the bind, fall back to stock hosts, disable the DNS orchestrator, or introduce a `--disable-hosts` switch. If the approved candidate or resolver is unavailable, report failure/degraded status and preserve the existing filtering state; never silently downgrade. See [the normative policy and companion roadmap](docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md).
