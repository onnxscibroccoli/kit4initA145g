#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INIT="$ROOT/init"
broker="$(grep -n '^reconcile_disu_broker$' "$INIT" | head -1 | cut -d: -f1)"
manager="$(grep -n 'DISU Manager PackageManager UID registered' "$INIT" | head -1 | cut -d: -f1)"
dns="$(grep -n 'DNS_OUTPUT=' "$INIT" | head -1 | cut -d: -f1)"
ksu="$(grep -n 'bash "\$KSU_PREFLIGHT" --ensure' "$INIT" | head -1 | cut -d: -f1)"
[ -n "$broker" ] && [ -n "$manager" ] && [ -n "$dns" ] && [ -n "$ksu" ]
[ "$broker" -lt "$dns" ]
[ "$manager" -lt "$dns" ]
[ "$dns" -lt "$ksu" ]
echo "INIT_ORDER_TEST_PASS: DirtyInit -> Overlay/hosts -> DISU broker/Manager UID -> DNS -> KernelSU DEXEC"
