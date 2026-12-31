#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
HOME_TERMUX="$HOME"
PREFIX=/data/data/com.termux/files/usr
ROOTFS=/data/local/tmp/kali/rootfs
KIT="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/kit-nethunter"
XSTARTUP="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-xstartup.sh"
SUPERVISOR="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-chroot-supervisor.sh"
ROOTLESS_HELPER_REPO="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-rootless-supervisor.sh"
ROOTLESS_GUEST_REPO="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-rootless-guest.sh"
ROOTLESS_BASE="/data/local/tmp/kali/krdnh-rootless-runtime"
ROOTLESS_HOME="$ROOTLESS_BASE/home"
ROOTLESS_TMP="$ROOTLESS_BASE/tmp"
ROOTLESS_STATE="$ROOTLESS_BASE/state"
ROOTLESS_HELPER_SHARED="$ROOTLESS_BASE/supervisor.sh"
ROOTLESS_GUEST_SHARED="$ROOTLESS_HOME/rootless-guest-run.sh"
KSU_SU="$(command -v su 2>/dev/null || true)"
VNC_PORT=5901
VNC_MARKER="$HOME_TERMUX/.local/state/rustdesk-desktop/vnc-managed-v1"
VNC_PROOT_PID_FILE="$HOME_TERMUX/.local/state/rustdesk-desktop/vnc-proot.pid"
START_LOCK_DIR="$HOME_TERMUX/.local/state/rustdesk-desktop/start.lock"
ACTION=start
[ "$#" -eq 0 ] || ACTION="$1"

# Rootless fallback: Android shell UID 2000 + Shizuku rish + PRoot.
# Guest UID 0 is emulated only inside Kali; Android root is not used.
if [ -z "$KSU_SU" ] || [ ! -x "$KSU_SU" ] ||
   [ "$("$KSU_SU" -M -c 'id -u' 2>/dev/null | tail -n 1)" != 0 ]; then
  echo "RUSTDESK_EXECUTION_MODE=ROOTLESS_PROOT"
  "$ROOTLESS_HELPER_REPO" "$ACTION" || exit $?
  case "$ACTION" in
    start|restart)
      n=0
      while [ "$n" -lt 60 ]; do
        if "$ROOTLESS_HELPER_REPO" status >/dev/null 2>&1; then
          "$ROOTLESS_HELPER_REPO" status
          echo "RUSTDESK_ROOTLESS=READY"
          exit 0
        fi
        n=$((n+1)); sleep 0.25
      done
      echo "RUSTDESK_ROOTLESS=NOT_READY"
      exit 1
      ;;
    *) exit 0 ;;
  esac
fi
[ -x "$KIT" ] || { echo "KIT_NETHUNTER=UNAVAILABLE"; exit 69; }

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
stage_rootless_file() {
  local src="$1" dst="$2" mode="$3"
  [ -f "$src" ] || { echo "ROOTLESS_ASSET_MISSING=$src"; return 1; }
  cat "$src" | "$KSU_SU" -M -c "cat > '$dst' && chown shell:shell '$dst' && chmod '$mode' '$dst'"
}
stage_rootless_assets() {
  "$KSU_SU" -M -c "mkdir -p '$ROOTLESS_HOME/.config/rustdesk' '$ROOTLESS_HOME/.config/tigervnc' '$ROOTLESS_HOME/.vnc' '$ROOTLESS_TMP/.X11-unix' '$ROOTLESS_TMP/RustDesk-0' '$ROOTLESS_TMP/runtime-root-rustdesk' '$ROOTLESS_STATE'; chown -R shell:shell '$ROOTLESS_BASE'; chmod 700 '$ROOTLESS_BASE' '$ROOTLESS_HOME' '$ROOTLESS_HOME/.config' '$ROOTLESS_HOME/.config/rustdesk' '$ROOTLESS_HOME/.config/tigervnc' '$ROOTLESS_HOME/.vnc' '$ROOTLESS_STATE' '$ROOTLESS_TMP/RustDesk-0' '$ROOTLESS_TMP/runtime-root-rustdesk'; chmod 1777 '$ROOTLESS_TMP' '$ROOTLESS_TMP/.X11-unix'"
  stage_rootless_file "$ROOTLESS_HELPER_REPO" "$ROOTLESS_HELPER_SHARED" 0700
  stage_rootless_file "$ROOTLESS_GUEST_REPO" "$ROOTLESS_GUEST_SHARED" 0700
  stage_rootless_file "$XSTARTUP" "$ROOTLESS_HOME/.config/tigervnc/xstartup-rustdesk-server" 0700
  "$KSU_SU" -M -c "cp '$ROOTFS/root/.config/rustdesk/RustDesk.toml' '$ROOTLESS_HOME/.config/rustdesk/RustDesk.toml' && cp '$ROOTFS/root/.config/rustdesk/RustDesk2.toml' '$ROOTLESS_HOME/.config/rustdesk/RustDesk2.toml' && chown shell:shell '$ROOTLESS_HOME/.config/rustdesk/RustDesk.toml' '$ROOTLESS_HOME/.config/rustdesk/RustDesk2.toml' && chmod 600 '$ROOTLESS_HOME/.config/rustdesk/RustDesk.toml' '$ROOTLESS_HOME/.config/rustdesk/RustDesk2.toml'"
  printf 'full\n' | "$KSU_SU" -M -c "cat > '$ROOTLESS_HOME/.config/kali-desktop-profile' && chown shell:shell '$ROOTLESS_HOME/.config/kali-desktop-profile' && chmod 600 '$ROOTLESS_HOME/.config/kali-desktop-profile'"
  echo "ROOTLESS_ASSETS=STAGED identity_permissions=0600 home_permissions=0700"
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

vnc_process_pids() {
  "$KSU_SU" -M -c "ps -A -o pid=,uid=,comm=,args=" 2>/dev/null |
    awk -v rootfs="$ROOTFS" '$2 == "0" && $3 == "proot" && index($0, rootfs) && index($0, "vncserver :1") {print $1}'
}

vnc_pid_is_owned() {
  local wanted candidate
  wanted="$1"
  case "$wanted" in ''|*[!0-9]*) return 1;; esac
  for candidate in $(vnc_process_pids); do
    [ "$candidate" = "$wanted" ] && return 0
  done
  return 1
}

cleanup_vnc_proot() {
  local pids pid n
  pids="$(vnc_process_pids)"
  for pid in $pids; do
    if ! vnc_pid_is_owned "$pid"; then
      echo "RUSTDESK_VNC=BLOCKED_UNOWNED_PROCESS pid=$pid"
      continue
    fi
    "$KSU_SU" -M -c "kill -TERM $pid 2>/dev/null || true" || true
    n=0
    while [ "$n" -lt 20 ] && vnc_pid_is_owned "$pid"; do
      n=$((n+1)); sleep 0.1
    done
    if vnc_pid_is_owned "$pid"; then
      "$KSU_SU" -M -c "kill -KILL $pid 2>/dev/null || true" || true
    fi
    echo "RUSTDESK_VNC_PROOT_CLEANED=$pid"
  done
  rm -f "$VNC_PROOT_PID_FILE"
}

vnc_proot_count() {
  local pids
  pids="$(vnc_process_pids)"
  if [ -n "$pids" ]; then echo "$pids" | wc -w; else echo 0; fi
}

start_vnc() {
  local proot_count rootless_status
  proot_count="$(vnc_proot_count)"

  # A rootless session can own the default VNC port before KSU becomes
  # available. On a manual rootful start, hand off only a positively identified
  # KRDNH rootless session; never kill an unknown listener.
  if port_up "$VNC_PORT" && [ "$proot_count" -eq 0 ] && ! x11_up; then
    rootless_status="$("$ROOTLESS_HELPER_REPO" status 2>/dev/null || true)"
    if printf '%s\n' "$rootless_status" | grep -q '^ROOTLESS_SESSION=READY$'; then
      echo "RUSTDESK_ROOTLESS_HANDOFF=TO_ROOTFUL"
      "$ROOTLESS_HELPER_REPO" stop || {
        echo "RUSTDESK_ROOTLESS_HANDOFF=STOP_FAILED"
        return 1
      }
      if ! wait_port "$VNC_PORT" down; then
        echo "RUSTDESK_ROOTLESS_HANDOFF=PORT_STILL_BUSY"
        return 1
      fi
      proot_count=0
    fi
  fi

  if port_up "$VNC_PORT"; then
    if x11_up; then
      if [ "$proot_count" -eq 1 ]; then
        mkdir -p "$(dirname "$VNC_MARKER")"
        touch "$VNC_MARKER"
        echo "RUSTDESK_VNC=RUNNING port=$VNC_PORT proot_count=1 managed=rootfs_vncserver"
        return 0
      fi
      echo "RUSTDESK_VNC=BLOCKED_UNOWNED_PROCESS port=$VNC_PORT owned_proot_count=$proot_count; refusing to kill or replace an unowned listener"
      return 1
    fi
    if [ "$proot_count" -eq 0 ]; then
      echo "RUSTDESK_VNC=BLOCKED_UNOWNED_PROCESS port=$VNC_PORT X11=NOT_READY; refusing to kill an unowned listener"
      return 1
    fi
    if wait_x11; then
      echo "RUSTDESK_VNC=RUNNING port=$VNC_PORT proot_count=$proot_count X11=READY"
      return 0
    fi
    echo "RUSTDESK_VNC=OWNED_SESSION_UNHEALTHY; reconciling matching Kali PRoot session"
  fi

  if [ "$proot_count" -gt 0 ]; then
    run_guest 'vncserver -kill :1 >/dev/null 2>&1 || true'
    KSU_SU="$KSU_SU" "$HOME_TERMUX/kit4initA145g-rustdesk/scripts/stop-nethunter-xfce-session.sh" || true
    cleanup_vnc_proot
  fi

  echo "RUSTDESK_VNC=RECONCILING owned_proot_count=$proot_count"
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
    if stage_rootless_assets; then :; else echo "ROOTLESS_ASSETS=NOT_STAGED fallback_unavailable=yes"; fi
    "$KSU_SU" -M -c "mkdir -p '$ROOTFS/root/.config/tigervnc' '$ROOTFS/root/.local/state' && cp '$XSTARTUP' '$ROOTFS/root/.config/tigervnc/xstartup-rustdesk-server' && chmod 700 '$ROOTFS/root/.config/tigervnc/xstartup-rustdesk-server'"
    start_vnc
    # Reconcile desktop launchers once during a real desktop start. KRDNH's
    # healthy repeat path skips this block entirely.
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
    if run_guest '/android/data/local/tmp/disu/bin/disu-ctl status >/dev/null 2>&1'; then
      echo "DISU_BROKER=REACHABLE"
    else
      echo "DISU_BROKER=UNAVAILABLE (Android Root Terminal remains consent-gated; Firefox and Kali Terminal are unaffected)"
    fi
    # Do not reopen Firefox or steal focus from an already-running browser.
    if run_guest 'pgrep -u kali -f firefox >/dev/null 2>&1'; then
      echo "KALI_FIREFOX=ALREADY_RUNNING"
    else
      run_guest '/usr/local/bin/firefox-kali https://example.com'
      # The wrapper confirms that the HTTPS page rendered before returning.
      echo "KALI_FIREFOX_NETWORK=READY page=Example_Domain"
    fi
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
    if port_up "$VNC_PORT" && [ "$(vnc_proot_count)" -eq 0 ]; then
      echo "RUSTDESK_VNC=BLOCKED_UNOWNED_PROCESS port=$VNC_PORT; refusing stop"
      exit 1
    fi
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
