#!/system/bin/sh
# Root-only device-node bind helper. Invoked through KSU su from the manual init.
set -eu
ROOTFS="${1:-/data/local/tmp/kali/rootfs}"
BUSYBOX="${2:-/data/adb/ksu/bin/busybox}"
[ "$(id -u)" = 0 ] || { echo "KALI_CHROOT_ROOT_UID_FAIL" >&2; exit 77; }
[ -d "$ROOTFS/dev" ] && [ ! -L "$ROOTFS" ] || { echo "KALI_CHROOT_ROOTFS_INVALID=$ROOTFS" >&2; exit 69; }
[ -x "$BUSYBOX" ] || { echo "KALI_CHROOT_BUSYBOX_MISSING=$BUSYBOX" >&2; exit 69; }
for node in null zero random urandom; do
  target="$ROOTFS/dev/$node"
  [ ! -L "$target" ] || { echo "KALI_CHROOT_REFUSING_DEV_SYMLINK=$target" >&2; exit 77; }
  [ -e "$target" ] || : > "$target"
  if ! "$BUSYBOX" grep -Fq " $target " /proc/mounts; then
    "$BUSYBOX" mount -o bind "/dev/$node" "$target"
  fi
  [ -c "$target" ] || { echo "KALI_CHROOT_DEVICE_NOT_CHARACTER=$target" >&2; exit 77; }
done
/system/bin/toybox chroot "$ROOTFS" /bin/sh -c 'set -eu; PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; for n in null zero random urandom; do test -c /dev/$n; done; dd if=/dev/urandom of=/tmp/.nss-entropy-probe bs=32 count=1 2>/dev/null; test "$(wc -c </tmp/.nss-entropy-probe)" -eq 32; rm -f /tmp/.nss-entropy-probe'
printf 'KALI_CHROOT_DEVICE_BIND=PASS rootfs=%s nodes=null,zero,random,urandom\n' "$ROOTFS"
