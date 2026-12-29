#!/usr/bin/env bash
# setup-xfce-kali-launchers.sh - install the Kali Terminal and Android Root
# Terminal launchers into the Kali rootfs and pin Kali Terminal first in the
# XFCE panel launcher. Idempotent; backs up every file before changing it.
#
# Run from Termux (writes into the rootfs) or from inside the Kali desktop.
#
# Usage:
#   setup-xfce-kali-launchers.sh [--dry-run] [--rootfs PATH] [--termux-shortcuts]
#
# The XFCE panel and desktop icons only exist in the "full" desktop profile
# (/root/.config/kali-desktop-profile). The default "lean" profile runs only
# xfwm4, with no xfce4-panel or xfdesktop
# (scripts/nethunter-rustdesk-xstartup.sh lines 5-10, 84, 130-161).
set -Eeuo pipefail

DRY_RUN=0
TERMUX_SHORTCUTS=0
ROOTFS_ARG=""

usage() {
  sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --rootfs) [ "$#" -ge 2 ] || { echo "setup-xfce-kali-launchers: --rootfs needs a path" >&2; exit 64; }; ROOTFS_ARG="$2"; shift 2 ;;
    --termux-shortcuts) TERMUX_SHORTCUTS=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "setup-xfce-kali-launchers: unknown option: $1" >&2; exit 64 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
KIT_HOME="$(cd "$SCRIPT_DIR/.." && pwd -P)"
SRC_APPS="$KIT_HOME/desktop/applications"
SRC_BIN="$KIT_HOME/desktop/bin"
PANEL_TOOL="$SCRIPT_DIR/kali-launchers-panel.py"

say() { printf 'setup-xfce-kali-launchers: %s\n' "$*"; }
die() { printf 'setup-xfce-kali-launchers: STOP: %s\n' "$*" >&2; exit "${2:-1}"; }
run() {
  if [ "$DRY_RUN" -eq 1 ]; then printf 'DRY_RUN:'; printf ' %q' "$@"; printf '\n'; else "$@"; fi
}

# Where is the Kali rootfs?
if [ -n "$ROOTFS_ARG" ]; then
  ROOTFS="$ROOTFS_ARG"
elif [ -d /android/system ] && [ -d /root ] && [ ! -d /data/data/com.termux/files/usr ]; then
  ROOTFS=/            # running inside the Kali PRoot guest
else
  ROOTFS="${KIT_NH_ROOTFS:-/data/local/tmp/kali/rootfs}"
fi
case "$ROOTFS" in ""|/system|/vendor|/data|/dev|/proc|/sys) die "refusing unsafe rootfs path: $ROOTFS" 64 ;; esac
[ -d "$ROOTFS" ] || die "Kali rootfs not found: $ROOTFS" 69
ROOTFS="$(cd "$ROOTFS" && pwd -P)"
GHOME="$ROOTFS/root"
[ "$ROOTFS" = / ] && GHOME=/root

for f in "$SRC_APPS/kali-terminal.desktop" "$SRC_APPS/android-root-terminal.desktop" \
         "$SRC_BIN/kali-terminal-launch" "$SRC_BIN/android-root-terminal" "$PANEL_TOOL"; do
  [ -f "$f" ] || die "missing source file: $f" 69
done
[ -d "$GHOME" ] || die "Kali /root not found at $GHOME" 69
if [ ! -w "$GHOME" ]; then
  die "$GHOME is not writable by this user. Unprivileged Termux can be denied access to the rootfs by SELinux (docs/ANDROID-RUSTDESK-FOLLOWUP-20261226.md line 128). Re-run from inside the Kali desktop, or through the verified KernelSU path: su -M -c 'bash $0'" 77
fi
command -v python3 >/dev/null 2>&1 || die "python3 is required to edit the XFCE panel configuration" 69

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$GHOME/.local/state/kali-launchers-backup/$STAMP"
CHANGED=0

backup_once() {
  local target="$1" rel
  [ -e "$target" ] || return 0
  rel="${target#"$GHOME"/}"
  run mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
  run cp -a "$target" "$BACKUP_DIR/$rel"
  if [ "$DRY_RUN" -eq 1 ]; then say "would back up: $target"; else say "backup: $target -> $BACKUP_DIR/$rel"; fi
}

install_file() {
  local src="$1" dest="$2" mode="$3"
  if [ -f "$dest" ] && cmp -s "$src" "$dest" && [ "$(stat -c '%a' "$dest")" = "${mode#0}" ]; then
    say "unchanged: $dest"
    return 0
  fi
  backup_once "$dest"
  run mkdir -p "$(dirname "$dest")"
  run install -m "$mode" "$src" "$dest"
  CHANGED=1
  if [ "$DRY_RUN" -eq 1 ]; then say "would install: $dest"; else say "installed: $dest"; fi
}

say "rootfs=$ROOTFS guest_home=$GHOME dry_run=$DRY_RUN"

# 1. Helper scripts and application entries inside the Kali rootfs.
install_file "$SRC_BIN/kali-terminal-launch" "$GHOME/.local/bin/kali-terminal-launch" 0755
install_file "$SRC_BIN/android-root-terminal" "$GHOME/.local/bin/android-root-terminal" 0755
install_file "$SRC_APPS/kali-terminal.desktop" "$GHOME/.local/share/applications/kali-terminal.desktop" 0644
install_file "$SRC_APPS/android-root-terminal.desktop" "$GHOME/.local/share/applications/android-root-terminal.desktop" 0644

# Desktop icons (only shown when xfdesktop runs: full profile).
install_file "$SRC_APPS/kali-terminal.desktop" "$GHOME/Desktop/Kali-Terminal.desktop" 0755
install_file "$SRC_APPS/android-root-terminal.desktop" "$GHOME/Desktop/Android-Root-Terminal.desktop" 0755

# 2. Preferred terminal helper for XFCE.
HELPER_SRC="$(mktemp)"
trap 'rm -f "$HELPER_SRC"' EXIT
cat > "$HELPER_SRC" <<'EOF'
[Desktop Entry]
Version=1.0
Type=X-XFCE-Helper
Name=Kali Terminal
Icon=utilities-terminal
X-XFCE-Category=TerminalEmulator
X-XFCE-Commands=/root/.local/bin/kali-terminal-launch
X-XFCE-CommandsWithParameter=/root/.local/bin/kali-terminal-launch -- %s
EOF
install_file "$HELPER_SRC" "$GHOME/.local/share/xfce4/helpers/kali-terminal.desktop" 0644

HELPERS_RC="$GHOME/.config/xfce4/helpers.rc"
if [ -f "$HELPERS_RC" ] && grep -Fxq 'TerminalEmulator=kali-terminal' "$HELPERS_RC"; then
  say "unchanged: $HELPERS_RC (TerminalEmulator=kali-terminal)"
else
  backup_once "$HELPERS_RC"
  run mkdir -p "$(dirname "$HELPERS_RC")"
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "DRY_RUN: set TerminalEmulator=kali-terminal in $HELPERS_RC"
  elif [ -f "$HELPERS_RC" ] && grep -q '^TerminalEmulator=' "$HELPERS_RC"; then
    sed -i 's/^TerminalEmulator=.*/TerminalEmulator=kali-terminal/' "$HELPERS_RC"
  else
    printf 'TerminalEmulator=kali-terminal\n' >> "$HELPERS_RC"
  fi
  CHANGED=1
  if [ "$DRY_RUN" -eq 1 ]; then say "would update: $HELPERS_RC (TerminalEmulator=kali-terminal)"; else say "updated: $HELPERS_RC (TerminalEmulator=kali-terminal)"; fi
fi

# 3. Panel: Kali Terminal first, Android Root Terminal second.
PANEL_XML="$GHOME/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"
PLAN="$(python3 "$PANEL_TOOL" "$PANEL_XML" "$GHOME" plan)" || die "cannot read panel configuration $PANEL_XML" 65
printf '%s\n' "$PLAN" | sed 's/^/setup-xfce-kali-launchers: /'
if grep -Fxq 'PANEL_CHANGED=skipped' <<<"$PLAN"; then
  say "panel NOT changed (no panel configuration yet)"
elif grep -Fxq 'PANEL_CHANGED=yes' <<<"$PLAN"; then
  backup_once "$PANEL_XML"
  if [ -d "$GHOME/.config/xfce4/panel" ]; then
    run mkdir -p "$BACKUP_DIR/.config/xfce4"
    run cp -a "$GHOME/.config/xfce4/panel" "$BACKUP_DIR/.config/xfce4/panel"
    say "backup: $GHOME/.config/xfce4/panel -> $BACKUP_DIR/.config/xfce4/panel"
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "DRY_RUN: python3 $PANEL_TOOL $PANEL_XML $GHOME apply"
  else
    python3 "$PANEL_TOOL" "$PANEL_XML" "$GHOME" apply >/dev/null || die "panel update failed" 1
    say "panel updated: Kali Terminal is the first launcher item"
  fi
  CHANGED=1
else
  say "unchanged: panel launcher already pinned"
fi

# 4. Optional Termux:Widget shortcuts.
if [ "$TERMUX_SHORTCUTS" -eq 1 ]; then
  TERMUX_HOME="${TERMUX_HOME_OVERRIDE:-/data/data/com.termux/files/home}"
  [ -d "$TERMUX_HOME" ] || die "Termux home not found: $TERMUX_HOME" 69
  for name in kali-shell android-root-terminal; do
    src="$KIT_HOME/desktop/termux-shortcuts/$name"
    dest="$TERMUX_HOME/.shortcuts/$name"
    [ -f "$src" ] || die "missing $src" 69
    if [ -f "$dest" ] && cmp -s "$src" "$dest"; then
      say "unchanged: $dest"
    else
      if [ -e "$dest" ]; then run mkdir -p "$BACKUP_DIR/termux-shortcuts"; run cp -a "$dest" "$BACKUP_DIR/termux-shortcuts/$name"; fi
      run mkdir -p "$TERMUX_HOME/.shortcuts"
      run install -m 0700 "$src" "$dest"
      CHANGED=1
      say "installed: $dest"
    fi
  done
fi

PROFILE="$( { tr -dc '[:lower:]' < "$GHOME/.config/kali-desktop-profile"; } 2>/dev/null || true)"
[ -n "$PROFILE" ] || PROFILE=lean
say "desktop profile=$PROFILE"
if [ "$PROFILE" != full ]; then
  say "NOTE: the panel and desktop icons only appear in the 'full' profile. To switch: echo full > $GHOME/.config/kali-desktop-profile and restart the desktop."
fi
if [ "$DRY_RUN" -eq 1 ]; then
  say "DRY RUN complete; nothing was changed"
elif [ "$CHANGED" -eq 1 ]; then
  say "done; backups (if any) are in $BACKUP_DIR. Restart the desktop (full profile) or run 'xfce4-panel -r' to reload the panel."
else
  say "done; everything was already in place"
fi
