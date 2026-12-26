#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/initrdknh"
RUST_INIT="$ROOT/scripts/rust-init"
fail() { echo "FAIL: $*" >&2; exit 1; }

bash -n "$SCRIPT" || fail "initrdknh syntax"
grep -Fq 'CORE_INIT="$HOME_TERMUX/init"' "$SCRIPT" || fail "canonical ~/init"
grep -Fq '"$CORE_INIT"' "$SCRIPT" || fail "core init execution"
grep -Fq '"$RUST_INIT" start' "$SCRIPT" || fail "manual rust-init start"
grep -Fq '[[ "$ACTION" == "start" ]]' "$SCRIPT" || fail "rust-init install must be start-only"
grep -Fq 'existing rust-init path is not a regular executable' "$SCRIPT" || fail "preserve existing rust-init file"
grep -Fq 'authorized_boot_id' "$RUST_INIT" || fail "per-boot authorization marker"
grep -Fq 'current_boot' "$RUST_INIT" || fail "boot-id comparison"
grep -Fq 'ACTION="${1:-start}"' "$SCRIPT" || fail "manual default action"
! grep -Eqi '\\.termux/boot|termux-boot|BOOT_COMPLETED|boot receiver' "$SCRIPT" || fail "boot hook reference"
! grep -Eqi 'sv up|nohup .*rustdesk|rustdesk --server|hbbs|hbbr' "$SCRIPT" || fail "direct daemon launch in wrapper"
grep -Fq 'exec "$RUST_INIT" status' "$SCRIPT" || fail "status must be read-only"
grep -Fq 'exec "$RUST_INIT" stop' "$SCRIPT" || fail "stop path"
echo "INITRDKNH_STATIC=PASS"
