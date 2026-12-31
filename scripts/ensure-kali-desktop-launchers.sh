#!/bin/sh
# Reconcile post-VNC Xauthority, Firefox profile access, and XFCE launchers.
# Runs as UID 0 inside the Kali chroot after DISPLAY=:1 is ready.
set -eu
umask 022
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
ROOT=${KALI_LAUNCHER_ROOT:-}
p() { printf '%s%s' "$ROOT" "$1"; }
need() { [ -e "$(p "$1")" ] || { echo "KALI_LAUNCHER=FAIL missing=$1" >&2; exit 1; }; }
need /root/.Xauthority
need /usr/local/bin/firefox-kali
need /root/Desktop/Firefox-ESR.desktop
need /usr/bin/xfce4-terminal

BROWSER_HOME=$(p /tmp/kali-firefox-home)
PROFILE=$(p /tmp/kali-firefox-home/profile)
RUNTIME=$(p /tmp/runtime-kali-firefox)
XAUTH=$(p /tmp/kali-firefox-home/.Xauthority)

mkdir -p "$BROWSER_HOME" "$PROFILE" "$RUNTIME"
if [ "${KALI_LAUNCHER_TEST:-0}" != 1 ]; then
  # PRoot created these paths as Android app UID 10347. Firefox is launched
  # by chroot runuser as Kali UID 100000; reconcile ownership every boot.
  chown -R 100000:100000 "$BROWSER_HOME" "$RUNTIME"
fi
chmod 700 "$BROWSER_HOME" "$PROFILE" "$RUNTIME"
install -m 600 "$(p /root/.Xauthority)" "$XAUTH"
if [ "${KALI_LAUNCHER_TEST:-0}" != 1 ]; then chown 100000:100000 "$XAUTH"; fi

# Firefox's env-only sandbox switches are not honored by this ESR build.
# The content process then crashes while initializing fonts inside PRoot.
# Append only missing prefs; preserve all existing profile settings/bookmarks.
USER_JS="$PROFILE/user.js"
: >> "$USER_JS"
for pref in \
  'user_pref("network.manage-offline-status", false);' \
  'user_pref("network.online", true);' \
  'user_pref("network.proxy.type", 0);' \
  'user_pref("network.trr.mode", 5);' \
  'user_pref("security.sandbox.content.level", 0);' \
  'user_pref("security.sandbox.rdd.level", 0);' \
  'user_pref("security.sandbox.socket.process.level", 0);' \
  'user_pref("toolkit.startup.recent_crashes", 0);' \
  'user_pref("gfx.webrender.enabled", false);' \
  'user_pref("layers.acceleration.disabled", true);'; do
  grep -Fqx "$pref" "$USER_JS" || printf '%s\n' "$pref" >> "$USER_JS"
done
if [ "${KALI_LAUNCHER_TEST:-0}" != 1 ]; then chown 100000:100000 "$USER_JS"; fi
chmod 600 "$USER_JS"

# A previous interrupted startup left .startup-incomplete plus stale add-on,
# startup, and font/render caches. Firefox repeatedly entered crash recovery.
# Archive (never delete) those generated artifacts only when no browser process
# is running; preserve bookmarks, passwords, cookies, preferences and extensions.
needs_recovery=0
for marker in "$PROFILE"/.startup-incomplete*; do
  [ -e "$marker" ] && needs_recovery=1
done
if [ "${KALI_LAUNCHER_TEST:-0}" != 1 ] && pgrep -x firefox-esr >/dev/null 2>&1; then
  needs_recovery=0
fi
if [ "$needs_recovery" = 1 ]; then
  stamp=$(date +%Y%m%d-%H%M%S)
  ARCHIVE="$BROWSER_HOME/recovery-archive-$stamp"
  mkdir -m 700 -p "$ARCHIVE"
  for item in "$PROFILE"/.startup-incomplete* "$PROFILE/minidumps" "$PROFILE/crashes" "$PROFILE/cache2" "$PROFILE/startupCache" "$PROFILE/addonStartup.json.lz4" "$PROFILE/addons.json"; do
    [ -e "$item" ] || continue
    name=${item##*/}
    mv "$item" "$ARCHIVE/$name"
  done
  mkdir -p "$PROFILE/minidumps" "$PROFILE/crashes"
  if [ "${KALI_LAUNCHER_TEST:-0}" != 1 ]; then chown -R 100000:100000 "$ARCHIVE"; fi
  echo "KALI_FIREFOX_STALE_STATE=ARCHIVED path=$ARCHIVE"
fi

# The XFCE session creates a fresh cookie on each VNC start. Verify the
# Kali account can read it and authenticate to the live X server before
# declaring desktop launchers ready.
if [ "${KALI_LAUNCHER_TEST:-0}" != 1 ]; then
  uid=$(awk -F: '$1=="kali" {print $3}' "$(p /etc/passwd)")
  [ "$uid" = 100000 ] || { echo "KALI_LAUNCHER=FAIL unexpected_kali_uid=$uid" >&2; exit 1; }
  /usr/sbin/runuser -u kali -- /bin/sh -c 'test -r "$1" && test -r "$2"' sh /tmp/kali-firefox-home/profile /tmp/kali-firefox-home/.Xauthority
  /usr/sbin/runuser -u kali -- /usr/bin/env DISPLAY=:1 XAUTHORITY=/tmp/kali-firefox-home/.Xauthority /usr/bin/timeout 4 /usr/bin/xdpyinfo >/dev/null
fi

APPS=$(p /root/.local/share/applications)
DESKTOP=$(p /root/Desktop)
mkdir -p "$APPS" "$DESKTOP"
cat > "$APPS/kali-terminal.desktop" <<'DESKTOP'
[Desktop Entry]
Version=1.0
Type=Application
Name=Kali Terminal
GenericName=Kali Shell
Comment=Open a login shell inside the current Kali desktop session
Exec=xfce4-terminal --hold --command="/bin/bash --login"
Icon=utilities-terminal
Terminal=false
Categories=System;TerminalEmulator;
StartupNotify=true
Keywords=kali;terminal;shell;nethunter;proot;
DESKTOP
ANDROID_ROOT_TERMINAL=$(p /usr/local/bin/android-root-terminal)
mkdir -p "$(dirname "$ANDROID_ROOT_TERMINAL")"
cat > "$ANDROID_ROOT_TERMINAL" <<'WRAPPER'
#!/bin/sh
set -eu
DISU_SOCKET=/android/data/local/tmp/disu/su.sock
DISU_CTL=/android/data/local/tmp/disu/bin/disu-ctl
DISU_SU=/android/data/local/tmp/disu/bin/su
SELINUX_STATE=$(/android/system/bin/getenforce 2>/dev/null || echo unknown)
echo "=== Android Root via DISU ==="
if [ ! -S "$DISU_SOCKET" ] || [ ! -x "$DISU_CTL" ]; then
  echo "DISU_BROKER=NOT_READY"
  echo "The broker socket or disu-ctl is unavailable. Run ~/init, then ~/krdnh."
  exit 69
fi
status="$("$DISU_CTL" status 2>&1)" || {
  echo "DISU_BROKER=NOT_READY"
  if [ "$SELINUX_STATE" = "Enforcing" ]; then
    echo "SELinux is Enforcing; the existing init safety gate is blocking the DISU toolbox launch."
    echo "The launcher will not change SELinux or bypass DISU approval."
  else
    echo "The DISU broker is not accepting connections. Run the approved ~/init sequence, then ~/krdnh."
  fi
  echo "$status"
  exit 69
}
case "$status" in *admin_uid=10347*) ;; *)
  echo "DISU_BROKER=UNSAFE_ADMIN_UID"
  echo "$status"
  exit 77
esac
case "$status" in *allow_all_cli=false*) ;; *)
  echo "DISU_BROKER=UNSAFE_POLICY"
  echo "The launcher requires allow_all_cli=false; no policy changes were made."
  echo "$status"
  exit 77
esac
[ -x "$DISU_SU" ] || { echo "DISU su shim is missing: $DISU_SU" >&2; exit 69; }
echo "DISU_BROKER=READY admin_uid=10347 allow_all_cli=false"
exec "$DISU_SU" -u 0 -g 0 -c /system/bin/sh
WRAPPER
chmod 0755 "$ANDROID_ROOT_TERMINAL"

cat > "$APPS/android-root-terminal.desktop" <<'DESKTOP'
[Desktop Entry]
Version=1.0
Type=Application
Name=Android Root Terminal
GenericName=Android Host Root Shell
Comment=Open an Android host-root shell through the default-deny DISU broker
TryExec=/usr/local/bin/android-root-terminal
Exec=xfce4-terminal --hold --command=/usr/local/bin/android-root-terminal
Icon=utilities-terminal
Terminal=false
Categories=System;TerminalEmulator;
StartupNotify=true
Keywords=android;root;su;disu;broker;
DESKTOP
install -m 0644 "$DESKTOP/Firefox-ESR.desktop" "$APPS/firefox-esr.desktop"
for name in kali-terminal android-root-terminal; do
  install -m 0644 "$APPS/$name.desktop" "$DESKTOP/$name.desktop"
done
chmod 0755 "$DESKTOP/Firefox-ESR.desktop"
if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "$APPS/kali-terminal.desktop"
  desktop-file-validate "$APPS/android-root-terminal.desktop"
  desktop-file-validate "$DESKTOP/Firefox-ESR.desktop"
fi
if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database "$APPS"; fi
printf '%s\n' 'KALI_FIREFOX_XAUTH=READY' 'KALI_FIREFOX_PROFILE_ACCESS=READY' 'KALI_TERMINAL_LAUNCHER=INSTALLED' 'ANDROID_ROOT_TERMINAL_LAUNCHER=INSTALLED' 'FIREFOX_DESKTOP_LAUNCHER=READY' 'KALI_DESKTOP_LAUNCHERS=READY'
