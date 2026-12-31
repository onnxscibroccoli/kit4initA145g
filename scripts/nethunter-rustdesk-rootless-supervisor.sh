#!/data/data/com.termux/files/usr/bin/bash
# Rootless RustDesk supervisor.
# Termux invokes this wrapper; rish executes the same file as Android shell UID 2000.
# The guest runs as PRoot-emulated UID 0, never Android UID 0.
set -eu

ACTION="${1:-status}"
case "$ACTION" in start|status|stop|restart) ;; *) echo "usage: $0 {start|status|stop|restart}"; exit 64;; esac

SHARED_HELPER="${KRDNH_ROOTLESS_SHARED_HELPER:-/data/local/tmp/kali/krdnh-rootless-runtime/supervisor.sh}"
RISH_BIN="${KRDNH_RISH_BIN:-$(command -v rish 2>/dev/null || true)}"

if [ "$(id -u)" != 2000 ]; then
  [ -n "$RISH_BIN" ] && [ -x "$RISH_BIN" ] || {
    echo "ROOTLESS_RISH=UNAVAILABLE"
    echo "ROOTLESS_NEXT_STEP=enable Shizuku and authorize Termux"
    exit 69
  }
  # The shared runtime directory is shell-owned (0700); do not test it from
  # the Termux app UID. Let the authorized Shizuku shell resolve the helper.
  exec "$RISH_BIN" -c "/system/bin/sh '$SHARED_HELPER' '$ACTION'"
fi

# ---- Android shell UID 2000 host-side supervisor ----
ROOTFS="${KRDNH_ROOTLESS_ROOTFS:-/data/local/tmp/kali/rootfs}"
BASE="${KRDNH_ROOTLESS_BASE:-/data/local/tmp/kali/krdnh-rootless-runtime}"
HOME_DIR="${KRDNH_ROOTLESS_HOME:-$BASE/home}"
TMP_DIR="${KRDNH_ROOTLESS_TMP:-$BASE/tmp}"
STATE_DIR="${KRDNH_ROOTLESS_STATE:-$BASE/state}"
PROOT="${KRDNH_PROOT_BIN:-/data/local/tmp/kali/bin/proot}"
PROOT_LIB="${KRDNH_PROOT_LIB:-/data/local/tmp/kali}"
PROOT_TMP="${KRDNH_PROOT_TMP:-/data/local/tmp/kali/proot-tmp}"
DISPLAY_NUM="${KRDNH_ROOTLESS_DISPLAY:-1}"
VNC_PORT="${KRDNH_ROOTLESS_VNC_PORT:-5901}"
PID_FILE="$STATE_DIR/proot.pid"
LOG_FILE="$STATE_DIR/proot.log"
READY_FILE="$TMP_DIR/ROOTLESS_READY"
STOP_FILE="$TMP_DIR/ROOTLESS_STOP"
X11_SOCKET="$TMP_DIR/.X11-unix/X$DISPLAY_NUM"
RUSTDESK_IPC="$TMP_DIR/RustDesk-0/ipc"

say() { printf '%s\n' "$*"; }
pid_alive() {
  pid="$1"
  case "$pid" in ''|*[!0-9]*) return 1;; esac
  kill -0 "$pid" 2>/dev/null || return 1
  state="$(awk '/^State:/ {print $2}' "/proc/$pid/status" 2>/dev/null || true)"
  [ "$state" != Z ]
}
pid_cmdline() {
  tr '\000' ' ' < "/proc/$1/cmdline" 2>/dev/null || true
}
pid_uid() {
  awk '/^Uid:/ {print $2}' "/proc/$1/status" 2>/dev/null || true
}
pid_pgid() {
  ps -p "$1" -o pgid= 2>/dev/null | awk 'NF {print $1; exit}'
}
port_up() {
  hex="$(printf '%04X' "$1")"
  awk -v p="$hex" '$2 ~ ("^0100007F:" p "$") && $4=="0A" {found=1} END {exit !found}' /proc/net/tcp
}
rootful_stack_ready() {
  port_up "$VNC_PORT" &&
    [ -S "$ROOTFS/tmp/.X11-unix/X$DISPLAY_NUM" ] &&
    ps -A -o uid=,comm=,args= 2>/dev/null |
      awk '$1=="0" && /rustdesk --server/ {found=1} END {exit !found}'
}
owned_rootless_pid() {
  [ -s "$PID_FILE" ] || return 1
  pid="$(cat "$PID_FILE" 2>/dev/null || true)"
  pid_alive "$pid" || return 1
  [ "$(pid_uid "$pid")" = 2000 ] || return 1
  exe="$(readlink "/proc/$pid/exe" 2>/dev/null || true)"
  [ "$exe" = "$PROOT" ] || return 1
  cmd="$(pid_cmdline "$pid")"
  printf '%s' "$cmd" | grep -F -- "-0 -r $ROOTFS" >/dev/null 2>&1 || return 1
  printf '%s' "$cmd" | grep -F -- "$HOME_DIR:/root" >/dev/null 2>&1 || return 1
  printf '%s' "$cmd" | grep -F -- "$TMP_DIR:/tmp" >/dev/null 2>&1 || return 1
  return 0
}
rootless_rustdesk_up() {
  [ -s "$PID_FILE" ] || return 1
  pid="$(cat "$PID_FILE" 2>/dev/null || true)"
  pid_pgid "$pid" | grep -Eq '^[0-9]+$' || return 1
  pgid="$(pid_pgid "$pid")"
  ps -A -o pid=,pgid=,uid=,args= 2>/dev/null |
    awk -v g="$pgid" '$2==g && $3==2000 && /rustdesk --server/ {found=1} END {exit !found}'
}

adopt_rootful() {
  if rootful_stack_ready; then
    say "ROOTLESS_SESSION=ADOPTED_EXISTING_ROOTFUL"
    say "ROOTLESS_EXECUTION=NOT_REQUIRED"
    return 0
  fi
  return 1
}
cleanup_stale_sockets() {
  rm -f "$READY_FILE" "$STOP_FILE" "$X11_SOCKET" "$RUSTDESK_IPC" "$TMP_DIR/RustDesk-0/ipc.pid"
}
launch_rootless() {
  mkdir -p "$STATE_DIR" "$TMP_DIR/.X11-unix" "$TMP_DIR/RustDesk-0" "$TMP_DIR/runtime-root-rustdesk"
  chmod 700 "$BASE" "$HOME_DIR" "$STATE_DIR" "$TMP_DIR/RustDesk-0" "$TMP_DIR/runtime-root-rustdesk"
  chmod 1777 "$TMP_DIR" "$TMP_DIR/.X11-unix"
  cleanup_stale_sockets

  /system/bin/setsid /system/bin/sh -c "
    echo \$\$ > '$PID_FILE'
    export LD_LIBRARY_PATH='$PROOT_LIB' PROOT_TMP_DIR='$PROOT_TMP' TMPDIR='$PROOT_TMP'
    exec '$PROOT' -0 -r '$ROOTFS' -b /proc -b /dev -b /sys -b /system -b /apex -b /vendor -b /product -b /system_ext -b /odm -b '$HOME_DIR:/root' -b '$TMP_DIR:/tmp' -w /root /usr/bin/env -i HOME=/root USER=root LOGNAME=root PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin KRDNH_ROOTLESS_SESSION_ID=\$\$ KRDNH_ROOTLESS_DISPLAY='$DISPLAY_NUM' KRDNH_ROOTLESS_VNC_PORT='$VNC_PORT' /bin/bash -lc /root/rootless-guest-run.sh
  " >"$LOG_FILE" 2>&1 </dev/null &

  n=0
  while [ "$n" -lt 10 ]; do
    if [ -s "$PID_FILE" ] && owned_rootless_pid; then
      say "ROOTLESS_SESSION=STARTED"
      say "ROOTLESS_EXECUTION=SHIZUKU_SHELL_UID_2000"
      return 0
    fi
    n=$((n+1))
    sleep 0.1
  done
  say "ROOTLESS_SESSION=LAUNCH_FAILED"
  tail -20 "$LOG_FILE" 2>/dev/null || true
  return 1
}

case "$ACTION" in
  start)
    if owned_rootless_pid; then
      if [ -e "$READY_FILE" ] && [ -S "$X11_SOCKET" ] && [ -S "$RUSTDESK_IPC" ] && port_up "$VNC_PORT" && rootless_rustdesk_up; then
        say "ROOTLESS_SESSION=ALREADY_READY"
        exit 0
      fi
      if [ -e "$READY_FILE" ]; then
        say "ROOTLESS_SESSION=UNHEALTHY_SERVER_OR_SOCKET"
        exit 1
      fi
      say "ROOTLESS_SESSION=ALREADY_STARTING"
      exit 0
    fi
    if adopt_rootful; then exit 0; fi
    if port_up "$VNC_PORT"; then
      say "ROOTLESS_SESSION=BLOCKED_PORT_IN_USE"
      exit 1
    fi
    [ "$(id -u)" = 2000 ] || { say "ROOTLESS_UID=NOT_SHELL"; exit 77; }
    [ "$(getenforce 2>/dev/null || true)" = Permissive ] || {
      say "ROOTLESS_AF_UNIX=BLOCKED selinux=Enforcing"
      say "ROOTLESS_SELINUX=ENFORCING"
      say "ROOTLESS_NEXT_STEP=run ~/init with KSU root to apply the approved permissive policy"
      exit 77
    }
    [ -x "$PROOT" ] && [ -d "$ROOTFS" ] || { say "ROOTLESS_PROOT=NOT_STAGED"; exit 69; }
    [ -x "$HOME_DIR/rootless-guest-run.sh" ] || { say "ROOTLESS_GUEST_RUNNER=MISSING"; exit 69; }
    [ -s "$HOME_DIR/.config/rustdesk/RustDesk.toml" ] &&
      [ -s "$HOME_DIR/.config/rustdesk/RustDesk2.toml" ] || {
        say "ROOTLESS_IDENTITY_OR_RENDEZVOUS=NOT_STAGED"
        exit 69
      }
    launch_rootless
    ;;
  status)
    if owned_rootless_pid; then
      if [ -e "$READY_FILE" ] && [ -S "$X11_SOCKET" ] && [ -S "$RUSTDESK_IPC" ] && port_up "$VNC_PORT" && rootless_rustdesk_up; then
        say "ROOTLESS_SESSION=READY"
        say "ROOTLESS_EXECUTION=SHIZUKU_SHELL_UID_2000"
        exit 0
      fi
      say "ROOTLESS_SESSION=STARTING"
      exit 1
    fi
    if adopt_rootful; then exit 0; fi
    say "ROOTLESS_SESSION=NOT_READY"
    exit 1
    ;;
  stop)
    if ! owned_rootless_pid; then
      if adopt_rootful; then
        say "ROOTLESS_STOP=REFUSED_NOT_OWNED"
        exit 1
      fi
      say "ROOTLESS_SESSION=NOT_RUNNING"
      rm -f "$PID_FILE"
      exit 0
    fi
    touch "$STOP_FILE"
    say "ROOTLESS_STOP=REQUESTED graceful=yes"
    n=0
    while [ "$n" -lt 40 ]; do
      if ! owned_rootless_pid; then
        rm -f "$PID_FILE"
        say "ROOTLESS_SESSION=STOPPED_CLEANLY"
        exit 0
      fi
      n=$((n+1))
      sleep 0.25
    done
    pid="$(cat "$PID_FILE")"
    pgid="$(pid_pgid "$pid")"
    [ "$pgid" = "$pid" ] && [ "$(pid_uid "$pid")" = 2000 ] || {
      say "ROOTLESS_STOP=PGID_OR_UID_MISMATCH"
      exit 1
    }
    for child in $(ps -A -o pid=,pgid=,uid= | awk -v g="$pgid" '$2==g && $3==2000 {print $1}'); do
      kill -TERM "$child" 2>/dev/null || true
    done
    sleep 1
    for child in $(ps -A -o pid=,pgid=,uid= | awk -v g="$pgid" '$2==g && $3==2000 {print $1}'); do
      kill -KILL "$child" 2>/dev/null || true
    done
    rm -f "$PID_FILE"
    say "ROOTLESS_SESSION=STOPPED_FORCED"
    ;;
  restart)
    "$0" stop || true
    exec "$0" start
    ;;
esac
