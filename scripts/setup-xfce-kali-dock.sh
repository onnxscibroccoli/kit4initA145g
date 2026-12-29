#!/bin/bash
# Setup XFCE desktop launchers and attempt to pin Kali Terminal as primary dock item.
# Run this inside the Kali XFCE session (PRoot or chroot).
set -euo pipefail

REPO_DESKTOP="${KIT_NH_HOME:-$HOME}/kit4initA145g/desktop"
LOCAL_APPS="$HOME/.local/share/applications"
PANEL_CONFIG="$HOME/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"

echo "Installing desktop entries..."
mkdir -p "$LOCAL_APPS"
cp -v "$REPO_DESKTOP/kali-terminal.desktop" "$LOCAL_APPS/"
cp -v "$REPO_DESKTOP/android-root-terminal.desktop" "$LOCAL_APPS/"
update-desktop-database "$LOCAL_APPS" 2>/dev/null || true

echo "Desktop files installed to $LOCAL_APPS"
echo ""
echo "To pin Kali Terminal as the primary / first dock item in XFCE:"
echo "1. Right-click the panel/dock > Panel > Add New Items... > Launcher"
echo "2. Add the 'Kali Terminal' application and move it to the leftmost position."
echo "3. Or manually edit the panel XML / use xfconf-query to set the launcher list."
echo ""
echo "Example xfconf (may need adjustment for your panel ID):"
echo "  xfconf-query -c xfce4-panel -p /plugins/plugin-XX/items -n -t string -s 'kali-terminal.desktop'"
echo ""
echo "After setup, the Kali Terminal should launch the Termux/PRoot Kali shell (not Android sh/bash)."
echo "Android Root Terminal launches a real UID 0 shell via the DISU su broker."
