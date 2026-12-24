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
LOCK_OWNER="$LOCK_DIR/owner"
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
  [ -r "$INIT_ENTRYPOINT" ] || { log "WAITING_FOR_INIT path=$INIT_ENTRYPOINT"; return 11; }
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
[ -f "$WATCHER" ] || exit 0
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
acquire_lock() {
  local owner_boot="" owner_pid="" attempt stale
  mkdir -p "$STATE_DIR"
  for attempt in 1 2 3 4 5; do
    if mkdir "$LOCK_DIR" 2>/dev/null; then
      {
        printf 'boot_id=%s\n' "$BOOT_ID"
        printf 'pid=%s\n' "${BASHPID}"
      } > "$LOCK_OWNER"
      chmod 0600 "$LOCK_OWNER"
      return 0
    fi
    if [ -r "$LOCK_OWNER" ]; then
      owner_boot="$(sed -n 's/^boot_id=//p' "$LOCK_OWNER" | head -n 1)"
      owner_pid="$(sed -n 's/^pid=//p' "$LOCK_OWNER" | head -n 1)"
    else
      if [ "$attempt" -lt 3 ]; then sleep 1; continue; fi
      owner_boot=""
      owner_pid=""
    fi
    case "$owner_pid" in ''|*[!0-9]*) owner_pid="" ;; esac
    stale=0
    [ -n "$owner_boot" ] && [ -n "$owner_pid" ] || stale=1
    [ "$owner_boot" = "$BOOT_ID" ] || stale=1
    if [ -z "$owner_pid" ] || ! kill -0 "$owner_pid" 2>/dev/null; then stale=1; fi
    if [ "$stale" -eq 1 ]; then
      local stale_dir="$STATE_DIR/daemon.stale.$BOOT_ID.${BASHPID}"
      if mv "$LOCK_DIR" "$stale_dir" 2>/dev/null; then
        rm -rf "$stale_dir"
        continue
      fi
    fi
    return 1
  done
  return 1
}
case "$INTERVAL" in ''|*[!0-9]*) log "INVALID_INTERVAL=$INTERVAL"; exit 64 ;; esac
[ "$INTERVAL" -ge 5 ] && [ "$INTERVAL" -le 300 ] || { log "INTERVAL_OUT_OF_RANGE=$INTERVAL (5..300)"; exit 64; }
mkdir -p "$STATE_DIR"
if ! acquire_lock; then log "ALREADY_RUNNING_OR_LOCK_BUSY lock=$LOCK_DIR boot_id=$BOOT_ID"; exit 0; fi
cleanup_lock() {
  local owner_boot="" owner_pid=""
  if [ -r "$LOCK_OWNER" ]; then
    owner_boot="$(sed -n 's/^boot_id=//p' "$LOCK_OWNER" | head -n 1)"
    owner_pid="$(sed -n 's/^pid=//p' "$LOCK_OWNER" | head -n 1)"
  fi
  if [ "$owner_boot" = "$BOOT_ID" ] && [ "$owner_pid" = "${BASHPID}" ]; then rm -rf "$LOCK_DIR"; fi
}
trap cleanup_lock EXIT
trap 'exit 0' HUP INT TERM
log "DAEMON_STARTED interval_seconds=$INTERVAL boot_id=$BOOT_ID pid=${BASHPID}"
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
