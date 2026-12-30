#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

files=(
  scripts/krdnh
  scripts/nethunter-rustdesk-start.sh
  scripts/rust-init
  scripts/firefox-kali
  scripts/termux-services/commander/run
)
for file in "${files[@]}"; do
  test -s "$file"
  bash -n "$file"
done

# Native Android Home/Recents control is not part of the Kali/X11 startup path.
if grep -nE 'input[[:space:]]+keyevent|am[[:space:]]+start|KEYCODE_HOME|KEYCODE_APP_SWITCH|GLOBAL_ACTION_HOME|GLOBAL_ACTION_RECENTS|performGlobalAction|monkey[[:space:]]+-p' \
  scripts/krdnh scripts/nethunter-rustdesk-start.sh scripts/firefox-kali; then
  echo "FAIL: Android foreground/navigation injection found in normal startup path" >&2
  exit 1
fi

grep -q 'RUST_INIT=' scripts/krdnh
grep -q 'ensure_rustdesk_boot_init' scripts/krdnh
grep -q 'BLOCKED_CURRENT_BOOT_AUTH_REQUIRED' scripts/krdnh
grep -q 'START_SCRIPT' scripts/krdnh
grep -q 'termux-wake-lock' scripts/termux-services/commander/run
grep -q 'desktop-commander/dist/index.js' scripts/termux-services/commander/run

# The pre-init dry-run must remain read-only and refuse direct relay startup.
dry_run="$(KRDNH_SU=/nonexistent timeout 30 bash scripts/krdnh --dry-run 2>&1)"
grep -q 'DRY_RUN=DONE changes=0' <<<"$dry_run"
grep -q 'HBBS=BLOCKED_CURRENT_BOOT_AUTH_REQUIRED' <<<"$dry_run"
grep -q 'HBBR=BLOCKED_CURRENT_BOOT_AUTH_REQUIRED' <<<"$dry_run"

echo "PASS: KRDNH syntax, pre-init authorization gate, no Android Home/Recents injection, and dry-run safety"
