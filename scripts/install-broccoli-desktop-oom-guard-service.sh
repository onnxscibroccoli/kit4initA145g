#!/data/data/com.termux/files/usr/bin/sh
# Separate runit guard for the local Kali GUI. Shares the manual-current-boot
# authorization marker with the Android-app guard, but has isolated PID state.
set -eu
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname "$0")" && pwd)"
GUARD="$SCRIPT_DIR/broccoli-app-oom-guard.sh"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME="${HOME:-/data/data/com.termux/files/home}"
SU_BIN="${KSU_SU_BIN:-$PREFIX/bin/su}"
SV_BIN="${BROCCOLI_SV_BIN:-$PREFIX/bin/sv}"
BOOT_ID_FILE="${BROCCOLI_OOM_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}"
AUTH="$HOME/.local/state/kit4initA145g-oom-guard/authorized_boot_id"
STATE="/data/local/tmp/broccoli-desktop-oom-guard"
GUARD_LOG="/data/local/tmp/broccoli-desktop-oom-guard.log"
RUN_LOG="$HOME/.local/state/kit4initA145g-oom-guard/desktop-runit.log"
SERVICE="$PREFIX/var/service/broccoli-desktop-oom-guard"
TARGETS="Xtigervnc xfwm4 xfce4-panel xterm rustdesk firefox-esr"

[ -x "$GUARD" ] && [ -x "$SU_BIN" ] && [ -x "$SV_BIN" ] || { echo "desktop guard prerequisites missing" >&2; exit 69; }
BOOT_ID="$(cat "$BOOT_ID_FILE" 2>/dev/null || true)"
[ -n "$BOOT_ID" ] && [ "$(cat "$AUTH" 2>/dev/null || true)" = "$BOOT_ID" ] || {
  echo "current boot is not authorized by manual KSU init" >&2; exit 77;
}
[ "$("$SU_BIN" -M -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ] || { echo "KernelSU root gate failed" >&2; exit 77; }
mkdir -p "$SERVICE" "$HOME/.local/state/kit4initA145g-oom-guard"
if [ ! -f "$SERVICE/run" ]; then touch "$SERVICE/down"; fi

RUN_TMP="$SERVICE/run.tmp.$$"
FINISH_TMP="$SERVICE/finish.tmp.$$"
cat > "$RUN_TMP" <<RUN
#!/data/data/com.termux/files/usr/bin/sh
set -eu
GUARD='$GUARD'
SU='$SU_BIN'
AUTH='$AUTH'
BOOT_ID_FILE='$BOOT_ID_FILE'
STATE='$STATE'
GUARD_LOG='$GUARD_LOG'
RUN_LOG='$RUN_LOG'
TARGETS='$TARGETS'
exec >> "\$RUN_LOG" 2>&1
while :; do
  CURRENT="\$(cat "\$BOOT_ID_FILE" 2>/dev/null || true)"
  AUTHORIZED="\$(cat "\$AUTH" 2>/dev/null || true)"
  if [ -z "\$CURRENT" ] || [ "\$AUTHORIZED" != "\$CURRENT" ]; then sleep 2; continue; fi
  ROOT_UID="\$("\$SU" -M -c 'id -u' 2>/dev/null | tail -n 1 || true)"
  if [ "\$ROOT_UID" != 0 ]; then sleep 15; continue; fi
  CMD="export BROCCOLI_OOM_GUARD_STATE_DIR='$STATE' BROCCOLI_OOM_GUARD_LOG='$GUARD_LOG' BROCCOLI_OOM_PROTECT_PACKAGES='$TARGETS' BROCCOLI_OOM_INTERVAL_SECONDS=2 BROCCOLI_OOM_MIN_MEM_AVAILABLE_KB=65536 BROCCOLI_OOM_MIN_SWAP_FREE_KB=0 BROCCOLI_OOM_MAX_APP_RSS_KB=786432 BROCCOLI_OOM_PROTECT_ADJ=-200; exec /system/bin/sh '$GUARD' --run"
  exec "\$SU" -M -c "\$CMD"
done
RUN
cat > "$FINISH_TMP" <<FINISH
#!/data/data/com.termux/files/usr/bin/sh
SU='$SU_BIN'
GUARD='$GUARD'
STATE='$STATE'
TARGETS='$TARGETS'
CMD="export BROCCOLI_OOM_GUARD_STATE_DIR='$STATE' BROCCOLI_OOM_GUARD_LOG='$GUARD_LOG' BROCCOLI_OOM_PROTECT_PACKAGES='$TARGETS' BROCCOLI_OOM_INTERVAL_SECONDS=2 BROCCOLI_OOM_MIN_MEM_AVAILABLE_KB=65536 BROCCOLI_OOM_MIN_SWAP_FREE_KB=0 BROCCOLI_OOM_MAX_APP_RSS_KB=786432 BROCCOLI_OOM_PROTECT_ADJ=-200; exec /system/bin/sh '$GUARD' --stop"
"\$SU" -M -c "\$CMD" >/dev/null 2>&1 || true
FINISH
chmod 700 "$RUN_TMP" "$FINISH_TMP"
if [ -f "$SERVICE/run" ] && ! cmp -s "$RUN_TMP" "$SERVICE/run"; then "$SV_BIN" down "$SERVICE" >/dev/null 2>&1 || true; sleep 1; fi
mv -f "$RUN_TMP" "$SERVICE/run"
mv -f "$FINISH_TMP" "$SERVICE/finish"
chmod 700 "$SERVICE/run" "$SERVICE/finish"
"$SV_BIN" status "$PREFIX/var/service/commander" >/dev/null 2>&1 || { touch "$SERVICE/down"; echo "runit supervisor unavailable" >&2; exit 69; }
n=0
while [ ! -d "$SERVICE/supervise" ]; do n=$((n+1)); [ "$n" -lt 40 ] || { touch "$SERVICE/down"; exit 69; }; sleep 0.2; done
rm -f "$SERVICE/down"
"$SV_BIN" up "$SERVICE"
n=0
while [ "$n" -lt 12 ]; do
  STATUS="$("$SU_BIN" -M -c "export BROCCOLI_OOM_GUARD_STATE_DIR='$STATE' BROCCOLI_OOM_GUARD_LOG='$GUARD_LOG' BROCCOLI_OOM_PROTECT_PACKAGES='$TARGETS' BROCCOLI_OOM_INTERVAL_SECONDS=2 BROCCOLI_OOM_MIN_MEM_AVAILABLE_KB=65536 BROCCOLI_OOM_MIN_SWAP_FREE_KB=0 BROCCOLI_OOM_MAX_APP_RSS_KB=786432 BROCCOLI_OOM_PROTECT_ADJ=-200; /system/bin/sh '$GUARD' --status" 2>&1 || true)"
  if printf '%s\n' "$STATUS" | grep -Fxq 'APP_OOM_GUARD_ACTIVE=YES'; then echo "DESKTOP_OOM_GUARD_SERVICE=RUNNING"; printf '%s\n' "$STATUS"; exit 0; fi
  n=$((n+1)); sleep 1
done
printf '%s\n' "$STATUS" >&2
echo "DESKTOP_OOM_GUARD_SERVICE=START_FAILED" >&2
exit 1