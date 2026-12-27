#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
HOME_TERMUX="${BROCCOLI_TERMUX_HOME:-/data/data/com.termux/files/home}"
ROOT="$HOME_TERMUX/broccoli-dns"
DEFAULT_CONF="$HOME_TERMUX/kit4initA145g/dns/dnsmasq-kali.conf"
[ -r "$DEFAULT_CONF" ] || DEFAULT_CONF="$ROOT/dnsmasq-kali.conf"
CONF="${BROCCOLI_KALI_DNSMASQ_CONF:-$DEFAULT_CONF}"
PIDFILE="${BROCCOLI_KALI_DNSMASQ_PID:-/data/local/tmp/broccoli-dns/state/dnsmasq-kali.pid}"
DISU_SU="${KIT_NH_DISU_SU:-/data/local/tmp/disu/bin/su}"
DIRTYINIT="${DISU_DIRTYINIT:-$HOME_TERMUX/dirtyinit-stable-v2}"
LOG="$ROOT/logs/dnsmasq-kali-start.log"
HASHFILE="$ROOT/run/dnsmasq-kali.conf.sha256"

if [ -n "${BROCCOLI_KALI_DNSMASQ_BIN:-}" ]; then
  DNSMASQ_BIN="$BROCCOLI_KALI_DNSMASQ_BIN"
elif [ -x "$PREFIX/bin/dnsmasq" ]; then
  DNSMASQ_BIN="$PREFIX/bin/dnsmasq"
else
  DNSMASQ_BIN=/system/bin/dnsmasq
fi

fail() { echo "Kali DNS listener: $*" >&2; exit 1; }
listener_present() {
  grep -Fq '0100007F:0035' /proc/net/udp &&
    grep -Fq '0100007F:0035' /proc/net/tcp
}

KSU_SU="${KIT_KSU_SU_BIN:-$(command -v su 2>/dev/null || true)}"
ROOT_UID="$(id -u)"
if [ "$ROOT_UID" = 0 ]; then
  ROOT_MODE=direct
else
  KSU_UID=""
  if [ -n "$KSU_SU" ] && [ -x "$KSU_SU" ]; then
    KSU_UID="$("$KSU_SU" -M -c 'id -u' 2>/dev/null | tail -n 1 | tr -d '\r')"
  fi
  if [ "$KSU_UID" = 0 ]; then
    ROOT_MODE=ksu
  else
    ROOT_MODE=disu
  fi
fi

root_cat() {
  case "$ROOT_MODE" in
    direct) cat "$1" ;;
    ksu) "$KSU_SU" -M -c "cat '$1'" ;;
    disu) "$DIRTYINIT" cat "$1" ;;
  esac
}
root_rm() {
  case "$ROOT_MODE" in
    direct) rm -f "$1" ;;
    ksu) "$KSU_SU" -M -c "rm -f '$1'" ;;
    disu) "$DIRTYINIT" rm -f "$1" ;;
  esac
}
root_mkdir() {
  case "$ROOT_MODE" in
    direct) mkdir -p "$1" ;;
    ksu) "$KSU_SU" -M -c "mkdir -p '$1'" ;;
    disu) "$DIRTYINIT" mkdir -p "$1" ;;
  esac
}
root_kill() {
  case "$ROOT_MODE" in
    direct) kill -TERM "$1" ;;
    ksu) "$KSU_SU" -M -c "kill -TERM $1" ;;
    disu) "$DISU_SU" -u 0 -g 0 -c "kill -TERM $1" ;;
  esac
}
root_start() {
  case "$ROOT_MODE" in
    direct)
      LD_LIBRARY_PATH="$PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$DNSMASQ_BIN" --conf-file="$CONF" --pid-file="$PIDFILE" --user=nobody --group=nobody
      ;;
    ksu)
      "$KSU_SU" -M -c "export LD_LIBRARY_PATH='$PREFIX/lib'; exec '$DNSMASQ_BIN' --conf-file='$CONF' --pid-file='$PIDFILE' --user=nobody --group=nobody"
      ;;
    disu)
      "$DISU_SU" -u 0 -g 0 -c "export LD_LIBRARY_PATH='$PREFIX/lib'; exec '$DNSMASQ_BIN' --conf-file='$CONF' --pid-file='$PIDFILE' --user=nobody --group=nobody"
      ;;
  esac
}
[ -r "$CONF" ] || fail "config missing: $CONF"
[ -x "$DNSMASQ_BIN" ] || fail "dnsmasq binary unavailable: $DNSMASQ_BIN"
if [ "$ROOT_MODE" = disu ]; then
  [ -x "$DISU_SU" ] || fail "DISU su unavailable: $DISU_SU"
  [ -x "$DIRTYINIT" ] || fail "DirtyInit proc-inspection relay unavailable: $DIRTYINIT"
fi
[ -r /system/etc/hosts ] || fail "approved /system/etc/hosts unavailable"
DNSMASQ_VERSION="$("$DNSMASQ_BIN" --version | sed -n '1p')"
case "$DNSMASQ_VERSION" in
  *"2.51"*) fail "refusing known-busy-loop Android dnsmasq 2.51; install Termux root-repo dnsmasq" ;;
esac
"$DNSMASQ_BIN" --test --conf-file="$CONF" || fail "dnsmasq config invalid"
CONF_HASH="$(sha256sum "$CONF" | awk '{print $1}')"

if listener_present; then
  [ -r "$PIDFILE" ] || fail "port 53 is already occupied but the DNS PID file is absent"
  PID="$(cat "$PIDFILE" 2>/dev/null || true)"
  case "$PID" in ''|*[!0-9]*) fail "invalid existing PID file: $PIDFILE" ;; esac
  PROC_NAME="$(root_cat "/proc/$PID/comm" 2>/dev/null | tr -d '\r\n' || true)"
  [ "$PROC_NAME" = "dnsmasq" ] || fail "port 53 is occupied by an unknown process (pid=$PID name=$PROC_NAME)"
  PROC_UID="$(root_cat "/proc/$PID/status" 2>/dev/null | awk '/^Uid:/ {print $2; exit}')"
  [ "$PROC_UID" = "9999" ] || fail "existing dnsmasq is not running as nobody (uid=${PROC_UID:-unknown})"
  PROC_CMDLINE="$(root_cat "/proc/$PID/cmdline" 2>/dev/null | tr '\\000' ' ' || true)"
  PROC_BIN="${PROC_CMDLINE%% *}"
  if [ -r "$HASHFILE" ] && [ "$(cat "$HASHFILE")" = "$CONF_HASH" ] && [ "$PROC_BIN" = "$DNSMASQ_BIN" ]; then
    echo "KALI_DNSMASQ_ALREADY_LISTENING pid=$PID uid=$PROC_UID binary=$PROC_BIN version=$DNSMASQ_VERSION config_sha256=$CONF_HASH"
    exit 0
  fi
  case "$PROC_BIN" in
    "$DNSMASQ_BIN"|/system/bin/dnsmasq|"$PREFIX/bin/dnsmasq") ;;
    *) fail "owned PID $PID has unexpected executable '$PROC_BIN'; refusing to stop it" ;;
  esac
  echo "KALI_DNSMASQ_RUNTIME_MISMATCH restarting_owned_pid=$PID old_binary=$PROC_BIN new_binary=$DNSMASQ_BIN"
  root_kill "$PID" >/dev/null 2>&1 || fail "could not stop owned dnsmasq pid=$PID for config refresh"
  for attempt in $(seq 1 20); do
    if ! listener_present; then break; fi
    sleep 0.25
  done
  listener_present && fail "owned dnsmasq listener did not stop; preserving PID file"
  root_rm "$PIDFILE"
  rm -f "$HASHFILE"
fi

# No listener: remove only the stale PID file; never kill an unknown process.
root_rm "$PIDFILE"
root_mkdir "$(dirname "$PIDFILE")"
mkdir -p "$ROOT/logs" "$ROOT/run"
START_OUTPUT="$(root_start 2>&1)" || {
  printf '%s\n' "$START_OUTPUT" >> "$LOG"
  fail "$ROOT_MODE root bridge could not start the loopback listener: $START_OUTPUT"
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
PROC_NAME="$(root_cat "/proc/$PID/comm" 2>/dev/null | tr -d '\r\n' || true)"
[ "$PROC_NAME" = "dnsmasq" ] || fail "listener PID does not identify dnsmasq (pid=$PID name=$PROC_NAME)"
PROC_UID="$(root_cat "/proc/$PID/status" 2>/dev/null | awk '/^Uid:/ {print $2; exit}' || true)"
[ "$PROC_UID" = "9999" ] || fail "dnsmasq did not drop to nobody (observed uid=${PROC_UID:-unknown})"
PROC_CMDLINE="$(root_cat "/proc/$PID/cmdline" 2>/dev/null | tr '\\000' ' ' || true)"
PROC_BIN="${PROC_CMDLINE%% *}"
[ "$PROC_BIN" = "$DNSMASQ_BIN" ] || fail "listener executable mismatch (pid=$PID expected=$DNSMASQ_BIN actual=$PROC_BIN)"
printf '%s\n' "$CONF_HASH" > "$HASHFILE"
printf 'KALI_DNSMASQ_LISTENER_READY pid=%s uid=%s binary=%s version=%s ipv4=127.0.0.1:53 ipv6=[::1]:53 upstream=127.0.0.1:5354 config_sha256=%s\n' \
  "$PID" "$PROC_UID" "$PROC_BIN" "$DNSMASQ_VERSION" "$CONF_HASH"
