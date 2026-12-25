#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INIT="$ROOT/init"
full="$(grep -n '^# FULL_PROFILE_BEGIN:' "$INIT" | head -1 | cut -d: -f1)"
broker="$(grep -n '^reconcile_disu_broker$' "$INIT" | head -1 | cut -d: -f1)"
manager="$(grep -n 'DISU Manager PackageManager UID registered' "$INIT" | head -1 | cut -d: -f1)"
dns="$(grep -n 'DNS_OUTPUT=' "$INIT" | head -1 | cut -d: -f1)"
ksu="$(awk -v start="$full" 'NR >= start && /bash "\$KSU_PREFLIGHT" --ensure/ {print NR; exit}' "$INIT")"
[ -n "$full" ] && [ -n "$broker" ] && [ -n "$manager" ] && [ -n "$dns" ] && [ -n "$ksu" ]
[ "$full" -lt "$broker" ]
[ "$broker" -lt "$dns" ]
[ "$manager" -lt "$dns" ]
[ "$dns" -lt "$ksu" ]
echo "INIT_ORDER_TEST_PASS: opt-in full profile retains Overlay/hosts -> DISU/Manager -> DNS -> KernelSU order"
