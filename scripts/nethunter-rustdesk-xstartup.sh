#!/bin/sh
# Kali PRoot TigerVNC XFCE desktop. RustDesk daemon/GUI remain separately
# supervised through KernelSU + chroot; do not launch rustdesk --server here.
exec >>/root/.vnc/rustdesk-xstartup-server.log 2>&1
set -eu
unset SESSION_MANAGER DBUS_SESSION_BUS_ADDRESS
export DISPLAY="${DISPLAY:-:1}"
export XAUTHORITY=/root/.Xauthority
export XDG_RUNTIME_DIR=/tmp/runtime-root-rustdesk
export XDG_CURRENT_DESKTOP=XFCE
export XDG_SESSION_DESKTOP=xfce
export XDG_SESSION_TYPE=x11
export XDG_DATA_DIRS="/usr/local/share:/usr/share"
export GDK_BACKEND=x11
export GTK_THEME=Adwaita
mkdir -p "$XDG_RUNTIME_DIR" /root/Documents /root/.config/xfce4
chmod 700 "$XDG_RUNTIME_DIR"
echo "XFCE_XSTARTUP=BEGIN display=$DISPLAY"
if dbus-run-session -- /bin/sh -c '
  startxfce4 &
  XFCE_PID=$!
  sleep 6
  xfconf-query -c xsettings -p /Net/IconThemeName -s Adwaita --create -t string || true
  xfconf-query -c xsettings -p /Net/ThemeName -s Adwaita --create -t string || true
  xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitorVNC-0/workspace0/image-path -s /usr/share/backgrounds/xfce/xfce-blue.jpg --create -t string || true
  xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitorVNC-0/workspace0/image-style -s 5 --create -t int || true
  echo "XFCE_XSTARTUP=SESSION_PID:$XFCE_PID"
  wait "$XFCE_PID"
'; then
  rc=0
else
  rc=$?
  echo "XFCE_SESSION_FAILED rc=$rc; falling back to TWM + xterm"
  twm &
  xterm -geometry 80x24+20+60 &
  wait
fi
echo "XFCE_XSTARTUP=EXIT rc=$rc"