#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HELPER="$ROOT/scripts/disu-register-manager-uid"
grep -Fq 'dexec -d shell /system/bin/sh -c' "$HELPER"
grep -Fq '/system/bin/cmd package list packages -U' "$HELPER"
grep -Fq 'manager-uid --uid "$UID_VALUE"' "$HELPER"
grep -Fq 'manager_uid=$UID_VALUE' "$HELPER"
! grep -Fq 'dexec toolbox' "$HELPER"
echo "DISU_MANAGER_UID_HELPER_STATIC_TEST_PASS"
