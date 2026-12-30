#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
ROOT="$HOME/broccoli-dns"
BIN="$ROOT/bin/linux-arm64/dnsproxy"
PIDFILE="$ROOT/run/dnsproxy.pid"
LOG="$ROOT/logs/dnsproxy-doh.log"
CERT="$PREFIX/etc/tls/cert.pem"
PROC_ROOT="${BROCCOLI_PROC_ROOT:-/proc}"
mkdir -p "$ROOT/run" "$ROOT/logs"
[ -x "$BIN" ] || { echo "dnsproxy binary missing: $BIN" >&2; exit 69; }
[ -r "$CERT" ] || { echo "CA bundle missing: $CERT" >&2; exit 69; }
listener_pid() {
  netstat -anp 2>/dev/null | awk '$4=="127.0.0.1:5354" && $6=="LISTEN" && $7 ~ /dnsproxy/ {split($7,a,"/"); pid=a[1]} END {if (pid != "") print pid}'
}
verify_doh_listener() {
  local pid="$1"
  local cmdline_file="$PROC_ROOT/$pid/cmdline"
  local environ_file="$PROC_ROOT/$pid/environ"
  local cmdline environ required
  if [ ! -r "$cmdline_file" ] || [ ! -r "$environ_file" ]; then
    echo "dnsproxy listener pid=$pid is not inspectable; refusing to accept an unverified resolver" >&2
    return 1
  fi
  cmdline="$(tr '\\0' ' ' < "$cmdline_file" 2>/dev/null || true)"
  for required in \
    "https://dns.google/dns-query" \
    "https://cloudflare-dns.com/dns-query" \
    "--upstream-mode=parallel"; do
    case "$cmdline" in
      *"$required"*) ;;
      *)
        echo "dnsproxy listener pid=$pid is missing required DoH argument: $required" >&2
        return 1
        ;;
    esac
  done
  environ="$(tr '\\0' '\\n' < "$environ_file" 2>/dev/null || true)"
  if ! printf '%s\\n' "$environ" | grep -Fxq "SSL_CERT_FILE=$CERT"; then
    echo "dnsproxy listener pid=$pid is not using the configured Termux CA bundle: $CERT" >&2
    return 1
  fi
  return 0
}

PID="$(listener_pid)"
if [ -n "$PID" ]; then
  if ! verify_doh_listener "$PID"; then
    echo "BROCCOLI_DOH_LISTENER_MISMATCH: leaving existing port-5354 process untouched" >&2
    exit 78
  fi
  echo "$PID" > "$PIDFILE"
  echo "dnsproxy already listening with verified parallel DoH pid=$PID port=5354"
  exit 0
fi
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
