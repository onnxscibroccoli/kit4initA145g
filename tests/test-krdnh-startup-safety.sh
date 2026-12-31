#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

files=(
  scripts/krdnh
  scripts/termux-boot/20-overlay-image-backup
  scripts/nethunter-rustdesk-start.sh
  scripts/nethunter-rustdesk-chroot-supervisor.sh
  scripts/nethunter-rustdesk-rootless-supervisor.sh
  scripts/nethunter-rustdesk-rootless-guest.sh
  scripts/nethunter-rustdesk-xstartup.sh
  scripts/rust-init
  scripts/firefox-kali
  scripts/termux-services/commander/run
  scripts/termux-services/rustdesk-desktop/run
  scripts/termux-services/rustdesk-hbbs/run
  scripts/termux-services/rustdesk-hbbr/run
)
for file in "${files[@]}"; do
  test -s "$file"
  bash -n "$file"
done

# Native Android Home/Recents control is not part of the Kali/X11 startup path.
if grep -nE 'input[[:space:]]+keyevent|am[[:space:]]+start|KEYCODE_HOME|KEYCODE_APP_SWITCH|GLOBAL_ACTION_HOME|GLOBAL_ACTION_RECENTS|performGlobalAction|monkey[[:space:]]+-p' \
  scripts/krdnh scripts/nethunter-rustdesk-start.sh scripts/nethunter-rustdesk-rootless-supervisor.sh scripts/firefox-kali scripts/termux-services/commander/run; then
  echo "FAIL: Android foreground/navigation injection found in normal startup path" >&2
  exit 1
fi

grep -q 'RUST_INIT=' scripts/krdnh
grep -q 'ensure_rustdesk_boot_init' scripts/krdnh
grep -q 'BLOCKED_CURRENT_BOOT_AUTH_REQUIRED' scripts/krdnh
grep -q 'START_SCRIPT' scripts/krdnh
grep -q 'service-daemon.*start' scripts/termux-boot/20-overlay-image-backup
grep -q 'SVDIR=' scripts/termux-boot/20-overlay-image-backup
if grep -q 'nohup runsvdir' scripts/termux-boot/20-overlay-image-backup; then
  echo "FAIL: Termux:Boot bypasses service-daemon PID ownership" >&2
  exit 1
fi
grep -q 'termux-wake-lock' scripts/termux-services/commander/run
grep -q 'dist/index.js' scripts/termux-services/commander/run
grep -q 'exec.*npx.*desktop-commander' scripts/termux-services/commander/run

# Exercise the pre-init gate with a fake runit tree so this works off-device.
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/sv/rustdesk-hbbs/supervise" "$tmp/sv/rustdesk-hbbr/supervise" "$tmp/state"
cp scripts/termux-services/rustdesk-hbbs/run "$tmp/sv/rustdesk-hbbs/run"
cp scripts/termux-services/rustdesk-hbbr/run "$tmp/sv/rustdesk-hbbr/run"
: > "$tmp/state/authorized_boot_id"
cat > "$tmp/bin/sv" <<'SV'
#!/usr/bin/env bash
case "${1:-}" in
  status) echo "down: ${2:-unknown}"; exit 1 ;;
  *) exit 0 ;;
esac
SV
chmod +x "$tmp/bin/sv"

dry_run="$(PATH="$tmp/bin:$PATH" KRDNH_SU=/nonexistent KRDNH_SVDIR="$tmp/sv" KRDNH_STATE_DIR="$tmp/state" timeout 30 bash scripts/krdnh --dry-run 2>&1)"
grep -q 'KSU_ROOT=UNAVAILABLE; selecting rootless PRoot mode' <<<"$dry_run"
grep -q 'no Android root, mounts, device UI or input actions' <<<"$dry_run"
grep -q 'DRY_RUN=DONE changes=0' <<<"$dry_run"
grep -Fq 'VNC_PROOT_PID_FILE' scripts/nethunter-rustdesk-start.sh
grep -Fq 'vnc_process_pids()' scripts/nethunter-rustdesk-start.sh
grep -Fq 'RUSTDESK_VNC=BLOCKED_UNOWNED_PROCESS' scripts/nethunter-rustdesk-start.sh
grep -Fq 'pid_in_kali()' scripts/nethunter-rustdesk-chroot-supervisor.sh
grep -Fq 'ROOTLESS_AF_UNIX=BLOCKED' scripts/nethunter-rustdesk-rootless-supervisor.sh
! grep -Eq '(^|[[:space:]])(killall|pkill)([[:space:]]|$)' scripts/nethunter-rustdesk-start.sh scripts/nethunter-rustdesk-chroot-supervisor.sh scripts/nethunter-rustdesk-rootless-supervisor.sh
! grep -Eq 'am[[:space:]]+start|input[[:space:]]+keyevent|monkey[[:space:]]' scripts/nethunter-rustdesk-rootless-supervisor.sh
grep -Fq 'VNC_PROOT_PID_FILE' scripts/nethunter-rustdesk-start.sh
grep -Fq 'vnc_process_pids()' scripts/nethunter-rustdesk-start.sh
grep -Fq 'RUSTDESK_VNC=BLOCKED_UNOWNED_PROCESS' scripts/nethunter-rustdesk-start.sh
grep -Fq 'pid_in_kali()' scripts/nethunter-rustdesk-chroot-supervisor.sh
grep -Fq 'ROOTLESS_AF_UNIX=BLOCKED' scripts/nethunter-rustdesk-rootless-supervisor.sh
! grep -Eq '(^|[[:space:]])(killall|pkill)([[:space:]]|$)' scripts/nethunter-rustdesk-start.sh scripts/nethunter-rustdesk-chroot-supervisor.sh scripts/nethunter-rustdesk-rootless-supervisor.sh
! grep -Eq 'am[[:space:]]+start|input[[:space:]]+keyevent|monkey[[:space:]]' scripts/nethunter-rustdesk-rootless-supervisor.sh

bash tests/rootless-runtime-layout-static.sh
echo "PASS: KRDNH syntax, pre-init authorization gate, no Android Home/Recents injection, and dry-run safety"
