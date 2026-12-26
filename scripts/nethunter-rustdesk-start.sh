#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
HOME_TERMUX="$HOME"
PREFIX=/data/data/com.termux/files/usr
ROOTFS=/data/local/tmp/kali/rootfs
KIT="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/kit-nethunter"
XSTARTUP="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-xstartup.sh"
SUPERVISOR="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-chroot-supervisor.sh"
KSU_SU="$(command -v su 2>/dev/null || true)"
VNC_PORT=5901
VNC_MARKER="$HOME_TERMUX/.local/state/rustdesk-desktop/vnc-managed-v1"
ACTION=start
[ "$#" -eq 0 ] || ACTION="$1"
[ -x "$KIT" ] || { echo "KIT_NETHUNTER=UNAVAILABLE"; exit 69; }
[ -n "$KSU_SU" ] && [ -x "$KSU_SU" ] || { echo "KSU_SU=UNAVAILABLE"; exit 69; }
[ "$("$KSU_SU" -M -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ] || { echo "KSU_ROOT=FAIL"; exit 77; }

run_guest() {
  local guest_cmd host_cmd
  guest_cmd="$1"
  host_cmd="export HOME='$HOME_TERMUX' PREFIX='$PREFIX' PATH='$PREFIX/bin:/system/bin:/system/xbin' KIT_NH_ROOTFS='$ROOTFS' KIT_NH_PROOT_LIB_DIR='$HOME_TERMUX/.local/lib/kali-proot' KIT_NH_PROOT_TMP='$HOME_TERMUX/.cache/kali-proot'; exec '$PREFIX/bin/bash' '$KIT' start --mode proot -- /bin/bash -lc '$guest_cmd'"
  "$KSU_SU" -M -c "$host_cmd"
}
run_guest_detached() {
  local guest_cmd host_cmd log
  guest_cmd="$1"
  log="$HOME_TERMUX/.local/state/rustdesk-desktop/vnc-proot.log"
  mkdir -p "$(dirname "$log")"
  host_cmd="export HOME='$HOME_TERMUX' PREFIX='$PREFIX' PATH='$PREFIX/bin:/system/bin:/system/xbin' KIT_NH_ROOTFS='$ROOTFS' KIT_NH_PROOT_LIB_DIR='$HOME_TERMUX/.local/lib/kali-proot' KIT_NH_PROOT_TMP='$HOME_TERMUX/.cache/kali-proot'; '$PREFIX/bin/nohup' '$PREFIX/bin/bash' '$KIT' start --mode proot -- /bin/bash -lc '$guest_cmd' >'$log' 2>&1 </dev/null & echo RUSTDESK_VNC_PROOT_PID=\$!"
  "$KSU_SU" -M -c "$host_cmd"
}
x11_up() {
  "$KSU_SU" -M -c "chroot '$ROOTFS' /usr/bin/timeout 3s /usr/bin/env -i HOME=/root PATH=/usr/bin:/bin DISPLAY=:1 XAUTHORITY=/root/.Xauthority /usr/bin/xdpyinfo >/dev/null 2>&1"
}
wait_x11() {
  local n=0
  while [ "$n" -lt 30 ]; do
    x11_up && return 0
    n=$((n+1))
    sleep 0.5
  done
  return 1
}
port_up() {
  python3 - "$1" <<'PY'
import socket,sys
s=socket.socket(socket.AF_INET,socket.SOCK_STREAM)
s.settimeout(1.0)
try:
    s.connect(("127.0.0.1",int(sys.argv[1])))
except OSError:
    sys.exit(1)
finally:
    s.close()
PY
}
wait_port() {
  local port="$1" expected="$2" n=0 state
  while [ "$n" -lt 40 ]; do
    if port_up "$port"; then state=up; else state=down; fi
    [ "$state" = "$expected" ] && return 0
    n=$((n+1))
    sleep 0.25
  done
  return 1
}
start_vnc() {
  if port_up "$VNC_PORT" && [ -f "$VNC_MARKER" ] && x11_up; then
    echo "RUSTDESK_VNC=RUNNING port=$VNC_PORT managed=xstartup-rustdesk-server"
    return 0
  fi
  echo "RUSTDESK_VNC=RECONCILING"
  run_guest_detached 'vncserver -kill :1 >/dev/null 2>&1 || true; sleep 1; vncserver :1 -localhost yes -SecurityTypes None -geometry 1280x720 -depth 24 -xstartup /root/.config/tigervnc/xstartup-rustdesk-server'
  if ! wait_port "$VNC_PORT" up; then
    echo "RUSTDESK_VNC=FAIL port=$VNC_PORT"
    return 1
  fi
  if ! wait_x11; then
    echo "RUSTDESK_VNC=X11_NOT_READY"
    return 1
  fi
  mkdir -p "$(dirname "$VNC_MARKER")"
  touch "$VNC_MARKER"
  echo "RUSTDESK_VNC=STARTED port=$VNC_PORT X11=READY"
}
case "$ACTION" in
  start)
    "$KSU_SU" -M -c "mkdir -p '$ROOTFS/root/.config/tigervnc' '$ROOTFS/root/.local/state' && cp '$XSTARTUP' '$ROOTFS/root/.config/tigervnc/xstartup-rustdesk-server' && chmod 700 '$ROOTFS/root/.config/tigervnc/xstartup-rustdesk-server'"
    start_vnc
    "$SUPERVISOR" start
    "$SUPERVISOR" status
    port_up "$VNC_PORT" || { echo "RUSTDESK_VNC=NOT_READY"; exit 1; }
    echo "RUSTDESK_DESKTOP_START=PASS"
    ;;
  status)
    "$SUPERVISOR" status
    if port_up "$VNC_PORT"; then echo "RUSTDESK_VNC=READY port=$VNC_PORT"; else echo "RUSTDESK_VNC=NOT_READY port=$VNC_PORT"; exit 1; fi
    ;;
  stop)
    "$SUPERVISOR" stop
    run_guest 'vncserver -kill :1 >/dev/null 2>&1 || true'
    rm -f "$VNC_MARKER"
    wait_port "$VNC_PORT" down || { echo "RUSTDESK_VNC_STOP=FAIL"; exit 1; }
    echo "RUSTDESK_DESKTOP_STOP=PASS"
    ;;
  *)
    echo "usage: $0 {start|status|stop}"
    exit 64
    ;;
esac
