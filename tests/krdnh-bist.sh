#!/usr/bin/env bash
# Hermetic BIST for the single-owner krdnh recovery path.
set -Eeuo pipefail
ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/krdnh"
TMP="$(mktemp -d)"
BASH_PATH="$(command -v bash)"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*" >&2; FAILS=$((FAILS+1)); }
has() { if grep -Fq -- "$2" "$1"; then pass "$3"; else fail "$3"; fi; }
not_has() { if ! grep -Fq -- "$2" "$1"; then pass "$3"; else fail "$3"; fi; }

bash -n "$SCRIPT" || exit 1
[ -x "$SCRIPT" ] && pass 'krdnh executable' || fail 'krdnh executable'

FIX="$TMP/fix"; THOME="$FIX/home"; TPREFIX="$FIX/prefix"; ROOTFS="$FIX/rootfs"
STATE="$FIX/state"; PORTS="$STATE/ports"; MOCK="$FIX/bin"; SVDIR="$TPREFIX/var/service"
mkdir -p "$THOME" "$TPREFIX/bin" "$ROOTFS/dev" "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/dev/pts" "$STATE" "$PORTS" "$MOCK"
: >"$STATE/mounts"
printf 'boot-test\n' >"$STATE/boot-id"
mkdir -p "$STATE/rustdesk-desktop"
printf 'boot-test\n' >"$STATE/rustdesk-desktop/authorized_boot_id"
printf 'proc %s/proc proc rw 0 0\nsysfs %s/sys sysfs rw 0 0\ndevpts %s/dev/pts devpts rw 0 0\n' "$ROOTFS" "$ROOTFS" "$ROOTFS" >"$STATE/mounts"
ln -sfn pts/ptmx "$ROOTFS/dev/ptmx"
for name in hbbs hbbr; do
  mkdir -p "$SVDIR/rustdesk-$name/supervise"
  printf '#!/bin/sh\n# authorized_boot_id gate\n' >"$SVDIR/rustdesk-$name/run"
done

cat >"$MOCK/su" <<'MOCK'
#!/data/data/com.termux/files/usr/bin/bash
case "$*" in *readlink*) echo 'pts/ptmx';; *) exit 0;; esac
MOCK
cat >"$MOCK/sv" <<'MOCK'
#!/data/data/com.termux/files/usr/bin/bash
action="$1"; service="$2"
case "$service:$action" in
  */rustdesk-hbbs:status) [ -e "$KRDNH_TEST_PORTS/21116" ] && { echo "run: $service (pid 101)"; exit 0; } || { echo "down: $service"; exit 1; } ;;
  */rustdesk-hbbr:status) [ -e "$KRDNH_TEST_PORTS/21117" ] && { echo "run: $service (pid 102)"; exit 0; } || { echo "down: $service"; exit 1; } ;;
  */rustdesk-hbbs:up) touch "$KRDNH_TEST_PORTS/21116" ;;
  */rustdesk-hbbr:up) touch "$KRDNH_TEST_PORTS/21117" ;;
  */rustdesk-hbbs:down) rm -f "$KRDNH_TEST_PORTS/21116" ;;
  */rustdesk-hbbr:down) rm -f "$KRDNH_TEST_PORTS/21117" ;;
  *) exit 2 ;;
esac
echo "SV $action $service" >>"$KRDNH_TEST_LOG"
MOCK
cat >"$MOCK/termux-wake-lock" <<'MOCK'
#!/data/data/com.termux/files/usr/bin/bash
echo WAKELOCK >>"$KRDNH_TEST_LOG"
MOCK
cat >"$MOCK/desktop-start" <<'MOCK'
#!/data/data/com.termux/files/usr/bin/bash
case "$1" in
  status) [ -e "$KRDNH_TEST_STATE/desktop-ready" ] || exit 1; echo 'RUSTDESK_SERVER=RUNNING'; echo 'RUSTDESK_MAIN_IPC=READY'; echo 'RUSTDESK_VNC=READY'; exit 0 ;;
  start) echo start >>"$KRDNH_TEST_LOG"; touch "$KRDNH_TEST_STATE/desktop-ready"; exit 0 ;;
  *) exit 64 ;;
esac
MOCK
for mock in "$MOCK"/*; do
  sed -i "1c#!$BASH_PATH" "$mock"
done
chmod +x "$MOCK"/*
export KRDNH_TEST_PORTS="$PORTS" KRDNH_TEST_STATE="$STATE" KRDNH_TEST_LOG="$STATE/actions.log"
: >"$KRDNH_TEST_LOG"

run() {
  env -i PATH="$MOCK:$(dirname "$BASH_PATH"):/usr/bin:/bin" HOME="$THOME" PREFIX="$TPREFIX" \
    KRDNH_TERMUX_HOME="$THOME" KRDNH_PREFIX="$TPREFIX" KRDNH_ROOTFS="$ROOTFS" \
    KRDNH_START_SCRIPT="$MOCK/desktop-start" KRDNH_SU="$MOCK/su" \
    KRDNH_MOUNTS="$STATE/mounts" KRDNH_BOOT_ID_FILE="$STATE/boot-id" \
    KRDNH_STATE_DIR="$STATE/rustdesk-desktop" KRDNH_SVDIR="$SVDIR" \
    KRDNH_PORT_STATE="$PORTS" KRDNH_DATA_PATH="$FIX" KRDNH_WAIT_TRIES=4 KRDNH_SLEEP=0.01 \
    KRDNH_TEST_PORTS="$PORTS" KRDNH_TEST_STATE="$STATE" KRDNH_TEST_LOG="$KRDNH_TEST_LOG" \
    bash "$SCRIPT" "$@"
}

# Dry run: no relay/desktop side effects.
run --dry-run >"$TMP/dry.out" 2>&1
[ ! -e "$PORTS/21116" ] && [ ! -e "$PORTS/21117" ] && [ ! -e "$STATE/desktop-ready" ] && pass 'dry-run has no effects' || fail 'dry-run mutated fixture'
has "$TMP/dry.out" 'DRY_RUN=DONE changes=0' 'dry-run completion marker'

# First pass starts each component exactly once through its owner.
run >"$TMP/first.out" 2>&1 || { cat "$TMP/first.out"; fail 'first pass exit'; }
has "$TMP/first.out" 'HBBS=READY via=runit port=21116' 'first pass starts HBBS under runit'
has "$TMP/first.out" 'HBBR=READY via=runit port=21117' 'first pass starts HBBR under runit'
has "$TMP/first.out" 'RUSTDESK_DESKTOP_STACK=READY via=canonical_supervisor' 'first pass starts desktop via canonical manager'
has "$TMP/first.out" 'KRDNH_STATUS=READY' 'first pass reaches READY'
[ "$(grep -c '^start$' "$KRDNH_TEST_LOG")" = 1 ] && pass 'desktop start invoked once' || fail 'desktop start count'

# Second pass is a no-op; no second start is required.
run >"$TMP/second.out" 2>&1 || { cat "$TMP/second.out"; fail 'second pass exit'; }
has "$TMP/second.out" 'RUSTDESK_DESKTOP_STACK=ALREADY_READY' 'second pass detects ready desktop'
[ "$(grep -c '^start$' "$KRDNH_TEST_LOG")" = 1 ] && pass 'second pass does not relaunch desktop' || fail 'second pass duplicated desktop start'
[ "$(grep -c '^SV up ' "$KRDNH_TEST_LOG")" = 2 ] && pass 'relay start delegated once per daemon' || fail 'relay start count'

# Restart only bounces supervised relay daemons; it never tears down VNC/RustDesk.
run --restart >"$TMP/restart.out" 2>&1 || { cat "$TMP/restart.out"; fail 'restart exit'; }
has "$TMP/restart.out" 'KRDNH_STATUS=READY' 'restart returns READY'
[ "$(grep -c '^start$' "$KRDNH_TEST_LOG")" = 1 ] && pass 'restart preserves canonical desktop process' || fail 'restart restarted desktop'

# A stale marker must block even when a TCP port happens to be open.
rm -f "$STATE/rustdesk-desktop/authorized_boot_id"
if run >"$TMP/gated-open.out" 2>&1; then fail 'stale authorization with open ports unexpectedly succeeded'; else pass 'stale authorization blocks open ports'; fi
has "$TMP/gated-open.out" 'HBBS=BLOCKED_CURRENT_BOOT_AUTH_REQUIRED' 'HBBS gate checked before listener'
has "$TMP/gated-open.out" 'HBBR=BLOCKED_CURRENT_BOOT_AUTH_REQUIRED' 'HBBR gate checked before listener'
has "$TMP/gated-open.out" 'RUSTDESK_BOOT_AUTH=STALE' 'status reports stale boot authorization'
# Missing listeners must also fail closed; never spawn unmanaged daemons.
rm -f "$PORTS/21116" "$PORTS/21117"
if run >"$TMP/gated.out" 2>&1; then fail 'unauthorized run unexpectedly succeeded'; else pass 'unauthorized run fails closed'; fi
has "$TMP/gated.out" 'NEXT_STEP=run ~/rust-init start' 'operator receives safe targeted next step'
not_has "$KRDNH_TEST_LOG" 'START_hbbs' 'no unmanaged HBBS launch'
not_has "$KRDNH_TEST_LOG" 'START_hbbr' 'no unmanaged HBBR launch'

if [ "$FAILS" -eq 0 ]; then echo 'KRDNH_BIST=PASS'; else echo "KRDNH_BIST=FAIL failures=$FAILS"; exit 1; fi
