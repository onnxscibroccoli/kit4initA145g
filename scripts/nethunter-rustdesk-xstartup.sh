#!/bin/sh
# Kali PRoot TigerVNC desktop for RustDesk capture. RustDesk daemon/GUI remain separately
# supervised through KernelSU + chroot; do not launch rustdesk --server here.
#
# Desktop profile (reversible), resolved in this order:
#   1. $ROOTFS/root/.config/kali-desktop-profile  (lean | minimal | full)
#   2. legacy $ROOTFS/root/.config/rustdesk-low-mem marker -> lean
#   3. default: lean
# lean/minimal: one dbus-run-session + solid root + single xfwm4 --compositor=off.
# full: previous startxfce4 behaviour (rollback path).
exec >>/root/.vnc/rustdesk-xstartup-server.log 2>&1
set -eu
unset SESSION_MANAGER DBUS_SESSION_BUS_ADDRESS
export DISPLAY="${DISPLAY:-:1}"
export XAUTHORITY="${XAUTHORITY:-/root/.Xauthority}"
export XDG_RUNTIME_DIR=/tmp/runtime-root-rustdesk
export XDG_SESSION_TYPE=x11
export XDG_DATA_DIRS="/usr/local/share:/usr/share"
export GDK_BACKEND=x11
export GTK_THEME=Adwaita
export GTK_ICON_THEME=Adwaita
export GDK_PIXBUF_MODULE_FILE=/usr/lib/aarch64-linux-gnu/gdk-pixbuf-2.0/2.10.0/loaders.cache

PROFILE="$(tr -dc 'a-z' < /root/.config/kali-desktop-profile 2>/dev/null || true)"
if [ -z "$PROFILE" ] && [ -f /root/.config/rustdesk-low-mem ]; then PROFILE=lean; fi
[ -n "$PROFILE" ] || PROFILE=lean
case "$PROFILE" in lean|minimal|full) ;; *) echo "KALI_DESKTOP_PROFILE=INVALID value=$PROFILE using=lean"; PROFILE=lean ;; esac
export KALI_DESKTOP_PROFILE="$PROFILE"

mkdir -p "$XDG_RUNTIME_DIR" /root/Documents /root/.config/xfce4 /root/.config/gtk-3.0 /root/.config/autostart
chmod 700 "$XDG_RUNTIME_DIR"
[ -d /tmp/.X11-unix ] && chmod 1777 /tmp/.X11-unix 2>/dev/null || true

# xdg-user-dirs: keep user-dirs.dirs and the directories it names (RustDesk resolves Documents via xdg-user-dir).
if command -v xdg-user-dirs-update >/dev/null 2>&1; then
  HOME=/root xdg-user-dirs-update >/dev/null 2>&1 || true
fi
if [ -s /root/.config/user-dirs.dirs ]; then
  sed -n 's/^XDG_[A-Z_]*_DIR="\(.*\)"$/\1/p' /root/.config/user-dirs.dirs | while IFS= read -r d; do
    d="$(printf '%s' "$d" | sed "s|^\$HOME|/root|; s|^~|/root|")"
    case "$d" in /root/*) mkdir -p "$d" ;; esac
  done
  echo "XDG_USER_DIRS=PRESENT"
else
  echo "XDG_USER_DIRS=ABSENT_USING_DOCUMENTS_FALLBACK"
fi

# Refresh GTK image and MIME caches before GTK starts; stale SVG loader metadata previously aborted XFCE.
if [ -x /usr/lib/aarch64-linux-gnu/gdk-pixbuf-2.0/gdk-pixbuf-query-loaders ]; then
  /usr/lib/aarch64-linux-gnu/gdk-pixbuf-2.0/gdk-pixbuf-query-loaders --update-cache || true
fi
if [ -x /usr/bin/update-mime-database ] && [ ! -s /usr/share/mime/mime.cache ]; then
  /usr/bin/update-mime-database /usr/share/mime || true
fi
if [ "$PROFILE" = full ] && [ -x /usr/bin/gtk-update-icon-cache ]; then
  for theme in Adwaita Tango hicolor; do
    [ ! -f "/usr/share/icons/$theme/index.theme" ] || /usr/bin/gtk-update-icon-cache -f "/usr/share/icons/$theme" || true
  done
fi
cat > /root/.config/gtk-3.0/settings.ini <<'EOFGTK'
[Settings]
gtk-theme-name=Adwaita
gtk-icon-theme-name=Adwaita
gtk-font-name=Sans 10
gtk-application-prefer-dark-theme=0
EOFGTK

# Disable optional autostarts in every profile (idempotent, tiny files).
for app in geoclue-demo-agent pkcs11-register polkit-mate-authentication-agent-1 \
           xfce4-power-manager xfce4-power-manager-plugin xfce4-screensaver light-locker \
           nm-applet blueman polkit-gnome-authentication-agent-1 at-spi-dbus-bus \
           pulseaudio gnome-keyring-pkcs11 gnome-keyring-secrets gnome-keyring-ssh \
           xfce4-notifyd tumbler thunar-volman xfce4-clipman-plugin-autostart; do
  cat > "/root/.config/autostart/$app.desktop" <<'EOFHIDE'
[Desktop Entry]
Type=Application
Name=Disabled in the root-only PRoot desktop
Hidden=true
EOFHIDE
done

echo "XFCE_XSTARTUP=BEGIN display=$DISPLAY pixbuf_cache=$GDK_PIXBUF_MODULE_FILE profile=$PROFILE"

if [ "$PROFILE" = full ]; then
  export XDG_CURRENT_DESKTOP=XFCE
  export XDG_SESSION_DESKTOP=xfce
  PANEL_XML=/root/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml
  if [ -f "$PANEL_XML" ] && ! grep -q 'property name="plugin-6"' "$PANEL_XML"; then
    sed -i '/<value type="int" value="6"\/>/d' "$PANEL_XML"
  fi
  if dbus-run-session -- /bin/sh -c '
    same_display_running() {
      name="$1"
      host_uid="$(ps -p "$$" -o uid= 2>/dev/null | tr -d " ")"
      [ -n "$host_uid" ] || return 1
      for pid in $(pgrep -f "^$name([[:space:]]|$)" 2>/dev/null || true); do
        pid_uid="$(ps -p "$pid" -o uid= 2>/dev/null | tr -d " ")"
        [ "$pid_uid" = "$host_uid" ] || continue
        if tr "\000" "\n" < "/proc/$pid/environ" 2>/dev/null | grep -Fxq "DISPLAY=$DISPLAY"; then
          return 0
        fi
      done
      return 1
    }
    start_once() {
      name="$1"
      shift
      # Process-name-only checks are global to Android shared /proc and
      # incorrectly let a different display (or rootful desktop) satisfy this
      # session. Scope every optional component to this UID and DISPLAY.
      if same_display_running "$name"; then return 0; fi
      "$@" &
    }
    startxfce4 &
    XFCE_PID=$!
    sleep 2
    start_once xfwm4 xfwm4 --replace
    start_once xfsettingsd xfsettingsd
    start_once xfce4-panel xfce4-panel
    start_once xfdesktop xfdesktop
    start_once Thunar Thunar --daemon
    sleep 4
    xfconf-query -c xsettings -p /Net/IconThemeName -s Adwaita --create -t string || true
    xfconf-query -c xsettings -p /Net/ThemeName -s Adwaita --create -t string || true
    xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitorVNC-0/workspace0/image-path -s /usr/share/backgrounds/xfce/xfce-blue.jpg --create -t string || true
    xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitorVNC-0/workspace0/image-style -s 5 --create -t int || true
    echo "XFCE_PROFILE=FULL"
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
  exit "$rc"
fi

# ---- lean / minimal -------------------------------------------------------
export XDG_CURRENT_DESKTOP=XFCE
export XDG_SESSION_DESKTOP=xfce
# No compositing anywhere: direct root-window reads stay tear-free for XGetImage/XCB capture.
if dbus-run-session -- /bin/sh -c '
  printf "%s\n" "$DBUS_SESSION_BUS_ADDRESS" > "$XDG_RUNTIME_DIR/dbus-session-address" 2>/dev/null || true
  chmod 600 "$XDG_RUNTIME_DIR/dbus-session-address" 2>/dev/null || true
  # Solid, non-black root so a capture is never an all-zero frame and never depends on xfdesktop.
  if command -v xsetroot >/dev/null 2>&1; then
    xsetroot -solid "#2e4a62" || true
  fi
  # Exactly one window manager. Replace any stale WM on this display.
  if command -v xfwm4 >/dev/null 2>&1; then
    xfwm4 --replace --compositor=off &
    WM=xfwm4
  elif command -v twm >/dev/null 2>&1; then
    twm &
    WM=twm
  else
    echo "LEAN_WM=NONE_AVAILABLE"
    exit 1
  fi
  WM_PID=$!
  sleep 1
  if ! kill -0 "$WM_PID" 2>/dev/null; then
    echo "LEAN_WM=EXITED_EARLY wm=$WM"
    exit 1
  fi
  echo "XFCE_PROFILE=LOW_MEMORY"
  echo "KALI_DESKTOP_PROFILE=$KALI_DESKTOP_PROFILE WM=$WM compositor=off"
  echo "XFCE_XSTARTUP=SESSION_PID:$WM_PID"
  wait "$WM_PID"
'; then
  rc=0
else
  rc=$?
  echo "LEAN_SESSION_FAILED rc=$rc; falling back to TWM + xterm"
  command -v xsetroot >/dev/null 2>&1 && xsetroot -solid "#2e4a62" || true
  twm &
  xterm -geometry 80x24+20+60 &
  wait
fi
echo "XFCE_XSTARTUP=EXIT rc=$rc"
