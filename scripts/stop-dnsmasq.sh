#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HOME/broccoli-dns"
PIDFILE="$ROOT/run/dnsmasq.pid"
BOOTFILE="$ROOT/run/dnsmasq.boot_id"
PROC_ROOT="${BROCCOLI_PROC_ROOT:-/proc}"
BOOT_ID_FILE="${BROCCOLI_BOOT_ID_FILE:-$PROC_ROOT/sys/kernel/random/boot_id}"
SERVICE_UID="${BROCCOLI_DNS_SERVICE_UID:-$(id -u)}"
PREFIX_ROOT="${PREFIX:-/data/data/com.termux/files/usr}"
DNSMASQ_BIN="${BROCCOLI_DNSMASQ_BIN:-/system/bin/dnsmasq}"
TERMUX_DNSMASQ_BIN="${BROCCOLI_TERMUX_DNSMASQ_BIN:-$PREFIX_ROOT/bin/dnsmasq}"
RUN_SERVICE_DIR="$PREFIX_ROOT/var/service/broccoli-dnsmasq"
RUN_SERVICE_SUPERVISOR_PIDFILE="$RUN_SERVICE_DIR/supervise/pid"

clear_pid_state() {
  rm -f "$PIDFILE" "$BOOTFILE"
}

[ -f "$PIDFILE" ] || { echo "dnsmasq pid file absent; no action"; exit 0; }
BOOT_ID="$(cat "$BOOT_ID_FILE" 2>/dev/null || true)"
[ -n "$BOOT_ID" ] || { echo "Kernel boot ID unavailable; refusing to signal any process" >&2; exit 78; }
PID="$(sed -n '1p' "$PIDFILE")"
SAVED_BOOT_ID="$(cat "$BOOTFILE" 2>/dev/null || true)"
if [ "$SAVED_BOOT_ID" != "$BOOT_ID" ] || ! [[ "$PID" =~ ^[1-9][0-9]*$ ]]; then
  clear_pid_state
  echo "stale dnsmasq PID state removed; no process was signaled"
  exit 0
fi

if ACTUAL_PID="$(bash "$SCRIPT_DIR/find-udp-listener-pid.sh" 0100007F:14E9 "$SERVICE_UID")"; then
  :
else
  RC=$?
  if [ "$RC" -eq 1 ]; then
    clear_pid_state
    echo "dnsmasq listener absent; stale PID state removed without signaling"
    exit 0
  fi
  echo "dnsmasq listener owner cannot be verified; refusing to signal any process" >&2
  exit 78
fi

[ "$ACTUAL_PID" = "$PID" ] || {
  echo "dnsmasq PID file does not match the current port-5353 owner; refusing to signal" >&2
  exit 78
}

CMDLINE_FILE="$PROC_ROOT/$PID/cmdline"
EXE_FILE="$PROC_ROOT/$PID/exe"
[ -r "$CMDLINE_FILE" ] && [ -L "$EXE_FILE" ] || {
  echo "dnsmasq process identity is not inspectable; refusing to signal" >&2
  exit 78
}
mapfile -d '' -t ARGV < "$CMDLINE_FILE"
[ "${#ARGV[@]}" -eq 3 ] &&
  [ "${ARGV[1]:-}" = "--no-daemon" ] &&
  [ "${ARGV[2]:-}" = "--conf-file=$ROOT/dnsmasq.conf" ] || {
    echo "dnsmasq command/config identity mismatch; refusing to signal" >&2
    exit 78
  }

LIVE_EXE="$(readlink "$EXE_FILE" 2>/dev/null || true)"
SYSTEM_EXE="$(readlink -f "$DNSMASQ_BIN" 2>/dev/null || true)"
TERMUX_EXE="$(readlink -f "$TERMUX_DNSMASQ_BIN" 2>/dev/null || true)"
case "$LIVE_EXE" in
  "$SYSTEM_EXE")
    [ "$EXE_FILE" -ef "$DNSMASQ_BIN" ] &&
      { [ "${ARGV[0]}" = "$DNSMASQ_BIN" ] || [ "${ARGV[0]}" = "$SYSTEM_EXE" ]; } || {
        echo "dnsmasq system executable identity mismatch; refusing to signal" >&2
        exit 78
      }
    ;;
  "$TERMUX_EXE")
    [ "$EXE_FILE" -ef "$TERMUX_DNSMASQ_BIN" ] &&
      { [ "${ARGV[0]}" = "$TERMUX_DNSMASQ_BIN" ] || [ "${ARGV[0]}" = "$TERMUX_EXE" ]; } || {
        echo "dnsmasq Termux executable identity mismatch; refusing to signal" >&2
        exit 78
      }
    TERMUX_VERSION="$("$TERMUX_DNSMASQ_BIN" --version 2>/dev/null | sed -n '1p' || true)"
    case "$TERMUX_VERSION" in
      ""|*"2.51"*)
        echo "Termux dnsmasq version is empty, failed, or unsafe; refusing to signal" >&2
        exit 78
        ;;
    esac
    ;;
  *)
    echo "dnsmasq executable is not an approved system or Termux image; refusing to signal" >&2
    exit 78
    ;;
esac

PARENT_PID="$(awk '$1 == "PPid:" {print $2; exit}' "$PROC_ROOT/$PID/status" 2>/dev/null || true)"
[ -n "$PARENT_PID" ] && [[ "$PARENT_PID" =~ ^[0-9]+$ ]] || {
  echo "dnsmasq parent process is not inspectable; refusing to signal" >&2
  exit 78
}
SUPERVISOR_PID="$(cat "$RUN_SERVICE_SUPERVISOR_PIDFILE" 2>/dev/null || true)"
if [ -n "$SUPERVISOR_PID" ] && [ "$PARENT_PID" = "$SUPERVISOR_PID" ]; then
  echo "dnsmasq is owned by the runit supervisor; use sv down, not the manual stop helper" >&2
  exit 78
fi
PARENT_CMDLINE_FILE="$PROC_ROOT/$PARENT_PID/cmdline"
[ -r "$PARENT_CMDLINE_FILE" ] || {
  echo "dns process parent command line is not inspectable; refusing to signal" >&2
  exit 78
}
PARENT_CMDLINE="$(tr '\0' ' ' < "$PARENT_CMDLINE_FILE" 2>/dev/null || true)"
[ -n "$PARENT_CMDLINE" ] || {
  echo "dns process parent command line is empty; refusing to signal" >&2
  exit 78
}
case "$PARENT_CMDLINE" in
  *"/runsv "*"$RUN_SERVICE_DIR"*|*"/runsv"*"broccoli-dnsmasq"*)
    echo "dnsmasq parent is the runit supervisor; use sv down, not the manual stop helper" >&2
    exit 78
    ;;
esac

kill -TERM "$PID"
for i in $(seq 1 20); do
  if ! kill -0 "$PID" 2>/dev/null; then
    clear_pid_state
    echo "verified manual dnsmasq stopped"
    exit 0
  fi
  sleep 0.25
done

echo "dnsmasq did not stop within 5 seconds; no SIGKILL sent" >&2
exit 1
