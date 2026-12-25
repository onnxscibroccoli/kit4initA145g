#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home/.cache"

cat > "$TMP/dirtyinit" <<'SH'
#!/bin/sh
case "$1" in
  id) echo 'uid=0(root) gid=0(root) context=u:r:init:s0' ;;
  *) exit 0 ;;
esac
SH
cat > "$TMP/loader" <<'SH'
#!/bin/sh
case "$*" in
  *--probe-only*)
    if [ -f "$KSU_TEST_LKM_LOADED" ]; then echo 'HAS_KSU_BEFORE=1'; else echo 'HAS_KSU_BEFORE=0'; fi
    ;;
  *)
    if [ -f "$KSU_TEST_LKM_LOADED" ]; then
      echo 'HAS_KSU_BEFORE=1'
      echo 'KSU_A146U:ALREADY_LOADED'
    else
      touch "$KSU_TEST_LKM_LOADED"
      echo 'LOAD_RC=0'
      echo 'HAS_KSU_AFTER=1'
    fi
    ;;
esac
SH
cat > "$TMP/su" <<'SH'
#!/bin/sh
case "$*" in
  *post-fs-data*)
    [ "${KSU_TEST_POST_FS_DATA_FAIL:-0}" != 1 ] || exit 42
    echo 'KSUD_POST_FS_DATA_TEST_OK'
    exit 0
    ;;
  *system_server*) cat "$KSU_TEST_SUI_STATE"; exit 0 ;;
  *pidof*zygisk-ptrace64*) exit 1 ;;
  *late-load*) echo 'KSUD_LATE_LOAD_TEST_OK'; exit 0 ;;
esac
if [ "${KSU_TEST_SU_DAEMON:-0}" = 1 ]; then
  (sleep 5) &
  echo "$!" >> "$KSU_TEST_DAEMON_PID_FILE"
fi
if [ "${KSU_TEST_SU_FAIL:-0}" = 1 ] && [ ! -f "${KSU_TEST_LKM_LOADED:-/nonexistent}" ]; then exit 1; fi
cat "$KSU_TEST_SU_OUTPUT"
SH
cat > "$TMP/rish-good" <<'SH'
#!/bin/sh
echo 'SUI_RISH_OK'
SH
cat > "$TMP/rish-unavailable" <<'SH'
#!/bin/sh
echo 'Server is not running' >&2
exit 1
SH
cat > "$TMP/rish-hang" <<'SH'
#!/bin/sh
exec sleep 10
SH
chmod 0755 "$TMP/dirtyinit" "$TMP/loader" "$TMP/su" "$TMP/rish-good" "$TMP/rish-unavailable" "$TMP/rish-hang"
cp "$TMP/dirtyinit" "$TMP/home/dirtyinit-stable-v2"

cat > "$TMP/ksu-state" <<'EOF'
0
u:r:ksu:s0
mnt:[4026533401]
mnt:[4026533401]
kernelsu 167936 0 - Live 0x0000000000000000 (O)
ksud samsung-v2.2 (uapi: 5)
android15-6.6
EOF

export HOME="$TMP/home"
export BROCCOLI_DEXEC_BIN="$TMP/dirtyinit"
export KSU_LOADER="$TMP/loader"
export KSU_SU_BIN="$TMP/su"
export KSU_SU_CANDIDATES="$TMP/su"
export KSU_TEST_SU_OUTPUT="$TMP/ksu-state"
export KSU_TEST_LKM_LOADED="$TMP/lkm-loaded"
export KSU_SU_TIMEOUT_SECONDS=2
export KSU_RISH_TIMEOUT_SECONDS=1
export KSU_LATE_LOAD_TIMEOUT_SECONDS=10
export KSU_LATE_LOAD_MARKER="$TMP/late-load.marker"
export KSU_LATE_LOAD_LOG="$TMP/late-load.log"
export KSU_POST_FS_DATA_MARKER="$TMP/post-fs-data.marker"
export KSU_POST_FS_DATA_LOG="$TMP/post-fs-data.log"
BOOT_ID_TEST="$(cat /proc/sys/kernel/random/boot_id)"
cat > "$TMP/sui-state" <<EOF
sui_module=present
provider_module=present
current_boot=$BOOT_ID_TEST
system_server_pid=1518
monitor_pid=3136
socket_state=present
kernel_umount_value=Status: disabled
kernel_umount_ownership=managed
marker_boot=$BOOT_ID_TEST
marker_pid=1518
EOF
export KSU_TEST_SUI_STATE="$TMP/sui-state"

# Existing KSU root must not depend on DirtyInit; late-load runs once and
# a missing Sui bridge remains a separate non-fatal acceptance gate.
export KSU_TEST_SU_FAIL=0
export KSU_RISH_BIN="$TMP/rish-unavailable"
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/fast.out"
grep -Fq 'KSU:ROOT_VERIFIED' "$TMP/fast.out"
grep -Fq 'KSU:LATE_LOAD_VERIFIED' "$TMP/fast.out"
grep -Fq 'KSU:POST_FS_DATA_VERIFIED' "$TMP/fast.out"
grep -Fq 'KSU:SUI_SYSTEM_SERVER_INJECTED' "$TMP/fast.out"
grep -Fq 'KSU:SUI_HANDOFF_NOT_PROVEN' "$TMP/fast.out"
[ -f "$KSU_POST_FS_DATA_MARKER" ]
grep -Fq 'KSUD_POST_FS_DATA_TEST_OK' "$KSU_POST_FS_DATA_LOG"
[ -f "$KSU_LATE_LOAD_MARKER" ]
grep -Fq 'KSUD_LATE_LOAD_TEST_OK' "$KSU_LATE_LOAD_LOG"

# A su helper may leave a background child holding stdout open. Capture
# output to a file so command substitution cannot hang waiting for pipe EOF.
export KSU_TEST_SU_DAEMON=1
export KSU_TEST_DAEMON_PID_FILE="$TMP/daemon-pids"
rm -f "$KSU_LATE_LOAD_MARKER" "$KSU_TEST_DAEMON_PID_FILE"
daemon_start=$SECONDS
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/daemon-capture.out"
daemon_elapsed=$((SECONDS-daemon_start))
[ "$daemon_elapsed" -lt 5 ]
grep -Fq 'KSU:ROOT_VERIFIED' "$TMP/daemon-capture.out"
grep -Fq 'KSU:LATE_LOAD_VERIFIED' "$TMP/daemon-capture.out"
while read -r daemon_pid; do kill "$daemon_pid" 2>/dev/null || true; done < "$KSU_TEST_DAEMON_PID_FILE"
export KSU_TEST_SU_DAEMON=0

# A responsive Sui rish endpoint is reported separately from KSU root.
export KSU_RISH_BIN="$TMP/rish-good"
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/sui.out"
grep -Fq 'KSU:POST_FS_DATA_ALREADY_RUN' "$TMP/sui.out"
grep -Fq 'KSU:SUI_SYSTEM_SERVER_INJECTED' "$TMP/sui.out"
grep -Fq 'KSU:SUI_RISH_RESPONDING' "$TMP/sui.out"

# Global kernel_umount is distinct from per-app umount_modules. Enabled must
# block Sui injection acceptance without changing the feature.
sed 's/kernel_umount_value=Status: disabled/kernel_umount_value=Status: enabled/' "$TMP/sui-state" > "$TMP/sui-state-enabled"
export KSU_TEST_SUI_STATE="$TMP/sui-state-enabled"
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/kernel-umount-enabled.out" 2>&1
grep -Fq 'KSU:SUI_KERNEL_UMOUNT_NOT_READY' "$TMP/kernel-umount-enabled.out"
if grep -Fq 'KSU:SUI_SYSTEM_SERVER_INJECTED' "$TMP/kernel-umount-enabled.out"; then
  echo 'FAIL: Sui injection accepted while kernel_umount is enabled' >&2
  exit 1
fi
export KSU_TEST_SUI_STATE="$TMP/sui-state"

# KSU-only recovery explicitly skips the Sui/rish probe without changing KSU.
export KSU_SKIP_SUI_CHECK=1
export KSU_RISH_BIN="$TMP/rish-good"
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/sui-skipped.out"
grep -Fq 'KSU:SUI_ZYGISK_CHECK_SKIPPED' "$TMP/sui-skipped.out"
grep -Fq 'KSU:SUI_CHECK_SKIPPED' "$TMP/sui-skipped.out"
! grep -Fq 'KSU:SUI_DIAGNOSTIC' "$TMP/sui-skipped.out"
! grep -Fq 'KSU:SUI_RISH_RESPONDING' "$TMP/sui-skipped.out"
unset KSU_SKIP_SUI_CHECK

# If KSU root is not yet available, the native loader runs only after the
# DirtyInit init-context gate; the resulting su root is then verified.
rm -f "$KSU_LATE_LOAD_MARKER" "$KSU_TEST_LKM_LOADED"
export KSU_TEST_SU_FAIL=1
export KSU_RISH_BIN="$TMP/rish-unavailable"
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/fallback.out"
grep -Fq 'KSU:INIT_CONTEXT_VERIFIED' "$TMP/fallback.out"
grep -Fq 'HAS_KSU_AFTER=1' "$TMP/fallback.out"
grep -Fq 'KSU:ROOT_VERIFIED' "$TMP/fallback.out"
grep -Fq 'KSU:LATE_LOAD_VERIFIED' "$TMP/fallback.out"

# check-only must not load the LKM or run late-load; it uses the non-mutating
# native probe and leaves root handoff explicitly unproven.
rm -f "$KSU_LATE_LOAD_MARKER" "$KSU_TEST_LKM_LOADED"
touch "$KSU_TEST_LKM_LOADED"
cat > "$TMP/su-stub" <<'SH'
#!/bin/sh
echo 'No su program found on this device.'
exit 1
SH
chmod 0755 "$TMP/su-stub"
export KSU_SU_BIN="$TMP/su-stub"
export KSU_SU_CANDIDATES="$TMP/su-stub"
export KSU_TEST_SU_FAIL=1
bash "$ROOT/scripts/kernelsu-preflight.sh" --check-only > "$TMP/check.out"
grep -Fq 'HAS_KSU_BEFORE=1' "$TMP/check.out"
grep -Fq 'KSU:ROOT_HANDOFF_NOT_PROVEN' "$TMP/check.out"
[ ! -f "$KSU_LATE_LOAD_MARKER" ]

# A stuck rish endpoint is bounded and cannot hang initialization.
export KSU_SU_BIN="$TMP/su"
export KSU_SU_CANDIDATES="$TMP/su"
export KSU_TEST_SU_FAIL=0
export KSU_RISH_BIN="$TMP/rish-hang"
export KSU_LATE_LOAD_MARKER="$TMP/late-load.marker"
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/hang.out"
grep -Fq 'KSU:SUI_HANDOFF_NOT_PROVEN' "$TMP/hang.out"

# A live LKM with no usable su binary is a distinct, non-fatal bootstrap state.
cat > "$TMP/su-stub" <<'SH'
#!/bin/sh
echo 'No su program found on this device.'
exit 1
SH
chmod 0755 "$TMP/su-stub"
export KSU_SU_BIN="$TMP/su-stub"
export KSU_SU_CANDIDATES="$TMP/su-stub"
export KSU_TEST_SU_FAIL=1
export KSU_LKM_MARKER="$TMP/lkm-only.marker"
rm -f "$KSU_LATE_LOAD_MARKER" "$KSU_LKM_MARKER"
touch "$KSU_TEST_LKM_LOADED"
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/lkm-only.out"
grep -Fq 'KSU:LKM_ALREADY_ACTIVE' "$TMP/lkm-only.out"
grep -Fq 'KSU:ROOT_SHELL_PENDING' "$TMP/lkm-only.out"
grep -Fq 'KSU:INITIALIZED_PARTIAL' "$TMP/lkm-only.out"
[ -f "$KSU_LKM_MARKER" ]
[ ! -f "$KSU_LATE_LOAD_MARKER" ]

echo 'KERNELSU_PREFLIGHT_TESTS_PASS: KSU-su root, post-fs-data before late-load, Sui injection marker, init-context fallback, bounded rish, check-only'
