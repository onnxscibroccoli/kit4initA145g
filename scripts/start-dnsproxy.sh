#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
ROOT="$HOME/broccoli-dns"
BIN="$ROOT/bin/linux-arm64/dnsproxy"
PIDFILE="$ROOT/run/dnsproxy.pid"
LOG="$ROOT/logs/dnsproxy-dot.log"
CERT="$PREFIX/etc/tls/cert.pem"
mkdir -p "$ROOT/run" "$ROOT/logs"
[ -x "$BIN" ] || { echo "dnsproxy binary missing: $BIN" >&2; exit 69; }
[ -r "$CERT" ] || { echo "CA bundle missing: $CERT" >&2; exit 69; }
if [ -f "$PIDFILE" ]; then PID="$(cat "$PIDFILE")"; if kill -0 "$PID" 2>/dev/null && grep -Fq '0100007F:14EA' /proc/net/udp; then echo "dnsproxy already running pid=$PID"; exit 0; fi; rm -f "$PIDFILE"; fi
SSL_CERT_FILE="$CERT" nohup "$BIN" -l 127.0.0.1 -p 5354 -u tls://dns.google -b 8.8.8.8:53 --cache --timeout=8s --verbose --output="$LOG" >/dev/null 2>&1 </dev/null &
PID=$!; echo "$PID" > "$PIDFILE"; sleep 1
if ! kill -0 "$PID" 2>/dev/null || ! grep -Fq '0100007F:14EA' /proc/net/udp; then echo "dnsproxy failed to bind; see $LOG" >&2; rm -f "$PIDFILE"; exit 1; fi
echo "dnsproxy DoT upstream active pid=$PID port=5354"
