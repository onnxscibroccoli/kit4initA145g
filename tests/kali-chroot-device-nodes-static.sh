#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WRAPPER="$ROOT/scripts/ensure-kali-chroot-devices.sh"
HELPER="$ROOT/scripts/ensure-kali-chroot-devices-root.sh"
INIT="$ROOT/scripts/ksu-services-init.sh"
fail() { echo "FAIL: $*" >&2; exit 1; }
bash -n "$WRAPPER" "$INIT" || fail "shell syntax"
sh -n "$HELPER" || fail "root helper syntax"
grep -Fq 'KSU_SU_BIN' "$WRAPPER" || fail "KSU root provider"
grep -Fq 'mount -o bind' "$HELPER" || fail "bind mount device nodes"
for node in null zero random urandom; do grep -Fq "$node" "$HELPER" || fail "missing /dev/$node"; done
grep -Fq 'KALI_CHROOT_DEVICE_BIND=PASS' "$HELPER" || fail "runtime pass marker"
grep -Fq 'ensure-kali-chroot-devices.sh' "$INIT" || fail "manual KSU init hook"
! grep -Eq 'umount|kill |sv (up|down)|restart' "$HELPER" || fail "helper must not stop services or unmount"
echo "KALI_CHROOT_DEVICE_NODES_STATIC=PASS"
