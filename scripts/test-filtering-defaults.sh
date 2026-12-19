#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INIT="$ROOT/init"
DOC="$ROOT/docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md"
AGENT="$ROOT/agent.md"
INSTRUCTIONS="$ROOT/instructions.md"

require_file() {
  test -s "$1" || { echo "FAIL missing/empty: $1" >&2; exit 1; }
}
require_text() {
  local file="$1" text="$2"
  grep -Fq -- "$text" "$file" || { echo "FAIL expected '$text' in $file" >&2; exit 1; }
}
for f in "$INIT" "$DOC" "$AGENT" "$INSTRUCTIONS"; do require_file "$f"; done
bash -n "$INIT"

# The bootstrap must never expose a normal filtering disable or stock fallback.
if grep -nE -- '--disable-hosts|DISABLE_HOSTS|STOCK_HOSTS_SHA|umount /system/etc/hosts|umount /system/etc([[:space:]]|$)' "$INIT"; then
  echo "FAIL: init contains a hosts-disable/unmount/stock-fallback path" >&2
  exit 1
fi
require_text "$INIT" 'mount --bind "$HOSTS_FILE" /system/etc/hosts'
require_text "$INIT" 'BROCCOLI_DNS_START_VERIFIED'
require_text "$INIT" 'bash "$DNS_START"'
require_text "$INIT" 'adservice.google.com'
require_text "$INIT" 'example.com'

# Docs must describe the mandatory defaults and external module ecosystems.
require_text "$DOC" 'mandatory default-on'
require_text "$DOC" 'KernelSU Modules catalog'
require_text "$DOC" 'Magisk Modules Alt Repo JSON v2'
require_text "$DOC" 'GUI superuser request flow'
require_text "$AGENT" 'There is no normal'
require_text "$INSTRUCTIONS" 'There is no normal opt-out'

echo "FILTERING_DEFAULTS_REGRESSION_PASS"
