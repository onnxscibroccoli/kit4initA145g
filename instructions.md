# DirtyInit Overlay / Bind-Mount Instructions for SM-A146U (A146USQUKEZJ3)

DirtyInit shell does **not** accept multi-line paste (segfaults). Copy and run **each command separately**.

All commands below are run inside the DirtyInit init shell (`root@init:/ #`).

## Prerequisites

- SamsungRootKit run first (stable session).
- DirtyInit launched from Termux: `~/dirtyinit`
- Scratch partition already present at `/dev/.overlay` (loop device).

## Working Overlays (full OverlayFS)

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

## Persistence

Bind-mounts and overlays do **not** survive reboot. The repository now includes an idempotent Termux bootstrap script at [init](init).

Install/run it from Termux:

```bash
cp /path/to/kit4initA145g/init ~/init
chmod 700 ~/init
~/init
```

The script checks the current overlay status and skips already-active mounts. If the scratch filesystem is not mounted, the first `overlay setup /vendor` invokes DirtyInit's existing scratch-image setup path, which finds the existing `/data/media/0/overlay_scratch.img`, attaches it to a free loop device, and mounts it at `/dev/.overlay`. It then activates `/vendor`, `/system_ext`, and `/product`, and restores the file-level hosts bind if absent. It never formats, resizes, or replaces the image.

The script was executed twice in the current session. The second run skipped all three active overlays and the existing hosts bind without attempting to stack mounts. A post-reboot run has not yet been tested; the reboot path is supported by the inspected DirtyInit scratch setup implementation but still requires a real reboot validation.

The bootstrap assumes the DirtyInit CLI is available at `$HOME/dirtyinit`, SamsungRootKit has been run, and the DirtyInit exploit has been triggered so the init relay is live. It does not launch either app or exploit automatically.

## Cleanup

```bash
umount /system/etc
```

```bash
overlay teardown /vendor
```

(etc.)

## Reconciliation Log — 2026-12-16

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

**Disclaimer**: Research / educational use only. Temporary root. Use at your own risk.
