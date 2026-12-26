#!/data/data/com.termux/files/usr/bin/bash
# Stop the Kali PRoot desktop session (full XFCE or lean xfwm4) without touching Xvnc,
# RustDesk --server, hbbs/hbbr, or any mount. Session processes are matched by guest
# rootfs (/proc/<pid>/root) so host/Android processes with the same name are never hit.
set -Eeuo pipefail
ROOTFS=/data/local/tmp/kali/rootfs
KSU_SU="${KSU_SU:-su}"
SESSION_RE='^(xfce4-session|startxfce4|xfwm4|xfce4-panel|xfdesktop|xfdesktop4|Thunar|xfsettingsd|xfconfd|dbus-run-sessio|dbus-run-session|dbus-daemon|dbus-launch|twm|xterm|xfce4-power-man|xfce4-power-manager|xfce4-notifyd|xfce4-screensaver|light-locker|polkit-mate-aut|polkitd|gvfsd|gvfsd-fuse|tumblerd|at-spi-bus-laun|at-spi2-registr|nm-applet|blueman-applet|xfce4-terminal)$'

list_session() {
  local pid comm root
  "$KSU_SU" -M -c "ps -A -o pid=,comm=" | while read -r pid comm; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    [[ "$comm" =~ $SESSION_RE ]] || continue
    root="$("$KSU_SU" -M -c "readlink /proc/$pid/root" 2>/dev/null || true)"
    # PRoot guests usually show root=/ ; accept those only when the exe lives in the Kali rootfs.
    if [ "$root" = "$ROOTFS" ]; then
      echo "$pid"
    elif "$KSU_SU" -M -c "tr '\\0' ' ' < /proc/$pid/cmdline" 2>/dev/null | grep -Fq "$ROOTFS"; then
      echo "$pid"
    elif "$KSU_SU" -M -c "readlink /proc/$pid/exe" 2>/dev/null | grep -Eq "^$ROOTFS/|proot"; then
      echo "$pid"
    fi
  done
}

pids="$(list_session | tr '\n' ' ')"
if [ -n "${pids// /}" ]; then
  "$KSU_SU" -M -c "kill -TERM $pids 2>/dev/null || true"
  sleep 1
  left="$(list_session | tr '\n' ' ')"
  [ -z "${left// /}" ] || "$KSU_SU" -M -c "kill -KILL $left 2>/dev/null || true"
  sleep 0.5
  left="$(list_session | tr '\n' ' ')"
  if [ -n "${left// /}" ]; then
    echo "RUSTDESK_XFCE_CLEANUP=REMAINING pids=$left"
    exit 1
  fi
  echo "RUSTDESK_XFCE_CLEANUP=KILLED pids=$pids"
else
  echo "RUSTDESK_XFCE_CLEANUP=NONE"
fi
# Session bus address file is stale once the session is gone.
"$KSU_SU" -M -c "rm -f '$ROOTFS/tmp/runtime-root-rustdesk/dbus-session-address'" || true
