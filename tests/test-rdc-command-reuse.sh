#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GUARD="$ROOT/scripts/termux/npx-commander-guard.sh"
RDC="$ROOT/scripts/rdc"

test -s "$GUARD"
test -s "$RDC"
bash -n "$GUARD"
bash -n "$RDC"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home" "$tmp/prefix/bin" "$tmp/bin"
cat > "$tmp/home/rdc" <<'FAKE_RDC'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$RDC_LOG"
exit "${RDC_RC:-0}"
FAKE_RDC
cat > "$tmp/prefix/bin/npx" <<'FAKE_NPX'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$NPX_LOG"
exit 0
FAKE_NPX
chmod +x "$tmp/home/rdc" "$tmp/prefix/bin/npx"
: > "$tmp/rdc.log"
: > "$tmp/npx.log"
export HOME="$tmp/home" PREFIX="$tmp/prefix"
export RDC_COMMAND="$tmp/home/rdc" NPM_NPX_BIN="$tmp/prefix/bin/npx"
export RDC_LOG="$tmp/rdc.log" NPX_LOG="$tmp/npx.log"

# Exact Commander command must route to idempotent RDC ensure, not launch npx.
source "$GUARD"
npx @wonderwhy-er/desktop-commander@latest remote
grep -Fxq ensure "$RDC_LOG"
test ! -s "$NPX_LOG"

# Other npx commands must remain untouched and delegate to the real npx.
npx --version
grep -Fxq -- '--version' "$NPX_LOG"

# A failed ensure must return an error to the caller without exiting its shell.
RDC_RC=23
export RDC_RC
set +e
npx @wonderwhy-er/desktop-commander@latest remote
rc=$?
set -e
[ "$rc" -eq 23 ]
echo "SHELL_CONTINUED=YES"

# RDC ensure must reuse any live client without restarting or killing it.
cat > "$tmp/bin/pgrep" <<'FAKE_PGREP'
#!/usr/bin/env bash
[ -s "$RDC_TEST_PIDS" ] || exit 1
cat "$RDC_TEST_PIDS"
FAKE_PGREP
cat > "$tmp/bin/sv" <<'FAKE_SV'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$RDC_SV_LOG"
case "${1:-}" in
  restart|up) printf '%s\n' "$RDC_TEST_NEW_PID" > "$RDC_TEST_PIDS"; exit 0 ;;
  status) echo "run: commander (pid 1) 1s"; exit 0 ;;
  *) exit 1 ;;
esac
FAKE_SV
chmod +x "$tmp/bin/pgrep" "$tmp/bin/sv"
: > "$tmp/pids"
: > "$tmp/sv.log"
export RDC_PGREP_BIN="$tmp/bin/pgrep" RDC_SV_BIN="$tmp/bin/sv"
export RDC_TEST_PIDS="$tmp/pids" RDC_SV_LOG="$tmp/sv.log"
export RDC_TEST_NEW_PID=4321 RDC_WAIT_INTERVAL=0 RDC_WAIT_ATTEMPTS=3

printf '1234\n' > "$tmp/pids"
out="$(bash "$RDC" ensure)"
grep -q 'RDC_SESSION=REUSED_ACTIVE' <<<"$out"
test ! -s "$tmp/sv.log"
grep -Fxq '1234' "$tmp/pids"

# With no client, ensure must delegate recovery to runit and wait for its client.
: > "$tmp/pids"
out="$(bash "$RDC" ensure)"
grep -q 'RDC_SESSION=RESTORED' <<<"$out"
grep -q '^restart ' "$tmp/sv.log"
grep -Fxq '4321' "$tmp/pids"

echo "PASS: repeated npx remote reuses active Commander, preserves shell, delegates recovery to runit, and leaves unrelated npx commands unchanged"
