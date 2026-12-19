#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INIT="$ROOT/init"
DOC="$ROOT/docs/CORE-DEFAULTS-AND-COMPANION-MODULE-MANAGER.md"
AGENT="$ROOT/agent.md"
INSTRUCTIONS="$ROOT/instructions.md"

for f in "$INIT" "$DOC" "$AGENT" "$INSTRUCTIONS"; do
  test -s "$f" || { echo "FAIL missing/empty: $f" >&2; exit 1; }
done
bash -n "$INIT"

# The bootstrap must never expose a normal filtering disable or stock fallback.
if grep -nE -- '--disable-hosts|DISABLE_HOSTS|STOCK_HOSTS_SHA|umount /system/etc/hosts|umount /system/etc([[:space:]]|$)' "$INIT"; then
  echo "FAIL: init contains a hosts-disable/unmount/stock-fallback path" >&2
  exit 1
fi
grep -Fq 'mount --bind "$HOSTS_FILE" /system/etc/hosts' "$INIT"
grep -Fq 'BROCCOLI_DNS_START_VERIFIED' "$INIT"
grep -Fq 'bash "$DNS_START"' "$INIT"
grep -Fq 'adservice.google.com' "$INIT"
grep -Fq 'example.com' "$INIT"

# Docs must describe the mandatory defaults and external module ecosystems.
grep -Fq 'mandatory default-on' "$DOC"
grep -Fq 'KernelSU Modules catalog' "$DOC"
grep -Fq 'Magisk Modules Alt Repo JSON v2' "$DOC"
grep -Fq 'GUI superuser request flow' "$DOC"
grep -Fq 'no normal opt-out' "$AGENT" || grep -Fq 'There is no normal' "$AGENT"
grep -Fq 'There is no normal opt-out' "$INSTRUCTIONS"

echo "FILTERING_DEFAULTS_REGRESSION_PASS"
