#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail

ROOT="$HOME/broccoli-dns"
DEFAULT_CONF="$HOME/kit4initA145g/dns/dnsmasq-kali.conf"
[ -r "$DEFAULT_CONF" ] || DEFAULT_CONF="$ROOT/dnsmasq-kali.conf"
CONF="${BROCCOLI_KALI_DNSMASQ_CONF:-$DEFAULT_CONF}"
PIDFILE="${BROCCOLI_KALI_DNSMASQ_PID:-/data/local/tmp/broccoli-dns/state/dnsmasq-kali.pid}"
DISU_SU="${KIT_NH_DISU_SU:-/data/local/tmp/disu/bin/su}"
LOG="$ROOT/logs/dnsmasq-kali-start.log"
HASHFILE="$ROOT/run/dnsmasq-kali.conf.sha256"
DIRTYINIT="${DISU_DIRTYINIT:-$HOME/dirtyinit}"

fail() { echo "Kali DNS listener: $*" >&2; exit 1; }
listener_present() {
  grep -Fq '0100007F:0035' /proc/net/udp &&
    grep -Fq '0100007F:0035' /proc/net/tcp
}

[ -r "$CONF" ] || fail "config missing: $CONF"
[ -x "$DISU_SU" ] || fail "DISU su unavailable: $DISU_SU"
[ -x "$DIRTYINIT" ] || fail "DirtyInit proc-inspection relay unavailable: $DIRTYINIT"
[ -r /system/etc/hosts ] || fail "approved /system/etc/hosts unavailable"
/system/bin/dnsmasq --test --conf-file="$CONF" || fail "dnsmasq config invalid"
CONF_HASH="$(sha256sum "$CONF" | awk '{print $1}')"

if listener_present; then
  [ -r "$PIDFILE" ] || fail "port 53 is already occupied but the DISU DNS PID file is absent"
  PID="$(cat "$PIDFILE" 2>/dev/null || true)"
  case "$PID" in ''|*[!0-9]*) fail "invalid existing PID file: $PIDFILE" ;; esac
  PROC_NAME="$("$DIRTYINIT" cat "/proc/$PID/comm" 2>/dev/null | tr -d '\r\n' || true)"
  [ "$PROC_NAME" = "dnsmasq" ] || fail "port 53 is occupied by an unknown process (pid=$PID name=$PROC_NAME)"
  PROC_UID="$("$DIRTYINIT" cat "/proc/$PID/status" 2>/dev/null | awk '/^Uid:/ {print $2; exit}')"
  [ "$PROC_UID" = "9999" ] || fail "existing dnsmasq is not running as nobody (uid=${PROC_UID:-unknown})"
  if [ -r "$HASHFILE" ] && [ "$(cat "$HASHFILE")" = "$CONF_HASH" ]; then
    echo "KALI_DNSMASQ_ALREADY_LISTENING pid=$PID uid=$PROC_UID config_sha256=$CONF_HASH"
    exit 0
  fi
  echo "KALI_DNSMASQ_CONFIG_CHANGED restarting_owned_pid=$PID"
  "$DISU_SU" -u 0 -g 0 -c "kill -TERM $PID" >/dev/null 2>&1 || fail "could not stop owned dnsmasq pid=$PID for config refresh"
  for attempt in $(seq 1 20); do
    if ! listener_present; then break; fi
    sleep 0.25
  done
  listener_present && fail "owned dnsmasq listener did not stop; preserving PID file"
  "$DIRTYINIT" rm -f "$PIDFILE"
  rm -f "$HASHFILE"
fi

# No listener: stale PID file may be removed, but never kill an unknown process.
"$DIRTYINIT" rm -f "$PIDFILE"
"$DIRTYINIT" mkdir -p "$(dirname "$PIDFILE")"
mkdir -p "$ROOT/logs"
START_OUTPUT="$("$DISU_SU" -u 0 -g 0 -c "/system/bin/dnsmasq --conf-file='$CONF' --pid-file='$PIDFILE' --user=nobody --group=nobody" 2>&1)" || {
  printf '%s\n' "$START_OUTPUT" >> "$LOG"
  fail "DISU could not start the loopback listener: $START_OUTPUT"
}
printf '%s\n' "$START_OUTPUT" >> "$LOG"

for attempt in $(seq 1 20); do
  if listener_present && [ -r "$PIDFILE" ]; then break; fi
  sleep 0.25
done
listener_present || fail "127.0.0.1:53 UDP/TCP listeners did not appear"
[ -r "$PIDFILE" ] || fail "dnsmasq did not create PID file"
PID="$(cat "$PIDFILE" 2>/dev/null || true)"
case "$PID" in ''|*[!0-9]*) fail "invalid PID file after startup" ;; esac
PROC_NAME="$("$DIRTYINIT" cat "/proc/$PID/comm" 2>/dev/null | tr -d '\r\n' || true)"
[ "$PROC_NAME" = "dnsmasq" ] || fail "listener PID does not identify dnsmasq (pid=$PID name=$PROC_NAME)"
PROC_UID="$("$DIRTYINIT" cat "/proc/$PID/status" 2>/dev/null | awk '/^Uid:/ {print $2; exit}' || true)"
[ "$PROC_UID" = "9999" ] || fail "dnsmasq did not drop to nobody (observed uid=${PROC_UID:-unknown})"
printf '%s\n' "$CONF_HASH" > "$HASHFILE"
printf 'KALI_DNSMASQ_LISTENER_READY pid=%s uid=%s ipv4=127.0.0.1:53 ipv6=[::1]:53 upstream=127.0.0.1:5354 config_sha256=%s\n' "$PID" "$PROC_UID" "$CONF_HASH"
