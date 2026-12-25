#!/system/bin/sh
# Broccoli KernelSU policy: enable newly installed modules before ksud rotates
# modules_update into modules during post-fs-data.
#
# KernelSU runs /data/adb/post-fs-data.d before handle_updated_modules().
# Existing disabled state is preserved by handle_updated_modules() from
# /data/adb/modules/<id>/disable. Therefore this only clears a disable marker
# in the update payload when the prior installed module was not disabled.

set -eu
umask 077
LC_ALL=C
export LC_ALL

# Read optional test-only overrides without requiring unset variables in production.
set +u
TEST_MODE="$BROCCOLI_KSU_AUTO_ENABLE_TEST_MODE"
TEST_ADB_DIR="$BROCCOLI_KSU_ADB_DIR"
set -u
if [ "$TEST_MODE" = "1" ]; then
  [ -n "$TEST_ADB_DIR" ] || exit 64
  ADB_DIR="$TEST_ADB_DIR"
else
  ADB_DIR="/data/adb"
fi

MODULE_DIR="$ADB_DIR/modules"
UPDATE_DIR="$ADB_DIR/modules_update"
LOG_FILE="$ADB_DIR/broccoli-auto-enable-modules.log"

log() {
  printf 'BROCCOLI_KSU_AUTO_ENABLE:%s %s\n' \
    "$(date '+%Y-%m-%dT%H:%M:%S%z' 2>/dev/null || date)" "$*" >> "$LOG_FILE"
}

[ -d "$UPDATE_DIR" ] || exit 0

for updated in "$UPDATE_DIR"/*; do
  [ -d "$updated" ] || continue
  [ -f "$updated/module.prop" ] || continue

  id="$(basename "$updated")"
  case "$id" in
    [A-Za-z][A-Za-z0-9._-]* ) ;;
    *)
      log "SKIP_INVALID_ID id=$id"
      continue
      ;;
  esac
  case "$id" in
    *[!A-Za-z0-9._-]*)
      log "SKIP_INVALID_ID id=$id"
      continue
      ;;
  esac

  # Never interfere with a pending uninstall.
  if [ -e "$updated/remove" ] || [ -e "$MODULE_DIR/$id/remove" ]; then
    log "SKIP_PENDING_REMOVE id=$id"
    continue
  fi

  [ -e "$updated/disable" ] || continue

  # A prior user disable is authoritative. KernelSU's update rotation copies
  # this old marker to the new directory, even if the update payload differs.
  if [ -e "$MODULE_DIR/$id/disable" ]; then
    log "PRESERVE_USER_DISABLED id=$id"
    continue
  fi

  if rm -f "$updated/disable"; then
    log "AUTO_ENABLED_NEW_OR_ACTIVE_UPDATE id=$id"
  else
    log "ERROR_REMOVE_DISABLE id=$id"
    exit 1
  fi
done

exit 0
