#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
ROOT="$HOME/broccoli-dns"
PIDFILE="$ROOT/run/dnsmasq.pid"
LOG="$ROOT/logs/dnsmasq.log"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
if [ -n "${BROCCOLI_DNSMASQ_BIN:-}" ]; then
  DNSMASQ_BIN="$BROCCOLI_DNSMASQ_BIN"
elif [ -x "$PREFIX/bin/dnsmasq" ]; then
  DNSMASQ_BIN="$PREFIX/bin/dnsmasq"
else
  DNSMASQ_BIN=/system/bin/dnsmasq
fi
fail() { echo "Broccoli DNS dnsmasq: $*" >&2; exit 1; }
listener_present() {
  grep -Fq '0100007F:14E9' /proc/net/udp &&
    grep -Fq '0100007F:14E9' /proc/net/tcp
}
mkdir -p "$ROOT/logs" "$ROOT/run" "$ROOT/state"
[ -r /system/etc/hosts ] || fail "deployed /system/etc/hosts is not readable"
[ -x "$DNSMASQ_BIN" ] || fail "dnsmasq binary unavailable: $DNSMASQ_BIN"
DNSMASQ_VERSION="$("$DNSMASQ_BIN" --version 2>/dev/null | sed -n '1p')"
case "$DNSMASQ_VERSION" in
  *"2.51"*) fail "refusing known-busy-loop Android dnsmasq 2.51; use Termux dnsmasq" ;;
esac
bash "$ROOT/start-dnsproxy.sh"
grep -Fq '0100007F:14EA' /proc/net/udp || fail "DoT proxy listener 127.0.0.1:5354 missing"
"$DNSMASQ_BIN" --test --conf-file="$ROOT/dnsmasq.conf"
if [ -f "$PIDFILE" ]; then
  OLD_PID="$(cat "$PIDFILE" 2>/dev/null || true)"
  case "$OLD_PID" in ''|*[!0-9]*) fail "invalid PID file: $PIDFILE" ;; esac
  if kill -0 "$OLD_PID" 2>/dev/null; then
    OLD_NAME="$(cat "/proc/$OLD_PID/comm" 2>/dev/null || true)"
    OLD_CMD="$(tr '\0' ' ' < "/proc/$OLD_PID/cmdline" 2>/dev/null || true)"
    OLD_BIN="${OLD_CMD%% *}"
    [ "$OLD_NAME" = dnsmasq ] || fail "PID $OLD_PID is not dnsmasq; refusing to stop it"
    case "$OLD_BIN" in
      "$PREFIX/bin/dnsmasq"|/system/bin/dnsmasq) ;;
      *) fail "PID $OLD_PID has unexpected executable '$OLD_BIN'; refusing to stop it" ;;
    esac
    if [ "$OLD_BIN" = "$DNSMASQ_BIN" ] && listener_present; then
      echo "dnsmasq already running pid=$OLD_PID binary=$OLD_BIN version=$DNSMASQ_VERSION"
      exit 0
    fi
    echo "dnsmasq runtime mismatch; restarting owned pid=$OLD_PID binary=$OLD_BIN target=$DNSMASQ_BIN"
    kill -TERM "$OLD_PID" || fail "could not stop owned dnsmasq pid=$OLD_PID"
    for attempt in $(seq 1 20); do
      if ! listener_present; then break; fi
      sleep 0.25
    done
    listener_present && fail "dnsmasq listener did not stop; preserving PID file"
  fi
  rm -f "$PIDFILE"
fi
listener_present && fail "port 5353 is occupied without a verified owned PID"
nohup "$DNSMASQ_BIN" --no-daemon --conf-file="$ROOT/dnsmasq.conf" >> "$LOG" 2>&1 </dev/null &
PID=$!
echo "$PID" > "$PIDFILE"
sleep 1
if ! kill -0 "$PID" 2>/dev/null || ! listener_present; then
  echo "dnsmasq failed to remain listening; see $LOG" >&2
  rm -f "$PIDFILE"
  exit 1
fi
PROC_NAME="$(cat "/proc/$PID/comm" 2>/dev/null || true)"
PROC_CMD="$(tr '\0' ' ' < "/proc/$PID/cmdline" 2>/dev/null || true)"
PROC_BIN="${PROC_CMD%% *}"
[ "$PROC_NAME" = dnsmasq ] && [ "$PROC_BIN" = "$DNSMASQ_BIN" ] || fail "started PID $PID does not match selected dnsmasq binary"
echo "dnsmasq started pid=$PID binary=$DNSMASQ_BIN version=$DNSMASQ_VERSION (hosts=/system/etc/hosts + IPv6 companion upstream=DoT:127.0.0.1#5354)"
