#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HOME/broccoli-dns"
PIDFILE="$ROOT/run/dnsmasq.pid"
BOOTFILE="$ROOT/run/dnsmasq.boot_id"
LOG="$ROOT/logs/dnsmasq.log"
SERVICE_UID="${BROCCOLI_DNS_SERVICE_UID:-$(id -u)}"
DNSMASQ_BIN="${BROCCOLI_DNSMASQ_BIN:-/system/bin/dnsmasq}"
TERMUX_DNSMASQ_BIN="${BROCCOLI_TERMUX_DNSMASQ_BIN:-${PREFIX:-/data/data/com.termux/files/usr}/bin/dnsmasq}"
HOSTS_FILE="${BROCCOLI_SYSTEM_HOSTS:-/system/etc/hosts}"
PROC_ROOT="${BROCCOLI_PROC_ROOT:-/proc}"
BOOT_ID_FILE="${BROCCOLI_BOOT_ID_FILE:-$PROC_ROOT/sys/kernel/random/boot_id}"
mkdir -p "$ROOT/logs" "$ROOT/run" "$ROOT/state"
BOOT_ID="$(cat "$BOOT_ID_FILE" 2>/dev/null || true)"
[ -n "$BOOT_ID" ] || { echo "Kernel boot ID is unavailable: $BOOT_ID_FILE" >&2; exit 78; }

write_pid_state() {
  local pid="$1"
  printf '%s\n' "$pid" > "$PIDFILE.tmp.$$"
  mv -f "$PIDFILE.tmp.$$" "$PIDFILE"
  printf '%s\n' "$BOOT_ID" > "$BOOTFILE.tmp.$$"
  mv -f "$BOOTFILE.tmp.$$" "$BOOTFILE"
}
clear_pid_state() {
  rm -f "$PIDFILE" "$BOOTFILE" "$PIDFILE.tmp.$$" "$BOOTFILE.tmp.$$"
}
[ -r "$HOSTS_FILE" ] || { echo "Deployed hosts file is not readable: $HOSTS_FILE" >&2; exit 69; }
bash "$SCRIPT_DIR/start-dnsproxy.sh"
grep -Fq '0100007F:14EA' "$PROC_ROOT/net/udp" || { echo "DoH proxy listener 127.0.0.1:5354 missing" >&2; exit 1; }
"$DNSMASQ_BIN" --test --conf-file="$ROOT/dnsmasq.conf"

listener_pid() {
  bash "$SCRIPT_DIR/find-udp-listener-pid.sh" 0100007F:14E9 "$SERVICE_UID"
}
verify_dnsmasq_listener() {
  local pid="$1"
  local cmdline_file="$PROC_ROOT/$pid/cmdline"
  local exe_file="$PROC_ROOT/$pid/exe"
  local live_exe system_exe termux_exe termux_version
  local -a ARGV=()
  if [ ! -r "$cmdline_file" ] || [ ! -L "$exe_file" ]; then
    echo "dnsmasq listener pid=$pid is not fully inspectable; refusing to accept an unverified resolver" >&2
    return 1
  fi
  mapfile -d '' -t ARGV < "$cmdline_file"
  if [ "${#ARGV[@]}" -ne 3 ] ||
     [ "${ARGV[1]:-}" != "--no-daemon" ] ||
     [ "${ARGV[2]:-}" != "--conf-file=$ROOT/dnsmasq.conf" ]; then
    echo "dnsmasq listener pid=$pid argv is not the exact approved command/config" >&2
    return 1
  fi
  live_exe="$(readlink "$exe_file" 2>/dev/null || true)"
  system_exe="$(readlink -f "$DNSMASQ_BIN" 2>/dev/null || true)"
  termux_exe="$(readlink -f "$TERMUX_DNSMASQ_BIN" 2>/dev/null || true)"
  if [ -z "$live_exe" ]; then
    echo "dnsmasq listener pid=$pid executable link cannot be read; refusing reuse" >&2
    return 1
  fi
  case "$live_exe" in
    "$system_exe")
      [ "$exe_file" -ef "$DNSMASQ_BIN" ] || {
        echo "dnsmasq listener pid=$pid live image does not match the system binary inode" >&2
        return 1
      }
      [ "${ARGV[0]}" = "$DNSMASQ_BIN" ] || [ "${ARGV[0]}" = "$system_exe" ] || {
        echo "dnsmasq listener pid=$pid argv does not match the system executable" >&2
        return 1
      }
      ;;
    "$termux_exe")
      [ "$exe_file" -ef "$TERMUX_DNSMASQ_BIN" ] || {
        echo "dnsmasq listener pid=$pid live image does not match the Termux binary inode" >&2
        return 1
      }
      [ "${ARGV[0]}" = "$TERMUX_DNSMASQ_BIN" ] || [ "${ARGV[0]}" = "$termux_exe" ] || {
        echo "dnsmasq listener pid=$pid argv does not match the Termux executable" >&2
        return 1
      }
      if ! termux_version="$("$TERMUX_DNSMASQ_BIN" --version 2>/dev/null | sed -n '1p')" || [ -z "$termux_version" ]; then
        echo "dnsmasq listener pid=$pid Termux binary version cannot be verified; refusing reuse" >&2
        return 1
      fi
      case "$termux_version" in
        *"2.51"*)
          echo "dnsmasq listener pid=$pid uses known-busy-loop Termux dnsmasq 2.51; refusing reuse" >&2
          return 1
          ;;
      esac
      ;;
    *)
      echo "dnsmasq listener pid=$pid executable is not an approved system or Termux binary" >&2
      return 1
      ;;
  esac
  return 0
}

# The optional runit service does not write this launcher's PID file. Detect
# its live listener first so a later manual ~/init never starts a second
# dnsmasq on port 5353.
if LISTENER_PID="$(listener_pid)"; then
  if ! verify_dnsmasq_listener "$LISTENER_PID"; then
    echo "BROCCOLI_DNSMASQ_LISTENER_MISMATCH: leaving existing port-5353 process untouched" >&2
    exit 78
  fi
  write_pid_state "$LISTENER_PID"
  echo "dnsmasq already listening with verified Broccoli config pid=$LISTENER_PID"
  exit 0
else
  OWNER_RC=$?
  if [ "$OWNER_RC" -ne 1 ]; then
    echo "BROCCOLI_DNSMASQ_LISTENER_OWNER_UNKNOWN: active port-5353 socket owner is not safely identifiable; refusing a second daemon" >&2
    exit 78
  fi
fi

if [ -f "$PIDFILE" ]; then
  OLD_PID="$(sed -n '1p' "$PIDFILE")"
  OLD_BOOT_ID="$(cat "$BOOTFILE" 2>/dev/null || true)"
  if [ "$OLD_BOOT_ID" != "$BOOT_ID" ] || ! [[ "$OLD_PID" =~ ^[1-9][0-9]*$ ]] || ! kill -0 "$OLD_PID" 2>/dev/null; then
    echo "Discarding stale dnsmasq PID state from a previous boot or dead process"
    clear_pid_state
  elif verify_dnsmasq_listener "$OLD_PID"; then
    echo "dnsmasq process pid=$OLD_PID is alive but port 5353 is not active; refusing duplicate launch" >&2
    exit 78
  else
    echo "Discarding recycled/unrelated dnsmasq PID state pid=$OLD_PID; no process will be signaled"
    clear_pid_state
  fi
fi
nohup "$DNSMASQ_BIN" --no-daemon --conf-file="$ROOT/dnsmasq.conf" >> "$LOG" 2>&1 </dev/null &
PID=$!
sleep 1
if ! kill -0 "$PID" 2>/dev/null; then
  echo "dnsmasq launch process exited before health verification; see $LOG" >&2
  clear_pid_state
  exit 1
fi
if ACTUAL_PID="$(listener_pid)"; then
  if [ "$ACTUAL_PID" != "$PID" ]; then
    echo "BROCCOLI_DNSMASQ_LAUNCH_OWNER_MISMATCH: launched pid=$PID but port-5353 owner is pid=$ACTUAL_PID; leaving both untouched" >&2
    clear_pid_state
    exit 78
  fi
  if ! verify_dnsmasq_listener "$ACTUAL_PID"; then
    echo "BROCCOLI_DNSMASQ_LAUNCH_IDENTITY_MISMATCH: new listener failed exact process verification; leaving it untouched" >&2
    clear_pid_state
    exit 78
  fi
else
  OWNER_RC=$?
  echo "dnsmasq launched but its port-5353 owner could not be verified (rc=$OWNER_RC); see $LOG" >&2
  clear_pid_state
  [ "$OWNER_RC" -eq 1 ] && exit 1
  exit 78
fi
write_pid_state "$PID"
echo "dnsmasq started and verified pid=$PID (hosts=$HOSTS_FILE upstream=DoH:127.0.0.1#5354)"
