#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
XSTARTUP="$ROOT/scripts/nethunter-rustdesk-xstartup.sh"
PASSWORD="$ROOT/scripts/nethunter-rustdesk-set-password.sh"
SUPERVISOR="$ROOT/scripts/nethunter-rustdesk-chroot-supervisor.sh"
START="$ROOT/scripts/nethunter-rustdesk-start.sh"

[ -f "$XSTARTUP" ] || { echo "missing xstartup script" >&2; exit 1; }
[ -f "$PASSWORD" ] || { echo "missing password helper" >&2; exit 1; }
[ -f "$SUPERVISOR" ] || { echo "missing chroot supervisor" >&2; exit 1; }
[ -f "$START" ] || { echo "missing desktop start wrapper" >&2; exit 1; }

sh -n "$XSTARTUP"
bash -n "$PASSWORD"
bash -n "$SUPERVISOR"
bash -n "$START"
grep -Fq '"$SUPERVISOR" start' "$START"
grep -Fq 'vncserver :1 -localhost yes' "$START"

# The VNC xstartup is desktop-only; the daemon must not run under PRoot.
grep -Fq 'same_display_running()' "$XSTARTUP"
grep -Fq 'DISPLAY=$DISPLAY' "$XSTARTUP"
grep -Fq 'export XAUTHORITY="${XAUTHORITY:-/root/.Xauthority}"' "$XSTARTUP"
grep -Fq 'twm &' "$XSTARTUP"
grep -Fq 'xterm -geometry' "$XSTARTUP"
if grep -Fq 'rustdesk --server &' "$XSTARTUP"; then
  echo "RustDesk daemon must not run under PRoot" >&2
  exit 1
fi

# Host supervisor uses a real chroot so RustDesk's /proc/<pid>/exe identity
# matches between the --server daemon and root management CLI.
grep -Fq 'mount --bind /proc' "$SUPERVISOR"
grep -Fq 'nohup chroot "$ROOTFS"' "$SUPERVISOR"
grep -Fq 'DISPLAY=:1' "$SUPERVISOR"
grep -Fq 'RUSTDESK_SERVER=STARTED' "$SUPERVISOR"
grep -Fq 'RUSTDESK_MAIN_IPC=READY' "$SUPERVISOR"
grep -Fq 'RUSTDESK_STOP=BLOCKED_PROCESS_OR_IPC_REMAINS' "$SUPERVISOR"

# Host startup must wait for the selected desktop, not merely an open X socket.
grep -Fq 'desktop_profile()' "$SUPERVISOR"
grep -Fq 'for p in xfce4-session xfwm4 xfsettingsd xfce4-panel xfdesktop' "$SUPERVISOR"
grep -Fq 'xwininfo -root -tree' "$SUPERVISOR"
grep -Fq 'wait_display_ready || { echo "RUSTDESK_SERVER=BLOCKED_DESKTOP_NOT_READY"' "$SUPERVISOR"
grep -Fq 'wait_display_ready || { echo "RUSTDESK_GUI=BLOCKED_DESKTOP_NOT_READY"' "$SUPERVISOR"
grep -Fq 'RUSTDESK_DESKTOP=READY' "$SUPERVISOR"
grep -Fq 'RUSTDESK_DESKTOP=NOT_READY' "$SUPERVISOR"

# Password remains hidden on the Termux TTY and is applied through the same
# chroot executable path as the running --server process.
grep -Fq 'RUSTDESK_MAIN_IPC=READY' "$PASSWORD"
grep -Fq 'RUSTDESK_PASSWORD_SET=PASS' "$PASSWORD"
grep -Fq 'grep -Fq "/tmp/RustDesk-0/ipc" /proc/net/unix' "$PASSWORD"
grep -Fq 'read -rsp' "$PASSWORD"
grep -Fq 'run_guest --guest-set-password' "$PASSWORD"
grep -Fq "grep -Fxq 'Done!'" "$PASSWORD"
grep -Fq 'config_password_empty' "$PASSWORD"
grep -Fq 'unset PW PW2' "$PASSWORD"
grep -Fq 'chroot ' "$PASSWORD"

if grep -Eiq 'password[[:space:]]*=[[:space:]]*"[^"]+"' "$PASSWORD"; then
  echo "plaintext password literal found in helper" >&2
  exit 1
fi

echo "NetHunter RustDesk chroot/session/password static checks passed."
