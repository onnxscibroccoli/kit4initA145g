#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HOME/broccoli-dns"
PIDFILE="$ROOT/run/dnsmasq.pid"
LOG="$ROOT/logs/dnsmasq.log"
SERVICE_UID="${BROCCOLI_DNS_SERVICE_UID:-$(id -u)}"
DNSMASQ_BIN="${BROCCOLI_DNSMASQ_BIN:-/system/bin/dnsmasq}"
TERMUX_DNSMASQ_BIN="${BROCCOLI_TERMUX_DNSMASQ_BIN:-${PREFIX:-/data/data/com.termux/files/usr}/bin/dnsmasq}"
HOSTS_FILE="${BROCCOLI_SYSTEM_HOSTS:-/system/etc/hosts}"
PROC_ROOT="${BROCCOLI_PROC_ROOT:-/proc}"
mkdir -p "$ROOT/logs" "$ROOT/run" "$ROOT/state"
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
  echo "$LISTENER_PID" > "$PIDFILE"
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
  OLD_PID="$(cat "$PIDFILE")"
  if kill -0 "$OLD_PID" 2>/dev/null; then
    if ! verify_dnsmasq_listener "$OLD_PID"; then
      echo "BROCCOLI_DNSMASQ_LISTENER_MISMATCH: preserving existing PID-file process" >&2
      exit 78
    fi
    echo "dnsmasq process pid=$OLD_PID exists but port 5353 is not active; refusing duplicate launch" >&2
    exit 78
  fi
  rm -f "$PIDFILE"
fi
nohup "$DNSMASQ_BIN" --no-daemon --conf-file="$ROOT/dnsmasq.conf" >> "$LOG" 2>&1 </dev/null &
PID=$!
echo "$PID" > "$PIDFILE"
sleep 1
if ! kill -0 "$PID" 2>/dev/null || ! grep -Fq '0100007F:14E9' "$PROC_ROOT/net/udp"; then echo "dnsmasq failed to remain listening; see $LOG" >&2; rm -f "$PIDFILE"; exit 1; fi
echo "dnsmasq started pid=$PID (hosts=$HOSTS_FILE upstream=DoH:127.0.0.1#5354)"
