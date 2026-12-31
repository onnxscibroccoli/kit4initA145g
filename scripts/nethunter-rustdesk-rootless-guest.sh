#!/bin/bash
# Guest-side rootless Kali desktop supervisor. Runs as PRoot guest UID 0,
# backed by Android shell UID 2000. No Android root, input injection, or
# foreground-app manipulation is performed here.
set -Eeuo pipefail
umask 077

DISPLAY_NUM="${KRDNH_ROOTLESS_DISPLAY:-1}"
VNC_PORT="${KRDNH_ROOTLESS_VNC_PORT:-5901}"
DISPLAY=":${DISPLAY_NUM}"
export DISPLAY
export XAUTHORITY=/dev/null
export XDG_RUNTIME_DIR=/tmp/runtime-root-rustdesk
export XDG_CONFIG_HOME=/root/.config
export XDG_DATA_HOME=/root/.local/share
export TMPDIR=/tmp
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

mkdir -p /tmp/.X11-unix /tmp/RustDesk-0 /tmp/runtime-root-rustdesk \
  /root/.vnc /root/.config/rustdesk /root/.config/tigervnc /root/.local/state
chmod 1777 /tmp /tmp/.X11-unix
chmod 700 /tmp/RustDesk-0 /tmp/runtime-root-rustdesk

XVNC_PID=""
XSTART_PID=""
RUSTDESK_PID=""
FIREFOX_PID=""
FIREFOX_OWNED=0
SESSION_PGID="$(awk '{print $5}' /proc/$$/stat 2>/dev/null || true)"
SESSION_ID="${KRDNH_ROOTLESS_SESSION_ID:-}"
SESSION_UID="$(ps -p "$$" -o uid= 2>/dev/null | tr -d ' ')"

session_pids() {
  [ -n "$SESSION_ID" ] && [ -n "$SESSION_UID" ] || return 0
  for pid in $(ps -A -o pid=,uid= 2>/dev/null | awk -v u="$SESSION_UID" '$2==u {print $1}'); do
    if tr '\000' '\n' < "/proc/$pid/environ" 2>/dev/null |
        grep -Fxq "KRDNH_ROOTLESS_SESSION_ID=$SESSION_ID"; then
      printf '%s\n' "$pid"
    fi
  done
}

cleanup() {
  # PRoot is launched in a dedicated setsid process group. Stop the entire
  # session, not just direct children: XFCE/dbus descendants otherwise outlive
  # the xstartup shell and make the supervisor wait for its forced timeout.
  trap - EXIT INT TERM HUP
  set +e
  rm -f /tmp/ROOTLESS_READY /tmp/ROOTLESS_STOP \
    "/tmp/.X11-unix/X$DISPLAY_NUM" /tmp/RustDesk-0/ipc /tmp/RustDesk-0/ipc.pid
  case "$SESSION_PGID" in
    ''|*[!0-9]*|0|1) ;;
    *)
      # Kill all processes carrying this session token, including XFCE
      # helpers that daemonize into new process groups. Keep PRoot and this
      # guest shell alive until their children have been reaped.
      if [ -n "$SESSION_ID" ]; then
        for child in $(session_pids); do
          [ "$child" = "$$" ] || [ "$child" = "$SESSION_PGID" ] || kill -TERM "$child" 2>/dev/null || true
        done
        sleep 0.5
        for child in $(session_pids); do
          [ "$child" = "$$" ] || [ "$child" = "$SESSION_PGID" ] || kill -KILL "$child" 2>/dev/null || true
        done
      else
        for child in $(ps -A -o pid=,pgid= 2>/dev/null | awk -v g="$SESSION_PGID" -v self="$$" '$2==g && $1!=g && $1!=self {print $1}'); do
          kill -TERM "$child" 2>/dev/null || true
        done
        sleep 0.5
        for child in $(ps -A -o pid=,pgid= 2>/dev/null | awk -v g="$SESSION_PGID" -v self="$$" '$2==g && $1!=g && $1!=self {print $1}'); do
          kill -KILL "$child" 2>/dev/null || true
        done
      fi
      ;;
  esac
}
trap cleanup EXIT INT TERM HUP

[ -x /usr/bin/Xvnc ] || { echo ROOTLESS_XVNC=MISSING; exit 69; }
[ -x /usr/share/rustdesk/rustdesk ] || { echo ROOTLESS_RUSTDESK=MISSING; exit 69; }
[ -s /root/.config/rustdesk/RustDesk.toml ] || { echo ROOTLESS_IDENTITY=MISSING; exit 69; }
[ -s /root/.config/rustdesk/RustDesk2.toml ] || { echo ROOTLESS_RENDEZVOUS=MISSING; exit 69; }

# The VNC listener is loopback-only and is not the RustDesk network endpoint.
# X11 TCP is disabled; only the local Unix socket is used by Kali applications.
/usr/bin/Xvnc "$DISPLAY" -geometry 1280x720 -depth 24 \
  -localhost yes -rfbport "$VNC_PORT" -SecurityTypes None -auth /dev/null \
  -noreset -nolisten tcp -nolock -pn > /root/.vnc/xvnc-rootless.log 2>&1 &
XVNC_PID=$!

vnc_ready=0
for _ in $(seq 1 40); do
  if [ -S "/tmp/.X11-unix/X$DISPLAY_NUM" ] && \
     /usr/bin/python3 -c "import socket; s=socket.create_connection(('127.0.0.1',$VNC_PORT),.25); s.close()" 2>/dev/null; then
    vnc_ready=1
    break
  fi
  sleep 0.25
done
[ "$vnc_ready" = 1 ] || { echo ROOTLESS_VNC=NOT_READY; exit 1; }

# Use the same maintained xstartup implementation as the rootful path.
# The staged profile defaults to full XFCE; the script itself owns its WM.
 /bin/sh /root/.config/tigervnc/xstartup-rustdesk-server \
  > /root/.vnc/xstartup-rootless.log 2>&1 &
XSTART_PID=$!

display_process_running() {
  name="$1"
  [ -n "$SESSION_UID" ] || return 1
  for pid in $(ps -A -o pid=,uid=,args= 2>/dev/null | awk -v u="$SESSION_UID" -v n="$name" '$2==u && $3==n {print $1}'); do
    if tr '\000' '\n' < "/proc/$pid/environ" 2>/dev/null | grep -Fxq "DISPLAY=$DISPLAY"; then
      return 0
    fi
  done
  return 1
}

wm_ready=0
for _ in $(seq 1 60); do
  # Check this X server and Android UID, not a global process name:
  # rootful XFCE and rootless XFCE share /proc but have different displays.
  if display_process_running xfwm4; then
    wm_ready=1
    break
  fi
  sleep 0.25
done
[ "$wm_ready" = 1 ] || { echo ROOTLESS_XFCE=NOT_READY; exit 1; }

# Do not open a second Firefox window if one already exists in the Kali user session.
if ! pgrep -u kali -f 'firefox' >/dev/null 2>&1; then
  if [ -x /usr/local/bin/firefox-kali ] && \
     runuser -u kali -- /usr/bin/curl -4 -fsS --connect-timeout 4 --max-time 8 \
       https://example.com -o /dev/null >/dev/null 2>&1; then
    /usr/local/bin/firefox-kali https://example.com \
      > /root/.vnc/firefox-rootless.log 2>&1 &
    sleep 2
    FIREFOX_PID="$(pgrep -n -u kali -f 'firefox' 2>/dev/null || true)"
    [ -n "$FIREFOX_PID" ] && FIREFOX_OWNED=1
  else
    echo ROOTLESS_FIREFOX=DEFERRED_NETWORK_NOT_READY
  fi
else
  echo ROOTLESS_FIREFOX=ALREADY_RUNNING
fi

# RustDesk uses the staged identity/password and the same local hbbs/hbbr config.
# It creates its IPC socket inside this rootless session's private /tmp bind.
 /usr/share/rustdesk/rustdesk --server \
  > /root/.vnc/rustdesk-server-rootless.log 2>&1 &
RUSTDESK_PID=$!

rd_ready=0
for _ in $(seq 1 60); do
  if [ -S /tmp/RustDesk-0/ipc ] && kill -0 "$RUSTDESK_PID" 2>/dev/null; then
    state="$(ps -p "$RUSTDESK_PID" -o stat= 2>/dev/null | tr -d ' ')"
    case "$state" in Z*) ;; *) rd_ready=1; break;; esac
  fi
  sleep 0.25
done
[ "$rd_ready" = 1 ] || { echo ROOTLESS_RUSTDESK=NOT_READY; exit 1; }

touch /tmp/ROOTLESS_READY
echo ROOTLESS_GUEST=READY
echo ROOTLESS_DISPLAY=READY
echo ROOTLESS_XFCE=READY
echo ROOTLESS_RUSTDESK_IPC=READY
echo ROOTLESS_GUEST=WAITING_FOR_STOP
while [ ! -e /tmp/ROOTLESS_STOP ]; do sleep 0.5; done
echo ROOTLESS_GUEST=STOP_REQUEST_RECEIVED
