#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
PIDFILE="$HOME/broccoli-dns/run/dnsproxy.pid"
[ -f "$PIDFILE" ] || { echo "dnsproxy pid file absent"; exit 0; }
PID="$(cat "$PIDFILE")"
if kill -0 "$PID" 2>/dev/null; then
 kill -TERM "$PID"
 for i in $(seq 1 20); do if ! kill -0 "$PID" 2>/dev/null; then rm -f "$PIDFILE"; echo "dnsproxy stopped"; exit 0; fi; sleep 0.25; done
 echo "dnsproxy did not stop within 5 seconds" >&2; exit 1
fi
rm -f "$PIDFILE"; echo "stale dnsproxy pid file removed"
