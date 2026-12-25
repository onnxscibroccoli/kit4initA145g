#!/data/data/com.termux/files/usr/bin/bash
# KernelSU reconciliation after SamsungRootKit + DirtyInit.
# The firmware-matched LKM is loaded through DirtyInit DEXEC in init context.
# The late-loaded path explicitly runs post-fs-data before late-load so Zygisk
# providers initialize even when the LKM becomes available after normal boot.
# KSU su, global kernel_umount, current-SystemServer injection and Sui/rish are separate gates.
# A disabled kernel_umount value is mandatory before Sui injection is accepted.
# Negative test coverage verifies enabled kernel_umount is rejected.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MODE="${1:---ensure}"
case "$MODE" in
  --ensure|--check-only) ;;
  *) echo "Usage: $0 [--ensure|--check-only]" >&2; exit 64 ;;
esac

DIRTYINIT="${BROCCOLI_DEXEC_BIN:-$HOME/dirtyinit-stable-v2}"
[ -x "$DIRTYINIT" ] || DIRTYINIT="$HOME/dirtyinit"
LOADER="${KSU_LOADER:-$SCRIPT_DIR/kernelsu-a146u-load.sh}"
DEXEC="${KSU_DEXEC_BIN:-$HOME/dirtyinit-stable-v2}"
[ -x "$DEXEC" ] || DEXEC="$DIRTYINIT"
KSU_SU_BIN="${KSU_SU_BIN:-}"
KSU_SU_OVERRIDE="$KSU_SU_BIN"
RISH_BIN="${KSU_RISH_BIN:-$(command -v rish 2>/dev/null || true)}"
KSU_SU_TIMEOUT="${KSU_SU_TIMEOUT_SECONDS:-8}"
RISH_TIMEOUT="${KSU_RISH_TIMEOUT_SECONDS:-5}"
LATE_LOAD_TIMEOUT="${KSU_LATE_LOAD_TIMEOUT_SECONDS:-60}"
POST_FS_DATA_TIMEOUT="${KSU_POST_FS_DATA_TIMEOUT_SECONDS:-60}"
LOADER_TIMEOUT="${KSU_LOADER_TIMEOUT_SECONDS:-240}"
BOOT_ID="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)"
POST_FS_DATA_MARKER="${KSU_POST_FS_DATA_MARKER:-$HOME/.cache/kernelsu-post-fs-data.$BOOT_ID}"
POST_FS_DATA_LOG="${KSU_POST_FS_DATA_LOG:-$HOME/ksu-post-fs-data.$BOOT_ID.log}"
LATE_LOAD_MARKER="${KSU_LATE_LOAD_MARKER:-$HOME/.cache/kernelsu-late-load.$BOOT_ID}"
LATE_LOAD_LOG="${KSU_LATE_LOAD_LOG:-$HOME/ksu-late-load.$BOOT_ID.log}"
LKM_MARKER="${KSU_LKM_MARKER:-$HOME/.cache/kernelsu-lkm.$BOOT_ID}"

log() { printf 'KSU:%s %s\n' "$1" "$2"; }
die() { log FAILED "$*"; exit 1; }
# Resolve only a real KernelSU su shell. The Termux su placeholder is not evidence.
resolve_ksu_su() {
  local candidate probe
  local -a candidates=()
  if [ -n "${KSU_SU_CANDIDATES:-}" ]; then
    IFS=: read -r -a candidates <<< "$KSU_SU_CANDIDATES"
  else
    [ -n "$KSU_SU_OVERRIDE" ] && candidates+=("$KSU_SU_OVERRIDE")
    candidates+=(/data/adb/ksu/bin/su /system/bin/su /system/xbin/su /debug_ramdisk/su)
  [ -n "$(command -v su 2>/dev/null || true)" ] && candidates+=("$(command -v su)")
  fi
  for candidate in "${candidates[@]}"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    probe_file="$(mktemp "${TMPDIR:-$HOME}/.ksu-su-probe.XXXXXX")" || return 1
    if timeout "$KSU_SU_TIMEOUT" "$candidate" -M -c 'id -u; id -Z' >"$probe_file" 2>&1; then
      probe="$(cat "$probe_file" 2>/dev/null || true)"
    else
      rm -f "$probe_file"
      continue
    fi
    rm -f "$probe_file"
    if printf '%s\n' "$probe" | head -n1 | grep -Fxq '0' &&
       printf '%s\n' "$probe" | grep -Fq 'u:r:ksu:s0'; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}
for n in "$KSU_SU_TIMEOUT" "$RISH_TIMEOUT" "$LATE_LOAD_TIMEOUT" "$POST_FS_DATA_TIMEOUT" "$LOADER_TIMEOUT"; do
  case "$n" in ''|*[!0-9]*) die "invalid timeout value: $n" ;; esac
done
[ "$KSU_SU_TIMEOUT" -ge 1 ] && [ "$KSU_SU_TIMEOUT" -le 30 ] || die "KSU_SU_TIMEOUT_SECONDS must be 1..30"
[ "$RISH_TIMEOUT" -ge 1 ] && [ "$RISH_TIMEOUT" -le 30 ] || die "KSU_RISH_TIMEOUT_SECONDS must be 1..30"
[ "$LATE_LOAD_TIMEOUT" -ge 10 ] && [ "$LATE_LOAD_TIMEOUT" -le 180 ] || die "KSU_LATE_LOAD_TIMEOUT_SECONDS must be 10..180"
[ "$POST_FS_DATA_TIMEOUT" -ge 10 ] && [ "$POST_FS_DATA_TIMEOUT" -le 180 ] || die "KSU_POST_FS_DATA_TIMEOUT_SECONDS must be 10..180"
[ "$LOADER_TIMEOUT" -ge 30 ] && [ "$LOADER_TIMEOUT" -le 600 ] || die "KSU_LOADER_TIMEOUT_SECONDS must be 30..600"

verify_ksu_root() {
  KSU_SU_BIN="$(resolve_ksu_su 2>/dev/null || true)"
  [ -n "$KSU_SU_BIN" ] || return 1
  local state state_file uid context self_ns pid1_ns
  state_file="$(mktemp "${TMPDIR:-$HOME}/.ksu-root-state.XXXXXX")" || return 1
  if ! timeout "$KSU_SU_TIMEOUT" "$KSU_SU_BIN" -M -c 'id -u; id -Z; readlink /proc/self/ns/mnt; readlink /proc/1/ns/mnt; grep -E "^kernelsu[[:space:]]" /proc/modules || true; /data/adb/ksud -V; /data/adb/ksud boot-info current-kmi' >"$state_file" 2>&1; then
    rm -f "$state_file"
    return 1
  fi
  state="$(cat "$state_file" 2>/dev/null || true)"
  rm -f "$state_file"
  uid="$(printf '%s\n' "$state" | sed -n '1p')"
  context="$(printf '%s\n' "$state" | sed -n '2p')"
  self_ns="$(printf '%s\n' "$state" | sed -n '3p')"
  pid1_ns="$(printf '%s\n' "$state" | sed -n '4p')"
  [ "$uid" = 0 ] || return 1
  [ "$context" = 'u:r:ksu:s0' ] || return 1
  [ -n "$self_ns" ] && [ "$self_ns" = "$pid1_ns" ] || return 1
  printf '%s\n' "$state" | grep -Eq '^kernelsu[[:space:]]' || return 1
  printf '%s\n' "$state" | grep -Fq 'ksud samsung-v2.2 (uapi: 5)' || return 1
  printf '%s\n' "$state" | grep -Fxq 'android15-6.6' || return 1
  printf '%s\n' "$state"
  log ROOT_VERIFIED "UID=0; u:r:ksu:s0; LKM Live; KMI=android15-6.6; mount namespace matches PID 1"
}

verify_sui_zygisk() {
  [ -n "$KSU_SU_BIN" ] && [ -x "$KSU_SU_BIN" ] || {
    log SUI_ZYGISK_CHECK_UNAVAILABLE "KernelSU su binary unavailable for Sui injection inspection"
    return 1
  }

  local state current_boot system_server_pid monitor_pid socket_state marker_boot marker_pid
  state="$(timeout "$KSU_SU_TIMEOUT" "$KSU_SU_BIN" -M -c '
    [ -d /data/adb/modules/zygisk-sui ] && echo sui_module=present || echo sui_module=missing
    [ -d /data/adb/modules/zygisksu ] && echo provider_module=present || echo provider_module=missing
    printf "current_boot=%s\n" "$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)"
    printf "system_server_pid=%s\n" "$(pidof system_server 2>/dev/null || echo none)"
    printf "monitor_pid=%s\n" "$(pidof zygisk-ptrace64 2>/dev/null || echo none)"
    if [ -S /data/adb/neozygisk/init_monitor ]; then echo socket_state=present; else echo socket_state=missing; fi
    if [ -x /data/adb/modules/zygisksu/bin/zygisk-ptrace64 ]; then
      /data/adb/modules/zygisksu/bin/zygisk-ptrace64 status 2>&1 | sed 's/^/neozygisk_status=/'
    else
      echo neozygisk_status=missing
    fi
    KSUD=/data/adb/ksu/bin/ksud
    [ -x "$KSUD" ] || KSUD=/data/adb/ksud
    if [ -x "$KSUD" ]; then
      "$KSUD" feature list 2>&1 | sed 's/^/ksu_feature=/'
      "$KSUD" feature get kernel_umount 2>&1 | sed 's/^/kernel_umount_value=/'
      "$KSUD" feature check kernel_umount 2>&1 | sed 's/^/kernel_umount_ownership=/'
    else
      echo kernel_umount_value=unknown
      echo kernel_umount_ownership=unknown
    fi
    if [ -r /data/adb/sui/system_server_zygisk ]; then
      printf "marker_boot=%s\n" "$(sed -n "1p" /data/adb/sui/system_server_zygisk)"
      printf "marker_pid=%s\n" "$(sed -n "2p" /data/adb/sui/system_server_zygisk)"
    else
      echo marker_boot=missing
      echo marker_pid=missing
    fi
  ' 2>&1)" || {
    log SUI_ZYGISK_CHECK_FAILED "could not read Sui/NeoZygisk runtime state"
    return 1
  }

  printf '%s\n' "$state" | grep -E '^(neozygisk_status|ksu_feature|kernel_umount_value|kernel_umount_ownership)=' | while IFS= read -r line; do
    log SUI_DIAGNOSTIC "$line"
  done

  local kernel_umount_status kernel_umount_owner
  kernel_umount_status="$(printf '%s\n' "$state" | sed -n 's/^kernel_umount_value=Status: //p' | head -n1)"
  kernel_umount_owner="$(printf '%s\n' "$state" | sed -n 's/^kernel_umount_ownership=//p' | head -n1)"
  if [ "$kernel_umount_status" != disabled ]; then
    log SUI_KERNEL_UMOUNT_NOT_READY "kernel_umount_status=${kernel_umount_status:-unknown}; ownership=${kernel_umount_owner:-unknown}; NeoZygisk requires this global feature disabled"
    return 1
  fi
  log SUI_KERNEL_UMOUNT_DISABLED "kernel_umount feature is disabled; ownership=${kernel_umount_owner:-unknown}"

  printf '%s\n' "$state" | grep -Fxq 'sui_module=present' || {
    log SUI_MODULE_NOT_INSTALLED "zygisk-sui module directory is absent"
    return 1
  }
  printf '%s\n' "$state" | grep -Fxq 'provider_module=present' || {
    log SUI_ZYGISK_PROVIDER_MISSING "NeoZygisk module directory is absent"
    return 1
  }

  current_boot="$(printf '%s\n' "$state" | sed -n 's/^current_boot=//p' | head -n1)"
  system_server_pid="$(printf '%s\n' "$state" | sed -n 's/^system_server_pid=//p' | head -n1)"
  monitor_pid="$(printf '%s\n' "$state" | sed -n 's/^monitor_pid=//p' | head -n1)"
  socket_state="$(printf '%s\n' "$state" | sed -n 's/^socket_state=//p' | head -n1)"
  marker_boot="$(printf '%s\n' "$state" | sed -n 's/^marker_boot=//p' | head -n1)"
  marker_pid="$(printf '%s\n' "$state" | sed -n 's/^marker_pid=//p' | head -n1)"

  if [ -z "$monitor_pid" ] || [ "$monitor_pid" = none ] || [ "$socket_state" != present ]; then
    log SUI_ZYGISK_MONITOR_NOT_READY "monitor_pid=\${monitor_pid:-none}; init_monitor_socket=$socket_state"
    return 1
  fi
  if [ -n "$current_boot" ] && [ "$marker_boot" = "$current_boot" ] &&
     [ -n "$system_server_pid" ] && [ "$marker_pid" = "$system_server_pid" ]; then
    log SUI_SYSTEM_SERVER_INJECTED "current_boot=$current_boot; system_server_pid=$system_server_pid; monitor_pid=$monitor_pid"
    return 0
  fi
  log SUI_SYSTEM_SERVER_INJECTION_PENDING "current_boot=$current_boot; system_server_pid=\${system_server_pid:-none}; marker_boot=\${marker_boot:-missing}; marker_pid=\${marker_pid:-missing}; monitor_pid=$monitor_pid"
  return 1
}

verify_sui_rish() {
  if [ "${KSU_SKIP_SUI_CHECK:-0}" = "1" ]; then
    log SUI_CHECK_SKIPPED "KSU-only recovery profile; Sui bridge is intentionally not probed"
    return 0
  fi
  if [ -n "$RISH_BIN" ] && [ -x "$RISH_BIN" ] &&
     timeout "$RISH_TIMEOUT" "$RISH_BIN" -c 'id -u' >/dev/null 2>&1; then
    log SUI_RISH_RESPONDING "Sui shell/Binder bridge responds to a command"
  else
    log SUI_HANDOFF_NOT_PROVEN "KernelSU runtime is verified; Sui rish/SystemServer bridge is still unavailable"
  fi
}

run_post_fs_data() {
  if [ -f "$POST_FS_DATA_MARKER" ]; then
    log POST_FS_DATA_ALREADY_RUN "current boot post-fs-data marker exists: $POST_FS_DATA_MARKER"
    return 0
  fi

  [ -n "$KSU_SU_BIN" ] && [ -x "$KSU_SU_BIN" ] || die "KernelSU su binary unavailable for ksud post-fs-data"
  mkdir -p "$(dirname "$POST_FS_DATA_MARKER")"

  # If NeoZygisk's post-fs-data hook has already been started manually or by
  # init, do not execute it a second time and create duplicate monitors.
  # A stale socket alone is never sufficient: require a live monitor process.
  if timeout "$KSU_SU_TIMEOUT" "$KSU_SU_BIN" -M -c 'pidof zygisk-ptrace64 >/dev/null 2>&1 && [ -S /data/adb/neozygisk/init_monitor ]' >/dev/null 2>&1; then
    printf 'boot_id=%s\nsource=verified-running-NeoZygisk-monitor\n' "$BOOT_ID" >"$POST_FS_DATA_MARKER.tmp.$"
    chmod 0600 "$POST_FS_DATA_MARKER.tmp.$"
    mv -f "$POST_FS_DATA_MARKER.tmp.$" "$POST_FS_DATA_MARKER"
    log POST_FS_DATA_MONITOR_ALREADY_ACTIVE "NeoZygisk monitor and current-boot socket are present; avoided duplicate hook execution"
    return 0
  fi

  if timeout "$POST_FS_DATA_TIMEOUT" "$KSU_SU_BIN" -M -c 'if [ -x /data/adb/ksu/bin/ksud ]; then /data/adb/ksu/bin/ksud post-fs-data; else /data/adb/ksud post-fs-data; fi' >"$POST_FS_DATA_LOG" 2>&1; then
    cat "$POST_FS_DATA_LOG"
    printf 'boot_id=%s\ncommand=ksud post-fs-data\n' "$BOOT_ID" >"$POST_FS_DATA_MARKER.tmp.$"
    chmod 0600 "$POST_FS_DATA_MARKER.tmp.$"
    mv -f "$POST_FS_DATA_MARKER.tmp.$" "$POST_FS_DATA_MARKER"
    log POST_FS_DATA_VERIFIED "KernelSU post-fs-data module hooks completed"
  else
    rc=$?
    cat "$POST_FS_DATA_LOG" >&2 || true
    die "ksud post-fs-data failed or timed out (rc=$rc); inspect $POST_FS_DATA_LOG"
  fi
}

run_late_load() {
  run_post_fs_data
  if [ -f "$LATE_LOAD_MARKER" ]; then
    log LATE_LOAD_ALREADY_RUN "current boot late-load marker exists: $LATE_LOAD_MARKER"
    return 0
  fi
  [ -n "$KSU_SU_BIN" ] && [ -x "$KSU_SU_BIN" ] || die "KernelSU su binary unavailable for ksud late-load"
  mkdir -p "$(dirname "$LATE_LOAD_MARKER")"
  if timeout "$LATE_LOAD_TIMEOUT" "$KSU_SU_BIN" -M -c '/data/adb/ksud late-load --allow-shell --kmi android15-6.6' >"$LATE_LOAD_LOG" 2>&1; then
    cat "$LATE_LOAD_LOG"
    printf 'boot_id=%s\ncommand=ksud late-load --allow-shell --kmi android15-6.6\n' "$BOOT_ID" >"$LATE_LOAD_MARKER"
    log LATE_LOAD_VERIFIED "KernelSU module mounts and late-load stage scripts completed"
  else
    rc=$?
    cat "$LATE_LOAD_LOG" >&2 || true
    die "ksud late-load failed or timed out (rc=$rc); inspect $LATE_LOAD_LOG"
  fi
}

if [ "$MODE" = "--check-only" ]; then
  if verify_ksu_root; then
    if [ "${KSU_SKIP_SUI_CHECK:-0}" = "1" ]; then
      log SUI_ZYGISK_CHECK_SKIPPED "rollback baseline explicitly suppresses Sui/NeoZygisk runtime probes"
    else
      verify_sui_zygisk || true
    fi
    verify_sui_rish
    exit 0
  fi
  [ -x "$DIRTYINIT" ] || die "DirtyInit relay unavailable for non-mutating native probe"
  [ -x "$LOADER" ] || die "firmware-matched KernelSU loader missing: $LOADER"
  IDENTITY="$("$DIRTYINIT" id 2>&1)" || die "DirtyInit identity check failed: $IDENTITY"
  printf '%s\n' "$IDENTITY" | grep -Fq 'uid=0(root)' || die "DirtyInit relay is not UID 0"
  printf '%s\n' "$IDENTITY" | grep -Fq 'context=u:r:init:s0' || die "DirtyInit relay is not u:r:init:s0"
  LOAD_OUTPUT="$("$LOADER" --probe-only 2>&1)" || { printf '%s\n' "$LOAD_OUTPUT" >&2; die "KernelSU native probe failed"; }
  printf '%s\n' "$LOAD_OUTPUT"
  printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'HAS_KSU_BEFORE=1' || die "KernelSU is not active; --check-only did not insert a module"
  log LKM_VERIFIED "native libksud probe reports HAS_KSU_BEFORE=1; no mutation attempted"
  log ROOT_HANDOFF_NOT_PROVEN "KSU su -M gate did not pass"
  exit 0
fi

# Fast path: use KSU's real su binary only when it proves the KSU domain.
# Otherwise use the verified DirtyInit relay and probe before attempting a load.
if ! verify_ksu_root; then
  [ -x "$DIRTYINIT" ] || die "DirtyInit relay unavailable; run SamsungRootKit and initialize DirtyInit first"
  [ -x "$DEXEC" ] || die "stable DirtyInit DEXEC binary unavailable: $DEXEC"
  [ -x "$LOADER" ] || die "firmware-matched KernelSU loader missing: $LOADER"
  IDENTITY="$("$DIRTYINIT" id 2>&1)" || die "DirtyInit identity check failed: $IDENTITY"
  printf '%s\n' "$IDENTITY" | grep -Fq 'uid=0(root)' || die "DirtyInit relay is not UID 0"
  printf '%s\n' "$IDENTITY" | grep -Fq 'context=u:r:init:s0' || die "DirtyInit relay is not u:r:init:s0"
  log INIT_CONTEXT_VERIFIED "relay=$DIRTYINIT; uid=0 context=u:r:init:s0"

  # The loader already performs its own non-mutating native probe and exits
  # ALREADY_LOADED when appropriate. Invoke it exactly once: probe-only followed
  # by ensure repeats Gate A, artifact staging, and the JNI probe unnecessarily.
  LOAD_OUTPUT="$(timeout "$LOADER_TIMEOUT" "$LOADER" 2>&1)" || { printf '%s\n' "$LOAD_OUTPUT" >&2; die "firmware-matched KernelSU loader failed"; }
  printf '%s\n' "$LOAD_OUTPUT"
  printf '%s\n' "$LOAD_OUTPUT" | grep -Eq 'HAS_KSU_AFTER=1|KSU_A146U:ALREADY_LOADED|KSU_A146U:VERIFIED' ||
    die "loader returned success without explicit active-KernelSU evidence"
  if printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'KSU_A146U:ALREADY_LOADED'; then
    log LKM_ALREADY_ACTIVE "native loader confirmed the current-boot LKM is already loaded"
  else
    log LKM_LOAD_VERIFIED "native loader confirmed HAS_KSU_AFTER=1"
  fi

  if ! verify_ksu_root; then
    mkdir -p "$(dirname "$LKM_MARKER")"
    printf 'boot_id=%s\nsource=DirtyInit DEXEC JNI loader\n' "$BOOT_ID" > "$LKM_MARKER"
    log ROOT_SHELL_PENDING "KernelSU LKM is active, but no working su -M executable is exposed; DirtyInit remains the verified root vector"
    verify_sui_rish
    log INITIALIZED_PARTIAL "LKM verified; KSU su shell and ksud late-load remain pending"
    exit 0
  fi
fi

run_late_load
verify_ksu_root || die "KernelSU root verification failed after ksud late-load"
if [ "${KSU_SKIP_SUI_CHECK:-0}" = "1" ]; then
  log SUI_ZYGISK_CHECK_SKIPPED "rollback baseline explicitly suppresses Sui/NeoZygisk runtime probes"
else
  verify_sui_zygisk || true
fi
verify_sui_rish
log INITIALIZED "KernelSU root and module lifecycle verified; Sui API bridge reported separately"
exit 0
