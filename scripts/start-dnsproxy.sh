#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
ROOT="$HOME/broccoli-dns"
BIN="$ROOT/bin/linux-arm64/dnsproxy"
PIDFILE="$ROOT/run/dnsproxy.pid"
LOG="$ROOT/logs/dnsproxy-doh.log"
CERT="$PREFIX/etc/tls/cert.pem"
mkdir -p "$ROOT/run" "$ROOT/logs"
[ -x "$BIN" ] || { echo "dnsproxy binary missing: $BIN" >&2; exit 69; }
[ -r "$CERT" ] || { echo "CA bundle missing: $CERT" >&2; exit 69; }
listener_pid() {
  netstat -anp 2>/dev/null | awk '$4=="127.0.0.1:5354" && $6=="LISTEN" && $7 ~ /dnsproxy/ {split($7,a,"/"); pid=a[1]} END {if (pid != "") print pid}'
}
PID="$(listener_pid)"
if [ -n "$PID" ]; then echo "$PID" > "$PIDFILE"; echo "dnsproxy already listening pid=$PID port=5354"; exit 0; fi
rm -f "$PIDFILE"
SSL_CERT_FILE="$CERT" nohup "$BIN" -l 127.0.0.1 -p 5354 -u https://dns.google/dns-query -u https://cloudflare-dns.com/dns-query --upstream-mode=parallel -b 8.8.8.8:53 -b 1.1.1.1:53 --cache --timeout=8s --verbose --output="$LOG" >/dev/null 2>&1 </dev/null &
LAUNCH_PID=$!
for i in $(seq 1 20); do
  PID="$(listener_pid)"
  if [ -n "$PID" ]; then echo "$PID" > "$PIDFILE"; echo "dnsproxy DoH parallel upstreams active pid=$PID port=5354"; exit 0; fi
  sleep 0.25
done
echo "dnsproxy failed to bind after 5 seconds; launcher_pid=$LAUNCH_PID" >&2
tail -40 "$LOG" >&2
exit 1
