#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

files=(
  scripts/krdnh
  scripts/rdc
  scripts/termux/npx-commander-guard.sh
  scripts/termux-boot/20-overlay-image-backup
  scripts/nethunter-rustdesk-start.sh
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
  scripts/krdnh scripts/nethunter-rustdesk-start.sh scripts/firefox-kali scripts/termux-services/commander/run; then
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
grep -q 'DRY_RUN=DONE changes=0' <<<"$dry_run"
grep -q 'HBBS=BLOCKED_CURRENT_BOOT_AUTH_REQUIRED' <<<"$dry_run"
grep -q 'HBBR=BLOCKED_CURRENT_BOOT_AUTH_REQUIRED' <<<"$dry_run"

echo "PASS: KRDNH syntax, pre-init authorization gate, no Android Home/Recents injection, and dry-run safety"


# Regression: read-only --status must be safe before a startup attempt.
# A status invocation has no KRDNH_STARTUP_FAILED variable unless the caller
# initializes it; nounset must not terminate the diagnostic path.
status_tmp="$(mktemp -d)"
trap 'rm -rf "$tmp" "$status_tmp"' EXIT
mkdir -p "$status_tmp/bin" "$status_tmp/sv/rustdesk-hbbs/supervise" \
  "$status_tmp/sv/rustdesk-hbbr/supervise" "$status_tmp/state" \
  "$status_tmp/ports" "$status_tmp/rootfs/proc" "$status_tmp/rootfs/dev/pts" \
  "$status_tmp/rootfs/dev" "$status_tmp/home"
printf 'status-boot-id\\n' > "$status_tmp/boot_id"
printf 'status-boot-id\\n' > "$status_tmp/state/authorized_boot_id"
: > "$status_tmp/ports/21116"
: > "$status_tmp/ports/21117"
ln -s pts/ptmx "$status_tmp/rootfs/dev/ptmx"
cat > "$status_tmp/mounts" <<MOUNTS
none $status_tmp/rootfs/proc proc rw,relatime 0 0
devpts $status_tmp/rootfs/dev/pts devpts rw,mode=620,ptmxmode=666,gid=5 0 0
MOUNTS
for svc in rustdesk-hbbs rustdesk-hbbr; do
  printf 'authorized_boot_id\\n' > "$status_tmp/sv/$svc/run"
done
cat > "$status_tmp/bin/sv" <<'SV'
#!/usr/bin/env bash
case "${1:-}" in
  status) echo "run: ${2:-unknown} (pid 1) 1s"; exit 0 ;;
  *) exit 0 ;;
esac
SV
cat > "$status_tmp/start" <<'START'
#!/usr/bin/env bash
[ "${1:-}" = status ]
START
chmod +x "$status_tmp/bin/sv" "$status_tmp/start"
status_output="$(PATH="$status_tmp/bin:$PATH" HOME="$status_tmp/home" PREFIX="$status_tmp/prefix" \
  KRDNH_ROOTFS="$status_tmp/rootfs" KRDNH_MOUNTS="$status_tmp/mounts" \
  KRDNH_SU=/nonexistent KRDNH_SVDIR="$status_tmp/sv" \
  KRDNH_STATE_DIR="$status_tmp/state" KRDNH_BOOT_ID_FILE="$status_tmp/boot_id" \
  KRDNH_PORT_STATE="$status_tmp/ports" KRDNH_START_SCRIPT="$status_tmp/start" \
  bash scripts/krdnh --status 2>&1)"
grep -q 'KRDNH_STATUS=READY' <<<"$status_output" || {
  echo "FAIL: KRDNH --status did not complete cleanly:" >&2
  printf '%s\\n' "$status_output" >&2
  exit 1
}

# The runit Commander must recognize the npx/npm wrapper during startup, not
# only the eventual dist/index.js child; otherwise a simultaneous manual launch
# can race the supervisor and register two remote sessions for one device.
grep -Fq "pgrep\" -f '[d]esktop-commander@latest remote|[d]esktop-commander/dist/index.js'" scripts/termux-services/commander/run || {
  echo "FAIL: Commander adoption does not cover the npx/npm startup wrapper" >&2
  exit 1
}

# Firefox URL navigation must not use a 1 ms key injection interval: the
# existing PRoot/X11 browser dropped the address-bar text at that rate.
grep -Fq 'xdotool type --clearmodifiers --delay 25' scripts/firefox-kali || {
  echo "FAIL: Firefox URL entry uses an unsafe key typing interval" >&2
  exit 1
}

# The user-facing npx invocation must reuse an existing client and preserve
# the interactive shell; only the exact Commander command is intercepted.
grep -q 'ACTION="${1:-ensure}"' scripts/rdc || {
  echo "FAIL: RDC default action is not idempotent ensure" >&2
  exit 1
}
grep -q 'RDC_SESSION=REUSED_ACTIVE' scripts/rdc || {
  echo "FAIL: RDC does not reuse an existing client" >&2
  exit 1
}
grep -q 'RDC_SESSION=RESTORED' scripts/rdc || {
  echo "FAIL: RDC recovery does not verify a newly started client" >&2
  exit 1
}
grep -Fq '"$rdc" ensure' scripts/termux/npx-commander-guard.sh || {
  echo "FAIL: exact npx Commander invocation does not route to RDC ensure" >&2
  exit 1
}
grep -Fq '"$real_npx" "$@"' scripts/termux/npx-commander-guard.sh || {
  echo "FAIL: unrelated npx commands are not delegated unchanged" >&2
  exit 1
}
if grep -Eq 'exec .*rdc|exec .*npx' scripts/termux/npx-commander-guard.sh; then
  echo "FAIL: npx wrapper may replace/exit the interactive shell" >&2
  exit 1
fi
