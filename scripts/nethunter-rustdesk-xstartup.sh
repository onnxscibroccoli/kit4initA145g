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
export GTK_ICON_THEME=Adwaita
export GDK_PIXBUF_MODULE_FILE=/usr/lib/aarch64-linux-gnu/gdk-pixbuf-2.0/2.10.0/loaders.cache
mkdir -p "$XDG_RUNTIME_DIR" /root/Documents /root/.config/xfce4 /root/.config/gtk-3.0 /root/.config/autostart
chmod 700 "$XDG_RUNTIME_DIR"
# Refresh GTK image and MIME caches before GTK starts; stale SVG loader metadata previously aborted XFCE.
if [ -x /usr/lib/aarch64-linux-gnu/gdk-pixbuf-2.0/gdk-pixbuf-query-loaders ]; then
  /usr/lib/aarch64-linux-gnu/gdk-pixbuf-2.0/gdk-pixbuf-query-loaders --update-cache || true
fi
if [ -x /usr/bin/update-mime-database ] && [ ! -s /usr/share/mime/mime.cache ]; then
  /usr/bin/update-mime-database /usr/share/mime || true
fi
if [ -x /usr/bin/gtk-update-icon-cache ]; then
  for theme in Adwaita Tango hicolor; do
    [ ! -f "/usr/share/icons/$theme/index.theme" ] || /usr/bin/gtk-update-icon-cache -f "/usr/share/icons/$theme" || true
  done
fi
cat > /root/.config/gtk-3.0/settings.ini <<'EOF'
[Settings]
gtk-theme-name=Adwaita
gtk-icon-theme-name=Adwaita
gtk-font-name=Sans 10
gtk-application-prefer-dark-theme=0
EOF
PANEL_XML=/root/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml
if [ -f "$PANEL_XML" ] && ! grep -q 'property name="plugin-6"' "$PANEL_XML"; then
  sed -i '/<value type="int" value="6"\/>/d' "$PANEL_XML"
fi
for app in geoclue-demo-agent pkcs11-register polkit-mate-authentication-agent-1; do
  cat > "/root/.config/autostart/$app.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Disabled in the root-only PRoot desktop
Hidden=true
EOF
done
echo "XFCE_XSTARTUP=BEGIN display=$DISPLAY pixbuf_cache=$GDK_PIXBUF_MODULE_FILE"
if dbus-run-session -- /bin/sh -c '
  start_once() {
    name="$1"
    shift
    if ps -A -o comm= 2>/dev/null | grep -Fxq "$name"; then
      return 0
    fi
    "$@" &
  }
  if [ "${RUSTDESK_LOW_MEM:-0}" = 1 ] || [ -f /root/.config/rustdesk-low-mem ]; then
    # Bare window manager only. startxfce4 remains the default profile.
    xfwm4 --replace &
    XFCE_PID=$!
    echo "XFCE_PROFILE=LOW_MEMORY"
  else
  startxfce4 &
  XFCE_PID=$!
  sleep 2
  # The saved rootfs session is empty; start a core client only if it is not already running.
  start_once xfwm4 xfwm4 --replace
  start_once xfsettingsd xfsettingsd
  start_once xfce4-panel xfce4-panel
  start_once xfdesktop xfdesktop
  start_once Thunar Thunar --daemon
  fi
  sleep 4
  xfconf-query -c xsettings -p /Net/IconThemeName -s Adwaita --create -t string || true
  xfconf-query -c xsettings -p /Net/ThemeName -s Adwaita --create -t string || true
  xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitorVNC-0/workspace0/image-path -s /usr/share/backgrounds/xfce/xfce-blue.jpg --create -t string || true
  xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitorVNC-0/workspace0/image-style -s 5 --create -t int || true
  echo "XFCE_COMPONENTS=STARTED"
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