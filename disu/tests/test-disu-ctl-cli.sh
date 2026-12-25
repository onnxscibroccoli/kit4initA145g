#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT
CC_BIN="${CC:-gcc}"
command -v "$CC_BIN" >/dev/null 2>&1 || CC_BIN=cc
"$CC_BIN" -O2 -Wall -Wextra -Werror -std=c11 -I"$ROOT/disu" -o "$TMPDIR/disu-ctl" "$ROOT/disu/disu-ctl.c"
"$CC_BIN" -O2 -Wall -Wextra -Werror -std=c11 -I"$ROOT/disu" -o "$TMPDIR/disu_shim" "$ROOT/disu/disu_shim.c"

# CLI argument validation (must exit 64 without touching socket)
expect_64() {
  set +e
  "$TMPDIR/disu-ctl" "$@" >/dev/null 2>&1
  local rc=$?
  set -e
  [ "$rc" -eq 64 ] || { echo "FAIL expected exit 64 for ($*), got $rc" >&2; exit 1; }
}
expect_64 grant --uid 10347 --always --ttl 60
expect_64 grant --uid 10347
expect_64 deny --uid 10347 --always
expect_64 request-decide --id bad! --decision allow_always
expect_64 request-decide --id req-1 --decision allow_always --ttl 60
expect_64 request-decide --id req-1 --decision allow_always
expect_64 request-decide --id req-1 --decision allow_once --confirm I_ACCEPT_PERSISTENT_ROOT_RISK
expect_64 request-decide --id req-1 --decision grant --ttl 10

# Live framed Unix domain socket wire test against mock broker
SOCK="$TMPDIR/su.sock"
LOG="$TMPDIR/requests.jsonl"
python3 - "$SOCK" "$LOG" <<'PY' &
import json, os, socket, struct, sys
sock_path, log_path = sys.argv[1], sys.argv[2]
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(sock_path)
srv.listen(16)
MAGIC = 0x44495355
with open(log_path, "w") as out:
    for _ in range(7):
        conn, _ = srv.accept()
        hdr = conn.recv(12)
        magic, ver, op, length = struct.unpack("<IHHI", hdr)
        assert magic == MAGIC and ver == 1 and op == 0x09, (magic, ver, op)
        payload = b""
        while len(payload) < length:
            payload += conn.recv(length - len(payload))
        out.write(payload.decode("utf-8") + "\n")
        out.flush()
        resp = json.dumps({"ok": True, "errno": 0, "result": "mock_ok"}, separators=(",", ":")).encode("utf-8")
        conn.sendall(struct.pack("<IHHI", MAGIC, 1, 0x0a, len(resp)) + resp)
        conn.close()
srv.close()
PY
SERVER_PID=$!
for _ in $(seq 1 40); do [ -S "$SOCK" ] && break; sleep 0.05; done
[ -S "$SOCK" ] || { echo "FAIL mock socket not ready" >&2; exit 1; }

"$TMPDIR/disu-ctl" --socket "$SOCK" grant --uid 10347 --always >/dev/null
"$TMPDIR/disu-ctl" --socket "$SOCK" grant --uid 10347 --ttl 3600 >/dev/null
"$TMPDIR/disu-ctl" --socket "$SOCK" deny --uid 10347 >/dev/null
"$TMPDIR/disu-ctl" --socket "$SOCK" request-list >/dev/null
"$TMPDIR/disu-ctl" --socket "$SOCK" request-decide --id req-1 --decision allow_once >/dev/null
"$TMPDIR/disu-ctl" --socket "$SOCK" request-decide --id req-1 --decision allow_always --confirm I_ACCEPT_PERSISTENT_ROOT_RISK >/dev/null
"$TMPDIR/disu-ctl" --socket "$SOCK" request-decide --id req-1 --decision deny >/dev/null
wait "$SERVER_PID"

grep -Fxq '{"op":"grant","uid":10347,"permanent":true}' "$LOG"
grep -Fxq '{"op":"grant","uid":10347,"ttl":3600}' "$LOG"
grep -Fxq '{"op":"deny","uid":10347}' "$LOG"
grep -Fxq '{"op":"request_list"}' "$LOG"
grep -Fxq '{"op":"request_decide","id":"req-1","decision":"allow_once"}' "$LOG"
grep -Fxq '{"op":"request_decide","id":"req-1","decision":"allow_always","confirm":"I_ACCEPT_PERSISTENT_ROOT_RISK"}' "$LOG"
grep -Fxq '{"op":"request_decide","id":"req-1","decision":"deny"}' "$LOG"
echo "DISU_CTL_CLI_WIRE_TEST_PASS"
