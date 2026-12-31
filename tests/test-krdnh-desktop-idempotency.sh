#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/krdnh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

BIN="$TMP/bin"
HOME_FIX="$TMP/home"
PREFIX_FIX="$TMP/prefix"
STATE="$HOME_FIX/.local/state/rustdesk-desktop"
SVDIR="$PREFIX_FIX/var/service"
ROOTFS="$TMP/rootfs"
PORTS="$TMP/ports"
MOUNTS="$TMP/mounts"
AUTH="$STATE/authorized_boot_id"
BOOT="$TMP/boot_id"
START_LOG="$TMP/start.log"
DOWN="$TMP/desktop.down"
mkdir -p "$BIN" "$STATE" "$SVDIR"/rustdesk-{hbbs,hbbr}/supervise "$ROOTFS"/{proc,sys,dev/pts} "$PORTS" "$TMP/repo"
printf 'boot-one\n' > "$BOOT"
for svc in hbbs hbbr; do
  printf '#!/bin/sh\n# authorized_boot_id gate\n' > "$SVDIR/rustdesk-$svc/run"
done
printf 'proc %s/proc proc rw 0 0\n' "$ROOTFS" > "$MOUNTS"
printf 'sysfs %s/sys sysfs rw 0 0\n' "$ROOTFS" >> "$MOUNTS"
printf 'devpts %s/dev/pts devpts rw,mode=620,ptmxmode=666,gid=5 0 0\n' "$ROOTFS" >> "$MOUNTS"
ln -s pts/ptmx "$ROOTFS/dev/ptmx"
touch "$PORTS/21116" "$PORTS/21117"
: > "$START_LOG"

cat > "$BIN/su" <<'SU'
#!/usr/bin/env bash
while [ "$#" -gt 0 ]; do
  case "$1" in
    -M|-m) shift ;;
    -c) shift; break ;;
    *) shift ;;
  esac
done
cmd="$*"
if [ "$cmd" = 'id -u; id -Z' ]; then
  printf '0\nu:r:ksu:s0\n'
else
  exec /bin/bash -c "$cmd"
fi
SU
cat > "$BIN/sv" <<'SV'
#!/usr/bin/env bash
case "${1:-}" in
  status) echo "run: ${2:-service}: (pid 99) 1s"; exit 0 ;;
  *) exit 0 ;;
esac
SV
cat > "$BIN/termux-wake-lock" <<'WAKE'
#!/usr/bin/env bash
exit 0
WAKE
cat > "$TMP/rust-init" <<'INIT'
#!/usr/bin/env bash
[ "${1:-}" = start ]
mkdir -p "$KRDNH_STATE_DIR"
cat "$KRDNH_BOOT_ID_FILE" > "$KRDNH_STATE_DIR/authorized_boot_id"
INIT
cat > "$TMP/desktop-start" <<'DESKTOP'
#!/usr/bin/env bash
case "${1:-}" in
  status) [ ! -e "$TEST_DESKTOP_DOWN" ] ;;
  start) echo start >> "$TEST_START_LOG"; rm -f "$TEST_DESKTOP_DOWN" ;;
  *) exit 64 ;;
esac
DESKTOP
chmod +x "$BIN/su" "$BIN/sv" "$BIN/termux-wake-lock" "$TMP/rust-init" "$TMP/desktop-start"

ORIGINAL_PATH="$PATH"
export HOME="$HOME_FIX" PREFIX="$PREFIX_FIX" PATH="$BIN:$ORIGINAL_PATH"
export KRDNH_TERMUX_HOME="$HOME_FIX" KRDNH_PREFIX="$PREFIX_FIX" KRDNH_ROOTFS="$ROOTFS"
export KRDNH_REPO="$TMP/repo" KRDNH_SU="$BIN/su" KRDNH_SVDIR="$SVDIR"
export KRDNH_STATE_DIR="$STATE" KRDNH_BOOT_ID_FILE="$BOOT" KRDNH_MOUNTS="$MOUNTS"
export KRDNH_PORT_STATE="$PORTS" KRDNH_DATA_PATH="$TMP"
export KRDNH_RUST_INIT="$TMP/rust-init" KRDNH_START_SCRIPT="$TMP/desktop-start"
export KRDNH_WAIT_TRIES=3 KRDNH_SLEEP=0.01
export TEST_DESKTOP_DOWN="$DOWN" TEST_START_LOG="$START_LOG"

run_krdnh() { bash "$SCRIPT" "$@" >/dev/null; }
count_starts() { wc -l < "$START_LOG" | tr -d ' '; }

# First invocation this boot must perform the full first-boot desktop reconcile.
run_krdnh
[ "$(count_starts)" = 1 ]
[ "$(cat "$STATE/krdnh-desktop-reconciled-boot-id")" = "boot-one" ]

# A healthy repeated invocation in the same boot must not rerun Firefox/network setup.
run_krdnh
[ "$(count_starts)" = 1 ]

# A genuinely unhealthy desktop must still trigger repair in the same boot.
touch "$DOWN"
run_krdnh
[ "$(count_starts)" = 2 ]
[ ! -e "$DOWN" ]

# A new boot must perform one fresh first-boot reconcile even if services look healthy.
printf 'boot-two\n' > "$BOOT"
run_krdnh
[ "$(count_starts)" = 3 ]
[ "$(cat "$STATE/krdnh-desktop-reconciled-boot-id")" = "boot-two" ]

echo "PASS: krdnh performs one full desktop reconcile per boot, skips healthy repeats, and repairs unhealthy desktop state"
