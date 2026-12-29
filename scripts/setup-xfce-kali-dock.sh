#!/bin/bash
# Install launchers inside the Kali XFCE guest.
# The Kali Terminal opens a shell in the CURRENT guest; it must not nest PRoot.
set -Eeuo pipefail

LOCAL_APPS="$HOME/.local/share/applications"
REPO_DESKTOP="${KIT_NH_GUEST_DESKTOP:-}"

if [ -z "$REPO_DESKTOP" ]; then
  for candidate in \
    /android/data/data/com.termux/files/home/kit4initA145g/desktop \
    /android/data/user/0/com.termux/files/home/kit4initA145g/desktop \
    "$HOME/kit4initA145g/desktop"; do
    if [ -r "$candidate/kali-terminal.desktop" ] && [ -r "$candidate/android-root-terminal.desktop" ]; then
      REPO_DESKTOP="$candidate"
      break
    fi
  done
fi

if [ -z "$REPO_DESKTOP" ] || [ ! -r "$REPO_DESKTOP/kali-terminal.desktop" ] || [ ! -r "$REPO_DESKTOP/android-root-terminal.desktop" ]; then
  printf 'ERROR: cannot locate both launcher files.\n' >&2
  printf 'Set KIT_NH_GUEST_DESKTOP to the guest-visible desktop directory.\n' >&2
  exit 69
fi

command -v xfce4-terminal >/dev/null 2>&1 || {
  echo "ERROR: xfce4-terminal is not installed in this Kali guest." >&2
  exit 69
}
mkdir -p "$LOCAL_APPS"
install -m 0644 "$REPO_DESKTOP/kali-terminal.desktop" "$LOCAL_APPS/kali-terminal.desktop"
install -m 0644 "$REPO_DESKTOP/android-root-terminal.desktop" "$LOCAL_APPS/android-root-terminal.desktop"

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "$LOCAL_APPS/kali-terminal.desktop"
  desktop-file-validate "$LOCAL_APPS/android-root-terminal.desktop"
else
  echo "NOTE: desktop-file-validate unavailable; basic launcher checks completed."
fi

if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$LOCAL_APPS"
fi

echo "Installed:"
echo "  $LOCAL_APPS/kali-terminal.desktop"
echo "  $LOCAL_APPS/android-root-terminal.desktop"
echo
echo "Kali Terminal opens /bin/bash --login in this existing Kali guest."
echo "It deliberately does NOT call termux-kali-shell or start nested PRoot."
echo "Android Root Terminal uses the Android-bound DISU path:"
echo "  /android/data/local/tmp/disu/bin/su"
echo
echo "Pin Kali Terminal in XFCE: right-click panel > Panel > Add New Items > Launcher,"
echo "select Kali Terminal, then move it to the leftmost/primary position."
