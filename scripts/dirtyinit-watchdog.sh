#!/data/data/com.termux/files/usr/bin/bash
# Optional Termux boot watcher: wait for current-boot DirtyInit, then invoke ~/ksuinit once.
set -Eeuo pipefail
TAG="DIRTYINIT_WATCH"
INTERVAL="${DIRTYINIT_WATCH_INTERVAL_SECONDS:-30}"
DIRTYINIT="${DIRTYINIT_WATCH_BIN:-$HOME/dirtyinit}"
KSUINIT="${KSUINIT_ENTRYPOINT:-$HOME/ksuinit}"
INIT_ENTRYPOINT="${KSU_INIT_ENTRYPOINT:-$HOME/init}"
STATE_DIR="${DIRTYINIT_WATCH_STATE_DIR:-$HOME/.cache/dirtyinit-watch}"
BOOT_ID="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)"
LOCK_DIR="$STATE_DIR/daemon.lock"
ATTEMPT_MARKER="$STATE_DIR/attempted.$BOOT_ID"
LOG_FILE="${DIRTYINIT_WATCH_LOG:-$HOME/dirtyinit-watch.$BOOT_ID.log}"
log() { printf '%s:%s %s\n' "$TAG" "$(date -Iseconds 2>/dev/null || date)" "$*" | tee -a "$LOG_FILE"; }
usage() { echo "Usage: $0 [--daemon|--once|--install|--uninstall]"; }
valid_identity() {
  local identity
  [ -x "$DIRTYINIT" ] || return 1
  identity="$(timeout 5 "$DIRTYINIT" id 2>&1)" || return 1
  printf '%s\n' "$identity" | grep -Fq 'uid=0(root)' &&
    printf '%s\n' "$identity" | grep -Fq 'context=u:r:init:s0'
}
run_once() {
  mkdir -p "$STATE_DIR"
  [ ! -e "$ATTEMPT_MARKER" ] || { log "ALREADY_ATTEMPTED boot_id=$BOOT_ID"; return 0; }
  if ! valid_identity; then log "WAITING_FOR_DIRTYINIT path=$DIRTYINIT"; return 10; fi
  [ -x "$INIT_ENTRYPOINT" ] || { log "WAITING_FOR_INIT path=$INIT_ENTRYPOINT"; return 11; }
  [ -f "$KSUINIT" ] || { log "WAITING_FOR_KSUINIT path=$KSUINIT"; return 12; }
  {
    printf 'boot_id=%s\n' "$BOOT_ID"
    printf 'started_at=%s\n' "$(date -Iseconds 2>/dev/null || date)"
    printf 'dirtyinit=%s\n' "$DIRTYINIT"
    printf 'entrypoint=%s\n' "$KSUINIT"
  } > "$ATTEMPT_MARKER.tmp.$$"
  chmod 0600 "$ATTEMPT_MARKER.tmp.$$"
  mv -f "$ATTEMPT_MARKER.tmp.$$" "$ATTEMPT_MARKER"
  log "IDENTITY_VERIFIED uid=0 context=u:r:init:s0; dispatching ksuinit once"
  set +e
  bash "$KSUINIT" >> "$LOG_FILE" 2>&1
  local rc=$?
  set -e
  log "KSUINIT_FINISHED rc=$rc; no reboot requested"
  return "$rc"
}
MODE="${1:---daemon}"
case "$MODE" in
  --install)
    BOOT_DIR="$HOME/.termux/boot"
    mkdir -p "$BOOT_DIR"
    LAUNCHER="$BOOT_DIR/20-dirtyinit-watchdog"
    cat > "$LAUNCHER" <<'BOOT'
#!/data/data/com.termux/files/usr/bin/bash
WATCHER="$HOME/kit4initA145g/scripts/dirtyinit-watchdog.sh"
[ -x "$WATCHER" ] || exit 0
nohup bash "$WATCHER" --daemon >> "$HOME/dirtyinit-watchdog-boot.log" 2>&1 </dev/null &
BOOT
    chmod 0700 "$LAUNCHER"
    log "INSTALLED opt-in Termux:Boot launcher at $LAUNCHER; enable Termux:Boot separately"
    exit 0
    ;;
  --uninstall)
    rm -f "$HOME/.termux/boot/20-dirtyinit-watchdog"
    log "UNINSTALLED watcher launcher only; runtime files and state preserved"
    exit 0
    ;;
  --once) mkdir -p "$STATE_DIR"; run_once; exit $? ;;
  --daemon) ;;
  *) usage >&2; exit 64 ;;
esac
case "$INTERVAL" in ''|*[!0-9]*) log "INVALID_INTERVAL=$INTERVAL"; exit 64 ;; esac
[ "$INTERVAL" -ge 5 ] && [ "$INTERVAL" -le 300 ] || { log "INTERVAL_OUT_OF_RANGE=$INTERVAL (5..300)"; exit 64; }
mkdir -p "$STATE_DIR"
if ! mkdir "$LOCK_DIR" 2>/dev/null; then log "ALREADY_RUNNING lock=$LOCK_DIR"; exit 0; fi
trap 'rmdir "$LOCK_DIR" 2>/dev/null || true' EXIT HUP INT TERM
log "DAEMON_STARTED interval_seconds=$INTERVAL boot_id=$BOOT_ID"
while [ ! -e "$ATTEMPT_MARKER" ]; do
  rc=0
  run_once || rc=$?
  case "$rc" in
    0) [ -e "$ATTEMPT_MARKER" ] && break ;;
    10|11|12) ;;
    *) log "WATCHER_STOPPED rc=$rc after one attempted initialization"; exit "$rc" ;;
  esac
  sleep "$INTERVAL"
done
log "DAEMON_EXIT attempted_marker=$ATTEMPT_MARKER"
