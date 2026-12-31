#!/data/data/com.termux/files/usr/bin/bash
# RustDesk host supervisor: run RustDesk outside PRoot in the Kali rootfs chroot.
set -Eeuo pipefail
HOME_TERMUX="${HOME:-/data/data/com.termux/files/home}"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
SCRIPT_PATH="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-chroot-supervisor.sh"
ROOTFS="${KIT_NH_ROOTFS:-/data/local/tmp/kali/rootfs}"
KSU_SU="${KIT_KSU_SU_BIN:-$(command -v su 2>/dev/null || true)}"
RD_BIN=/usr/share/rustdesk/rustdesk
IPC_HOST="$ROOTFS/tmp/RustDesk-0/ipc"
SERVER_LOG="$ROOTFS/root/rd-chroot-server.log"
GUI_LOG="$ROOTFS/root/rd-chroot-gui.log"

GUI_POLICY_FILE="$ROOTFS/root/.config/rustdesk-spawn-gui"
# GUI policy: RUSTDESK_SPAWN_GUI env (0|1) wins; else policy file content 0|1; else 0 (headless).
# Legacy RUSTDESK_LOW_MEM=1 still forces GUI off. Permanent-password login needs only --server + IPC.
spawn_gui_wanted() {
  local v="${RUSTDESK_SPAWN_GUI:-}"
  if [ "${RUSTDESK_LOW_MEM:-0}" = 1 ]; then printf '0'; return; fi
  if [ -z "$v" ] && [ -f "$GUI_POLICY_FILE" ]; then v="$(tr -dc '01' < "$GUI_POLICY_FILE" | head -c 1)"; fi
  case "$v" in 1) printf '1' ;; *) printf '0' ;; esac
}
# Only count or signal processes whose root/executable belongs to this Kali rootfs.
# This prevents a host Android RustDesk app or another user's RustDesk process from
# being mistaken for the Kali server/GUI.
pid_in_kali() {
  local pid="$1" root exe cmd
  root="$(readlink "/proc/$pid/root" 2>/dev/null || true)"
  [ "$root" = "$ROOTFS" ] && return 0
  exe="$(readlink "/proc/$pid/exe" 2>/dev/null || true)"
  case "$exe" in "$ROOTFS"/*) return 0 ;; esac
  cmd="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
  case "$cmd" in *"$ROOTFS/usr/share/rustdesk/rustdesk"*) return 0 ;; esac
  return 1
}
rustdesk_matching_pids() {
  local pattern="$1" pid stat comm args
  while read -r pid stat comm args; do
    [[ "$pid" =~ ^[0-9]+$ && "$stat" != Z* && "$comm" = rustdesk ]] || continue
    case "$args" in *"$pattern"*) ;; *) continue ;; esac
    pid_in_kali "$pid" && printf '%s\n' "$pid"
  done < <(ps -A -o pid=,stat=,comm=,args=)
}
tray_pids() { rustdesk_matching_pids --tray; }
gui_tree_pids() {
  local pid stat comm args
  while read -r pid stat comm args; do
    [[ "$pid" =~ ^[0-9]+$ && "$stat" != Z* && "$comm" = rustdesk ]] || continue
    case "$args" in *--server*) continue ;; esac
    pid_in_kali "$pid" && printf '%s\n' "$pid"
  done < <(ps -A -o pid=,stat=,comm=,args=)
}
stop_gui_tree() {
  local p n
  for p in $(gui_tree_pids); do
    pid_in_kali "$p" && kill -TERM "$p" 2>/dev/null || true
  done
  n=0
  while [ -n "$(gui_tree_pids || true)" ] && [ "$n" -lt 12 ]; do n=$((n+1)); sleep 0.25; done
  for p in $(gui_tree_pids); do
    pid_in_kali "$p" && kill -KILL "$p" 2>/dev/null || true
  done
  [ -z "$(gui_tree_pids || true)" ]
}

server_pid() { rustdesk_matching_pids --server | head -n 1; }
# Only the main RustDesk GUI window qualifies; --server and --tray children
# must never satisfy the GUI health marker.
gui_pid() {
  local pid stat comm args
  while read -r pid stat comm args; do
    [[ "$pid" =~ ^[0-9]+$ && "$stat" != Z* && "$comm" = rustdesk ]] || continue
    case "$args" in *--server*|*--tray*) continue ;; esac
    if pid_in_kali "$pid"; then printf '%s\n' "$pid"; return 0; fi
  done < <(ps -A -o pid=,stat=,comm=,args=)
}
# Enumerate only this Kali rootfs's RustDesk processes; never touch the Android app.
rustdesk_pids() { rustdesk_matching_pids ''; }
ipc_ready() { [ -S "$IPC_HOST" ] && grep -Fq '/tmp/RustDesk-0/ipc' /proc/net/unix; }
desktop_profile() {
  local profile
  profile="$(tr -dc 'a-z' < "$ROOTFS/root/.config/kali-desktop-profile" 2>/dev/null || true)"
  case "$profile" in
    full|lean|minimal) printf '%s' "$profile" ;;
    *) printf 'lean' ;;
  esac
}
proc_running() {
  local wanted="$1" pid comm args cmd
  while read -r pid comm args; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    cmd="$comm"
    case "$cmd" in "$wanted") ;; *) continue ;; esac
    pid_in_kali "$pid" && return 0
  done < <(ps -A -o pid=,comm=,args=)
  return 1
}
desktop_ready() {
  local profile tree p
  profile="$(desktop_profile)"
  case "$profile" in
    full)
      for p in xfce4-session xfwm4 xfsettingsd xfce4-panel xfdesktop; do
        proc_running "$p" || return 1
      done
      tree="$(chroot "$ROOTFS" /usr/bin/env -i HOME=/root PATH=/usr/bin:/bin DISPLAY=:1 XAUTHORITY=/root/.Xauthority /usr/bin/timeout 1s /usr/bin/xwininfo -root -tree 2>/dev/null)" || return 1
      printf '%s\n' "$tree" | grep -Fq '"xfce4-panel"' || return 1
      printf '%s\n' "$tree" | grep -Fq '"xfdesktop"' || return 1
      ;;
    lean|minimal)
      proc_running xfwm4 || proc_running twm || return 1
      ;;
    *)
      return 1
      ;;
  esac
  return 0
}
display_ready() {
  [ -S "$ROOTFS/tmp/.X11-unix/X1" ] || return 1
  chroot "$ROOTFS" /usr/bin/env -i HOME=/root PATH=/usr/bin:/bin DISPLAY=:1 XAUTHORITY=/root/.Xauthority /usr/bin/timeout 1s /usr/bin/xdpyinfo >/dev/null 2>&1 || return 1
  desktop_ready
}
wait_display_ready() {
  local n=0
  while [ "$n" -lt 20 ]; do
    if display_ready; then
      echo "RUSTDESK_DESKTOP=READY profile=$(desktop_profile)"
      return 0
    fi
    n=$((n+1))
    sleep 0.5
  done
  echo "RUSTDESK_DESKTOP=NOT_READY profile=$(desktop_profile)"
  return 1
}
mounted_at() {
  grep -Fq " $1 " "${SUPERVISOR_MOUNTS:-/proc/mounts}"
}
inside_proot() {
  local pid="$$" cmd
  if [ -n "${PROOT_TMP_DIR:-}${PROOT_LOADER:-}" ]; then
    return 0
  fi
  while [ -n "$pid" ] && [ "$pid" -gt 1 ] 2>/dev/null; do
    cmd="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)"
    case "$cmd" in
      *proot*) return 0 ;;
    esac
    pid="$(awk '/^PPid:/ {print $2}' "/proc/$pid/status" 2>/dev/null || true)"
  done
  return 1
}
# Refuse mounts whose target is Android's own /dev, /dev/pts, or /dev/shm,
# and never mount from inside PRoot.
safe_mount_target() {
  local target="$1" canon root_canon
  canon="$(readlink -f "$target" 2>/dev/null || printf '%s' "$target")"
  case "$canon" in
    /dev|/dev/pts|/dev/shm|/dev/*)
      root_canon="$(readlink -f "$ROOTFS" 2>/dev/null || printf '%s' "$ROOTFS")"
      if [ -z "$root_canon" ] || [ "$root_canon" = / ]; then
        echo "MOUNT_GUARD=REFUSED_ANDROID_DEV target=$canon"
        return 1
      fi
      case "$canon" in
        "$root_canon"/*) ;;
        *) echo "MOUNT_GUARD=REFUSED_ANDROID_DEV target=$canon"; return 1 ;;
      esac
      ;;
  esac
  if [ -e "$canon" ] && { [ "$canon" -ef /dev ] || [ "$canon" -ef /dev/pts ] || { [ -e /dev/shm ] && [ "$canon" -ef /dev/shm ]; }; }; then
    echo "MOUNT_GUARD=REFUSED_ANDROID_DEV target=$canon"
    return 1
  fi
  if [ -d "$ROOTFS/dev" ] && [ "$ROOTFS/dev" -ef /dev ]; then
    case "$canon" in
      "$ROOTFS"/dev|"$ROOTFS"/dev/*)
        echo "MOUNT_GUARD=REFUSED_ANDROID_DEV target=$canon"
        return 1
        ;;
    esac
  fi
  if inside_proot; then
    echo "MOUNT_GUARD=REFUSED_PROOT target=$canon"
    return 1
  fi
  return 0
}
ensure_one_mount() {
  local target="$1"
  shift
  if mounted_at "$target"; then
    return 0
  fi
  safe_mount_target "$target" || return 1
  mkdir -p "$target"
  if ! mounted_at "$target"; then
    "$@" || return 1
  fi
  mounted_at "$target"
}
# Optional mounts never fail ensure_proc. Never bind-mount the whole of /dev.
optional_mount() {
  local label="$1" target="$2"
  shift 2
  if mounted_at "$target"; then
    echo "MOUNT_STATUS=$label:already_mounted"
    return 0
  fi
  if ! safe_mount_target "$target"; then
    echo "MOUNT_STATUS=$label:skipped"
    return 0
  fi
  mkdir -p "$target" 2>/dev/null || true
  if "$@" >/dev/null 2>&1 && mounted_at "$target"; then
    echo "MOUNT_STATUS=$label:mounted"
  else
    echo "MOUNT_STATUS=$label:skipped"
  fi
  return 0
}
# Idempotent virtual mounts for the Kali chroot. Never unmounts an active mount.
# /proc is the only fatal mount. /sys, /dev/pts, and /dev/shm are informational.
ensure_proc() {
  if mounted_at "$ROOTFS/proc"; then
    echo "MOUNT_STATUS=/proc:already_mounted"
  elif ensure_one_mount "$ROOTFS/proc" mount --bind /proc "$ROOTFS/proc"; then
    echo "MOUNT_STATUS=/proc:mounted"
  else
    echo "MOUNT_STATUS=/proc:failed"
    return 1
  fi
  optional_mount /sys "$ROOTFS/sys" mount --bind /sys "$ROOTFS/sys" || true
  optional_mount /dev/pts "$ROOTFS/dev/pts" mount -t devpts devpts "$ROOTFS/dev/pts" || true
  optional_mount /dev/shm "$ROOTFS/dev/shm" mount -t tmpfs -o size=64m,mode=1777 tmpfs "$ROOTFS/dev/shm" || true
  echo "MOUNT_STATUS=/dev:skipped_no_bind"
  return 0
}
start_server() {
  local pid n
  ensure_proc
  wait_display_ready || { echo "RUSTDESK_SERVER=BLOCKED_DESKTOP_NOT_READY"; return 1; }
  mkdir -p "$ROOTFS/tmp/RustDesk-0" "$ROOTFS/root" "$ROOTFS/tmp/runtime-root-rustdesk"
  chmod 700 "$ROOTFS/tmp/runtime-root-rustdesk"
  pid="$(server_pid || true)"
  if [ -n "$pid" ] && ipc_ready; then echo "RUSTDESK_SERVER=RUNNING pid=$pid"; return 0; fi
  if [ -S "$IPC_HOST" ] && ! grep -Fq '/tmp/RustDesk-0/ipc' /proc/net/unix; then
    rm -f "$IPC_HOST"; echo "RUSTDESK_STALE_IPC_REMOVED=PASS"
  elif [ -e "$IPC_HOST" ] && ! [ -S "$IPC_HOST" ]; then
    echo "RUSTDESK_IPC_PATH=BLOCKED_NOT_SOCKET"; return 1
  fi
  nohup chroot "$ROOTFS" /usr/bin/env -i HOME=/root USER=root LOGNAME=root PATH=/usr/bin:/bin DISPLAY=:1 XAUTHORITY=/root/.Xauthority XDG_SESSION_TYPE=x11 XDG_RUNTIME_DIR=/tmp/runtime-root-rustdesk LD_LIBRARY_PATH=/usr/share/rustdesk/lib:/usr/lib:/lib RUST_LOG=info "$RD_BIN" --server >"$SERVER_LOG" 2>&1 </dev/null &
  n=0
  while :; do
    pid="$(server_pid || true)"
    if [ -n "$pid" ] && ipc_ready; then echo "RUSTDESK_SERVER=STARTED pid=$pid"; return 0; fi
    n=$((n+1)); [ "$n" -lt 40 ] || { echo "RUSTDESK_SERVER=FAIL"; tail -30 "$SERVER_LOG"; return 1; }
    sleep 0.25
  done
}
start_gui() {
  local pid n
  if ! chroot "$ROOTFS" /usr/sbin/ldconfig -p 2>/dev/null | grep -Eq 'libayatana-appindicator3.so.1|libappindicator3.so.1'; then
    echo "RUSTDESK_APPINDICATOR=NOT_INSTALLED"
    return 1
  fi
  echo "RUSTDESK_APPINDICATOR=READY"
  wait_display_ready || { echo "RUSTDESK_GUI=BLOCKED_DESKTOP_NOT_READY"; return 1; }
  pid="$(gui_pid || true)"
  if [ -n "$pid" ]; then echo "RUSTDESK_GUI=RUNNING pid=$pid"; return 0; fi
  mkdir -p "$ROOTFS/tmp/runtime-root-rustdesk"
  chmod 700 "$ROOTFS/tmp/runtime-root-rustdesk"
  nohup chroot "$ROOTFS" /usr/bin/env -i HOME=/root USER=root LOGNAME=root PATH=/usr/bin:/bin DISPLAY=:1 XAUTHORITY=/root/.Xauthority XDG_SESSION_TYPE=x11 XDG_RUNTIME_DIR=/tmp/runtime-root-rustdesk XDG_DATA_DIRS=/usr/local/share:/usr/share GDK_BACKEND=x11 GTK_USE_PORTAL=0 LD_LIBRARY_PATH=/usr/share/rustdesk/lib:/usr/lib:/lib RUST_LOG=info /usr/bin/dbus-run-session -- "$RD_BIN" >"$GUI_LOG" 2>&1 </dev/null &
  n=0
  while [ "$n" -lt 48 ]; do
    pid="$(gui_pid || true)"
    if [ -n "$pid" ]; then
      sleep 1
      pid="$(gui_pid || true)"
      if [ -n "$pid" ]; then echo "RUSTDESK_GUI=STARTED pid=$pid"; return 0; fi
    fi
    n=$((n+1))
    sleep 0.25
  done
  echo "RUSTDESK_GUI=NOT_RUNNING"
  tail -60 "$GUI_LOG" || true
  return 1
}
status_root() {
  local pid rc=0
  pid="$(server_pid || true)"
  if [ -n "$pid" ]; then echo "RUSTDESK_SERVER=RUNNING pid=$pid"; else echo "RUSTDESK_SERVER=STOPPED"; rc=1; fi
  if ipc_ready; then echo "RUSTDESK_MAIN_IPC=READY"; else echo "RUSTDESK_MAIN_IPC=NOT_READY"; rc=1; fi
  # AppIndicator only matters for the optional tray/GUI; never fail headless health on it.
  if chroot "$ROOTFS" /usr/sbin/ldconfig -p 2>/dev/null | grep -Eq 'libayatana-appindicator3.so.1|libappindicator3.so.1'; then echo "RUSTDESK_APPINDICATOR=READY"; else echo "RUSTDESK_APPINDICATOR=NOT_READY"; [ "$(spawn_gui_wanted)" = 0 ] || rc=1; fi
  echo "RUSTDESK_DESKTOP_PROFILE=$(desktop_profile)"
  if display_ready; then echo "RUSTDESK_DISPLAY=READY"; echo "RUSTDESK_DESKTOP=READY"; else echo "RUSTDESK_DISPLAY=NOT_READY"; echo "RUSTDESK_DESKTOP=NOT_READY"; rc=1; fi
  pid="$(gui_pid || true)"
  if [ "$(spawn_gui_wanted)" = 0 ]; then
    if [ -n "$(gui_tree_pids || true)" ]; then
      echo "RUSTDESK_GUI=UNEXPECTED_RUNNING_HEADLESS_POLICY pids=$(gui_tree_pids | tr '\n' ',')"; rc=1
    elif [ "${RUSTDESK_LOW_MEM:-0}" = 1 ]; then
      echo "RUSTDESK_GUI=SKIPPED_LOW_MEMORY"
    else
      echo "RUSTDESK_GUI=SKIPPED_HEADLESS"
    fi
  elif [ -n "$pid" ]; then
    echo "RUSTDESK_GUI=RUNNING pid=$pid"
  else
    echo "RUSTDESK_GUI=NOT_RUNNING"; rc=1
  fi
  chroot "$ROOTFS" /usr/bin/env -i HOME=/root PATH=/usr/bin:/bin /usr/bin/python3 -c 'import pathlib,tomllib; r=pathlib.Path("/root/.config/rustdesk"); a=tomllib.loads((r/"RustDesk.toml").read_text()); b=tomllib.loads((r/("RustDesk"+"2.toml")).read_text()).get("options",{}); print("RUSTDESK_PASSWORD_CONFIGURED="+("YES" if a.get("password") else "NO")); print("RUSTDESK_APPROVE_MODE="+str(b.get("approve-mode"))); print("RUSTDESK_VERIFICATION_METHOD="+str(b.get("verification-method"))); print("RUSTDESK_HWCODEC="+str(b.get("enable-hwcodec","<default>"))); print("RUSTDESK_AV1_TEST="+str(b.get("av1-test","<default>"))); print("RUSTDESK_RENDEZVOUS="+str(b.get("custom-rendezvous-server"))); print("RUSTDESK_RELAY="+str(b.get("relay-server"))); print("RUSTDESK_DIRECT_SERVER="+str(b.get("direct-server","<default>"))); print("RUSTDESK_DIRECT_PORT="+str(b.get("direct-access-port","<default>")))'
  return "$rc"
}
stop_root() {
  local p n
  for p in $(rustdesk_pids); do
    pid_in_kali "$p" && kill -TERM "$p" 2>/dev/null || true
  done
  n=0
  while [ "$n" -lt 20 ]; do
    if [ -z "$(rustdesk_pids || true)" ] && ! grep -Fq '/tmp/RustDesk-0/ipc' /proc/net/unix; then
      break
    fi
    n=$((n+1))
    sleep 0.25
  done
  if [ -n "$(rustdesk_pids || true)" ] || grep -Fq '/tmp/RustDesk-0/ipc' /proc/net/unix; then
    echo "RUSTDESK_STOP=BLOCKED_PROCESS_OR_IPC_REMAINS"
    echo "RUSTDESK_PROCESS_PIDS_REMAIN=$(rustdesk_pids | tr '\n' ',')"
    return 1
  fi
  [ ! -S "$IPC_HOST" ] || rm -f "$IPC_HOST"
  echo "RUSTDESK_STOP=PASS"
}
if [ "${1:-}" = "--ensure-mounts" ]; then
  ensure_proc
  exit $?
fi
if [ "${1:-}" = "--root-start" ]; then
  start_server
  if [ "$(spawn_gui_wanted)" = 1 ]; then
    start_gui
  else
    if [ -n "$(gui_tree_pids || true)" ]; then
      stop_gui_tree && echo "RUSTDESK_GUI=STOPPED_HEADLESS_POLICY" || echo "RUSTDESK_GUI=STOP_FAILED_HEADLESS_POLICY"
    fi
    if [ "${RUSTDESK_LOW_MEM:-0}" = 1 ]; then
      echo "RUSTDESK_GUI=SKIPPED_LOW_MEMORY"
    else
      echo "RUSTDESK_GUI=SKIPPED_HEADLESS"
    fi
  fi
  exit 0
fi
if [ "${1:-}" = "--root-status" ]; then status_root; exit $?; fi
if [ "${1:-}" = "--root-stop" ]; then stop_root; exit $?; fi
[ -n "$KSU_SU" ] && [ -x "$KSU_SU" ] || { echo "KSU_SU=UNAVAILABLE"; exit 69; }
[ "$("$KSU_SU" -M -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ] || { echo "KSU_ROOT=FAIL"; exit 77; }
case "${1:-status}" in
  start) "$KSU_SU" -M -c "RUSTDESK_LOW_MEM='${RUSTDESK_LOW_MEM:-0}' RUSTDESK_SPAWN_GUI='${RUSTDESK_SPAWN_GUI:-}' '$PREFIX/bin/bash' '$SCRIPT_PATH' --root-start";;
  status) "$KSU_SU" -M -c "RUSTDESK_LOW_MEM='${RUSTDESK_LOW_MEM:-0}' RUSTDESK_SPAWN_GUI='${RUSTDESK_SPAWN_GUI:-}' '$PREFIX/bin/bash' '$SCRIPT_PATH' --root-status";;
  stop) "$KSU_SU" -M -c "'$PREFIX/bin/bash' '$SCRIPT_PATH' --root-stop";;
  *) echo "usage: $SCRIPT_PATH {start|status|stop}"; exit 64;;
esac
