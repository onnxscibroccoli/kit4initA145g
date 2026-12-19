#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CC="${CC:-cc}"
BIN="$TMP/disu-shim"

"$CC" -O2 -Wall -Wextra -Werror -std=c11 -I "$ROOT/disu" \
  "$ROOT/disu/disu_shim.c" -o "$BIN"

printf '%s\\n' 'su: invalid UID' > "$TMP/expected.stderr"
values=(-1 +1 ' 1' 1x 4294967295 4294967296)
for value in "${values[@]}"; do
  set +e
  "$BIN" -u "$value" -c id >"$TMP/stdout" 2>"$TMP/stderr"
  rc=$?
  set -e
  if [[ "$rc" -ne 64 ]]; then
    printf 'FAIL value=%q expected_rc=64 actual_rc=%s\\n' "$value" "$rc" >&2
    exit 1
  fi
  if [[ -s "$TMP/stdout" ]]; then
    printf 'FAIL value=%q unexpected stdout\\n' "$value" >&2
    cat "$TMP/stdout" >&2
    exit 1
  fi
  if ! cmp -s "$TMP/expected.stderr" "$TMP/stderr"; then
    printf 'FAIL value=%q stderr mismatch\\n' "$value" >&2
    cat "$TMP/stderr" >&2
    exit 1
  fi
done

printf 'UID_PARSER_PASS cases=%s\\n' "${#values[@]}"
