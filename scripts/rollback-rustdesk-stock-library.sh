#!/usr/bin/env bash
set -euo pipefail

HOME_TERMUX="${HOME_TERMUX:-$HOME}"
ROOTFS="${RUSTDESK_ROOTFS:-/data/local/tmp/kali/rootfs}"
TARGET="$ROOTFS/usr/share/rustdesk/lib/librustdesk.so"
BACKUP="$HOME_TERMUX/.local/share/rustdesk-backups/librustdesk.so.stock-1.5.5-20261226"
SUPERVISOR="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-chroot-supervisor.sh"
STOCK_SHA256="53c70c2e9f470ac4411cf340097e861f145504d7d1f6fe2024579b7bb623dc5c"

for path_value in "$HOME_TERMUX" "$ROOTFS"; do
  case "$path_value" in
    /*) ;;
    *) echo "BLOCKED: HOME_TERMUX and RUSTDESK_ROOTFS must be absolute paths."; exit 64 ;;
  esac
  case "$path_value" in
    *[!A-Za-z0-9_./-]*) echo "BLOCKED: HOME_TERMUX and RUSTDESK_ROOTFS must not contain shell metacharacters or whitespace."; exit 64 ;;
  esac
done

run_root() { su -M -c "$1"; }

if [[ "${ALLOW_RUSTDESK_STOCK_ROLLBACK:-}" != "YES" ]]; then
  echo "BLOCKED: set ALLOW_RUSTDESK_STOCK_ROLLBACK=YES to authorize stock-library restoration."
  exit 20
fi
if [[ ! -x "$SUPERVISOR" || ! -f "$TARGET" || ! -f "$BACKUP" ]]; then
  echo "BLOCKED: supervisor, installed target, or stock backup is missing."
  exit 21
fi

backup_sha="$(sha256sum "$BACKUP" | awk '{print $1}')"
target_sha="$(sha256sum "$TARGET" | awk '{print $1}')"
printf 'TARGET_SHA256=%s\nBACKUP_SHA256=%s\n' "$target_sha" "$backup_sha"
if [[ "$backup_sha" != "$STOCK_SHA256" ]]; then
  echo "BLOCKED: verified stock backup SHA-256 mismatch."
  exit 22
fi
if [[ "$target_sha" == "$STOCK_SHA256" ]]; then
  status="$("$SUPERVISOR" status 2>&1 || true)"
  printf '%s\n' "$status"
  for required in \
    'RUSTDESK_SERVER=RUNNING' \
    'RUSTDESK_MAIN_IPC=READY' \
    'RUSTDESK_DISPLAY=READY'; do
    if ! grep -qF "$required" <<<"$status"; then
      echo "BLOCKED: stock library is installed but health marker is missing: $required"
      exit 30
    fi
  done
  if ! grep -Eq 'RUSTDESK_GUI=(RUNNING|SKIPPED_HEADLESS|SKIPPED_LOW_MEMORY)' <<<"$status"; then
    echo "BLOCKED: stock library is installed but health marker is missing: RUSTDESK_GUI=RUNNING|SKIPPED_HEADLESS|SKIPPED_LOW_MEMORY"
    exit 30
  fi
  if grep -qF 'RUSTDESK_GUI=RUNNING' <<<"$status" && ! grep -qF 'RUSTDESK_APPINDICATOR=READY' <<<"$status"; then
    echo "BLOCKED: stock library is installed but health marker is missing: RUSTDESK_APPINDICATOR=READY"
    exit 30
  fi
  echo "RUSTDESK_STOCK_ALREADY_INSTALLED=YES"
  exit 0
fi

OWNER="$(stat -c '%u' "$TARGET")"
GROUP="$(stat -c '%g' "$TARGET")"
MODE="$(stat -c '%a' "$TARGET")"
# Stop only RustDesk. Keep the XFCE/VNC display and local rendezvous/relay untouched.
if ! "$SUPERVISOR" stop; then
  echo "BLOCKED: RustDesk did not stop cleanly; stock file was not replaced."
  exit 26
fi
if ! run_root "cp '$BACKUP' '$TARGET.rollback' && chown $OWNER:$GROUP '$TARGET.rollback' && chmod $MODE '$TARGET.rollback' && mv -f '$TARGET.rollback' '$TARGET'"; then
  run_root "rm -f '$TARGET.rollback'" >/dev/null 2>&1 || true
  if "$SUPERVISOR" start; then
    echo "RUSTDESK_RESTART_AFTER_ROLLBACK_FAILURE=ATTEMPTED"
    "$SUPERVISOR" status 2>&1 || true
  else
    echo "RUSTDESK_RESTART_AFTER_ROLLBACK_FAILURE=FAILED"
  fi
  echo "FAIL: stock swap failed; existing live library was retained and RustDesk restart was attempted."
  exit 27
fi
restored_sha="$(sha256sum "$TARGET" | awk '{print $1}')"
if [[ "$restored_sha" != "$STOCK_SHA256" ]]; then
  echo "FAIL: stock restoration hash mismatch."
  exit 23
fi

if ! "$SUPERVISOR" start; then
  echo "FAIL: stock library restored, but RustDesk supervisor did not start."
  exit 24
fi
sleep 3
status="$("$SUPERVISOR" status 2>&1 || true)"
printf '%s\n' "$status"
for required in \
  'RUSTDESK_SERVER=RUNNING' \
  'RUSTDESK_MAIN_IPC=READY' \
  'RUSTDESK_DISPLAY=READY'; do
  if ! grep -qF "$required" <<<"$status"; then
    echo "FAIL: stock library is restored, but health marker is missing: $required"
    exit 25
  fi
done
if ! grep -Eq 'RUSTDESK_GUI=(RUNNING|SKIPPED_HEADLESS|SKIPPED_LOW_MEMORY)' <<<"$status"; then
  echo "FAIL: stock library is restored, but health marker is missing: RUSTDESK_GUI=RUNNING|SKIPPED_HEADLESS|SKIPPED_LOW_MEMORY"
  exit 25
fi
if grep -qF 'RUSTDESK_GUI=RUNNING' <<<"$status" && ! grep -qF 'RUSTDESK_APPINDICATOR=READY' <<<"$status"; then
  echo "FAIL: stock library is restored, but health marker is missing: RUSTDESK_APPINDICATOR=READY"
  exit 25
fi

echo "RUSTDESK_STOCK_ROLLBACK=PASS"
echo "RESTORED_SHA256=$restored_sha"
