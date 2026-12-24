#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
ADB="$TMP/adb"
mkdir -p "$ADB/modules" "$ADB/modules_update"

# New install: the placeholder has no prior disable marker.
mkdir -p "$ADB/modules/newmodule" "$ADB/modules_update/newmodule"
printf 'id=newmodule\nname=New module\n' > "$ADB/modules_update/newmodule/module.prop"
printf 'id=newmodule\nname=New module\n' > "$ADB/modules/newmodule/module.prop"
touch "$ADB/modules/newmodule/update" "$ADB/modules_update/newmodule/disable"

# Existing active module update: remove a staged disable marker.
mkdir -p "$ADB/modules/activeupdate" "$ADB/modules_update/activeupdate"
printf 'id=activeupdate\n' > "$ADB/modules_update/activeupdate/module.prop"
printf 'id=activeupdate\n' > "$ADB/modules/activeupdate/module.prop"
touch "$ADB/modules/activeupdate/update" "$ADB/modules_update/activeupdate/disable"

# Existing user-disabled module: preserve old and staged markers.
mkdir -p "$ADB/modules/userdisabled" "$ADB/modules_update/userdisabled"
printf 'id=userdisabled\n' > "$ADB/modules_update/userdisabled/module.prop"
printf 'id=userdisabled\n' > "$ADB/modules/userdisabled/module.prop"
touch "$ADB/modules/userdisabled/disable" "$ADB/modules/userdisabled/update"
touch "$ADB/modules_update/userdisabled/disable"

# Pending uninstall must not be changed.
mkdir -p "$ADB/modules/pendingremove" "$ADB/modules_update/pendingremove"
printf 'id=pendingremove\n' > "$ADB/modules_update/pendingremove/module.prop"
touch "$ADB/modules/pendingremove/remove" "$ADB/modules_update/pendingremove/disable"

# Invalid / incomplete payloads are ignored.
mkdir -p "$ADB/modules_update/no-prop" "$ADB/modules_update/.badid"
touch "$ADB/modules_update/no-prop/disable" "$ADB/modules_update/.badid/disable"
printf 'id=.badid\n' > "$ADB/modules_update/.badid/module.prop"

BROCCOLI_KSU_AUTO_ENABLE_TEST_MODE=1 \
BROCCOLI_KSU_ADB_DIR="$ADB" \
  bash "$ROOT/scripts/ksu-auto-enable-modules.sh"

[ ! -e "$ADB/modules_update/newmodule/disable" ]
[ ! -e "$ADB/modules_update/activeupdate/disable" ]
[ -e "$ADB/modules/userdisabled/disable" ]
[ -e "$ADB/modules_update/userdisabled/disable" ]
[ -e "$ADB/modules/pendingremove/remove" ]
[ -e "$ADB/modules_update/pendingremove/disable" ]
[ -e "$ADB/modules_update/no-prop/disable" ]
[ -e "$ADB/modules_update/.badid/disable" ]

# Idempotent second run.
BROCCOLI_KSU_AUTO_ENABLE_TEST_MODE=1 \
BROCCOLI_KSU_ADB_DIR="$ADB" \
  bash "$ROOT/scripts/ksu-auto-enable-modules.sh"
[ ! -e "$ADB/modules_update/newmodule/disable" ]
[ -e "$ADB/modules/userdisabled/disable" ]

grep -Fq 'AUTO_ENABLED_NEW_OR_ACTIVE_UPDATE id=newmodule' "$ADB/broccoli-auto-enable-modules.log"
grep -Fq 'PRESERVE_USER_DISABLED id=userdisabled' "$ADB/broccoli-auto-enable-modules.log"
grep -Fq 'SKIP_PENDING_REMOVE id=pendingremove' "$ADB/broccoli-auto-enable-modules.log"
grep -Fq 'SKIP_INVALID_ID id=.badid' "$ADB/broccoli-auto-enable-modules.log"

echo 'KSU_AUTO_ENABLE_MODULES_TESTS_PASS: new installs, active updates, preserved user disables, pending removals, invalid payloads, idempotency'
