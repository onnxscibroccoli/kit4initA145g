#!/data/data/com.termux/files/usr/bin/sh
# Runit-supervised, manual-KSU-init-authorized app OOM guard.
# The service may start as an unprivileged waiter after reboot, but it will not
# invoke KernelSU until the current boot ID is authorized by manual ~/init.
set -eu
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname "$0")" && pwd)"
GUARD="$SCRIPT_DIR/broccoli-app-oom-guard.sh"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME="${HOME:-/data/data/com.termux/files/home}"
SU_BIN="${KSU_SU_BIN:-$PREFIX/bin/su}"
SV_BIN="${BROCCOLI_SV_BIN:-$PREFIX/bin/sv}"
BOOT_ID_FILE="${BROCCOLI_OOM_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}"
STATE="$HOME/.local/state/kit4initA145g-oom-guard"
AUTH="$STATE/authorized_boot_id"
LOG="$STATE/runit.log"
SERVICE="$PREFIX/var/service/broccoli-app-oom-guard"

[ -x "$GUARD" ] || { echo "OOM guard missing: $GUARD" >&2; exit 69; }
[ -x "$SU_BIN" ] || { echo "KernelSU su missing: $SU_BIN" >&2; exit 69; }
[ -x "$SV_BIN" ] || { echo "runit sv missing: $SV_BIN" >&2; exit 69; }
BOOT_ID="$(cat "$BOOT_ID_FILE" 2>/dev/null || true)"
[ -n "$BOOT_ID" ] || { echo "kernel boot ID unavailable" >&2; exit 78; }
ROOT_UID="$("$SU_BIN" -M -c 'id -u' 2>/dev/null | tail -n 1 || true)"
[ "$ROOT_UID" = 0 ] || { echo "KernelSU root gate failed" >&2; exit 77; }

mkdir -p "$STATE"
chmod 700 "$STATE"
if [ ! -d "$SERVICE" ]; then
  mkdir -p "$SERVICE"
  touch "$SERVICE/down"
else
  mkdir -p "$SERVICE"
fi
printf '%s\n' "$BOOT_ID" > "$AUTH"
chmod 600 "$AUTH"

RUN_TMP="$SERVICE/run.tmp.$$"
FINISH_TMP="$SERVICE/finish.tmp.$$"
cat > "$RUN_TMP" <<RUN
#!/data/data/com.termux/files/usr/bin/sh
set -eu
GUARD='$GUARD'
AUTH='$AUTH'
SU='$SU_BIN'
BOOT_ID_FILE='$BOOT_ID_FILE'
LOG='$LOG'
exec >> "\$LOG" 2>&1
while :; do
  CURRENT="\$(cat "\$BOOT_ID_FILE" 2>/dev/null || true)"
  AUTHORIZED="\$(cat "\$AUTH" 2>/dev/null || true)"
  if [ -z "\$CURRENT" ] || [ "\$AUTHORIZED" != "\$CURRENT" ]; then
    sleep 2
    continue
  fi
  ROOT_UID="\$("\$SU" -M -c 'id -u' 2>/dev/null | tail -n 1 || true)"
  if [ "\$ROOT_UID" != 0 ]; then
    echo "KSU root unavailable; waiting before retry"
    sleep 15
    continue
  fi
  echo "starting OOM guard for boot \$CURRENT"
  exec "\$SU" -M -c "export BROCCOLI_OOM_PROTECT_PACKAGES='com.termux com.termux.api com.openai.chatgpt com.android.chrome com.carriez.flutter_hbb desktop-commander hbbs hbbr runsvdir runsv' BROCCOLI_OOM_MIN_MEM_AVAILABLE_KB=65536 BROCCOLI_OOM_MIN_SWAP_FREE_KB=0 BROCCOLI_OOM_MAX_APP_RSS_KB=786432 BROCCOLI_OOM_PROTECT_ADJ=-100 BROCCOLI_OOM_TERMUX_ADJ=-900 BROCCOLI_OOM_CHATGPT_ADJ=-500 BROCCOLI_OOM_RUSTDESK_ADJ=-300 BROCCOLI_OOM_PROCESS_ADJ=-250 BROCCOLI_OOM_INTERVAL_SECONDS=2; exec /system/bin/sh '\$GUARD' --run"
done
RUN
cat > "$FINISH_TMP" <<FINISH
#!/data/data/com.termux/files/usr/bin/sh
SU='$SU_BIN'
GUARD='$GUARD'
"\$SU" -M -c "/system/bin/sh '\$GUARD' --stop" >/dev/null 2>&1 || true
FINISH
chmod 700 "$RUN_TMP" "$FINISH_TMP"

if [ -f "$SERVICE/run" ] && ! cmp -s "$RUN_TMP" "$SERVICE/run"; then
  "$SV_BIN" down "$SERVICE" >/dev/null 2>&1 || true
  # runsv may TERM the su wrapper without promptly ending the root guard.
  # Stop the exact guard PID through its boot/starttime-validated control path.
  "$SU_BIN" -M -c "/system/bin/sh '$GUARD' --stop" >/dev/null 2>&1 || true
  n=0
  while [ "$n" -lt 40 ]; do
    SERVICE_STATUS="$("$SV_BIN" status "$SERVICE" 2>&1 || true)"
    GUARD_STATUS="$("$SU_BIN" -M -c "/system/bin/sh '$GUARD' --status" 2>&1 || true)"
    if printf '%s\n' "$SERVICE_STATUS" | grep -q '^down:' &&
       printf '%s\n' "$GUARD_STATUS" | grep -Fxq 'APP_OOM_GUARD_ACTIVE=NO'; then
      break
    fi
    n=$((n + 1))
    sleep 0.25
  done
  if ! printf '%s\n' "$SERVICE_STATUS" | grep -q '^down:' ||
     ! printf '%s\n' "$GUARD_STATUS" | grep -Fxq 'APP_OOM_GUARD_ACTIVE=NO'; then
    touch "$SERVICE/down"
    echo "APP_OOM_GUARD_STOP_FAILED; refusing to replace live run script" >&2
    exit 1
  fi
fi
mv -f "$RUN_TMP" "$SERVICE/run"
mv -f "$FINISH_TMP" "$SERVICE/finish"
chmod 700 "$SERVICE/run" "$SERVICE/finish"

# Confirm runsvdir is alive before enabling this service.
"$SV_BIN" status "$PREFIX/var/service/commander" >/dev/null 2>&1 || {
  touch "$SERVICE/down"
  echo "runit supervisor unavailable; OOM guard service remains down" >&2
  exit 69
}
n=0
while [ ! -d "$SERVICE/supervise" ]; do
  n=$((n + 1))
  [ "$n" -lt 40 ] || { touch "$SERVICE/down"; echo "runit supervise directory did not appear" >&2; exit 69; }
  sleep 0.2
done

# If a manually launched guard exists outside this service, stop it before
# handing ownership to runit. A healthy runit-owned guard is left untouched.
SERVICE_STATUS="$("$SV_BIN" status "$SERVICE" 2>&1 || true)"
GUARD_STATUS="$("$SU_BIN" -M -c "/system/bin/sh '$GUARD' --status" 2>&1 || true)"
if ! printf '%s\n' "$SERVICE_STATUS" | grep -q '^run:' &&
   printf '%s\n' "$GUARD_STATUS" | grep -Fxq 'APP_OOM_GUARD_ACTIVE=YES'; then
  "$SU_BIN" -M -c "/system/bin/sh '$GUARD' --stop" || true
fi
rm -f "$SERVICE/down"
"$SV_BIN" up "$SERVICE"

n=0
while [ "$n" -lt 12 ]; do
  GUARD_STATUS="$("$SU_BIN" -M -c "/system/bin/sh '$GUARD' --status" 2>&1 || true)"
  if printf '%s\n' "$GUARD_STATUS" | grep -Fxq 'APP_OOM_GUARD_ACTIVE=YES'; then
    echo "APP_OOM_GUARD_SERVICE=RUNNING"
    printf '%s\n' "$GUARD_STATUS"
    exit 0
  fi
  n=$((n + 1))
  sleep 1
done
printf '%s\n' "$SERVICE_STATUS" >&2
printf '%s\n' "$GUARD_STATUS" >&2
echo "APP_OOM_GUARD_SERVICE=START_FAILED" >&2
exit 1