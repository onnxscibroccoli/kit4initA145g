#!/usr/bin/env bash
# Isolated off-port smoke test for KX-v1 hbbs/hbbr.
# Copies the key pair into a private temp directory. Never symlinks keys,
# never inspects kernel socket tables, and never signals processes it did not start.
set -Eeuo pipefail

usage() {
  cat <<'EOF'
usage: smoke-test-rustdesk-server-kxv1-offport.sh --bin-dir <dir> --key-dir <dir> [--hbbs-port <port>] [--hbbr-port <port>] [--timeout <sec>] [--keep-logs <dir>]
EOF
}

BIN_DIR=""
KEY_DIR=""
HBBS_PORT=31116
HBBR_PORT=31117
TIMEOUT=15
KEEP_LOGS=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --bin-dir) BIN_DIR="${2:-}"; shift 2 ;;
    --key-dir) KEY_DIR="${2:-}"; shift 2 ;;
    --hbbs-port) HBBS_PORT="${2:-}"; shift 2 ;;
    --hbbr-port) HBBR_PORT="${2:-}"; shift 2 ;;
    --timeout) TIMEOUT="${2:-}"; shift 2 ;;
    --keep-logs) KEEP_LOGS="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unexpected argument: $1" >&2; usage >&2; exit 64 ;;
  esac
done

[[ -n "$BIN_DIR" && -n "$KEY_DIR" ]] || { usage >&2; exit 64; }

is_port() { [[ "$1" =~ ^[0-9]+$ ]] && (( "$1" >= 1 && "$1" <= 65535 )); }
is_port "$HBBS_PORT" || { echo "invalid --hbbs-port" >&2; exit 64; }
is_port "$HBBR_PORT" || { echo "invalid --hbbr-port" >&2; exit 64; }
[[ "$TIMEOUT" =~ ^[0-9]+$ ]] && (( TIMEOUT >= 1 )) || { echo "invalid --timeout" >&2; exit 64; }
if [[ "$HBBS_PORT" == "$HBBR_PORT" ]]; then
  echo "hbbs and hbbr ports must differ" >&2
  exit 64
fi
for port in "$HBBS_PORT" "$HBBR_PORT"; do
  if [[ "$port" == 21116 || "$port" == 21117 ]]; then
    echo "refusing production port $port" >&2
    exit 64
  fi
done

WORK=""
HBBS_PID=""
HBBR_PID=""
FAILED=0

redact_tail() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  # Drop lines that look like key material, then keep a bounded tail.
  tail -n 40 "$file" | sed -E 's/[A-Za-z0-9+\/=]{32,}/[REDACTED]/g'
}

stop_pid() {
  local pid="$1"
  [[ -n "$pid" ]] || return 0
  if kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null || true
    local n=0
    while kill -0 "$pid" 2>/dev/null && (( n < 20 )); do
      sleep 0.1
      n=$((n + 1))
    done
    kill -9 "$pid" 2>/dev/null || true
  fi
  wait "$pid" 2>/dev/null || true
}

cleanup() {
  local rc=$?
  stop_pid "$HBBS_PID"
  stop_pid "$HBBR_PID"
  if [[ -n "$KEEP_LOGS" && -n "$WORK" && -d "$WORK" ]]; then
    mkdir -p "$KEEP_LOGS"
    for log in hbbs.log hbbr.log; do
      [[ -f "$WORK/$log" ]] && cp "$WORK/$log" "$KEEP_LOGS/$log" || true
    done
  fi
  if [[ -n "$WORK" && -d "$WORK" ]]; then
    rm -rf "$WORK"
  fi
  exit "$rc"
}
trap cleanup EXIT

fail() {
  echo "$1" >&2
  if [[ -n "$WORK" ]]; then
    echo "--- hbbs.log (tail) ---" >&2
    redact_tail "$WORK/hbbs.log" >&2 || true
    echo "--- hbbr.log (tail) ---" >&2
    redact_tail "$WORK/hbbr.log" >&2 || true
  fi
  exit "${2:-1}"
}

tcp_up() {
  local port="$1"
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$port" <<'PY'
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.settimeout(1.0)
try:
    s.connect(("127.0.0.1", int(sys.argv[1])))
except OSError:
    sys.exit(1)
finally:
    s.close()
PY
    return
  fi
  if command -v python >/dev/null 2>&1; then
    python - "$port" <<'PY'
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.settimeout(1.0)
try:
    s.connect(("127.0.0.1", int(sys.argv[1])))
except OSError:
    sys.exit(1)
finally:
    s.close()
PY
    return
  fi
  if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
    return 0
  fi
  if command -v nc >/dev/null 2>&1; then
    nc -z 127.0.0.1 "$port" >/dev/null 2>&1
    return
  fi
  return 1
}

[[ -f "$BIN_DIR/hbbs" && -s "$BIN_DIR/hbbs" ]] || fail "missing hbbs in --bin-dir" 66
[[ -f "$BIN_DIR/hbbr" && -s "$BIN_DIR/hbbr" ]] || fail "missing hbbr in --bin-dir" 66
[[ -f "$KEY_DIR/id_ed25519" && -s "$KEY_DIR/id_ed25519" ]] || fail "missing id_ed25519 in --key-dir" 66
[[ -f "$KEY_DIR/id_ed25519.pub" && -s "$KEY_DIR/id_ed25519.pub" ]] || fail "missing id_ed25519.pub in --key-dir" 66

WORK="$(mktemp -d)"
chmod 700 "$WORK"

# Copy key bytes. Do not symlink, and do not write back to the source directory.
cp -- "$KEY_DIR/id_ed25519" "$WORK/id_ed25519"
cp -- "$KEY_DIR/id_ed25519.pub" "$WORK/id_ed25519.pub"
chmod 400 "$WORK/id_ed25519"
chmod 644 "$WORK/id_ed25519.pub"

[[ -f "$WORK/id_ed25519" && ! -L "$WORK/id_ed25519" ]] || fail "copied id_ed25519 is not a regular file" 65
mode="$(stat -c '%a' "$WORK/id_ed25519")"
[[ "$mode" == 400 ]] || fail "copied id_ed25519 mode is $mode, expected 400" 65
[[ -f "$WORK/id_ed25519.pub" && ! -L "$WORK/id_ed25519.pub" ]] || fail "copied id_ed25519.pub is not a regular file" 65
echo "OFFPORT_KEY_COPY=PASS"

# Run private copies so a downloaded artifact that lost +x can still be started
# without changing the source binaries.
cp -- "$BIN_DIR/hbbs" "$WORK/hbbs"
cp -- "$BIN_DIR/hbbr" "$WORK/hbbr"
chmod 700 "$WORK/hbbs" "$WORK/hbbr"

PUB="$(tr -d '\r\n' < "$WORK/id_ed25519.pub")"
[[ -n "$PUB" ]] || fail "copied public key is empty" 65

if tcp_up "$HBBS_PORT" || tcp_up "$HBBR_PORT"; then
  fail "off-port $HBBS_PORT or $HBBR_PORT is already accepting connections" 75
fi

(
  cd "$WORK"
  export RUST_LOG=info
  exec ./hbbr -p "$HBBR_PORT" -k "$PUB"
) >"$WORK/hbbr.log" 2>&1 &
HBBR_PID=$!

(
  cd "$WORK"
  export RUST_LOG=info
  exec ./hbbs -p "$HBBS_PORT" -r "127.0.0.1:$HBBR_PORT"
) >"$WORK/hbbs.log" 2>&1 &
HBBS_PID=$!

deadline=$((SECONDS + TIMEOUT))
hbbs_ok=0
hbbr_ok=0
while (( SECONDS < deadline )); do
  if ! kill -0 "$HBBR_PID" 2>/dev/null; then
    fail "hbbr exited before becoming ready" 1
  fi
  if ! kill -0 "$HBBS_PID" 2>/dev/null; then
    fail "hbbs exited before becoming ready" 1
  fi
  tcp_up "$HBBS_PORT" && hbbs_ok=1
  tcp_up "$HBBR_PORT" && hbbr_ok=1
  if (( hbbs_ok && hbbr_ok )); then
    break
  fi
  sleep 0.2
done

kill -0 "$HBBS_PID" 2>/dev/null || fail "hbbs is not alive after readiness probe" 1
kill -0 "$HBBR_PID" 2>/dev/null || fail "hbbr is not alive after readiness probe" 1
tcp_up "$HBBS_PORT" || fail "hbbs did not accept TCP on 127.0.0.1:$HBBS_PORT" 1
echo "OFFPORT_HBBS_TCP=PASS"
tcp_up "$HBBR_PORT" || fail "hbbr did not accept TCP on 127.0.0.1:$HBBR_PORT" 1
echo "OFFPORT_HBBR_TCP=PASS"
kill -0 "$HBBS_PID" 2>/dev/null || fail "hbbs exited after TCP probe" 1
kill -0 "$HBBR_PID" 2>/dev/null || fail "hbbr exited after TCP probe" 1

echo "RUSTDESK_SERVER_KXV1_OFFPORT_SMOKE=PASS"
