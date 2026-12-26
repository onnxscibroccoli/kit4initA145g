#!/usr/bin/env bash
# Off-device BIST for scripts/smoke-test-rustdesk-server-kxv1-offport.sh
set -Eeuo pipefail
ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
SMOKE="$ROOT/scripts/smoke-test-rustdesk-server-kxv1-offport.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

bash -n "$SMOKE"
if grep -Fq '/proc/net' "$SMOKE"; then
  echo "smoke script must not reference /proc/net" >&2
  exit 1
fi
if grep -Eq '(^|[[:space:]])ln[[:space:]]+-s' "$SMOKE"; then
  echo "smoke script must not symlink keys" >&2
  exit 1
fi
grep -Fq 'chmod 400' "$SMOKE"
grep -Fq 'trap cleanup EXIT' "$SMOKE"
echo "PASS static assertions"

free_port() {
  python3 - <<'PY'
import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
PY
}

write_mock() {
  local path="$1" mode="$2"
  cat > "$path" <<'PY'
#!/usr/bin/env python3
import os, socket, sys, time
port = None
args = sys.argv[1:]
for i, arg in enumerate(args):
    if arg == "-p" and i + 1 < len(args):
        port = int(args[i + 1])
if port is None:
    sys.exit(2)
mode = os.environ.get("MOCK_MODE", "listen")
if mode == "exit":
    sys.exit(1)
sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.bind(("127.0.0.1", port))
sock.listen(8)
while True:
    time.sleep(0.2)
PY
  chmod 755 "$path"
  if [[ "$mode" == exit ]]; then
    # Bake the exit behavior into the mock itself so the smoke script does not need env.
    sed -i 's/mode = os.environ.get("MOCK_MODE", "listen")/mode = "exit"/' "$path"
  fi
}

setup_case() {
  local name="$1" hbbr_mode="$2"
  local d="$TMP/$name"
  mkdir -p "$d/bin" "$d/keys"
  write_mock "$d/bin/hbbs" listen
  write_mock "$d/bin/hbbr" "$hbbr_mode"
  printf 'dummy-private-key-material\n' > "$d/keys/id_ed25519"
  printf 'dummy-public-key-material\n' > "$d/keys/id_ed25519.pub"
  chmod 600 "$d/keys/id_ed25519"
  printf '%s\n' "$d"
}

port_listening() {
  python3 - "$1" <<'PY'
import socket, sys
s = socket.socket()
s.settimeout(0.5)
try:
    s.connect(("127.0.0.1", int(sys.argv[1])))
except OSError:
    sys.exit(1)
finally:
    s.close()
PY
}

d="$(setup_case positive listen)"
HBBS_PORT="$(free_port)"
HBBR_PORT="$(free_port)"
while [[ "$HBBR_PORT" == "$HBBS_PORT" || "$HBBS_PORT" == 21116 || "$HBBS_PORT" == 21117 || "$HBBR_PORT" == 21116 || "$HBBR_PORT" == 21117 ]]; do
  HBBS_PORT="$(free_port)"
  HBBR_PORT="$(free_port)"
done
before="$(sha256sum "$d/keys/id_ed25519" "$d/keys/id_ed25519.pub")"
before_mode="$(stat -c '%a' "$d/keys/id_ed25519")"
set +e
bash "$SMOKE" --bin-dir "$d/bin" --key-dir "$d/keys" --hbbs-port "$HBBS_PORT" --hbbr-port "$HBBR_PORT" --timeout 8 > "$TMP/positive.out" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] || ! grep -Fq 'RUSTDESK_SERVER_KXV1_OFFPORT_SMOKE=PASS' "$TMP/positive.out"; then
  echo "FAIL positive rc=$rc" >&2
  cat "$TMP/positive.out" >&2
  exit 1
fi
grep -Fq 'OFFPORT_KEY_COPY=PASS' "$TMP/positive.out"
grep -Fq 'OFFPORT_HBBS_TCP=PASS' "$TMP/positive.out"
grep -Fq 'OFFPORT_HBBR_TCP=PASS' "$TMP/positive.out"
after="$(sha256sum "$d/keys/id_ed25519" "$d/keys/id_ed25519.pub")"
[[ "$before" == "$after" ]] || { echo "source keys changed" >&2; exit 1; }
[[ "$(stat -c '%a' "$d/keys/id_ed25519")" == "$before_mode" ]] || { echo "source key mode changed" >&2; exit 1; }
if port_listening "$HBBS_PORT" || port_listening "$HBBR_PORT"; then
  echo "mock listener still up after positive case" >&2
  exit 1
fi
if pgrep -f "$d/bin/hbbs" >/dev/null || pgrep -f "$d/bin/hbbr" >/dev/null; then
  echo "mock process still running after positive case" >&2
  exit 1
fi
echo "PASS positive"

d="$(setup_case hbbr_exit exit)"
HBBS_PORT="$(free_port)"
HBBR_PORT="$(free_port)"
while [[ "$HBBR_PORT" == "$HBBS_PORT" || "$HBBS_PORT" == 21116 || "$HBBS_PORT" == 21117 || "$HBBR_PORT" == 21116 || "$HBBR_PORT" == 21117 ]]; do
  HBBS_PORT="$(free_port)"
  HBBR_PORT="$(free_port)"
done
set +e
bash "$SMOKE" --bin-dir "$d/bin" --key-dir "$d/keys" --hbbs-port "$HBBS_PORT" --hbbr-port "$HBBR_PORT" --timeout 6 > "$TMP/hbbr_exit.out" 2>&1
rc=$?
set -e
if [[ "$rc" -eq 0 ]] || grep -Fq 'RUSTDESK_SERVER_KXV1_OFFPORT_SMOKE=PASS' "$TMP/hbbr_exit.out"; then
  echo "FAIL hbbr_exit unexpectedly passed" >&2
  cat "$TMP/hbbr_exit.out" >&2
  exit 1
fi
sleep 0.3
if port_listening "$HBBS_PORT"; then
  echo "hbbs mock still listening after hbbr failure" >&2
  exit 1
fi
if pgrep -f "$d/bin/hbbs" >/dev/null || pgrep -f "$d/bin/hbbr" >/dev/null; then
  echo "mock process still running after hbbr failure" >&2
  pgrep -af "$d/bin" >&2 || true
  exit 1
fi
echo "PASS hbbr_exit rc=$rc"

d="$(setup_case missing_key listen)"
rm -f "$d/keys/id_ed25519"
HBBS_PORT="$(free_port)"
HBBR_PORT="$(free_port)"
while [[ "$HBBR_PORT" == "$HBBS_PORT" ]]; do HBBR_PORT="$(free_port)"; done
set +e
bash "$SMOKE" --bin-dir "$d/bin" --key-dir "$d/keys" --hbbs-port "$HBBS_PORT" --hbbr-port "$HBBR_PORT" --timeout 4 > "$TMP/missing.out" 2>&1
rc=$?
set -e
if [[ "$rc" -eq 0 ]]; then
  echo "FAIL missing key passed" >&2
  cat "$TMP/missing.out" >&2
  exit 1
fi
if pgrep -f "$d/bin/hbbs" >/dev/null || pgrep -f "$d/bin/hbbr" >/dev/null; then
  echo "mock process started despite missing key" >&2
  exit 1
fi
echo "PASS missing_key rc=$rc"

echo "RUSTDESK_SERVER_KXV1_OFFPORT_SMOKE_STATIC=PASS"
