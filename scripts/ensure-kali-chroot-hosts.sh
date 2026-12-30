#!/data/data/com.termux/files/usr/bin/bash
# Bind the already-approved Android hosts file into Kali so glibc/NSS applies
# the same blocklist before DNS. Called only after ~/init activates the hosts
# source and verifies its SHA-256.
set -Eeuo pipefail

DIRTYINIT="${BROCCOLI_DIRTYINIT_BIN:-${BROCCOLI_DEXEC_BIN:-$HOME/dirtyinit-stable-v2}}"
ROOTFS="${BROCCOLI_KALI_ROOTFS:-/data/local/tmp/kali/rootfs}"
SOURCE="/system/etc/hosts"
TARGET="$ROOTFS/etc/hosts"
EXPECTED="${BROCCOLI_HOSTS_SHA:-127315912143d2e3027be0b7295f5bd231fb71e843ddc57ae5d301f9dac0e954}"

fail() { printf 'KALI_HOSTS_BIND_FAIL: %s\n' "$*" >&2; exit 1; }

[ -x "$DIRTYINIT" ] || fail "DirtyInit root relay unavailable: $DIRTYINIT"
[ -d "$ROOTFS/etc" ] || fail "Kali rootfs etc directory missing: $ROOTFS/etc"
[ -f "$TARGET" ] && [ ! -L "$TARGET" ] || fail "Kali /etc/hosts missing or symlink: $TARGET"
[ -r "$SOURCE" ] || fail "approved Android hosts source unavailable: $SOURCE"

SOURCE_HASH="$("$DIRTYINIT" sha256sum "$SOURCE" 2>&1 | awk '{print $1}')"
[ "$SOURCE_HASH" = "$EXPECTED" ] || fail "Android hosts SHA-256 mismatch: $SOURCE_HASH"

MOUNTS="$("$DIRTYINIT" mount 2>&1)" || fail "cannot inspect mount table"
if printf '%s\n' "$MOUNTS" | awk -v target="$TARGET" '$5 == target {found=1} END {exit !found}'; then
  printf 'KALI_HOSTS_ALREADY_BOUND\n'
else
  "$DIRTYINIT" mount --bind "$SOURCE" "$TARGET" || fail "bind mount failed"
fi

LIVE_HASH="$("$DIRTYINIT" sha256sum "$TARGET" 2>&1 | awk '{print $1}')"
[ "$LIVE_HASH" = "$EXPECTED" ] || fail "Kali /etc/hosts SHA-256 mismatch after bind: $LIVE_HASH"

NSS_LINE="$(grep '^hosts:' "$ROOTFS/etc/nsswitch.conf" 2>/dev/null || true)"
printf '%s\n' "$NSS_LINE" | grep -Eq '^hosts:.*files' || fail "Kali NSS hosts database does not include files"
printf 'KALI_HOSTS_BIND=PASS sha256=%s target=%s\n' "$LIVE_HASH" "$TARGET"
