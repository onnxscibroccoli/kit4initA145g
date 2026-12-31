#!/bin/sh
set -eu
ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/krdnh"
[ -x "$SCRIPT" ] || { echo 'krdnh missing or not executable' >&2; exit 1; }
bash -n "$SCRIPT"
# One authoritative desktop manager: krdnh delegates to the locked start wrapper.
grep -Fq 'START_SCRIPT="${KRDNH_START_SCRIPT:-$REPO/scripts/nethunter-rustdesk-start.sh}"' "$SCRIPT"
grep -Fq 'desktop_status_ok()' "$SCRIPT"
grep -Fq '"$START_SCRIPT" status' "$SCRIPT"
grep -Fq '"$START_SCRIPT" start' "$SCRIPT"
grep -Fq 'ensure_desktop_stack' "$SCRIPT"
grep -Fq 'ensure_rustdesk_boot_init' "$SCRIPT"
grep -Fq '"$RUST_INIT" start' "$SCRIPT"
grep -Fq "u:r:ksu:s0" "$SCRIPT"
grep -Fq 'RUSTDESK_BOOT_INIT=READY' "$SCRIPT"
grep -Fq 'RUSTDESK_BOOT_INIT=ALREADY_READY' "$SCRIPT"
grep -Fq 'RUSTDESK_EXECUTION_MODE=ROOTLESS_PROOT' "$SCRIPT"
grep -Fq 'KRDNH_STATUS=READY_ROOTLESS' "$SCRIPT"
grep -Fq 'pty_smoke()' "$SCRIPT"
grep -Fq 'RUSTDESK_DESKTOP_STACK=READY' "$SCRIPT"
if grep -Eq 'ensure_xvnc|ensure_server|start_xvnc\(' "$SCRIPT"; then
  echo 'krdnh must not own VNC or RustDesk server lifecycle' >&2
  exit 1
fi
# Supervised relay processes must not be raced by direct detached launches.
grep -Fq 'direct fallback disabled' "$SCRIPT"
grep -Fq 'BLOCKED_CURRENT_BOOT_AUTH_REQUIRED' "$SCRIPT"
grep -Fq 'svc_supervised "$name"' "$SCRIPT"
grep -Fq 'relay_ready "$name" "$port"' "$SCRIPT"
grep -Fq 'svc_running "$name"' "$SCRIPT"
# --restart must not stop the desktop behind runit's back.
if grep -A5 -F 'if [ "$MODE" = restart ]; then' "$SCRIPT" | grep -Eq 'stop_server|stop_xvnc'; then
  echo '--restart must not stop the runit-owned desktop' >&2
  exit 1
fi
echo 'KRDNH_SINGLE_PASS_STATIC=PASS'
