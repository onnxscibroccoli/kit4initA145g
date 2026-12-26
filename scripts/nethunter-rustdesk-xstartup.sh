#!/bin/sh
# Kali PRoot desktop session: explicit per-user RustDesk IPC server + GUI.
# Run by TigerVNC xstartup inside the existing KSU-backed PRoot environment.
exec >>/root/.vnc/rustdesk-xstartup-server.log 2>&1
set -eu
unset SESSION_MANAGER DBUS_SESSION_BUS_ADDRESS
export DISPLAY=${DISPLAY:-:1}
export XAUTHORITY=/root/.Xauthority
export XDG_RUNTIME_DIR=/tmp/runtime-root-rustdesk
export XDG_DOCUMENTS_DIR=/root/Documents
export XDG_DATA_DIRS=/usr/local/share:/usr/share
export LD_LIBRARY_PATH=/usr/share/rustdesk/lib
mkdir -p "$XDG_RUNTIME_DIR" "$XDG_DOCUMENTS_DIR" /root/.config
chown 0:0 "$XDG_RUNTIME_DIR" "$XDG_DOCUMENTS_DIR"
chmod 700 "$XDG_RUNTIME_DIR"
[ -f /root/.config/user-dirs.dirs ] || printf 'XDG_DOCUMENTS_DIR="$HOME/Documents"\n' > /root/.config/user-dirs.dirs

# A killed GUI can leave a stale IPC socket. Never unlink it while any RustDesk
# process or kernel-visible UNIX socket entry is present; fail closed if unsure.
IPC_SOCKET=/tmp/RustDesk-0/ipc
if [ -S "$IPC_SOCKET" ]; then
  if pgrep -x rustdesk >/dev/null 2>&1; then
    echo "RUSTDESK_IPC_STALE_CLEANUP=BLOCKED_PROCESS_ACTIVE"
    exit 1
  fi
  if grep -Fq "$IPC_SOCKET" /proc/net/unix 2>/dev/null; then
    echo "RUSTDESK_IPC_STALE_CLEANUP=BLOCKED_LISTENER_ACTIVE"
    exit 1
  fi
  rm -f "$IPC_SOCKET"
  echo "RUSTDESK_STALE_IPC_REMOVED=PASS"
fi

exec dbus-run-session -- sh -c '
  set -eu
  twm &
  xterm -geometry 80x24+20+60 &
  sleep 2

  echo "RUSTDESK_SERVER_START=BEGIN"
  rustdesk --server &
  SERVER_PID=$!
  sleep 4
  SERVER_STAT="$(ps -o stat= -p "$SERVER_PID" 2>/dev/null | tr -d " " || true)"
  case "$SERVER_STAT" in
    ""|Z*) echo "RUSTDESK_SERVER_START=FAIL stat=$SERVER_STAT"; exit 1 ;;
  esac
  echo "RUSTDESK_SERVER_START=PASS pid=$SERVER_PID"

  n=0
  while ! grep -Fq "/tmp/RustDesk-0/ipc" /proc/net/unix 2>/dev/null; do
    n=$((n+1))
    [ "$n" -lt 20 ] || { echo "RUSTDESK_MAIN_IPC=FAIL"; exit 1; }
    sleep 0.5
  done
  echo "RUSTDESK_MAIN_IPC=READY"

  rustdesk &
  GUI_PID=$!
  sleep 4
  GUI_STAT="$(ps -o stat= -p "$GUI_PID" 2>/dev/null | tr -d " " || true)"
  case "$GUI_STAT" in
    ""|Z*) echo "RUSTDESK_GUI_START=FAIL stat=$GUI_STAT" ;;
    *) echo "RUSTDESK_GUI_START=PASS pid=$GUI_PID" ;;
  esac

  echo "RUSTDESK_SESSION=RUNNING"
  while kill -0 "$SERVER_PID" 2>/dev/null || kill -0 "$GUI_PID" 2>/dev/null; do
    sleep 5
  done
  echo "RUSTDESK_SESSION=EXITED"
'
