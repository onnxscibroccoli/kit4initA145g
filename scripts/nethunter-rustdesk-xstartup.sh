#!/bin/sh
# Kali PRoot TigerVNC desktop only. RustDesk daemon and GUI are supervised
# from Termux through KernelSU + chroot so /proc/<pid>/exe remains consistent.
exec >>/root/.vnc/rustdesk-xstartup-server.log 2>&1
set -eu
unset SESSION_MANAGER DBUS_SESSION_BUS_ADDRESS
export DISPLAY=${DISPLAY:-:1}
export XAUTHORITY=/root/.Xauthority
export XDG_RUNTIME_DIR=/tmp/runtime-root-rustdesk
mkdir -p "$XDG_RUNTIME_DIR" /root/Documents
chmod 700 "$XDG_RUNTIME_DIR"
twm &
xterm -geometry 80x24+20+60 &
wait
