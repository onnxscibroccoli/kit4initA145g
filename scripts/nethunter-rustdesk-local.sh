#!/data/data/com.termux/files/usr/bin/sh
# Local-only RustDesk Server OSS supervisor for NetHunter/Termux on Android.
# This script is intentionally POSIX sh so DISU can invoke its firewall subcommand.
set -eu

HOME_TERMUX="/data/data/com.termux/files/home"
BASE="$HOME_TERMUX/.local/share/broccoli-local-remote"
SERVER_DIR="$BASE/server"
LOG_DIR="$BASE/logs"
STATE_DIR="$BASE/state"
BIN_DIR="$HOME_TERMUX/.local/libexec/rustdesk-server"
DISU_SU="/data/local/tmp/disu/bin/su"
SCRIPT_PATH="$HOME_TERMUX/.local/bin/broccoli-local-rustdesk"
if [ "${1:-}" != "firewall" ]; then
  mkdir -p "$SERVER_DIR" "$LOG_DIR" "$STATE_DIR"
  chmod 700 "$SERVER_DIR" "$LOG_DIR" "$STATE_DIR"
fi

fw_one() {
  tool="$1"
  chain=BROCCOLI_RD_LOCAL
  "$tool" -N "$chain" 2>/dev/null || :
  "$tool" -F "$chain"
  "$tool" -A "$chain" -i lo -j ACCEPT
  "$tool" -A "$chain" -j DROP
  for spec in "tcp 21115" "tcp 21116" "udp 21116" "tcp 21117" "tcp 21118" "tcp 21119"; do
    set -- $spec
    while "$tool" -D INPUT -p "$1" --dport "$2" -j "$chain" 2>/dev/null; do :; done
    "$tool" -I INPUT 1 -p "$1" --dport "$2" -j "$chain"
  done
}
fw_remove_one() {
  tool="$1"
  chain=BROCCOLI_RD_LOCAL
  for spec in "tcp 21115" "tcp 21116" "udp 21116" "tcp 21117" "tcp 21118" "tcp 21119"; do
    set -- $spec
    while "$tool" -D INPUT -p "$1" --dport "$2" -j "$chain" 2>/dev/null; do :; done
  done
  "$tool" -F "$chain" 2>/dev/null || :
  "$tool" -X "$chain" 2>/dev/null || :
}
fw_check_one() {
  tool="$1"
  chain=BROCCOLI_RD_LOCAL
  for spec in "tcp 21115" "tcp 21116" "udp 21116" "tcp 21117" "tcp 21118" "tcp 21119"; do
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
    *) echo "usage: $0 firewall {apply|check|remove}" >&2; exit 64 ;;
  esac
}
root_fw() {
  [ -x "$DISU_SU" ] || { echo "DISU root bridge unavailable" >&2; return 69; }
  "$DISU_SU" -u 0 -g 0 -c "sh '$SCRIPT_PATH' firewall '$1'"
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
proc_matches() {
  pid="$1"
  name="$2"
  [ -r "/proc/$pid/cmdline" ] || return 1
  cmd="$(tr '\000' ' ' < "/proc/$pid/cmdline" 2>/dev/null || :)"
  case "$cmd" in *"$BIN_DIR/$name"*) return 0 ;; *) return 1 ;; esac
}
stop_one() {
  name="$1"
  pidfile="$STATE_DIR/$name.pid"
  [ -f "$pidfile" ] || return 0
  pid="$(cat "$pidfile" 2>/dev/null || :)"
  case "$pid" in ''|*[!0-9]*) echo "$name has an invalid PID file; refusing to signal" >&2; return 1 ;; esac
  if ! kill -0 "$pid" 2>/dev/null; then
    rm -f "$pidfile"
    return 0
  fi
  proc_matches "$pid" "$name" || { echo "$name PID $pid does not match the expected binary; refusing to kill it" >&2; return 1; }
  kill -TERM "$pid" 2>/dev/null || :
  n=0
  while kill -0 "$pid" 2>/dev/null && proc_matches "$pid" "$name"; do
    n=$((n+1))
    [ "$n" -lt 30 ] || break
    sleep 0.2
  done
  if kill -0 "$pid" 2>/dev/null && proc_matches "$pid" "$name"; then
    kill -KILL "$pid" 2>/dev/null || :
    sleep 0.2
  fi
  if kill -0 "$pid" 2>/dev/null && proc_matches "$pid" "$name"; then
    echo "$name PID $pid did not stop; preserving firewall" >&2
    return 1
  fi
  rm -f "$pidfile"
}
status() {
  rc=0
  echo "=== LOCAL RUSTDESK STATUS ==="
  for name in hbbs hbbr; do
    pidfile="$STATE_DIR/$name.pid"
    if [ -f "$pidfile" ]; then
      pid="$(cat "$pidfile" 2>/dev/null || :)"
      if proc_matches "$pid" "$name"; then
        echo "$name=RUNNING pid=$pid"
      else
        echo "$name=STOPPED_OR_STALE"
        rc=1
      fi
    else
      echo "$name=STOPPED"
      rc=1
    fi
  done
  root_fw check || rc=1
  tcp_up 21116 && echo HBBS_TCP_21116=PASS || { echo HBBS_TCP_21116=FAIL; rc=1; }
  tcp_up 21117 && echo HBBR_TCP_21117=PASS || { echo HBBR_TCP_21117=FAIL; rc=1; }
  [ -s "$SERVER_DIR/id_ed25519.pub" ] && echo SERVER_PUBLIC_KEY=READY || { echo SERVER_PUBLIC_KEY=MISSING; rc=1; }
  [ -s "$SERVER_DIR/id_ed25519" ] && echo SERVER_PRIVATE_KEY=READY || { echo SERVER_PRIVATE_KEY=MISSING; rc=1; }
  return "$rc"
}
start_server() {
  [ -x "$BIN_DIR/hbbs" ] && [ -x "$BIN_DIR/hbbr" ] || { echo "RustDesk Server binaries missing; run the installer first" >&2; exit 69; }
  [ -x "$DISU_SU" ] || { echo "DISU root bridge unavailable" >&2; exit 69; }
  if status >/dev/null 2>&1; then
    status
    return 0
  fi
  for name in hbbs hbbr; do
    pidfile="$STATE_DIR/$name.pid"
    if [ -f "$pidfile" ]; then
      pid="$(cat "$pidfile" 2>/dev/null || :)"
      if ! kill -0 "$pid" 2>/dev/null; then rm -f "$pidfile"; fi
    fi
  done
  if tcp_up 21115 || tcp_up 21116 || tcp_up 21117 || tcp_up 21118 || tcp_up 21119; then
    echo "Unmanaged listener already occupies a RustDesk port; refusing duplicate start" >&2
    exit 1
  fi
  root_fw apply
  cd "$SERVER_DIR"
  # hbbs generates/loads the persistent keypair in SERVER_DIR.
  setsid -f /data/data/com.termux/files/usr/bin/sh -c 'echo $$ > "$1"; export RUST_LOG=info; exec "$2" -p 21116 -r 127.0.0.1:21117' _ "$STATE_DIR/hbbs.pid" "$BIN_DIR/hbbs" >> "$LOG_DIR/hbbs.log" 2>&1
  n=0
  until tcp_up 21116 && [ -s "$SERVER_DIR/id_ed25519.pub" ] && [ -s "$SERVER_DIR/id_ed25519" ]; do
    n=$((n+1))
    if [ "$n" -ge 40 ]; then
      echo "hbbs failed to become ready; inspect logs/hbbs.log" >&2
      stop_one hbbs || :
      root_fw remove || :
      exit 1
    fi
    sleep 0.25
  done
  chmod 600 "$SERVER_DIR/id_ed25519"
  chmod 644 "$SERVER_DIR/id_ed25519.pub"
  pub="$(cat "$SERVER_DIR/id_ed25519.pub")"
  # Enforce the same public key at the relay, rather than hbbr's permissive default.
  setsid -f /data/data/com.termux/files/usr/bin/sh -c 'echo $$ > "$1"; export RUST_LOG=info; exec "$2" -p 21117 -k "$3"' _ "$STATE_DIR/hbbr.pid" "$BIN_DIR/hbbr" "$pub" >> "$LOG_DIR/hbbr.log" 2>&1
  n=0
  until tcp_up 21117; do
    n=$((n+1))
    if [ "$n" -ge 40 ]; then
      echo "hbbr failed to become ready; inspect logs/hbbr.log" >&2
      stop_one hbbr || :
      stop_one hbbs || :
      root_fw remove || :
      exit 1
    fi
    sleep 0.25
  done
  echo "LOCAL_ONLY=PASS (IPv4 + IPv6 inbound RustDesk ports restricted to loopback)"
  status
}
stop_server() {
  stop_one hbbs
  stop_one hbbr
  if tcp_up 21115 || tcp_up 21116 || tcp_up 21117 || tcp_up 21118 || tcp_up 21119; then
    echo "A RustDesk port is still listening; keeping local-only firewall in place" >&2
    exit 1
  fi
  root_fw remove
}
logs() {
  for f in "$LOG_DIR/hbbs.log" "$LOG_DIR/hbbr.log"; do
    echo "=== $f ==="
    tail -60 "$f" 2>/dev/null || :
  done
}
case "${1:-status}" in
  firewall) shift; firewall "${1:-}" ;;
  start) start_server ;;
  stop) stop_server ;;
  restart) stop_server; start_server ;;
  status) status ;;
  logs) logs ;;
  *) echo "usage: $0 {install | start | stop | restart | status | logs | firewall {apply|check|remove}}" >&2; exit 64 ;;
esac
