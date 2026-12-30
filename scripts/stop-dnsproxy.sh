#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HOME/broccoli-dns"
BIN="$ROOT/bin/linux-arm64/dnsproxy"
PIDFILE="$ROOT/run/dnsproxy.pid"
LOG="$ROOT/logs/dnsproxy-doh.log"
PREFIX_ROOT="${PREFIX:-/data/data/com.termux/files/usr}"
CERT="$PREFIX_ROOT/etc/tls/cert.pem"
PROC_ROOT="${BROCCOLI_PROC_ROOT:-/proc}"
SERVICE_UID="${BROCCOLI_DNS_SERVICE_UID:-$(id -u)}"
RUN_SERVICE_DIR="$PREFIX_ROOT/var/service/broccoli-dnsproxy"

listener_pid() {
  bash "$SCRIPT_DIR/find-udp-listener-pid.sh" 0100007F:14EA "$SERVICE_UID"
}

if PID="$(listener_pid)"; then
  :
else
  RC=$?
  if [ "$RC" -eq 1 ]; then
    rm -f "$PIDFILE"
    echo "dnsproxy listener absent; stale PID state removed without signaling"
    exit 0
  fi
  echo "dnsproxy listener owner cannot be verified; refusing to signal any process" >&2
  exit 78
fi

CMDLINE_FILE="$PROC_ROOT/$PID/cmdline"
EXE_FILE="$PROC_ROOT/$PID/exe"
ENVIRON_FILE="$PROC_ROOT/$PID/environ"
[ -r "$CMDLINE_FILE" ] && [ -r "$ENVIRON_FILE" ] && [ -L "$EXE_FILE" ] || {
  echo "dnsproxy process identity is not inspectable; refusing to signal" >&2
  exit 78
}

mapfile -d '' -t ARGV < "$CMDLINE_FILE"
EXPECTED=(
  "$BIN" "-l" "127.0.0.1" "-p" "5354"
  "-u" "https://dns.google/dns-query"
  "-u" "https://cloudflare-dns.com/dns-query"
  "--upstream-mode=parallel"
  "-b" "8.8.8.8:53" "-b" "1.1.1.1:53"
  "--cache" "--timeout=8s" "--verbose"
  "--output=$ROOT/logs/dnsproxy-doh.log"
)
[ "${#ARGV[@]}" -eq "${#EXPECTED[@]}" ] || {
  echo "dnsproxy argv length does not match the approved DoH invocation; refusing to signal" >&2
  exit 78
}
for i in "${!EXPECTED[@]}"; do
  [ "${ARGV[$i]}" = "${EXPECTED[$i]}" ] || {
    echo "dnsproxy argv[$i] does not match the approved DoH invocation; refusing to signal" >&2
    exit 78
  }
done
[ "$EXE_FILE" -ef "$BIN" ] || {
  echo "dnsproxy live executable image does not match $BIN; refusing to signal" >&2
  exit 78
}
ENVIRON="$(tr '\0' '\n' < "$ENVIRON_FILE" 2>/dev/null || true)"
printf '%s\n' "$ENVIRON" | grep -Fxq "SSL_CERT_FILE=$CERT" || {
  echo "dnsproxy process does not use the configured Termux CA bundle; refusing to signal" >&2
  exit 78
}

PARENT_PID="$(awk '$1 == "PPid:" {print $2; exit}' "$PROC_ROOT/$PID/status" 2>/dev/null || true)"
[ -n "$PARENT_PID" ] && [[ "$PARENT_PID" =~ ^[0-9]+$ ]] || {
  echo "dnsproxy parent process is not inspectable; refusing to signal" >&2
  exit 78
}
SUPERVISOR_PID="$(cat "$RUN_SERVICE_DIR/supervise/pid" 2>/dev/null || true)"
if [ -n "$SUPERVISOR_PID" ] && [ "$PARENT_PID" = "$SUPERVISOR_PID" ]; then
  echo "dnsproxy is owned by the runit supervisor; use sv down, not the manual stop helper" >&2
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
  *"/runsv "*"$RUN_SERVICE_DIR"*|*"/runsv"*"broccoli-dnsproxy"*)
    echo "dnsproxy parent is the runit supervisor; use sv down, not the manual stop helper" >&2
    exit 78
    ;;
esac

kill -TERM "$PID"
for i in $(seq 1 20); do
  if CURRENT_PID="$(listener_pid)"; then
    if [ "$CURRENT_PID" != "$PID" ]; then
      echo "a different dnsproxy owner appeared on port 5354; not signaling it" >&2
      exit 78
    fi
  else
    RC=$?
    if [ "$RC" -eq 1 ]; then
      rm -f "$PIDFILE"
      echo "verified manual DoH dnsproxy stopped pid=$PID"
      exit 0
    fi
    echo "dnsproxy stop sent TERM but listener ownership became uninspectable" >&2
    exit 78
  fi
  sleep 0.25
done

echo "dnsproxy did not stop within 5 seconds; no SIGKILL sent pid=$PID log=$LOG" >&2
exit 1
