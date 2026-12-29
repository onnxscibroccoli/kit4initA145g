#!/data/data/com.termux/files/usr/bin/sh
# Install a non-root, runit-managed Termux partial wakelock.
set -eu
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname "$0")" && pwd)"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
PATH="$PREFIX/bin:/system/bin:$PATH"
export PATH
HOME_DIR="${HOME:-/data/data/com.termux/files/home}"
SV_BIN="${BROCCOLI_SV_BIN:-$PREFIX/bin/sv}"
SERVICE="$PREFIX/var/service/broccoli-runtime-wakelock"
RUN_SOURCE="$SCRIPT_DIR/termux-services/broccoli-runtime-wakelock/run"
FINISH_SOURCE="$SCRIPT_DIR/termux-services/broccoli-runtime-wakelock/finish"
MARKER="$HOME_DIR/.local/state/broccoli-runtime-wakelock.acquired"

[ -x "$SV_BIN" ] || { echo "BROCCOLI_RUNTIME_WAKELOCK=RUNIT_UNAVAILABLE"; exit 69; }
command -v termux-wake-lock >/dev/null 2>&1 || { echo "BROCCOLI_RUNTIME_WAKELOCK=API_UNAVAILABLE"; exit 69; }
command -v termux-wake-unlock >/dev/null 2>&1 || { echo "BROCCOLI_RUNTIME_WAKELOCK=API_UNAVAILABLE"; exit 69; }
[ -f "$RUN_SOURCE" ] && [ -f "$FINISH_SOURCE" ] || { echo "BROCCOLI_RUNTIME_WAKELOCK=TEMPLATE_MISSING"; exit 69; }
# The installer can run before the individual commander service is up;
# sv up below verifies that the shared runsvdir supervisor is available.

mkdir -p "$SERVICE" "$HOME_DIR/.local/state"
RUN_TMP="$SERVICE/run.tmp.$$"
FINISH_TMP="$SERVICE/finish.tmp.$$"
cp "$RUN_SOURCE" "$RUN_TMP"
cp "$FINISH_SOURCE" "$FINISH_TMP"
chmod 700 "$RUN_TMP" "$FINISH_TMP"

NEED_RESTART=0
[ -f "$SERVICE/run" ] && cmp -s "$RUN_TMP" "$SERVICE/run" || NEED_RESTART=1
[ -f "$SERVICE/finish" ] && cmp -s "$FINISH_TMP" "$SERVICE/finish" || NEED_RESTART=1
if [ "$NEED_RESTART" -eq 1 ] && [ -f "$SERVICE/run" ]; then
  "$SV_BIN" down "$SERVICE" >/dev/null 2>&1 || true
  n=0
  while [ "$n" -lt 40 ]; do
    SERVICE_STATUS="$("$SV_BIN" status "$SERVICE" 2>&1 || true)"
    if printf '%s\n' "$SERVICE_STATUS" | grep -q '^down:'; then break; fi
    n=$((n + 1))
    sleep 0.25
  done
  if ! printf '%s\n' "$SERVICE_STATUS" | grep -q '^down:'; then
    touch "$SERVICE/down"
    echo "BROCCOLI_RUNTIME_WAKELOCK=STOP_FAILED"
    exit 1
  fi
fi

mv -f "$RUN_TMP" "$SERVICE/run"
mv -f "$FINISH_TMP" "$SERVICE/finish"
chmod 700 "$SERVICE/run" "$SERVICE/finish"
if [ "$NEED_RESTART" -eq 1 ]; then rm -f "$MARKER"; fi
rm -f "$SERVICE/down"
"$SV_BIN" up "$SERVICE"

n=0
while [ "$n" -lt 20 ]; do
  SERVICE_STATUS="$("$SV_BIN" status "$SERVICE" 2>&1 || true)"
  if printf '%s\n' "$SERVICE_STATUS" | grep -q '^run:' && [ -s "$MARKER" ]; then
    echo "BROCCOLI_RUNTIME_WAKELOCK=RUNIT_SUPERVISED"
    echo "BROCCOLI_RUNTIME_WAKELOCK_MARKER=PASS"
    cat "$MARKER"
    exit 0
  fi
  n=$((n + 1))
  sleep 0.5
done

touch "$SERVICE/down"
echo "BROCCOLI_RUNTIME_WAKELOCK=START_FAILED" >&2
printf '%s\n' "$SERVICE_STATUS" >&2
exit 1
