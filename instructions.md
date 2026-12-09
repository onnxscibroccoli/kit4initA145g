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

### 2. Proof-of-concept: /system/etc/hosts

```bash
cp -a /system/etc/hosts /dev/.overlay/system_bind/etc/
```

```bash
echo "192.168.1.1     test-bind-worked" >> /dev/.overlay/system_bind/etc/hosts
```

```bash
mount --bind /dev/.overlay/system_bind/etc /system/etc
```

```bash
cat /system/etc/hosts
```

You should see the extra line. Confirmed working on this device.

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

Bind-mounts and overlays do **not** survive reboot. Re-apply the relevant `overlay setup` and `mount --bind` commands after each boot (or wrap them in a script under `/data` or `/dev/.overlay`).

## Cleanup

```bash
umount /system/etc
```

```bash
overlay teardown /vendor
```

(etc.)

## Device Notes

- Confirmed: SM-A146U / A146USQUKEZJ3 / kernel 6.6.127
- OverlayFS available (`nodev overlay`)
- SELinux permissive in init shell
- Scratch already mounted at `/dev/.overlay`

**Disclaimer**: Research / educational use only. Temporary root. Use at your own risk.
