#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
BIN="$TMP/bin"
HOME_TEST="$TMP/home"
CALLS="$TMP/wakelock-calls"
mkdir -p "$BIN" "$HOME_TEST"

cat > "$BIN/termux-wake-lock" <<'SH'
#!/bin/sh
printf 'LOCK\n' >> "$BROCCOLI_WAKELOCK_TEST_CALLS"
SH
cat > "$BIN/termux-wake-unlock" <<'SH'
#!/bin/sh
printf 'UNLOCK\n' >> "$BROCCOLI_WAKELOCK_TEST_CALLS"
SH
cat > "$BIN/sleep" <<'SH'
#!/bin/sh
# End the supervised service after its first wait so EXIT cleanup is exercised.
kill -TERM "$PPID"
exit 0
SH
chmod 755 "$BIN/termux-wake-lock" "$BIN/termux-wake-unlock" "$BIN/sleep"

PATH="$BIN:$PATH" HOME="$HOME_TEST" BROCCOLI_WAKELOCK_TEST_CALLS="$CALLS" \
  sh "$ROOT/scripts/termux-services/broccoli-runtime-wakelock/run" &
PID=$!
for _ in $(seq 1 40); do
  [ -s "$HOME_TEST/.local/state/broccoli-runtime-wakelock.acquired" ] && break
  sleep 0.05
done
wait "$PID"
grep -qx 'LOCK' "$CALLS"
grep -qx 'UNLOCK' "$CALLS"
[ ! -e "$HOME_TEST/.local/state/broccoli-runtime-wakelock.acquired" ]
grep -q 'WAKELOCK_ACQUIRED' "$HOME_TEST/.local/state/broccoli-runtime-wakelock.log"
grep -q 'WAKELOCK_RELEASED' "$HOME_TEST/.local/state/broccoli-runtime-wakelock.log"
echo 'RUNTIME_WAKELOCK_SERVICE_TESTS=PASS'
