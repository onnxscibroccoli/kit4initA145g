#!/data/data/com.termux/files/usr/bin/sh
set -eu
ROOT="$(CDPATH= cd "$(dirname "$0")/.." && pwd)"
sh -n "$ROOT/scripts/nethunter-rustdesk-local.sh"
sh -n "$ROOT/scripts/nethunter-rustdesk-install-server.sh"
grep -F 'BROCCOLI_RD_LOCAL' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'id_ed25519.pub' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'sv up "$HBBS_SERVICE"' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'sv down "$HBBR_SERVICE"' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F 'runit supervise sockets did not appear' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
if grep -F 'setsid' "$ROOT/scripts/nethunter-rustdesk-local.sh"; then echo 'Detached-process launcher must not be used' >&2; exit 1; fi
grep -F -- '-k "$PUB"' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F '127.0.0.1:21117' "$ROOT/scripts/nethunter-rustdesk-local.sh" >/dev/null
grep -F '6a4ae3c5ca257a4278ded72fd17eb2ca4eeb0356a5425e63a3e7fcb0ec6c155c' "$ROOT/scripts/nethunter-rustdesk-install-server.sh" >/dev/null
if grep -E 'RustDesk2\.toml|vnc-password|OAuth|token=' "$ROOT/scripts/"nethunter-rustdesk-*.sh; then
  echo "Potential secret/config path embedded in scripts" >&2
  exit 1
fi
echo "NETHUNTER_RUSTDESK_STATIC_TESTS=PASS"
