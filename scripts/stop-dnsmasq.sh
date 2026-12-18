#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
ROOT="$HOME/broccoli-dns"
PIDFILE="$ROOT/run/dnsmasq.pid"
[ -f "$PIDFILE" ] || { echo "dnsmasq pid file absent; no action"; exit 0; }
PID=$(cat "$PIDFILE")
if kill -0 "$PID" 2>/dev/null; then
 kill -TERM "$PID"
 for i in $(seq 1 20); do
  if ! kill -0 "$PID" 2>/dev/null; then rm -f "$PIDFILE"; echo "dnsmasq stopped"; exit 0; fi
  sleep 0.25
 done
 echo "dnsmasq did not stop within 5 seconds; no SIGKILL sent" >&2
 exit 1
fi
rm -f "$PIDFILE"; echo "stale dnsmasq pid file removed"
