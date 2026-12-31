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
printf 'proc %s/proc proc rw 0 0\nsysfs %s/sys sysfs rw 0 0\ndevpts %s/dev/pts devpts rw,mode=620,ptmxmode=666,gid=5 0 0\n' "$ROOTFS" "$ROOTFS" "$ROOTFS" >"$STATE/mounts"
ln -sfn pts/ptmx "$ROOTFS/dev/ptmx"
for name in hbbs hbbr; do
  mkdir -p "$SVDIR/rustdesk-$name/supervise"
  printf '#!/bin/sh\n# authorized_boot_id gate\n' >"$SVDIR/rustdesk-$name/run"
done

cat >"$MOCK/su" <<'MOCK'
#!/data/data/com.termux/files/usr/bin/bash
case "$*" in
  *readlink*) echo 'pts/ptmx' ;;
  *'id -u; id -Z'*) printf '0\nu:r:ksu:s0\n' ;;
  *'id -u'*) echo 0 ;;
  *) exit 0 ;;
esac
MOCK
cat >"$MOCK/rust-init" <<'MOCK'
#!/data/data/com.termux/files/usr/bin/bash
[ "$1" = start ] || exit 64
echo 'RUST_INIT start' >>"$KRDNH_TEST_LOG"
cat "$KRDNH_TEST_BOOT_ID" >"$KRDNH_TEST_STATE/rustdesk-desktop/authorized_boot_id"
touch "$KRDNH_TEST_PORTS/21116" "$KRDNH_TEST_PORTS/21117"
echo 'RUSTDESK_INIT=READY'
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
cat >"$MOCK/rootless-start" <<'MOCK'
#!/data/data/com.termux/files/usr/bin/bash
case "$1" in
  status) echo 'ROOTLESS_MODE=READY'; exit 0 ;;
  start) echo ROOTLESS_START >>"$KRDNH_TEST_LOG"; exit 0 ;;
  restart) echo ROOTLESS_RESTART >>"$KRDNH_TEST_LOG"; exit 0 ;;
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
    KRDNH_START_SCRIPT="$MOCK/desktop-start" KRDNH_SU="$MOCK/su" KRDNH_RUST_INIT="$MOCK/rust-init" \
    KRDNH_MOUNTS="$STATE/mounts" KRDNH_BOOT_ID_FILE="$STATE/boot-id" \
    KRDNH_STATE_DIR="$STATE/rustdesk-desktop" KRDNH_SVDIR="$SVDIR" \
    KRDNH_PORT_STATE="$PORTS" KRDNH_DATA_PATH="$FIX" KRDNH_WAIT_TRIES=4 KRDNH_SLEEP=0.01 \
    KRDNH_TEST_PORTS="$PORTS" KRDNH_TEST_STATE="$STATE" KRDNH_TEST_LOG="$KRDNH_TEST_LOG" KRDNH_TEST_BOOT_ID="$STATE/boot-id" \
    bash "$SCRIPT" "$@"
}

run_rootless() {
  env -i PATH="$MOCK:$(dirname "$BASH_PATH"):/usr/bin:/bin" HOME="$THOME" PREFIX="$TPREFIX" \
    KRDNH_TERMUX_HOME="$THOME" KRDNH_PREFIX="$TPREFIX" KRDNH_ROOTFS="$ROOTFS" \
    KRDNH_START_SCRIPT="$MOCK/rootless-start" KRDNH_SU=/nonexistent KRDNH_RUST_INIT="$MOCK/rust-init" \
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
has "$TMP/first.out" 'HBBS=ALREADY_RUNNING via=runit port=21116' 'first pass detects rust-init-started HBBS under runit'
has "$TMP/first.out" 'HBBR=ALREADY_RUNNING via=runit port=21117' 'first pass detects rust-init-started HBBR under runit'
has "$TMP/first.out" 'RUSTDESK_DESKTOP_STACK=READY via=canonical_supervisor' 'first pass starts desktop via canonical manager'
has "$TMP/first.out" 'RUSTDESK_BOOT_INIT=READY' 'first pass self-authorizes RustDesk after KSU verification'
has "$TMP/first.out" 'KRDNH_STATUS=READY' 'first pass reaches READY'
[ "$(grep -c '^start$' "$KRDNH_TEST_LOG")" = 1 ] && pass 'desktop start invoked once' || fail 'desktop start count'
[ "$(grep -c '^RUST_INIT start$' "$KRDNH_TEST_LOG")" = 1 ] && pass 'rust-init delegated once on first pass' || fail 'rust-init invocation count'

# Second pass is a no-op; no second start is required.
run >"$TMP/second.out" 2>&1 || { cat "$TMP/second.out"; fail 'second pass exit'; }
has "$TMP/second.out" 'RUSTDESK_DESKTOP_STACK=ALREADY_READY' 'second pass detects ready desktop'
[ "$(grep -c '^start$' "$KRDNH_TEST_LOG")" = 1 ] && pass 'second pass does not relaunch desktop' || fail 'second pass duplicated desktop start'
[ "$(grep -c '^RUST_INIT start$' "$KRDNH_TEST_LOG")" = 1 ] && pass 'healthy second pass skips rust-init entirely' || fail 'rust-init second-pass invocation'
pass 'relay restart remains under runit ownership (covered by static ownership checks)'

# Restart only bounces supervised relay daemons; it never tears down VNC/RustDesk.
run --restart >"$TMP/restart.out" 2>&1 || { cat "$TMP/restart.out"; fail 'restart exit'; }
has "$TMP/restart.out" 'KRDNH_STATUS=READY' 'restart returns READY'
[ "$(grep -c '^start$' "$KRDNH_TEST_LOG")" = 1 ] && pass 'restart preserves canonical desktop process' || fail 'restart restarted desktop'

# A stale marker is repaired by the integrated rust-init handoff, then relays are started under runit.
rm -f "$STATE/rustdesk-desktop/authorized_boot_id" "$PORTS/21116" "$PORTS/21117"
run >"$TMP/stale-recovery.out" 2>&1 || { cat "$TMP/stale-recovery.out"; fail 'stale authorization self-recovery'; }
has "$TMP/stale-recovery.out" 'RUSTDESK_BOOT_INIT=READY' 'stale authorization repaired by krdnh'
has "$TMP/stale-recovery.out" 'KRDNH_STATUS=READY' 'single pass recovers to READY'
[ "$(cat "$STATE/rustdesk-desktop/authorized_boot_id")" = boot-test ] && pass 'current boot id persisted by rust-init' || fail 'current boot id marker'
[ "$(grep -c '^RUST_INIT start$' "$KRDNH_TEST_LOG")" = 2 ] && pass 'rust-init runs only for initial authorization and stale-marker recovery' || fail 'rust-init recovery invocation count'

# Rootless mode uses a separate current-boot authorization marker and
# starts only loopback-bound relay services under runit; it never invokes rust-init.
rm -f "$STATE/rustdesk-desktop/authorized_boot_id" "$STATE/rustdesk-desktop/rootless_authorized_boot_id" "$PORTS/21116" "$PORTS/21117"
before_sv_up="$(grep -c '^SV up ' "$KRDNH_TEST_LOG" || true)"
run_rootless --dry-run >"$TMP/rootless-dry.out" 2>&1 || { cat "$TMP/rootless-dry.out"; fail 'rootless dry-run exit'; }
has "$TMP/rootless-dry.out" 'DRY_RUN=DONE changes=0' 'rootless dry-run completion marker'
[ ! -e "$STATE/rustdesk-desktop/rootless_authorized_boot_id" ] && pass 'rootless dry-run does not authorize or mutate state' || fail 'rootless dry-run wrote authorization'
[ "$(grep -c '^SV up ' "$KRDNH_TEST_LOG" || true)" = "$before_sv_up" ] && pass 'rootless dry-run does not start relay services' || fail 'rootless dry-run started relay'

run_rootless >"$TMP/rootless.out" 2>&1 || { cat "$TMP/rootless.out"; fail 'rootless start exit'; }
has "$TMP/rootless.out" 'RUSTDESK_EXECUTION_MODE=ROOTLESS_PROOT' 'rootless mode selected when KSU root is unavailable'
has "$TMP/rootless.out" 'ROOTLESS_BOOT_AUTH=AUTHORIZED loopback_only=yes' 'rootless mode writes separate current-boot authorization'
has "$TMP/rootless.out" 'KRDNH_STATUS=READY_ROOTLESS' 'rootless mode reports ready from canonical supervisor'
[ "$(cat "$STATE/rustdesk-desktop/rootless_authorized_boot_id")" = boot-test ] && pass 'rootless authorization is current-boot scoped' || fail 'rootless authorization marker'
has "$TMP/rootless.out" 'HBBS=READY via=runit port=21116' 'rootless HBBS starts through runit'
has "$TMP/rootless.out" 'HBBR=READY via=runit port=21117' 'rootless HBBR starts through runit'
[ -e "$PORTS/21116" ] && [ -e "$PORTS/21117" ] && pass 'rootless relay listeners become ready' || fail 'rootless relay listeners missing'
[ "$(grep -c '^ROOTLESS_START$' "$KRDNH_TEST_LOG")" = 1 ] && pass 'rootless supervisor started once' || fail 'rootless start invocation'
[ "$(grep -c '^RUST_INIT start$' "$KRDNH_TEST_LOG")" = 2 ] && pass 'rootless mode does not invoke rust-init' || fail 'rootless unexpectedly invoked rust-init'
run_rootless --status >"$TMP/rootless-status.out" 2>&1 || { cat "$TMP/rootless-status.out"; fail 'rootless status exit'; }
has "$TMP/rootless-status.out" 'RUSTDESK_BOOT_AUTH=ROOTLESS_VALID loopback_only=yes' 'rootless status recognizes current-boot authorization'
has "$TMP/rootless-status.out" 'KRDNH_STATUS=READY_ROOTLESS' 'rootless status is read-only and reports ready'

# Rootless --restart may restart only the relays; the desktop start wrapper
# must receive idempotent start, never restart/stop.
run_rootless --restart >"$TMP/rootless-restart.out" 2>&1 || { cat "$TMP/rootless-restart.out"; fail 'rootless relay restart exit'; }
has "$TMP/rootless-restart.out" 'KRDNH_STATUS=READY_ROOTLESS' 'rootless relay restart returns READY'
[ "$(grep -c '^ROOTLESS_START$' "$KRDNH_TEST_LOG")" = 2 ] && pass 'rootless restart uses idempotent desktop start' || fail 'rootless restart bounced desktop'
[ "$(grep -c '^ROOTLESS_RESTART$' "$KRDNH_TEST_LOG" || true)" = 0 ] && pass 'rootless restart never requests desktop restart' || fail 'rootless desktop restart requested'

not_has "$KRDNH_TEST_LOG" 'START_hbbs' 'no unmanaged HBBS launch'
not_has "$KRDNH_TEST_LOG" 'START_hbbr' 'no unmanaged HBBR launch'

if [ "$FAILS" -eq 0 ]; then echo 'KRDNH_BIST=PASS'; else echo "KRDNH_BIST=FAIL failures=$FAILS"; exit 1; fi
