#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HOME/broccoli-dns"
PIDFILE="$ROOT/run/dnsmasq.pid"
LOG="$ROOT/logs/dnsmasq.log"
mkdir -p "$ROOT/logs" "$ROOT/run" "$ROOT/state"
[ -r /system/etc/hosts ] || { echo "Deployed /system/etc/hosts is not readable" >&2; exit 69; }
bash "$SCRIPT_DIR/start-dnsproxy.sh"
grep -Fq '0100007F:14EA' /proc/net/udp || { echo "DoH proxy listener 127.0.0.1:5354 missing" >&2; exit 1; }
/system/bin/dnsmasq --test --conf-file="$ROOT/dnsmasq.conf"
if [ -f "$PIDFILE" ]; then
  OLD_PID=$(cat "$PIDFILE")
  if kill -0 "$OLD_PID" 2>/dev/null && grep -Fq '0100007F:14E9' /proc/net/udp; then echo "dnsmasq already running pid=$OLD_PID"; exit 0; fi
  rm -f "$PIDFILE"
fi
nohup /system/bin/dnsmasq --no-daemon --conf-file="$ROOT/dnsmasq.conf" >> "$LOG" 2>&1 </dev/null &
PID=$!
echo "$PID" > "$PIDFILE"
sleep 1
if ! kill -0 "$PID" 2>/dev/null || ! grep -Fq '0100007F:14E9' /proc/net/udp; then echo "dnsmasq failed to remain listening; see $LOG" >&2; rm -f "$PIDFILE"; exit 1; fi
echo "dnsmasq started pid=$PID (hosts=/system/etc/hosts upstream=DoH:127.0.0.1#5354)"
