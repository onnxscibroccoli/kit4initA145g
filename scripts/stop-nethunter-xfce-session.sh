#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
ROOTFS=/data/local/tmp/kali/rootfs
KSU_SU="${KSU_SU:-su}"
ps_out="$("$KSU_SU" -M -c "chroot $ROOTFS /usr/bin/ps -A -o pid=,comm=")"
pids="$(printf '%s\n' "$ps_out" | awk '$2 ~ /^(xfce4-session|xfwm4|xfce4-panel|xfdesktop|xfdesktop4|Thunar|xfsettingsd|xfconfd|dbus-run-sessio)$/ {printf "%s ", $1}')"
if [ -n "$pids" ]; then
  "$KSU_SU" -M -c "kill -TERM $pids 2>/dev/null || true"
  sleep 1
  "$KSU_SU" -M -c "kill -KILL $pids 2>/dev/null || true"
  echo "RUSTDESK_XFCE_CLEANUP=KILLED pids=$pids"
else
  echo "RUSTDESK_XFCE_CLEANUP=NONE"
fi
