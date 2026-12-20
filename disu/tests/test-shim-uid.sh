#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CC="${CC:-cc}"
BIN="$TMP/disu-shim"

"$CC" -O2 -Wall -Wextra -Werror -std=c11 -I "$ROOT/disu" \
  "$ROOT/disu/disu_shim.c" -o "$BIN"

values=(-1 +1 ' 1' 1x 4294967295 4294967296)
check_invalid_id() {
  local option="$1"
  local expected="$2"
  printf '%s\n' "$expected" > "$TMP/expected.stderr"
  for value in "${values[@]}"; do
    set +e
    "$BIN" "$option" "$value" -c id >"$TMP/stdout" 2>"$TMP/stderr"
    local rc=$?
    set -e
    if [[ "$rc" -ne 64 ]]; then
      printf 'FAIL option=%s value=%q expected_rc=64 actual_rc=%s\n' "$option" "$value" "$rc" >&2
      exit 1
    fi
    if [[ -s "$TMP/stdout" ]]; then
      printf 'FAIL option=%s value=%q unexpected stdout\n' "$option" "$value" >&2
      cat "$TMP/stdout" >&2
      exit 1
    fi
    if ! cmp -s "$TMP/expected.stderr" "$TMP/stderr"; then
      printf 'FAIL option=%s value=%q stderr mismatch\n' "$option" "$value" >&2
      cat "$TMP/stderr" >&2
      exit 1
    fi
  done
}

check_invalid_id -u 'su: invalid UID'
check_invalid_id -g 'su: invalid GID'

# A valid numeric GID must pass parsing and reach the broker connection stage.
set +e
DISU_SOCKET="$TMP/nonexistent.sock" "$BIN" -g 3003 -c id >"$TMP/valid.stdout" 2>"$TMP/valid.stderr"
valid_rc=$?
set -e
if [[ "$valid_rc" -ne 125 ]] || ! grep -q 'broker connect' "$TMP/valid.stderr"; then
  printf 'FAIL valid GID did not reach connection stage rc=%s\n' "$valid_rc" >&2
  cat "$TMP/valid.stderr" >&2
  exit 1
fi

printf 'UID_GID_PARSER_PASS uid_cases=%s gid_cases=%s valid_gid=1\n' \
  "${#values[@]}" "${#values[@]}"
