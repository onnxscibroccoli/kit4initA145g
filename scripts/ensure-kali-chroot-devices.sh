#!/data/data/com.termux/files/usr/bin/bash
# Restore Android device nodes required by NSS/Firefox inside the Kali chroot.
# Called only by the manually invoked KSU services initializer; no boot hook.
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOTFS="${KIT_NH_ROOTFS:-/data/local/tmp/kali/rootfs}"
SU_BIN="${KSU_SU_BIN:-$(command -v su 2>/dev/null || true)}"
BUSYBOX="${KIT_NH_BUSYBOX:-/data/adb/ksu/bin/busybox}"
ROOT_HELPER="$SCRIPT_DIR/ensure-kali-chroot-devices-root.sh"
fail() { printf 'KALI_CHROOT_DEVICES=FAIL reason=%s\n' "$*" >&2; exit 1; }
[[ "$ROOTFS" == /* && -d "$ROOTFS" && ! -L "$ROOTFS" ]] || fail "invalid rootfs: $ROOTFS"
[[ -x "$SU_BIN" ]] || fail "KernelSU su unavailable: $SU_BIN"
[[ -r "$ROOT_HELPER" ]] || fail "root helper missing: $ROOT_HELPER"
"$SU_BIN" -M -c "/system/bin/sh '$ROOT_HELPER' '$ROOTFS' '$BUSYBOX'"
