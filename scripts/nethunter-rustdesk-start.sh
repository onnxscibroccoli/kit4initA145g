#!/data/data/com.termux/files/usr/bin/bash
# Start/stop/status the local NetHunter RustDesk desktop and chroot daemon.
set -Eeuo pipefail
HOME_TERMUX="${HOME:-/data/data/com.termux/files/home}"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
ROOTFS="${KIT_NH_ROOTFS:-/data/local/tmp/kali/rootfs}"
KIT="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/kit-nethunter"
XSTARTUP="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-xstartup.sh"
SUPERVISOR="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-chroot-supervisor.sh"
KSU_SU="${KIT_KSU_SU_BIN:-$(command -v su 2>/dev/null || true)}"
[ -x "$KIT" ] || { echo "KIT_NETHUNTER=UNAVAILABLE"; exit 69; }
[ -n "$KSU_SU" ] && [ -x "$KSU_SU" ] || { echo "KSU_SU=UNAVAILABLE"; exit 69; }
[ "$("$KSU_SU" -M -c 'id -u' 2>/dev/null | tail -n 1)" = 0 ] || { echo "KSU_ROOT=FAIL"; exit 77; }

run_guest() {
  local guest_cmd host_cmd
  guest_cmd="$1"
  host_cmd="export HOME='$HOME_TERMUX' PREFIX='$PREFIX' PATH='$PREFIX/bin:/system/bin:/system/xbin' KIT_NH_ROOTFS='$ROOTFS' KIT_NH_PROOT_LIB_DIR='$HOME_TERMUX/.local/lib/kali-proot' KIT_NH_PROOT_TMP='$HOME_TERMUX/.cache/kali-proot'; exec '$PREFIX/bin/bash' '$KIT' start --mode proot -- /bin/bash -lc '$guest_cmd'"
  "$KSU_SU" -M -c "$host_cmd"
}
case "${1:-start}" in
  start)
    "$KSU_SU" -M -c "cp '$XSTARTUP' '$ROOTFS/root/.config/tigervnc/xstartup-rustdesk-server' && chmod 700 '$ROOTFS/root/.config/tigervnc/xstartup-rustdesk-server'"
    run_guest 'if ! vncserver -list 2>&1 | grep -Eq "^[[:space:]]*1[[:space:]]"; then vncserver :1 -localhost yes -SecurityTypes None -geometry 1280x720 -depth 24 -xstartup /root/.config/tigervnc/xstartup-rustdesk-server; fi; sleep 2; vncserver -list'
    "$SUPERVISOR" start
    ;;
  status)
    "$SUPERVISOR" status
    run_guest 'vncserver -list 2>&1'
    ;;
  stop)
    "$SUPERVISOR" stop
    run_guest 'vncserver -kill :1 2>&1 || true'
    ;;
  *)
    echo "usage: $0 {start|status|stop}"
    exit 64
    ;;
esac
