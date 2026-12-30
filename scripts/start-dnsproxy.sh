#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HOME/broccoli-dns"
SERVICE_UID="${BROCCOLI_DNS_SERVICE_UID:-$(id -u)}"
BIN="$ROOT/bin/linux-arm64/dnsproxy"
PIDFILE="$ROOT/run/dnsproxy.pid"
LOG="$ROOT/logs/dnsproxy-doh.log"
CERT="$PREFIX/etc/tls/cert.pem"
PROC_ROOT="${BROCCOLI_PROC_ROOT:-/proc}"
mkdir -p "$ROOT/run" "$ROOT/logs"
[ -x "$BIN" ] || { echo "dnsproxy binary missing: $BIN" >&2; exit 69; }
[ -r "$CERT" ] || { echo "CA bundle missing: $CERT" >&2; exit 69; }
listener_pid() {
  bash "$SCRIPT_DIR/find-udp-listener-pid.sh" 0100007F:14EA "$SERVICE_UID"
}
verify_doh_listener() {
  local pid="$1"
  local cmdline_file="$PROC_ROOT/$pid/cmdline"
  local exe_file="$PROC_ROOT/$pid/exe"
  local environ_file="$PROC_ROOT/$pid/environ"
  local environ
  local -a ARGV=() EXPECTED=()
  if [ ! -r "$cmdline_file" ] || [ ! -r "$environ_file" ]; then
    echo "dnsproxy listener pid=$pid is not inspectable; refusing to accept an unverified resolver" >&2
    return 1
  fi
  mapfile -d '' -t ARGV < "$cmdline_file"
  EXPECTED=(
    "$BIN" "-l" "127.0.0.1" "-p" "5354"
    "-u" "https://dns.google/dns-query"
    "-u" "https://cloudflare-dns.com/dns-query"
    "--upstream-mode=parallel"
    "-b" "8.8.8.8:53" "-b" "1.1.1.1:53"
    "--cache" "--timeout=8s" "--verbose"
    "--output=$ROOT/logs/dnsproxy-doh.log"
  )
  if [ "${#ARGV[@]}" -ne "${#EXPECTED[@]}" ]; then
    echo "dnsproxy listener pid=$pid argv length does not match the approved DoH invocation (actual=${#ARGV[@]} expected=${#EXPECTED[@]})" >&2
    return 1
  fi
  local i
  for i in "${!EXPECTED[@]}"; do
    if [ "${ARGV[$i]}" != "${EXPECTED[$i]}" ]; then
      echo "dnsproxy listener pid=$pid argv[$i] does not match the approved DoH invocation" >&2
      return 1
    fi
  done
  [ "$exe_file" -ef "$BIN" ] || {
    echo "dnsproxy listener pid=$pid executable image does not match $BIN" >&2
    return 1
  }
  environ="$(tr '\0' '\n' < "$environ_file" 2>/dev/null || true)"
  if ! printf '%s\n' "$environ" | grep -Fxq "SSL_CERT_FILE=$CERT"; then
    echo "dnsproxy listener pid=$pid is not using the configured Termux CA bundle: $CERT" >&2
    return 1
  fi
  return 0
}

if PID="$(listener_pid)"; then
  if ! verify_doh_listener "$PID"; then
    echo "BROCCOLI_DOH_LISTENER_MISMATCH: leaving existing port-5354 process untouched" >&2
    exit 78
  fi
  echo "$PID" > "$PIDFILE"
  echo "dnsproxy already listening with verified parallel DoH pid=$PID port=5354"
  exit 0
else
  OWNER_RC=$?
  if [ "$OWNER_RC" -ne 1 ]; then
    echo "BROCCOLI_DOH_LISTENER_OWNER_UNKNOWN: active port-5354 socket owner is not safely identifiable" >&2
    exit 78
  fi
fi
rm -f "$PIDFILE"
SSL_CERT_FILE="$CERT" nohup "$BIN" -l 127.0.0.1 -p 5354 -u https://dns.google/dns-query -u https://cloudflare-dns.com/dns-query --upstream-mode=parallel -b 8.8.8.8:53 -b 1.1.1.1:53 --cache --timeout=8s --verbose --output="$LOG" >/dev/null 2>&1 </dev/null &
LAUNCH_PID=$!
for i in $(seq 1 20); do
  if PID="$(listener_pid)"; then
    if ! verify_doh_listener "$PID"; then
      echo "BROCCOLI_DOH_LISTENER_MISMATCH: new port-5354 process failed identity verification; leaving it untouched" >&2
      exit 78
    fi
    echo "$PID" > "$PIDFILE"
    echo "dnsproxy DoH parallel upstreams active and verified pid=$PID port=5354"
    exit 0
  else
    OWNER_RC=$?
    if [ "$OWNER_RC" -ne 1 ]; then
      echo "BROCCOLI_DOH_LISTENER_OWNER_UNKNOWN: new port-5354 socket owner is not safely identifiable" >&2
      exit 78
    fi
  fi
  sleep 0.25
done
echo "dnsproxy failed to bind after 5 seconds; launcher_pid=$LAUNCH_PID" >&2
tail -40 "$LOG" >&2
exit 1
