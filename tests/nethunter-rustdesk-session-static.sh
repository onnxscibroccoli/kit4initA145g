#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
XSTARTUP="$ROOT/scripts/nethunter-rustdesk-xstartup.sh"
PASSWORD="$ROOT/scripts/nethunter-rustdesk-set-password.sh"

[ -f "$XSTARTUP" ] || { echo "missing xstartup script" >&2; exit 1; }
[ -f "$PASSWORD" ] || { echo "missing password helper" >&2; exit 1; }

sh -n "$XSTARTUP"
bash -n "$PASSWORD"

grep -Fq 'export XAUTHORITY=/root/.Xauthority' "$XSTARTUP"
grep -Fq 'rustdesk --server &' "$XSTARTUP"
grep -Fq 'RUSTDESK_SERVER_START=PASS' "$XSTARTUP"
grep -Fq 'RUSTDESK_MAIN_IPC=READY' "$XSTARTUP"
grep -Fq 'pgrep -x rustdesk' "$XSTARTUP"
grep -Fq 'grep -Fq "$IPC_SOCKET" /proc/net/unix' "$XSTARTUP"

server_line="$(grep -n '^  rustdesk --server &' "$XSTARTUP" | head -1 | cut -d: -f1)"
gui_line="$(grep -n '^  rustdesk &' "$XSTARTUP" | tail -1 | cut -d: -f1)"
[ -n "$server_line" ] && [ -n "$gui_line" ] && [ "$server_line" -lt "$gui_line" ]

grep -Fq 'RUSTDESK_MAIN_IPC=READY' "$PASSWORD"
grep -Fq 'RUSTDESK_PASSWORD_SET=PASS' "$PASSWORD"
grep -Fq 'grep -Fq "/tmp/RustDesk-0/ipc" /proc/net/unix' "$PASSWORD"
grep -Fq 'read -rsp' "$PASSWORD"
grep -Fq 'run_guest --guest-set-password' "$PASSWORD"
grep -Fq "grep -Fxq 'Done!'" "$PASSWORD"
grep -Fq 'config_password_empty' "$PASSWORD"
grep -Fq 'unset PW PW2' "$PASSWORD"

if grep -Eiq 'password[[:space:]]*=[[:space:]]*"[^"]+"' "$PASSWORD"; then
  echo "plaintext password literal found in helper" >&2
  exit 1
fi

echo "NetHunter RustDesk session/password static checks passed."
