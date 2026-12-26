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

server_pid() { ps -A -o pid,comm,args | awk '$2=="rustdesk" && $0 ~ /--server/ {print $1; exit}'; }
gui_pid() { ps -A -o pid,comm,args | awk '$2=="rustdesk" && $0 !~ /--server/ {print $1; exit}'; }
ipc_ready() { [ -S "$IPC_HOST" ] && grep -Fq '/tmp/RustDesk-0/ipc' /proc/net/unix; }
ensure_proc() {
  mkdir -p "$ROOTFS/proc"
  if ! grep -Fq " $ROOTFS/proc " /proc/mounts; then mount --bind /proc "$ROOTFS/proc"; fi
  grep -Fq " $ROOTFS/proc " /proc/mounts
}
start_server() {
  local pid n
  ensure_proc
  mkdir -p "$ROOTFS/tmp/RustDesk-0" "$ROOTFS/root" "$ROOTFS/tmp/runtime-root-rustdesk"
  chmod 700 "$ROOTFS/tmp/runtime-root-rustdesk"
  pid="$(server_pid || true)"
  if [ -n "$pid" ] && ipc_ready; then echo "RUSTDESK_SERVER=RUNNING pid=$pid"; return 0; fi
  if [ -S "$IPC_HOST" ] && ! grep -Fq '/tmp/RustDesk-0/ipc' /proc/net/unix; then
    rm -f "$IPC_HOST"; echo "RUSTDESK_STALE_IPC_REMOVED=PASS"
  elif [ -e "$IPC_HOST" ] && ! [ -S "$IPC_HOST" ]; then
    echo "RUSTDESK_IPC_PATH=BLOCKED_NOT_SOCKET"; return 1
  fi
  nohup chroot "$ROOTFS" /usr/bin/env -i HOME=/root USER=root LOGNAME=root PATH=/usr/bin:/bin DISPLAY=:1 XAUTHORITY=/root/.Xauthority XDG_RUNTIME_DIR=/tmp/runtime-root-rustdesk LD_LIBRARY_PATH=/usr/share/rustdesk/lib:/usr/lib:/lib "$RD_BIN" --server >"$SERVER_LOG" 2>&1 </dev/null &
  n=0
  while :; do
    pid="$(server_pid || true)"
    if [ -n "$pid" ] && ipc_ready; then echo "RUSTDESK_SERVER=STARTED pid=$pid"; return 0; fi
    n=$((n+1)); [ "$n" -lt 40 ] || { echo "RUSTDESK_SERVER=FAIL"; tail -30 "$SERVER_LOG"; return 1; }
    sleep 0.25
  done
}
start_gui() {
  local pid
  pid="$(gui_pid || true)"
  if [ -n "$pid" ]; then echo "RUSTDESK_GUI=RUNNING pid=$pid"; return 0; fi
  nohup chroot "$ROOTFS" /usr/bin/env -i HOME=/root USER=root LOGNAME=root PATH=/usr/bin:/bin DISPLAY=:1 XAUTHORITY=/root/.Xauthority XDG_RUNTIME_DIR=/tmp/runtime-root-rustdesk LD_LIBRARY_PATH=/usr/share/rustdesk/lib:/usr/lib:/lib /usr/bin/dbus-run-session -- "$RD_BIN" >"$GUI_LOG" 2>&1 </dev/null &
  sleep 4
  pid="$(gui_pid || true)"
  if [ -n "$pid" ]; then echo "RUSTDESK_GUI=RUNNING pid=$pid"; else echo "RUSTDESK_GUI=NOT_RUNNING (tray warning may be nonfatal)"; tail -20 "$GUI_LOG" || true; fi
}
status_root() {
  local pid
  pid="$(server_pid || true)"
  if [ -n "$pid" ]; then echo "RUSTDESK_SERVER=RUNNING pid=$pid"; else echo "RUSTDESK_SERVER=STOPPED"; fi
  if ipc_ready; then echo "RUSTDESK_MAIN_IPC=READY"; else echo "RUSTDESK_MAIN_IPC=NOT_READY"; fi
  pid="$(gui_pid || true)"
  if [ -n "$pid" ]; then echo "RUSTDESK_GUI=RUNNING pid=$pid"; else echo "RUSTDESK_GUI=NOT_RUNNING"; fi
  chroot "$ROOTFS" /usr/bin/env -i HOME=/root PATH=/usr/bin:/bin /usr/bin/python3 -c 'import pathlib,tomllib; r=pathlib.Path("/root/.config/rustdesk"); a=tomllib.loads((r/"RustDesk.toml").read_text()); b=tomllib.loads((r/("RustDesk"+"2.toml")).read_text()).get("options",{}); print("RUSTDESK_PASSWORD_CONFIGURED="+("YES" if a.get("password") else "NO")); print("RUSTDESK_APPROVE_MODE="+str(b.get("approve-mode"))); print("RUSTDESK_VERIFICATION_METHOD="+str(b.get("verification-method"))); print("RUSTDESK_RENDEZVOUS="+str(b.get("custom-rendezvous-server"))); print("RUSTDESK_RELAY="+str(b.get("relay-server")))'
  [ -n "$(server_pid || true)" ] && ipc_ready
}
stop_root() {
  local p
  for p in $(ps -A -o pid,comm | awk '$2=="rustdesk" {print $1}'); do kill "$p" 2>/dev/null || true; done
  sleep 2
  if [ -n "$(server_pid || true)" ] || grep -Fq '/tmp/RustDesk-0/ipc' /proc/net/unix; then
    echo "RUSTDESK_STOP=BLOCKED_PROCESS_OR_IPC_REMAINS"; return 1
  fi
  [ ! -S "$IPC_HOST" ] || rm -f "$IPC_HOST"
  echo "RUSTDESK_STOP=PASS"
}
if [ "${1:-}" = "--root-start" ]; then start_server; start_gui; exit 0; fi
if [ "${1:-}" = "--root-status" ]; then status_root; exit $?; fi
if [ "${1:-}" = "--root-stop" ]; then stop_root; exit $?; fi
[ -n "$KSU_SU" ] && [ -x "$KSU_SU" ] || { echo "KSU_SU=UNAVAILABLE"; exit 69; }
[ "$("$KSU_SU" -M -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ] || { echo "KSU_ROOT=FAIL"; exit 77; }
case "${1:-status}" in
  start) "$KSU_SU" -M -c "'$PREFIX/bin/bash' '$SCRIPT_PATH' --root-start";;
  status) "$KSU_SU" -M -c "'$PREFIX/bin/bash' '$SCRIPT_PATH' --root-status";;
  stop) "$KSU_SU" -M -c "'$PREFIX/bin/bash' '$SCRIPT_PATH' --root-stop";;
  *) echo "usage: $SCRIPT_PATH {start|status|stop}"; exit 64;;
esac
