#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NH="$ROOT/scripts/kit-nethunter"
INIT="$ROOT/init"
TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

bash -n "$NH"
bash -n "$INIT"

FAKE_ROOTFS="$TMPDIR/kali-arm64"
mkdir -p "$FAKE_ROOTFS/bin" "$FAKE_ROOTFS/etc"
printf '#!/bin/sh\nexit 0\n' > "$FAKE_ROOTFS/bin/sh"
printf '#!/bin/sh\nexit 0\n' > "$FAKE_ROOTFS/bin/bash"
chmod +x "$FAKE_ROOTFS/bin/sh" "$FAKE_ROOTFS/bin/bash"

# 1. status, check, mounts
STATUS_OUT="$("$NH" status --rootfs "$FAKE_ROOTFS")"
printf '%s\n' "$STATUS_OUT" | grep -Fq "KIT_NETHUNTER_STATUS"
printf '%s\n' "$STATUS_OUT" | grep -Fq "exists=yes"
CHECK_OUT="$("$NH" check --rootfs "$FAKE_ROOTFS")"
printf '%s\n' "$CHECK_OUT" | grep -Fq "KIT_NETHUNTER_CHECK_PASS"
"$NH" mounts --rootfs "$FAKE_ROOTFS" | grep -Fq "no active mounts"

# 2. start --mode root (default android-root=1) dry-run
ROOT_DRY="$("$NH" start --mode root --rootfs "$FAKE_ROOTFS" --dry-run)"
printf '%s\n' "$ROOT_DRY" | grep -Fq "DRY_RUN mode=root uid=0 gid=0 android_root=1"
printf '%s\n' "$ROOT_DRY" | grep -Fq "mount --rbind /"
printf '%s\n' "$ROOT_DRY" | grep -Fq "mount -t proc proc"
printf '%s\n' "$ROOT_DRY" | grep -Fq "mount -t devpts devpts"
printf '%s\n' "$ROOT_DRY" | grep -Fq "'127.0.0.1'"
printf '%s\n' "$ROOT_DRY" | grep -Fq "etc/resolv.conf"
printf '%s\n' "$ROOT_DRY" | grep -Fq "chroot '"

# 3. start --mode root --no-android-root --bind dry-run with custom command
SCOPED_DRY="$("$NH" start --mode root --no-android-root --bind /tmp:/mnt/tmp --rootfs "$FAKE_ROOTFS" --dry-run -- id)"
printf '%s\n' "$SCOPED_DRY" | grep -Fq "android_root=0"
printf '%s\n' "$SCOPED_DRY" | grep -Fq "for d in data system vendor"
printf '%s\n' "$SCOPED_DRY" | grep -Fq "mount --bind '/tmp'"
printf '%s\n' "$SCOPED_DRY" | grep -Fq " id"

# 4. start --mode user dry-run
USER_DRY="$("$NH" start --mode user --rootfs "$FAKE_ROOTFS" --dry-run)"
printf '%s\n' "$USER_DRY" | grep -Fq "DRY_RUN mode=user"
printf '%s\n' "$USER_DRY" | grep -Fq "proot --link2symlink"

# 5. stop dry-run reverse unmount order
STOP_DRY="$("$NH" stop --rootfs "$FAKE_ROOTFS" --dry-run)"
printf '%s\n' "$STOP_DRY" | grep -Fq "DRY_RUN action=stop"
printf '%s\n' "$STOP_DRY" | grep -Fq '"$ROOTFS/dev/pts" "$ROOTFS/dev/shm" "$ROOTFS/dev"'

# 6. safety guards: unsafe rootfs / and missing rootfs fail
if "$NH" check --rootfs / >/dev/null 2>&1; then echo "FAIL allowed rootfs /" >&2; exit 1; fi
if "$NH" check --rootfs "$TMPDIR/nonexistent" >/dev/null 2>&1; then echo "FAIL allowed missing rootfs" >&2; exit 1; fi

# 7. Verify init resolves repo scripts/start-broccoli-dns.sh by default
grep -Fq 'scripts/start-broccoli-dns.sh' "$INIT"
grep -Fq 'reconcile_disu_broker' "$INIT"
echo "KIT_NETHUNTER_AND_INIT_TESTS_PASS"
