#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/start-broccoli-dns-ksu-aware.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"

cat > "$T/bin/id" <<'ID'
#!/bin/sh
if [ "${1:-}" = "-u" ]; then
  printf '%s\n' "$BROCCOLI_TEST_UID"
  exit 0
fi
exec /usr/bin/id "$@"
ID
chmod 755 "$T/bin/id"

expect_rejected_uid() {
  local uid="$1" out="$T/uid-$1.out" rc
  if BROCCOLI_TEST_UID="$uid" PATH="$T/bin:$PATH" bash "$SCRIPT" >"$out" 2>&1; then
    echo "FAIL: resolver wrapper accepted UID $uid" >&2
    exit 1
  else
    rc=$?
  fi
  [ "$rc" -eq 77 ] || {
    echo "FAIL: wrong UID $uid returned $rc, expected 77" >&2
    cat "$out" >&2
    exit 1
  }
  grep -Fq "BROCCOLI_DNS_WRONG_SERVICE_UID" "$out"
  grep -Fq "actual=$uid" "$out"
}

expect_rejected_uid 0
expect_rejected_uid 10000
expect_rejected_uid 2000

echo 'BROCCOLI_DNS_SERVICE_IDENTITY_TEST_PASS'
