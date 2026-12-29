#!/usr/bin/env bash
set -euo pipefail

HOME_TERMUX="${HOME_TERMUX:-$HOME}"
ROOTFS="${RUSTDESK_ROOTFS:-/data/local/tmp/kali/rootfs}"
TARGET="$ROOTFS/usr/share/rustdesk/lib/librustdesk.so"
BACKUP="$HOME_TERMUX/.local/share/rustdesk-backups/librustdesk.so.stock-1.5.5-20261226"
SUPERVISOR="$HOME_TERMUX/kit4initA145g-rustdesk/scripts/nethunter-rustdesk-chroot-supervisor.sh"
STOCK_SHA256="53c70c2e9f470ac4411cf340097e861f145504d7d1f6fe2024579b7bb623dc5c"
# Known-good prior patched build already installed on the device.
# Provenance: GitHub Actions run 52001936055, commit 6e645470c20ab2ec0703b535ac61be78d94b7e82,
# artifact rustdesk-1.5.5-aarch64-no-sysv-shm-fast (no-SysV XCB GetImage fallback).
# This allowlist does not authorize an on-device swap by itself.
PRIOR_PATCHED_SHA256="7a42bad48ebea0e89f8a25c644a8b4ecfe0483b222e9c4af6b4d3c1477b9f3a2"
PRIOR_BACKUP_DIR="$HOME_TERMUX/.local/share/rustdesk-backups"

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
verify_mapping() {
  local pid="$1" mapped
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  mapped="$(run_root "grep -F '/usr/share/rustdesk/lib/librustdesk.so' '/proc/$pid/maps'" 2>/dev/null || true)"
  [[ -n "$mapped" ]] || return 1
  ! grep -q '(deleted)' <<<"$mapped"
}

ARTIFACT="${1:-}"
EXPECTED_SHA256="${2:-}"
if [[ "${ALLOW_RUSTDESK_LIBRARY_REPLACE:-}" != "YES" ]]; then
  echo "BLOCKED: set ALLOW_RUSTDESK_LIBRARY_REPLACE=YES after reviewing the verified backup."
  exit 20
fi
if [[ -z "$ARTIFACT" || ! -f "$ARTIFACT" ]]; then
  echo "Usage: ALLOW_RUSTDESK_LIBRARY_REPLACE=YES $0 /path/to/librustdesk.so <expected-sha256>"
  exit 64
fi
case "$ARTIFACT" in
  /*) ;;
  *) echo "BLOCKED: artifact path must be absolute."; exit 64 ;;
esac
case "$ARTIFACT" in *[!A-Za-z0-9_./-]*)
  echo "BLOCKED: artifact path must not contain shell metacharacters or whitespace."
  exit 64
esac
if [[ ! "$EXPECTED_SHA256" =~ ^[0-9a-f]{64}$ ]]; then
  echo "BLOCKED: expected SHA-256 must be 64 lowercase hex characters."
  exit 64
fi
if [[ ! -x "$SUPERVISOR" || ! -f "$TARGET" || ! -f "$BACKUP" ]]; then
  echo "BLOCKED: supervisor, installed target, or verified stock backup is missing."
  exit 21
fi

artifact_sha="$(sha256sum "$ARTIFACT" | awk '{print $1}')"
target_sha="$(sha256sum "$TARGET" | awk '{print $1}')"
backup_sha="$(sha256sum "$BACKUP" | awk '{print $1}')"
printf 'ARTIFACT_SHA256=%s\nTARGET_SHA256=%s\nBACKUP_SHA256=%s\n' "$artifact_sha" "$target_sha" "$backup_sha"

if [[ "$artifact_sha" != "$EXPECTED_SHA256" ]]; then
  echo "BLOCKED: downloaded artifact hash does not match the supplied workflow hash."
  exit 22
fi
if [[ "$backup_sha" != "$STOCK_SHA256" ]]; then
  echo "BLOCKED: stock backup hash mismatch."
  exit 23
fi
if [[ "$target_sha" == "$EXPECTED_SHA256" ]]; then
  status="$("$SUPERVISOR" status 2>&1 || true)"
  printf '%s\n' "$status"
  for required in \
    'RUSTDESK_SERVER=RUNNING' \
    'RUSTDESK_MAIN_IPC=READY' \
    'RUSTDESK_DISPLAY=READY'; do
    if ! grep -qF "$required" <<<"$status"; then
      echo "BLOCKED: candidate is already installed but health marker is missing: $required"
      exit 30
    fi
  done
  if ! grep -Eq 'RUSTDESK_GUI=(RUNNING|SKIPPED_HEADLESS|SKIPPED_LOW_MEMORY)' <<<"$status"; then
    echo "BLOCKED: candidate is already installed but health marker is missing: RUSTDESK_GUI=RUNNING|SKIPPED_HEADLESS|SKIPPED_LOW_MEMORY"
    exit 30
  fi
  if grep -qF 'RUSTDESK_GUI=RUNNING' <<<"$status" && ! grep -qF 'RUSTDESK_APPINDICATOR=READY' <<<"$status"; then
    echo "BLOCKED: candidate is already installed but health marker is missing: RUSTDESK_APPINDICATOR=READY"
    exit 30
  fi
  same_hash_pid="$(sed -n 's/^RUSTDESK_SERVER=RUNNING pid=\([0-9][0-9]*\)$/\1/p' <<<"$status" | head -n 1)"
  if [[ -z "$same_hash_pid" ]] || ! verify_mapping "$same_hash_pid"; then
    echo "BLOCKED: candidate hash is installed but the live server mapping is not verified."
    exit 30
  fi
  echo "RUSTDESK_LIBRARY_MAPPING=VERIFIED pid=$same_hash_pid"
  echo "RUSTDESK_LIBRARY_ALREADY_INSTALLED=YES"
  exit 0
fi
prior_patched=0
if [[ "$target_sha" == "$PRIOR_PATCHED_SHA256" ]]; then
  prior_patched=1
elif [[ "$target_sha" != "$STOCK_SHA256" ]]; then
  echo "BLOCKED: installed library differs from both the stock baseline and candidate."
  exit 24
fi

CANDIDATE="$ROOTFS/root/librustdesk.so.candidate"
OWNER="$(stat -c '%u' "$TARGET")"
GROUP="$(stat -c '%g' "$TARGET")"
MODE="$(stat -c '%a' "$TARGET")"

rollback_stock() {
  echo "ROLLBACK: restoring verified stock RustDesk library."
  if ! "$SUPERVISOR" stop >/dev/null 2>&1; then
    echo "ROLLBACK_FAILED: RustDesk could not be stopped before stock restoration."
    return 1
  fi
  if ! run_root "cp '$BACKUP' '$TARGET.rollback' && chown $OWNER:$GROUP '$TARGET.rollback' && chmod $MODE '$TARGET.rollback' && mv -f '$TARGET.rollback' '$TARGET'"; then
    run_root "rm -f '$TARGET.rollback'" >/dev/null 2>&1 || true
    echo "ROLLBACK_FAILED: could not atomically restore the stock library."
    if "$SUPERVISOR" start >/dev/null 2>&1; then
      echo "ROLLBACK_WARNING: existing library was left in place and RustDesk restart was attempted."
      "$SUPERVISOR" status 2>&1 || true
    else
      echo "ROLLBACK_WARNING: existing library remains, but RustDesk restart failed."
    fi
    return 1
  fi
  restored_sha="$(sha256sum "$TARGET" | awk '{print $1}')"
  if [[ "$restored_sha" != "$STOCK_SHA256" ]]; then
    echo "ROLLBACK_FAILED: restored stock SHA-256 mismatch."
    return 1
  fi
  echo "ROLLBACK_STOCK_SHA256=$restored_sha"
  if ! "$SUPERVISOR" start; then
    echo "ROLLBACK_WARNING: stock library restored, but RustDesk supervisor did not restart."
    return 1
  fi
  sleep 3
  rollback_status="$("$SUPERVISOR" status 2>&1 || true)"
  printf '%s\n' "$rollback_status"
  for required in \
    'RUSTDESK_SERVER=RUNNING' \
    'RUSTDESK_MAIN_IPC=READY' \
    'RUSTDESK_DISPLAY=READY'; do
    if ! grep -qF "$required" <<<"$rollback_status"; then
      echo "ROLLBACK_FAILED: stock library restored but health marker is missing: $required"
      return 1
    fi
  done
  if ! grep -Eq 'RUSTDESK_GUI=(RUNNING|SKIPPED_HEADLESS|SKIPPED_LOW_MEMORY)' <<<"$rollback_status"; then
    echo "ROLLBACK_FAILED: stock library restored but health marker is missing: RUSTDESK_GUI=RUNNING|SKIPPED_HEADLESS|SKIPPED_LOW_MEMORY"
    return 1
  fi
  if grep -qF 'RUSTDESK_GUI=RUNNING' <<<"$rollback_status" && ! grep -qF 'RUSTDESK_APPINDICATOR=READY' <<<"$rollback_status"; then
    echo "ROLLBACK_FAILED: stock library restored but health marker is missing: RUSTDESK_APPINDICATOR=READY"
    return 1
  fi
  echo "ROLLBACK_HEALTH=PASS"
}

cleanup() { run_root "rm -f '$CANDIDATE'" >/dev/null 2>&1 || true; }
trap cleanup EXIT

# Stage and inspect the candidate inside the Kali rootfs before touching the live file.
run_root "cp '$ARTIFACT' '$CANDIDATE' && chown 0:0 '$CANDIDATE' && chmod 600 '$CANDIDATE'"
elf_header="$(run_root "chroot '$ROOTFS' /usr/bin/readelf -h /root/librustdesk.so.candidate")"
if ! grep -q 'Machine:.*AArch64' <<<"$elf_header"; then
  echo "BLOCKED: candidate ELF is not AArch64."
  exit 25
fi
deps="$(run_root "chroot '$ROOTFS' /usr/bin/env LD_LIBRARY_PATH=/usr/share/rustdesk/lib:/usr/lib /usr/bin/ldd /root/librustdesk.so.candidate")"
printf '%s\n' "$deps"
if grep -q 'not found' <<<"$deps"; then
  echo "BLOCKED: candidate has unresolved runtime libraries."
  exit 26
fi
if ! grep -Fq 'libxcb.so.1 => ' <<<"$deps"; then
  echo "BLOCKED: libxcb.so.1 did not resolve inside the Kali rootfs."
  exit 26
fi
symbols="$(run_root "chroot '$ROOTFS' /usr/bin/readelf -Ws /root/librustdesk.so.candidate")"
for symbol in xcb_get_image xcb_get_image_reply xcb_get_image_data xcb_get_image_data_length; do
  if ! grep -Eq "UND[[:space:]]+${symbol}([[:space:]@]|$)" <<<"$symbols"; then
    echo "BLOCKED: candidate is missing required undefined XCB symbol: $symbol"
    exit 26
  fi
done

# Capture the pre-swap server PID so the post-start check can prove a new process loaded the candidate.
pre_status="$("$SUPERVISOR" status 2>&1 || true)"
old_server_pid="$(sed -n 's/^RUSTDESK_SERVER=RUNNING pid=\([0-9][0-9]*\)$/\1/p' <<<"$pre_status" | head -n 1)"

# Stop RustDesk before replacing the mapped library. Never report success if the old process survived.
if ! "$SUPERVISOR" stop; then
  echo "FAIL: could not stop RustDesk cleanly; candidate was not installed."
  exit 28
fi

# If the live library is the allowlisted prior patched build, keep a second
# hashed rollback copy before swapping. Never overwrite the stock backup.
if [[ "$prior_patched" -eq 1 ]]; then
  PRIOR_BACKUP="$PRIOR_BACKUP_DIR/librustdesk.so.bak.$target_sha"
  if [[ -L "$PRIOR_BACKUP" ]]; then
    echo "BLOCKED: hashed rollback copy is a symlink: $PRIOR_BACKUP"
    "$SUPERVISOR" start >/dev/null 2>&1 || true
    exit 32
  fi
  if [[ -e "$PRIOR_BACKUP" ]]; then
    prior_backup_sha="$(sha256sum "$PRIOR_BACKUP" | awk '{print $1}')"
    if [[ "$prior_backup_sha" != "$target_sha" ]]; then
      echo "BLOCKED: existing hashed rollback copy does not match the live prior patched library: $PRIOR_BACKUP"
      "$SUPERVISOR" start >/dev/null 2>&1 || true
      exit 32
    fi
    echo "PRIOR_PATCHED_ROLLBACK_COPY=KEPT"
  else
    if ! cp -- "$TARGET" "$PRIOR_BACKUP"; then
      echo "BLOCKED: could not save hashed rollback copy: $PRIOR_BACKUP"
      "$SUPERVISOR" start >/dev/null 2>&1 || true
      exit 32
    fi
    prior_backup_sha="$(sha256sum "$PRIOR_BACKUP" | awk '{print $1}')"
    if [[ "$prior_backup_sha" != "$target_sha" ]]; then
      rm -f -- "$PRIOR_BACKUP"
      echo "BLOCKED: hashed rollback copy failed SHA-256 verification: $PRIOR_BACKUP"
      "$SUPERVISOR" start >/dev/null 2>&1 || true
      exit 32
    fi
    echo "PRIOR_PATCHED_ROLLBACK_COPY=SAVED"
  fi
  echo "RECOGNIZED_PRIOR_PATCHED_SHA256=$target_sha"
  echo "PRIOR_PATCHED_ROLLBACK_COPY=$PRIOR_BACKUP"
fi

# Atomic replacement; stock backup remains outside the application directory.
if ! run_root "cp '$CANDIDATE' '$TARGET.new' && chown $OWNER:$GROUP '$TARGET.new' && chmod $MODE '$TARGET.new' && mv -f '$TARGET.new' '$TARGET'"; then
  run_root "rm -f '$TARGET.new'" >/dev/null 2>&1 || true
  if "$SUPERVISOR" start; then
    echo "RUSTDESK_RESTART_AFTER_SWAP_FAILURE=ATTEMPTED"
    "$SUPERVISOR" status 2>&1 || true
  else
    echo "RUSTDESK_RESTART_AFTER_SWAP_FAILURE=FAILED"
  fi
  echo "FAIL: candidate swap failed; original live library was retained and RustDesk restart was attempted."
  exit 31
fi
installed_sha="$(sha256sum "$TARGET" | awk '{print $1}')"
if [[ "$installed_sha" != "$EXPECTED_SHA256" ]]; then
  if ! rollback_stock; then
    echo "FAIL: installed hash mismatch; automatic stock rollback INCOMPLETE."
    exit 30
  fi
  echo "FAIL: installed hash mismatch; stock library restored."
  exit 27
fi

# Restart only the RustDesk chroot supervisor; VNC/X11 and loopback rendezvous stay up.
if ! "$SUPERVISOR" start; then
  if ! rollback_stock; then
    echo "FAIL: supervisor start failed; automatic stock rollback INCOMPLETE."
    exit 30
  fi
  echo "FAIL: RustDesk supervisor did not start; stock library restored."
  exit 28
fi
sleep 3
status="$("$SUPERVISOR" status 2>&1 || true)"
printf '%s\n' "$status"
for required in \
  'RUSTDESK_SERVER=RUNNING' \
  'RUSTDESK_MAIN_IPC=READY' \
  'RUSTDESK_DISPLAY=READY'; do
  if ! grep -qF "$required" <<<"$status"; then
    if ! rollback_stock; then
      echo "FAIL: health marker missing: $required; automatic stock rollback INCOMPLETE."
      exit 30
    fi
    echo "FAIL: required RustDesk health marker missing: $required; stock library restored."
    exit 29
  fi
done
if ! grep -Eq 'RUSTDESK_GUI=(RUNNING|SKIPPED_HEADLESS|SKIPPED_LOW_MEMORY)' <<<"$status"; then
  if ! rollback_stock; then
    echo "FAIL: health marker missing: RUSTDESK_GUI; automatic stock rollback INCOMPLETE."
    exit 30
  fi
  echo "FAIL: required RustDesk health marker missing: RUSTDESK_GUI; stock library restored."
  exit 29
fi
if grep -qF 'RUSTDESK_GUI=RUNNING' <<<"$status" && ! grep -qF 'RUSTDESK_APPINDICATOR=READY' <<<"$status"; then
  if ! rollback_stock; then
    echo "FAIL: health marker missing: RUSTDESK_APPINDICATOR=READY; automatic stock rollback INCOMPLETE."
    exit 30
  fi
  echo "FAIL: required RustDesk health marker missing: RUSTDESK_APPINDICATOR=READY; stock library restored."
  exit 29
fi

# Verify that a fresh server process mapped the exact installed library (not a stale/deleted mapping).
new_server_pid="$(sed -n 's/^RUSTDESK_SERVER=RUNNING pid=\([0-9][0-9]*\)$/\1/p' <<<"$status" | head -n 1)"
if [[ -z "$new_server_pid" || ( -n "$old_server_pid" && "$new_server_pid" == "$old_server_pid" ) ]]; then
  if ! rollback_stock; then
    echo "FAIL: server PID did not change; automatic stock rollback INCOMPLETE."
    exit 30
  fi
  echo "FAIL: server PID did not change; stock library restored."
  exit 29
fi
# The target process runs as KSU root; read proc maps through the same root bridge.
if ! verify_mapping "$new_server_pid"; then
  if ! rollback_stock; then
    echo "FAIL: candidate library mapping not verified; automatic stock rollback INCOMPLETE."
    exit 30
  fi
  echo "FAIL: candidate library mapping not verified; stock library restored."
  exit 29
fi
echo "RUSTDESK_LIBRARY_MAPPING=VERIFIED pid=$new_server_pid"

echo "RUSTDESK_LIBRARY_INSTALL=PASS"
echo "INSTALLED_SHA256=$installed_sha"
echo "STOCK_BACKUP=$BACKUP"
echo "FIRST_FRAME=NOT_YET_VERIFIED"
