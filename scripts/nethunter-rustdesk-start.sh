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
VNC_PROOT_PID_FILE="$HOME_TERMUX/.local/state/rustdesk-desktop/vnc-proot.pid"
START_LOCK_DIR="$HOME_TERMUX/.local/state/rustdesk-desktop/start.lock"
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
  local guest_cmd host_cmd log result pid
  guest_cmd="$1"
  log="$HOME_TERMUX/.local/state/rustdesk-desktop/vnc-proot.log"
  mkdir -p "$(dirname "$log")"
  host_cmd="export HOME='$HOME_TERMUX' PREFIX='$PREFIX' PATH='$PREFIX/bin:/system/bin:/system/xbin' KIT_NH_ROOTFS='$ROOTFS' KIT_NH_PROOT_LIB_DIR='$HOME_TERMUX/.local/lib/kali-proot' KIT_NH_PROOT_TMP='$HOME_TERMUX/.cache/kali-proot'; '$PREFIX/bin/nohup' '$PREFIX/bin/bash' '$KIT' start --mode proot -- /bin/bash -lc '$guest_cmd' >'$log' 2>&1 </dev/null & echo RUSTDESK_VNC_PROOT_PID=\$!"
  result="$("$KSU_SU" -M -c "$host_cmd")"
  echo "$result"
  pid="$(echo "$result" | sed -n 's/^RUSTDESK_VNC_PROOT_PID=//p' | tail -n 1)"
  if [[ "$pid" =~ ^[0-9]+$ ]]; then
    echo "$pid" > "$VNC_PROOT_PID_FILE"
    echo "RUSTDESK_VNC_PROOT_PID_RECORDED=$pid"
  else
    echo "RUSTDESK_VNC_PROOT_PID=UNRECORDED"
  fi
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
acquire_start_lock() {
  mkdir -p "$(dirname "$START_LOCK_DIR")"
  if ! mkdir "$START_LOCK_DIR" 2>/dev/null; then
    local lock_pid
    lock_pid="$(cat "$START_LOCK_DIR/pid" 2>/dev/null || true)"
    if [[ "$lock_pid" =~ ^[0-9]+$ ]] && kill -0 "$lock_pid" 2>/dev/null; then
      echo "RUSTDESK_START=ALREADY_RUNNING pid=$lock_pid"
      exit 0
    fi
    rm -rf "$START_LOCK_DIR"
    mkdir "$START_LOCK_DIR"
  fi
  printf '%s\n' "$$" > "$START_LOCK_DIR/pid"
  trap 'rm -rf "$START_LOCK_DIR"' EXIT
}

cleanup_vnc_proot() {
  local pids pid
  pids="$("$KSU_SU" -M -c "ps -A -o pid=,comm=,args=" | awk '$2 == "proot" && /vncserver :1/ {print $1}')"
  for pid in $pids; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    "$KSU_SU" -M -c "kill -KILL $pid 2>/dev/null || true" || true
    echo "RUSTDESK_VNC_PROOT_CLEANED=$pid"
  done
  rm -f "$VNC_PROOT_PID_FILE"
}

vnc_proot_count() {
  local pids
  pids="$("$KSU_SU" -M -c "ps -A -o pid=,comm=,args=" | awk '$2 == "proot" && /vncserver :1/ {print $1}')"
  if [ -n "$pids" ]; then
    echo "$pids" | wc -w
  else
    echo 0
  fi
}

start_vnc() {
  local proot_count
  proot_count="$(vnc_proot_count)"
  if port_up "$VNC_PORT" && [ -f "$VNC_MARKER" ] && x11_up && [ "$proot_count" -eq 1 ]; then
    echo "RUSTDESK_VNC=RUNNING port=$VNC_PORT proot_count=$proot_count managed=xstartup-rustdesk-server"
    return 0
  fi
  if [ -s "$VNC_PROOT_PID_FILE" ]; then
    old_pid="$(cat "$VNC_PROOT_PID_FILE" 2>/dev/null || true)"
    if [[ "$old_pid" =~ ^[0-9]+$ ]]; then
      "$KSU_SU" -M -c "ps -p $old_pid -o args= | grep -q 'vncserver :1' && kill -TERM $old_pid 2>/dev/null || true" || true
      sleep 1
    fi
    rm -f "$VNC_PROOT_PID_FILE"
  fi
  echo "RUSTDESK_VNC=RECONCILING proot_count=$proot_count"
  run_guest 'vncserver -kill :1 >/dev/null 2>&1 || true'
  KSU_SU="$KSU_SU" "$HOME_TERMUX/kit4initA145g-rustdesk/scripts/stop-nethunter-xfce-session.sh" || true
  cleanup_vnc_proot
  run_guest_detached 'sleep 1; vncserver :1 -localhost yes -SecurityTypes None -geometry 1280x720 -depth 24 -xstartup /root/.config/tigervnc/xstartup-rustdesk-server'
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
    acquire_start_lock
    "$KSU_SU" -M -c "mkdir -p '$ROOTFS/root/.config/tigervnc' '$ROOTFS/root/.local/state' && cp '$XSTARTUP' '$ROOTFS/root/.config/tigervnc/xstartup-rustdesk-server' && chmod 700 '$ROOTFS/root/.config/tigervnc/xstartup-rustdesk-server'"
    start_vnc
    # Run on every krdnh start, even when VNC was already healthy: Xauthority
    # can rotate independently and desktop shortcuts must self-heal after boot.
    "$KSU_SU" -M -c "install -m 0755 '$HOME_TERMUX/kit4initA145g-rustdesk/scripts/firefox-kali' '$ROOTFS/usr/local/bin/firefox-kali' && install -m 0755 '$HOME_TERMUX/kit4initA145g-rustdesk/scripts/ensure-kali-desktop-launchers.sh' '$ROOTFS/usr/local/sbin/ensure-kali-desktop-launchers' && chroot '$ROOTFS' /usr/local/sbin/ensure-kali-desktop-launchers"
    "$SUPERVISOR" start
    "$SUPERVISOR" status
    port_up "$VNC_PORT" || { echo "RUSTDESK_VNC=NOT_READY"; exit 1; }
    # Verify outbound HTTPS from the same unprivileged Kali account Firefox uses.
    # This catches resolver/routing failures before opening the browser.
    if ! run_guest 'runuser -u kali -- /usr/bin/curl -4 -fsS --connect-timeout 8 --max-time 15 https://example.com -o /dev/null'; then
      echo "KALI_FIREFOX_NETWORK_PREFLIGHT=FAIL" >&2
      exit 1
    fi
    echo "KALI_FIREFOX_NETWORK_PREFLIGHT=PASS"
    # Always leave a usable browser window open after the normal init -> krdnh
    # sequence. The wrapper restores an existing minimized window or launches
    # Firefox with the known-good online-state preferences.
    if run_guest '/android/data/local/tmp/disu/bin/disu-ctl status >/dev/null 2>&1'; then
      echo "DISU_BROKER=REACHABLE"
    else
      echo "DISU_BROKER=UNAVAILABLE (Android Root Terminal remains consent-gated; Firefox and Kali Terminal are unaffected)"
    fi
    run_guest '/usr/local/bin/firefox-kali https://example.com'
    # firefox-kali returns success only after the active window title confirms
    # Example Domain, so this is a browser-rendered HTTPS check, not just curl.
    echo "KALI_FIREFOX_NETWORK=READY page=Example_Domain"
    echo "RUSTDESK_DESKTOP_START=PASS"
    ;;
  status)
    "$SUPERVISOR" status
    proot_count="$(vnc_proot_count)"
    if port_up "$VNC_PORT" && [ -f "$VNC_MARKER" ] && x11_up && [ "$proot_count" -eq 1 ]; then
      echo "RUSTDESK_VNC=READY port=$VNC_PORT X11=READY proot_count=$proot_count"
    else
      echo "RUSTDESK_VNC=NOT_READY port=$VNC_PORT"
      exit 1
    fi
    ;;
  stop)
    "$SUPERVISOR" stop
    run_guest 'vncserver -kill :1 >/dev/null 2>&1 || true'
    KSU_SU="$KSU_SU" "$HOME_TERMUX/kit4initA145g-rustdesk/scripts/stop-nethunter-xfce-session.sh" || true
    if [ -s "$VNC_PROOT_PID_FILE" ]; then
      old_pid="$(cat "$VNC_PROOT_PID_FILE" 2>/dev/null || true)"
      if [[ "$old_pid" =~ ^[0-9]+$ ]]; then
        "$KSU_SU" -M -c "ps -p $old_pid -o args= | grep -q 'vncserver :1' && kill -TERM $old_pid 2>/dev/null || true" || true
      fi
    fi
    cleanup_vnc_proot
    rm -f "$VNC_MARKER" "$VNC_PROOT_PID_FILE"
    wait_port "$VNC_PORT" down || { echo "RUSTDESK_VNC_STOP=FAIL"; exit 1; }
    echo "RUSTDESK_DESKTOP_STOP=PASS"
    ;;
  *)
    echo "usage: $0 {start|status|stop}"
    exit 64
    ;;
esac