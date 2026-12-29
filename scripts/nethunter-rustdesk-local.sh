#!/data/data/com.termux/files/usr/bin/sh
# Local-only RustDesk Server OSS supervisor for NetHunter/Termux on Android.
# POSIX sh: DISU can invoke the firewall subcommand without Bash.
set -eu

HOME_TERMUX="/data/data/com.termux/files/home"
PREFIX="/data/data/com.termux/files/usr"
PATH="/system/bin:/system/xbin:$PREFIX/bin:$PATH"
export PATH
BASE="$HOME_TERMUX/.local/share/broccoli-local-remote"
SERVER_DIR="$BASE/server"
LOG_DIR="$BASE/logs"
STATE_DIR="$BASE/state"
BIN_DIR="$HOME_TERMUX/.local/libexec/rustdesk-server"
DISU_SU="/data/local/tmp/disu/bin/su"
KSU_SU="${KIT_KSU_SU_BIN:-$(command -v su 2>/dev/null || true)}"
SCRIPT_PATH="$HOME_TERMUX/.local/bin/broccoli-local-rustdesk"
SVDIR="$PREFIX/var/service"
HBBS_SERVICE="$SVDIR/rustdesk-hbbs"
HBBR_SERVICE="$SVDIR/rustdesk-hbbr"

fw_one() {
  tool="$1"
  chain=BROCCOLI_RD_LOCAL
  "$tool" -N "$chain" 2>/dev/null || :
  "$tool" -F "$chain"
  "$tool" -A "$chain" -i lo -j ACCEPT
  "$tool" -A "$chain" -j DROP
  for spec in "tcp 21115" "tcp 21116" "udp 21116" "tcp 21117" "tcp 21118" "tcp 21119" "tcp 21128"; do
    set -- $spec
    while "$tool" -D INPUT -p "$1" --dport "$2" -j "$chain" 2>/dev/null; do :; done
    "$tool" -I INPUT 1 -p "$1" --dport "$2" -j "$chain"
  done
}
fw_remove_one() {
  tool="$1"
  chain=BROCCOLI_RD_LOCAL
  for spec in "tcp 21115" "tcp 21116" "udp 21116" "tcp 21117" "tcp 21118" "tcp 21119" "tcp 21128"; do
    set -- $spec
    while "$tool" -D INPUT -p "$1" --dport "$2" -j "$chain" 2>/dev/null; do :; done
  done
  "$tool" -F "$chain" 2>/dev/null || :
  "$tool" -X "$chain" 2>/dev/null || :
}
fw_check_one() {
  tool="$1"
  chain=BROCCOLI_RD_LOCAL
  for spec in "tcp 21115" "tcp 21116" "udp 21116" "tcp 21117" "tcp 21118" "tcp 21119" "tcp 21128"; do
    set -- $spec
    "$tool" -C INPUT -p "$1" --dport "$2" -j "$chain" 2>/dev/null || return 1
  done
  "$tool" -S "$chain" 2>/dev/null | grep -F -- "-i lo -j ACCEPT" >/dev/null || return 1
  "$tool" -S "$chain" 2>/dev/null | grep -F -- "-j DROP" >/dev/null || return 1
}
firewall() {
  [ "$(id -u)" = 0 ] || { echo "firewall subcommand requires DISU UID 0" >&2; exit 77; }
  case "${1:-}" in
    apply)
      command -v iptables >/dev/null 2>&1 && command -v ip6tables >/dev/null 2>&1 || { echo "iptables/ip6tables unavailable" >&2; exit 69; }
      fw_one iptables
      fw_one ip6tables
      echo FIREWALL_LOCAL_ONLY=PASS
      ;;
    check)
      fw_check_one iptables && fw_check_one ip6tables || { echo FIREWALL_LOCAL_ONLY=FAIL >&2; exit 1; }
      echo FIREWALL_LOCAL_ONLY=PASS
      ;;
    remove)
      fw_remove_one iptables
      fw_remove_one ip6tables
      echo FIREWALL_RULES_REMOVED=PASS
      ;;
    *) echo "usage: $SCRIPT_PATH firewall {apply|check|remove}" >&2; exit 64 ;;
  esac
}
if [ "${1:-}" = "firewall" ]; then
  shift
  firewall "${1:-}"
  exit $?
fi

mkdir -p "$SERVER_DIR" "$LOG_DIR" "$STATE_DIR"
chmod 700 "$SERVER_DIR" "$LOG_DIR" "$STATE_DIR"

root_fw() {
  if [ "$(id -u)" = 0 ]; then
    sh "$SCRIPT_PATH" firewall "$1"
    return $?
  fi
  if [ -n "$KSU_SU" ] && [ -x "$KSU_SU" ] &&
     [ "$("$KSU_SU" -M -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ]; then
    "$KSU_SU" -M -c "sh '$SCRIPT_PATH' firewall '$1'"
    return $?
  fi
  [ -x "$DISU_SU" ] || { echo "KSU and DISU root bridges unavailable" >&2; return 69; }
  "$DISU_SU" -u 0 -g 0 -c "sh '$SCRIPT_PATH' firewall '$1'"
}
resource_guard() {
  mem_available="$(awk '$1 == "MemAvailable:" {print $2}' /proc/meminfo)"
  swap_free="$(awk '$1 == "SwapFree:" {print $2}' /proc/meminfo)"
  [ -n "$mem_available" ] && [ -n "$swap_free" ] || {
    echo "RUSTDESK_SERVER_START=BLOCKED_RESOURCE_METRICS_UNAVAILABLE" >&2
    return 78
  }
  min_mem="${RUSTDESK_SERVER_MIN_MEM_AVAILABLE_KB:-262144}"
  min_swap="${RUSTDESK_SERVER_MIN_SWAP_FREE_KB:-524288}"
  if [ "$mem_available" -lt "$min_mem" ] || [ "$swap_free" -lt "$min_swap" ]; then
    echo "RUSTDESK_SERVER_START=BLOCKED_LOW_MEMORY MemAvailable_kB=$mem_available SwapFree_kB=$swap_free required_mem_kB=$min_mem required_swap_kB=$min_swap"
    return 75
  fi
  echo "RUSTDESK_SERVER_RESOURCE_GUARD=PASS MemAvailable_kB=$mem_available SwapFree_kB=$swap_free"
}
tcp_up() {
  python - "$1" <<'PY'
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.settimeout(1.5)
try:
    s.connect(("127.0.0.1", int(sys.argv[1])))
except OSError:
    sys.exit(1)
finally:
    s.close()
PY
}
wait_port_state() {
  port="$1"
  expected="$2"
  n=0
  while :; do
    if tcp_up "$port"; then state=up; else state=down; fi
    [ "$state" = "$expected" ] && return 0
    n=$((n+1))
    [ "$n" -lt 50 ] || return 1
    sleep 0.2
  done
}
service_up() {
  svc="$1"
  out="$(sv status "$svc" 2>&1 || :)"
  printf '%s\n' "$out"
  case "$out" in *"normally down"*) return 1 ;; run:*) return 0 ;; *) return 1 ;; esac
}
install_services() {
  command -v sv >/dev/null 2>&1 || { echo "termux-services/sv is missing" >&2; return 69; }
  [ -d "$SVDIR" ] || { echo "Termux service directory missing: $SVDIR" >&2; return 69; }
  sv status "$SVDIR/commander" >/dev/null 2>&1 || { echo "Termux runsvdir is not active; open a Termux shell and retry" >&2; return 69; }

  # Create the down marker before the run script so runsvdir cannot race-start
  # an unprotected wildcard-bound server.
  mkdir -p "$HBBS_SERVICE" "$HBBR_SERVICE"
  touch "$HBBS_SERVICE/down" "$HBBR_SERVICE/down"
  sv down "$HBBS_SERVICE" >/dev/null 2>&1 || :
  sv down "$HBBR_SERVICE" >/dev/null 2>&1 || :

  cat > "$HBBS_SERVICE/run" <<'HBBS_RUN'
#!/data/data/com.termux/files/usr/bin/sh
set -eu
HOME_TERMUX="/data/data/com.termux/files/home"
BASE="$HOME_TERMUX/.local/share/broccoli-local-remote"
SERVER_DIR="$BASE/server"
LOG_DIR="$BASE/logs"
BIN_DIR="$HOME_TERMUX/.local/libexec/rustdesk-server"
mkdir -p "$SERVER_DIR" "$LOG_DIR"
chmod 700 "$SERVER_DIR" "$LOG_DIR"
cd "$SERVER_DIR"
if [ -r "$BASE/state/hbbs.env" ]; then
  . "$BASE/state/hbbs.env"
fi
export RUST_LOG=info
export ALWAYS_USE_RELAY="${ALWAYS_USE_RELAY:-Y}"
exec >> "$LOG_DIR/hbbs.log" 2>&1
exec "$BIN_DIR/hbbs" -p 21116 -r 127.0.0.1:21117 -k _
HBBS_RUN
  cat > "$HBBR_SERVICE/run" <<'HBBR_RUN'
#!/data/data/com.termux/files/usr/bin/sh
set -eu
HOME_TERMUX="/data/data/com.termux/files/home"
BASE="$HOME_TERMUX/.local/share/broccoli-local-remote"
SERVER_DIR="$BASE/server"
LOG_DIR="$BASE/logs"
BIN_DIR="$HOME_TERMUX/.local/libexec/rustdesk-server"
mkdir -p "$SERVER_DIR" "$LOG_DIR"
chmod 700 "$SERVER_DIR" "$LOG_DIR"
n=0
while [ ! -s "$SERVER_DIR/id_ed25519.pub" ]; do
  n=$((n+1))
  [ "$n" -lt 100 ] || { echo "hbbs public key not ready"; exit 1; }
  sleep 0.2
done
PUB="$(cat "$SERVER_DIR/id_ed25519.pub")"
cd "$SERVER_DIR"
export RUST_LOG=info
exec >> "$LOG_DIR/hbbr.log" 2>&1
exec "$BIN_DIR/hbbr" -p 21117 -k "$PUB"
HBBR_RUN
  chmod 700 "$HBBS_SERVICE/run" "$HBBR_SERVICE/run"
  n=0
  while [ ! -d "$HBBS_SERVICE/supervise" ] || [ ! -d "$HBBR_SERVICE/supervise" ]; do
    n=$((n+1))
    [ "$n" -lt 40 ] || { echo "runit supervise sockets did not appear" >&2; return 1; }
    sleep 0.2
  done
}
status() {
  rc=0
  echo "=== LOCAL RUSTDESK STATUS (runit) ==="
  service_up "$HBBS_SERVICE" || rc=1
  service_up "$HBBR_SERVICE" || rc=1
  if [ -e "$HBBS_SERVICE/down" ] || [ -e "$HBBR_SERVICE/down" ]; then
    echo "RUSTDESK_RUNIT_AUTORESTART=DISABLED"
    rc=1
  else
    echo "RUSTDESK_RUNIT_AUTORESTART=ENABLED"
  fi
  root_fw check || rc=1
  tcp_up 21116 && echo HBBS_TCP_21116=PASS || { echo HBBS_TCP_21116=FAIL; rc=1; }
  tcp_up 21117 && echo HBBR_TCP_21117=PASS || { echo HBBR_TCP_21117=FAIL; rc=1; }
  [ -s "$SERVER_DIR/id_ed25519.pub" ] && echo SERVER_PUBLIC_KEY=READY || { echo SERVER_PUBLIC_KEY=MISSING; rc=1; }
  [ -s "$SERVER_DIR/id_ed25519" ] && echo SERVER_PRIVATE_KEY=READY || { echo SERVER_PRIVATE_KEY=MISSING; rc=1; }
  return "$rc"
}
start_server() {
  # An already-healthy server must remain idempotently "started" even when
  # current swap is below the cold-start threshold. Gate only a cold start.
  if status >/dev/null 2>&1; then status; return 0; fi
  resource_guard || exit $?
  [ -x "$BIN_DIR/hbbs" ] && [ -x "$BIN_DIR/hbbr" ] || { echo "RustDesk Server binaries missing; run installer first" >&2; exit 69; }
  install_services
  root_fw apply
  rm -f "$HBBS_SERVICE/down" "$HBBR_SERVICE/down"
  sv up "$HBBS_SERVICE"
  if ! wait_port_state 21116 up || [ ! -s "$SERVER_DIR/id_ed25519.pub" ]; then
    echo "hbbs failed to become ready; inspect logs/hbbs.log" >&2
    touch "$HBBS_SERVICE/down" "$HBBR_SERVICE/down"
    sv down "$HBBS_SERVICE" >/dev/null 2>&1 || :
    root_fw remove || :
    exit 1
  fi
  chmod 600 "$SERVER_DIR/id_ed25519"
  chmod 644 "$SERVER_DIR/id_ed25519.pub"
  sv up "$HBBR_SERVICE"
  if ! wait_port_state 21117 up; then
    echo "hbbr failed to become ready; inspect logs/hbbr.log" >&2
    touch "$HBBS_SERVICE/down" "$HBBR_SERVICE/down"
    sv down "$HBBR_SERVICE" >/dev/null 2>&1 || :
    sv down "$HBBS_SERVICE" >/dev/null 2>&1 || :
    root_fw remove || :
    exit 1
  fi
  echo "LOCAL_ONLY=PASS (runit supervised; IPv4 + IPv6 inbound RustDesk ports restricted to loopback)"
  status
}
stop_server() {
  [ ! -d "$HBBS_SERVICE" ] || touch "$HBBS_SERVICE/down"
  [ ! -d "$HBBR_SERVICE" ] || touch "$HBBR_SERVICE/down"
  [ ! -d "$HBBS_SERVICE" ] || sv down "$HBBS_SERVICE" >/dev/null 2>&1 || :
  [ ! -d "$HBBR_SERVICE" ] || sv down "$HBBR_SERVICE" >/dev/null 2>&1 || :
  wait_port_state 21116 down || { echo "hbbs listener remains; keeping firewall" >&2; exit 1; }
  wait_port_state 21117 down || { echo "hbbr listener remains; keeping firewall" >&2; exit 1; }
  root_fw remove
}
logs() {
  for f in "$LOG_DIR/hbbs.log" "$LOG_DIR/hbbr.log"; do
    echo "=== $f ==="
    tail -60 "$f" 2>/dev/null || :
  done
}
case "${1:-status}" in
  install-services) install_services; echo RUSTDESK_RUNIT_SERVICES=INSTALLED_DOWN ;;
  start) start_server ;;
  stop) stop_server ;;
  restart) stop_server; start_server ;;
  status) status ;;
  logs) logs ;;
  *) echo "usage: $SCRIPT_PATH {install-services|start|stop|restart|status|logs|firewall {apply|check|remove}}" >&2; exit 64 ;;
esac
