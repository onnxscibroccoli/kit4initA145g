#!/system/bin/sh
# Bounded, stronger Android LMKD protection for selected user-facing processes.
# Targets receive a strong score adjustment only while resource gates pass; never disable LMKD.
set -eu

PROC_ROOT="${BROCCOLI_OOM_PROC_ROOT:-/proc}"
SELF_PROC_ROOT="${BROCCOLI_OOM_SELF_PROC_ROOT:-/proc}"
MEMINFO="${BROCCOLI_OOM_MEMINFO:-$PROC_ROOT/meminfo}"
BOOT_ID_FILE="${BROCCOLI_OOM_BOOT_ID_FILE:-$PROC_ROOT/sys/kernel/random/boot_id}"
PIDOF_BIN="${BROCCOLI_OOM_PIDOF:-pidof}"
PS_BIN="${BROCCOLI_OOM_PS:-ps}"
PS_SNAPSHOT_FILE=""
STATE_DIR="${BROCCOLI_OOM_GUARD_STATE_DIR:-/data/local/tmp/broccoli-app-oom-guard}"
LOG="${BROCCOLI_OOM_GUARD_LOG:-/data/local/tmp/broccoli-app-oom-guard.log}"
PIDFILE="$STATE_DIR/guard.pid"
LOCKDIR="$STATE_DIR/lock"
OWNER="$LOCKDIR/owner"
TARGETS="${BROCCOLI_OOM_PROTECT_PACKAGES:-com.termux com.termux.api com.openai.chatgpt com.android.chrome com.carriez.flutter_hbb desktop-commander hbbs hbbr runsvdir runsv}"
MIN_MEM_KB="${BROCCOLI_OOM_MIN_MEM_AVAILABLE_KB:-65536}"
MIN_SWAP_KB="${BROCCOLI_OOM_MIN_SWAP_FREE_KB:-0}"
MAX_RSS_KB="${BROCCOLI_OOM_MAX_APP_RSS_KB:-786432}"
PROTECT_ADJ="${BROCCOLI_OOM_PROTECT_ADJ:--100}"
TERMUX_ADJ="${BROCCOLI_OOM_TERMUX_ADJ:--900}"
CHATGPT_ADJ="${BROCCOLI_OOM_CHATGPT_ADJ:--500}"
RUSTDESK_ADJ="${BROCCOLI_OOM_RUSTDESK_ADJ:--300}"
PROCESS_ADJ="${BROCCOLI_OOM_PROCESS_ADJ:--250}"
INTERVAL="${BROCCOLI_OOM_INTERVAL_SECONDS:-2}"

log() {
  printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z' 2>/dev/null || date)" "$*" >> "$LOG"
}
read_rss_kb() { awk '/^VmRSS:/ {print $2; exit}' "$PROC_ROOT/$1/status" 2>/dev/null; }
read_uid() { awk '/^Uid:/ {print $2; exit}' "$PROC_ROOT/$1/status" 2>/dev/null; }
read_adj() { cat "$PROC_ROOT/$1/oom_score_adj" 2>/dev/null; }
read_comm() { cat "$PROC_ROOT/$1/comm" 2>/dev/null; }
read_starttime_from() {
  root="$1" pid="$2"
  awk '{sub(/^.*\) /, ""); print $20; exit}' "$root/$pid/stat" 2>/dev/null
}
read_starttime() { read_starttime_from "$PROC_ROOT" "$1"; }
read_boot_id() { cat "$BOOT_ID_FILE" 2>/dev/null; }
state_value() { sed -n "s/^$2=//p" "$1" 2>/dev/null | head -n 1; }
valid_uint() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
valid_score() {
  case "$1" in
    -[0-9]*|[0-9]*) [ "$1" -ge -1000 ] && [ "$1" -le 1000 ] ;;
    *) return 1 ;;
  esac
}
valid_adj() {
  case "$1" in
    -[0-9]*) [ "$1" -ge -1000 ] && [ "$1" -le -1 ] ;;
    *) return 1 ;;
  esac
}
priority_for_package() {
  case "$1" in
    com.termux) printf '%s' "$TERMUX_ADJ" ;;
    com.termux.api) printf '%s' "$PROCESS_ADJ" ;;
    com.openai.chatgpt|com.android.chrome) printf '%s' "$CHATGPT_ADJ" ;;
    com.carriez.flutter_hbb) printf '%s' "$RUSTDESK_ADJ" ;;
    desktop-commander|hbbs|hbbr|runsvdir|runsv) printf '%s' "$PROCESS_ADJ" ;;
    *) printf '%s' "$PROTECT_ADJ" ;;
  esac
}
read_ppid() {
  awk '$1 == "PPid:" { print $2; exit }' "$PROC_ROOT/$1/status" 2>/dev/null
}
# Protect only the runit-managed Desktop Commander tree. A manual terminal
# instance may belong to another client and must not inherit this exemption.
is_runit_descendant() {
  parent_pid="$1"
  depth=0
  while [ "$depth" -lt 8 ]; do
    parent_pid="$(read_ppid "$parent_pid")"
    valid_uint "$parent_pid" || return 1
    [ "$parent_pid" -gt 1 ] || return 1
    parent_comm="$(read_comm "$parent_pid")"
    case "$parent_comm" in runsv|runsvdir) return 0 ;; esac
    depth=$((depth + 1))
  done
  return 1
}
# Android app processes are app_process64 and expose their package name in
# /proc/PID/cmdline; pidof(package) misses them on this device.
find_package_pids() {
  package="$1"
  FOUND_PIDS=""
  [ -d "$STATE_DIR" ] || mkdir -p "$STATE_DIR" 2>/dev/null || return 0
  ps_file="$PS_SNAPSHOT_FILE"
  cleanup_ps=0
  if [ -z "$ps_file" ] || [ ! -f "$ps_file" ]; then
    ps_file="$STATE_DIR/ps-scan.$$"
    if ! "$PS_BIN" -A -o pid,args > "$ps_file" 2>/dev/null; then
      rm -f "$ps_file"
      return 0
    fi
    cleanup_ps=1
  fi
  while IFS=' ' read -r pid comm args; do
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    found=0
    case "$package" in
      desktop-commander)
        case "$comm" in
          node|npm|npx)
            case "$args" in *desktop-commander*)
              if is_runit_descendant "$pid"; then found=1; fi
              ;;
            esac
            ;;
        esac
        ;;
      *)
        case "$comm" in
          "$package"|"$package":*) found=1 ;;
          app_process64|app_process)
            case " $args " in *" $package "*|*" $package:"*) found=1 ;; esac
            ;;
        esac
        ;;
    esac
    if [ "$found" -eq 1 ]; then
      case " $FOUND_PIDS " in *" $pid "*) : ;; *) FOUND_PIDS="$FOUND_PIDS $pid" ;; esac
    fi
  done < "$ps_file"
  [ "$cleanup_ps" -eq 1 ] && rm -f "$ps_file"
  return 0
}

write_state() {
  pid="$1" package="$2" original="$3" boot="$4" start="$5" uid="$6" comm="$7" protected="$8"
  file="$STATE_DIR/$pid.adj"
  tmp="$file.tmp.$$"
  {
    printf 'boot_id=%s\n' "$boot"
    printf 'starttime=%s\n' "$start"
    printf 'uid=%s\n' "$uid"
    printf 'comm=%s\n' "$comm"
    printf 'package=%s\n' "$package"
    printf 'original_adj=%s\n' "$original"
    printf 'protected_adj=%s\n' "$protected"
  } > "$tmp"
  chmod 600 "$tmp"
  mv -f "$tmp" "$file"
}

identity_matches() {
  pid="$1" file="$2"
  [ -d "$PROC_ROOT/$pid" ] || return 1
  [ "$(state_value "$file" boot_id)" = "$(read_boot_id)" ] || return 1
  [ "$(state_value "$file" starttime)" = "$(read_starttime "$pid")" ] || return 1
  [ "$(state_value "$file" uid)" = "$(read_uid "$pid")" ] || return 1
  [ "$(state_value "$file" comm)" = "$(read_comm "$pid")" ] || return 1
  return 0
}

restore_pid() {
  pid="$1"
  file="$STATE_DIR/$pid.adj"
  [ -r "$file" ] || return 0
  if ! identity_matches "$pid" "$file"; then
    log "STALE_STATE_REMOVED pid=$pid reason=process_identity_changed"
    rm -f "$file"
    return 0
  fi
  original="$(state_value "$file" original_adj)"
  protected="$(state_value "$file" protected_adj)"
  [ -n "$protected" ] || protected="$PROTECT_ADJ"
  current="$(read_adj "$pid" 2>/dev/null || true)"
  if valid_score "$original" && valid_adj "$protected" && [ "$current" = "$protected" ] && [ -w "$PROC_ROOT/$pid/oom_score_adj" ]; then
    printf '%s\n' "$original" > "$PROC_ROOT/$pid/oom_score_adj" 2>/dev/null || true
    log "RESTORED pid=$pid oom_score_adj=$original"
  else
    log "RESTORE_SKIPPED pid=$pid current_adj=$current (Android changed priority or process is already protected)"
  fi
  rm -f "$file"
}

restore_all() {
  for file in "$STATE_DIR"/*.adj; do
    [ -f "$file" ] || continue
    pid="${file##*/}"
    restore_pid "${pid%.adj}"
  done
}

scan_once() {
  mem_available="$(awk '$1 == "MemAvailable:" {print $2; exit}' "$MEMINFO" 2>/dev/null || true)"
  swap_free="$(awk '$1 == "SwapFree:" {print $2; exit}' "$MEMINFO" 2>/dev/null || true)"
  if ! valid_uint "$mem_available" || ! valid_uint "$swap_free"; then
    log "SKIP reason=resource_metrics_unavailable"
    return 0
  fi
  boot="$(read_boot_id)"
  PS_SNAPSHOT_FILE="$STATE_DIR/ps-scan.$$"
  if ! "$PS_BIN" -A -o pid,args > "$PS_SNAPSHOT_FILE" 2>/dev/null; then
    rm -f "$PS_SNAPSHOT_FILE"
    PS_SNAPSHOT_FILE=""
    log "SKIP reason=process_snapshot_failed"
    return 0
  fi

  for package in $TARGETS; do
    find_package_pids "$package"
      pids="$FOUND_PIDS"
    for pid in $pids; do
      valid_uint "$pid" || continue
      [ -r "$PROC_ROOT/$pid/status" ] || continue
      rss="$(read_rss_kb "$pid")"
      adj="$(read_adj "$pid")"
      uid="$(read_uid "$pid")"
      start="$(read_starttime "$pid")"
      comm="$(read_comm "$pid")"
      valid_uint "$rss" && valid_uint "$uid" && valid_uint "$start" || continue
      case "$adj" in -[0-9]*|[0-9]*) ;; *) continue ;; esac
      file="$STATE_DIR/$pid.adj"
      target_adj="$(priority_for_package "$package")"
      valid_adj "$target_adj" || { log "SKIP package=$package pid=$pid reason=invalid_target_priority"; continue; }

      if [ -f "$file" ] && ! identity_matches "$pid" "$file"; then
        log "STALE_STATE_REMOVED pid=$pid reason=process_identity_changed"
        rm -f "$file"
      fi

      # Termux gets the strongest user-app priority (-900), even when the
      # memory/swap gate fails, but remains subject to the per-process RSS cap.
      # This preserves LMKD eligibility and avoids an absolute -1000 exemption.
      termux_under_rss=0
      resource_ok=0
      if [ "$package" = "com.termux" ] && [ "$rss" -le "$MAX_RSS_KB" ]; then
        termux_under_rss=1
      fi
      if [ "$mem_available" -ge "$MIN_MEM_KB" ] &&
         [ "$swap_free" -ge "$MIN_SWAP_KB" ] &&
         [ "$rss" -le "$MAX_RSS_KB" ]; then
        resource_ok=1
      fi
      if [ "$termux_under_rss" -eq 1 ] || [ "$resource_ok" -eq 1 ]; then
        if [ -f "$file" ]; then
          # ActivityManager may rewrite the score. Keep the first original
          # value, but reapply only when the current score is less protective.
          original="$(state_value "$file" original_adj)"
          case "$adj" in
            -*)
              if [ "$adj" -gt "$target_adj" ]; then
                write_state "$pid" "$package" "$original" "$boot" "$start" "$uid" "$comm" "$target_adj"
                if printf '%s\n' "$target_adj" > "$PROC_ROOT/$pid/oom_score_adj" 2>/dev/null; then
                  log "REAPPLIED package=$package pid=$pid rss_kb=$rss protected_adj=$target_adj"
                fi
              fi
              ;;
            *)
              write_state "$pid" "$package" "$adj" "$boot" "$start" "$uid" "$comm" "$target_adj"
              if printf '%s\n' "$target_adj" > "$PROC_ROOT/$pid/oom_score_adj" 2>/dev/null; then
                log "REAPPLIED package=$package pid=$pid rss_kb=$rss prior_adj=$adj protected_adj=$target_adj"
              fi
              ;;
          esac
        else
          if [ "$adj" -gt "$target_adj" ]; then
            write_state "$pid" "$package" "$adj" "$boot" "$start" "$uid" "$comm" "$target_adj"
            if printf '%s\n' "$target_adj" > "$PROC_ROOT/$pid/oom_score_adj" 2>/dev/null; then
              log "PROTECTED package=$package pid=$pid rss_kb=$rss prior_adj=$adj protected_adj=$target_adj mem_kb=$mem_available swap_kb=$swap_free"
            else
              rm -f "$file"
              log "FAILED package=$package pid=$pid reason=oom_score_write_denied"
            fi
          fi
        fi
      elif [ -f "$file" ]; then
        restore_pid "$pid"
        log "RESOURCE_GATE package=$package pid=$pid rss_kb=$rss mem_kb=$mem_available swap_kb=$swap_free"
      fi
    done
  done
  rm -f "$PS_SNAPSHOT_FILE"
  PS_SNAPSHOT_FILE=""

  # Remove exited-PID state; identity checks prevent PID reuse from restoring
  # a previous process's score onto a new Android process.
  for file in "$STATE_DIR"/*.adj; do
    [ -f "$file" ] || continue
    pid="${file##*/}"
    pid="${pid%.adj}"
    [ -d "$PROC_ROOT/$pid" ] || rm -f "$file"
  done
}

owner_matches() {
  [ -r "$OWNER" ] || return 1
  [ "$(state_value "$OWNER" boot_id)" = "$(read_boot_id)" ] || return 1
  [ "$(state_value "$OWNER" pid)" = "$$" ] || return 1
  [ "$(state_value "$OWNER" starttime)" = "$(read_starttime_from "$SELF_PROC_ROOT" "$$")" ] || return 1
}

start_guard() {
  [ "$(id -u)" = 0 ] || { echo "APP_OOM_GUARD requires KSU UID 0" >&2; exit 77; }
  mkdir -p "$STATE_DIR"
  chmod 700 "$STATE_DIR"
  attempt=0
  while ! mkdir "$LOCKDIR" 2>/dev/null; do
    attempt=$((attempt + 1))
    if [ "$attempt" -le 2 ]; then sleep 1; continue; fi
    old_pid="$(cat "$PIDFILE" 2>/dev/null || true)"
    old_boot="$(state_value "$OWNER" boot_id)"
    old_start="$(state_value "$OWNER" starttime)"
    if valid_uint "$old_pid" && [ "$old_boot" = "$(read_boot_id)" ] &&
       [ -d "$PROC_ROOT/$old_pid" ] && [ "$old_start" = "$(read_starttime "$old_pid")" ]; then
      old_cmd="$(tr '\000' ' ' < "$PROC_ROOT/$old_pid/cmdline" 2>/dev/null || true)"
      case "$old_cmd" in *broccoli-app-oom-guard.sh*) echo "APP_OOM_GUARD_ALREADY_RUNNING pid=$old_pid"; exit 0 ;; esac
    fi
    stale="$STATE_DIR/lock.stale.$$"
    if mv "$LOCKDIR" "$stale" 2>/dev/null; then rm -rf "$stale"; continue; fi
    echo "APP_OOM_GUARD lock acquisition failed" >&2
    exit 75
  done
  boot="$(read_boot_id)"
  start="$(read_starttime_from "$SELF_PROC_ROOT" "$$")"
  printf '%s\n' "$$" > "$PIDFILE"
  {
    printf 'boot_id=%s\n' "$boot"
    printf 'pid=%s\n' "$$"
    printf 'starttime=%s\n' "$start"
  } > "$OWNER"
  chmod 600 "$PIDFILE" "$OWNER"
  printf '%s\n' -1000 > "$SELF_PROC_ROOT/$$/oom_score_adj" 2>/dev/null || true
  log "STARTED pid=$$ targets=$TARGETS mem_kb=$MIN_MEM_KB swap_kb=$MIN_SWAP_KB max_rss_kb=$MAX_RSS_KB termux_adj=$TERMUX_ADJ chatgpt_adj=$CHATGPT_ADJ rustdesk_adj=$RUSTDESK_ADJ process_adj=$PROCESS_ADJ interval=$INTERVAL"
}

cleanup() {
  restore_all
  if owner_matches; then
    rm -f "$PIDFILE" "$OWNER"
    rmdir "$LOCKDIR" 2>/dev/null || true
  fi
  log "STOPPED pid=$$"
}

status() {
  pid="$(cat "$PIDFILE" 2>/dev/null || true)"
  active=NO
  if valid_uint "$pid" && [ -d "$PROC_ROOT/$pid" ] &&
     [ "$(state_value "$OWNER" boot_id)" = "$(read_boot_id)" ] &&
     [ "$(state_value "$OWNER" pid)" = "$pid" ] &&
     [ "$(state_value "$OWNER" starttime)" = "$(read_starttime "$pid")" ]; then
    cmd="$(tr '\000' ' ' < "$PROC_ROOT/$pid/cmdline" 2>/dev/null || true)"
    case "$cmd" in *broccoli-app-oom-guard.sh*--run*) active=YES ;; esac
  fi
  echo "APP_OOM_GUARD_PID=${pid:-stopped}"
  echo "APP_OOM_GUARD_ACTIVE=$active"
  echo "APP_OOM_GUARD_TARGETS=$TARGETS"
  echo "APP_OOM_GUARD_THRESHOLDS mem_kb=$MIN_MEM_KB swap_kb=$MIN_SWAP_KB max_rss_kb=$MAX_RSS_KB default_adj=$PROTECT_ADJ termux_adj=$TERMUX_ADJ chatgpt_adj=$CHATGPT_ADJ rustdesk_adj=$RUSTDESK_ADJ process_adj=$PROCESS_ADJ"
  mkdir -p "$STATE_DIR" 2>/dev/null || true
  PS_SNAPSHOT_FILE="$STATE_DIR/ps-scan-status.$$"
  if ! "$PS_BIN" -A -o pid,args > "$PS_SNAPSHOT_FILE" 2>/dev/null; then
    rm -f "$PS_SNAPSHOT_FILE"
    PS_SNAPSHOT_FILE=""
  fi
  for package in $TARGETS; do
    find_package_pids "$package"
    pids="$FOUND_PIDS"
    for pid in $pids; do
      valid_uint "$pid" || continue
      [ -r "$PROC_ROOT/$pid/status" ] || continue
      echo "package=$package pid=$pid rss_kb=$(read_rss_kb "$pid") oom_score_adj=$(read_adj "$pid") target_adj=$(priority_for_package "$package")"
    done
  done
  [ -n "$PS_SNAPSHOT_FILE" ] && rm -f "$PS_SNAPSHOT_FILE"
  PS_SNAPSHOT_FILE=""
}

case "${1:-}" in
  --status) status; exit 0 ;;
  --stop)
    pid="$(cat "$PIDFILE" 2>/dev/null || true)"
    boot="$(state_value "$OWNER" boot_id)"
    start="$(state_value "$OWNER" starttime)"
    case "$pid" in ''|*[!0-9]*) echo "APP_OOM_GUARD=NOT_RUNNING"; exit 0 ;; esac
    if [ "$boot" = "$(read_boot_id)" ] && [ -d "$PROC_ROOT/$pid" ] && [ "$start" = "$(read_starttime "$pid")" ]; then
      cmd="$(tr '\000' ' ' < "$PROC_ROOT/$pid/cmdline" 2>/dev/null || true)"
      case "$cmd" in *broccoli-app-oom-guard.sh*) kill -TERM "$pid" 2>/dev/null || true; echo "APP_OOM_GUARD_STOP_REQUESTED pid=$pid" ;; *) echo "APP_OOM_GUARD=STALE_PIDFILE" ;; esac
    else
      echo "APP_OOM_GUARD=STALE_PIDFILE"
    fi
    exit 0
    ;;
  --once)
    start_guard
    trap cleanup EXIT
    scan_once
    echo "APP_OOM_GUARD_ONCE=PASS"
    exit 0
    ;;
  ""|--run) ;;
  *) echo "usage: $0 [--run|--once|--status|--stop]" >&2; exit 64 ;;
esac

case "$MIN_MEM_KB:$MIN_SWAP_KB:$MAX_RSS_KB:$INTERVAL:$PROTECT_ADJ" in *[!0-9:-]*|:*) echo "APP_OOM_GUARD invalid numeric configuration" >&2; exit 64 ;; esac
[ "$MIN_MEM_KB" -gt 0 ] && [ "$MIN_SWAP_KB" -ge 0 ] && [ "$MAX_RSS_KB" -gt 0 ] && [ "$INTERVAL" -ge 1 ] && [ "$INTERVAL" -le 60 ] || { echo "APP_OOM_GUARD configuration out of range" >&2; exit 64; }
valid_adj "$PROTECT_ADJ" && valid_adj "$TERMUX_ADJ" && valid_adj "$CHATGPT_ADJ" && valid_adj "$RUSTDESK_ADJ" && valid_adj "$PROCESS_ADJ" || { echo "APP_OOM_GUARD priorities must be -1000..-1" >&2; exit 64; }

start_guard
trap cleanup EXIT
trap 'exit 0' HUP INT TERM
while :; do
  scan_once
  sleep "$INTERVAL"
done