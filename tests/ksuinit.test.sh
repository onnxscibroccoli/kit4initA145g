#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/cache"

cat > "$TMP/dirtyinit" <<'SH'
#!/bin/sh
[ "$1" = id ] || exit 0
[ "${KSU_TEST_DIRTYINIT_FAIL:-0}" != 1 ] || exit 1
echo 'uid=0(root) gid=0(root) context=u:r:init:s0'
SH
cat > "$TMP/su" <<'SH'
#!/bin/sh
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
cat > "$TMP/preflight" <<'SH'
#!/bin/sh
echo 'KSU:POST_FS_DATA_VERIFIED'
printf 'ok\n' > "$KSU_POST_FS_DATA_MARKER"
echo 'KSU:LATE_LOAD_VERIFIED'
printf 'ok\n' > "$KSU_LATE_LOAD_MARKER"
SH
cat > "$TMP/init-good" <<'SH'
#!/bin/sh
touch "$KSU_TEST_LKM_LOADED"
bash "$KSU_PREFLIGHT" --ensure
printf 'ok\n' > "$KSU_LATE_LOAD_MARKER"
echo 'KSU:ROOT_VERIFIED'
echo 'KSU:INITIALIZED'
exit 0
SH
cat > "$TMP/init-no-ksu" <<'SH'
#!/bin/sh
echo 'BOOTSTRAP COMPLETE'
exit 0
SH
chmod 0755 "$TMP/dirtyinit" "$TMP/su" "$TMP/rish-good" "$TMP/rish-unavailable" "$TMP/rish-hang" "$TMP/preflight" "$TMP/init-good" "$TMP/init-no-ksu"
cp "$TMP/dirtyinit" "$TMP/home/dirtyinit-stable-v2"
chmod 0755 "$TMP/home/dirtyinit-stable-v2"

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
export TMPDIR="$TMP/cache"
export KSU_DIRTYINIT="$TMP/dirtyinit"
export KSU_SU_BIN="$TMP/su"
export KSU_SU_CANDIDATES="$TMP/su"
export KSU_TEST_SU_OUTPUT="$TMP/ksu-state"
export KSU_TEST_LKM_LOADED="$TMP/lkm-loaded"
export KSU_PREFLIGHT="$TMP/preflight"
export KSU_LATE_LOAD_MARKER="$TMP/late-load.marker"
export KSU_POST_FS_DATA_MARKER="$TMP/post-fs-data.marker"
export KSU_LKM_MARKER="$TMP/lkm-only.marker"
export KSU_INIT_ENTRYPOINT="$TMP/init-good"
export BROCCOLI_INIT_PROFILE=full
export KSUINIT_SU_TIMEOUT_SECONDS=2
export KSUINIT_RISH_TIMEOUT_SECONDS=1

# A lock left behind by a killed process or prior boot is reclaimed only
# when its PID/boot metadata is stale and no other ksuinit process is active.
mkdir -p "$HOME/.cache/ksuinit.lock"
printf '99999999\n' > "$HOME/.cache/ksuinit.lock/pid"
printf 'stale-boot-id\n' > "$HOME/.cache/ksuinit.lock/boot_id"

# Full fast path: KSU root, late-load marker, and Sui rish all healthy.
export KSU_TEST_SU_FAIL=0
export KSU_RISH_BIN="$TMP/rish-good"
touch "$KSU_LATE_LOAD_MARKER"
rm -f "$KSU_POST_FS_DATA_MARKER"
bash "$ROOT/scripts/ksuinit" > "$TMP/full.out" 2>&1
grep -Fq 'KSUINIT:KSU_ROOT_VERIFIED' "$TMP/full.out"
grep -Fq 'KSUINIT:LATE_LOAD_START' "$TMP/full.out"
[ -f "$KSU_POST_FS_DATA_MARKER" ]
grep -Fq 'KSUINIT:COMPLETE' "$TMP/full.out"
[ ! -e "$HOME/.cache/ksuinit.lock" ]
[ -f "$HOME/.ksu-env.sh" ]
grep -Fq 'export KSU_ROOT_VECTOR=kernelsu' "$HOME/.ksu-env.sh"
grep -Fq "export KSU_DIRTYINIT=$TMP/dirtyinit" "$HOME/.ksu-env.sh"
grep -Fq "export BROCCOLI_DEXEC_BIN=$TMP/home/dirtyinit-stable-v2" "$HOME/.ksu-env.sh"
[ ! -e "$TMP/ksuinit.log" ]
# A second invocation with the current-boot marker is idempotent.
bash "$ROOT/scripts/ksuinit" > "$TMP/repeat.out" 2>&1
grep -Fq 'KSUINIT:LATE_LOAD_ALREADY_RUN' "$TMP/repeat.out"
! grep -Fq 'KSUINIT:LATE_LOAD_START' "$TMP/repeat.out"

# KSU root is healthy but Sui is not: report SUI_PENDING and do not rerun init.
rm -f "$KSU_LATE_LOAD_MARKER"
touch "$KSU_LATE_LOAD_MARKER"
export KSU_RISH_BIN="$TMP/rish-unavailable"
rc=0
bash "$ROOT/scripts/ksuinit" > "$TMP/pending.out" 2>&1 || rc=$?
[ "$rc" -eq 0 ]
grep -Fq 'KSUINIT:SUI_PENDING' "$TMP/pending.out"
[ ! -e "$TMP/ksuinit.log" ]

# If late-load has not run, fast path invokes the tracked preflight once.
rm -f "$KSU_LATE_LOAD_MARKER"
rc=0
bash "$ROOT/scripts/ksuinit" > "$TMP/late.out" 2>&1 || rc=$?
[ "$rc" -eq 0 ]
grep -Fq 'KSUINIT:LATE_LOAD_START' "$TMP/late.out"
[ -f "$KSU_LATE_LOAD_MARKER" ]

# Fallback: no KSU su yet, but DirtyInit init context can run canonical init.
rm -f "$KSU_LATE_LOAD_MARKER" "$KSU_TEST_LKM_LOADED"
export KSU_TEST_SU_FAIL=1
export KSU_RISH_BIN="$TMP/rish-unavailable"
rc=0
bash "$ROOT/scripts/ksuinit" > "$TMP/fallback.out" 2>&1 || rc=$?
[ "$rc" -eq 0 ]
grep -Fq 'KSUINIT:DIRTYINIT_SELECTED' "$TMP/fallback.out"
grep -Fq 'KSUINIT:SUI_PENDING' "$TMP/fallback.out"
grep -Fq 'export KSU_ROOT_VECTOR=kernelsu' "$HOME/.ksu-env.sh"
grep -Fq "export KSU_DIRTYINIT=$TMP/dirtyinit" "$HOME/.ksu-env.sh"
grep -Fq "export BROCCOLI_DEXEC_BIN=$TMP/home/dirtyinit-stable-v2" "$HOME/.ksu-env.sh"

# A successful init without a verified KSU root shell must fail closed.
rm -f "$KSU_LATE_LOAD_MARKER" "$KSU_TEST_LKM_LOADED"
export KSU_INIT_ENTRYPOINT="$TMP/init-no-ksu"
set +e
bash "$ROOT/scripts/ksuinit" > "$TMP/no-ksu.out" 2>&1
rc=$?
set -e
[ "$rc" -eq 1 ]
grep -Fq 'without a verified KSU LKM or KSU su shell' "$TMP/no-ksu.out"

# Unresponsive rish is bounded; KSU remains verified and Sui is reported pending.
export KSU_TEST_SU_FAIL=0
export KSU_RISH_BIN="$TMP/rish-hang"
touch "$KSU_LATE_LOAD_MARKER"
set +e
bash "$ROOT/scripts/ksuinit" > "$TMP/hang.out" 2>&1
rc=$?
set -e
[ "$rc" -eq 0 ]
grep -Fq 'KSUINIT:SUI_PENDING' "$TMP/hang.out"

# State-aware fallback: DirtyInit is live and KSU LKM is present, but the
# Termux su placeholder is not a KSU root shell. Bootstrap must complete the
# canonical setup and return an explicit ROOT_SHELL_PENDING status, not fail
# before using the available DirtyInit vector.
cat > "$TMP/su-stub" <<'SH'
#!/bin/sh
echo 'No su program found on this device.'
exit 1
SH
cat > "$TMP/preflight-lkm-only" <<'SH'
#!/bin/sh
echo 'KSU:LKM_ALREADY_ACTIVE'
echo 'KSU:ROOT_SHELL_PENDING'
echo 'KSU:INITIALIZED_PARTIAL'
printf 'boot_id=test\\n' > "$KSU_LKM_MARKER"
SH
chmod 0755 "$TMP/su-stub" "$TMP/preflight-lkm-only"
export KSU_SU_BIN="$TMP/su-stub"
export KSU_SU_CANDIDATES="$TMP/su-stub"
export KSU_PREFLIGHT="$TMP/preflight-lkm-only"
export KSU_LKM_MARKER="$TMP/lkm-only.marker"
export KSU_INIT_ENTRYPOINT="$TMP/init-good"
rm -f "$KSU_LKM_MARKER" "$KSU_LATE_LOAD_MARKER"
set +e
bash "$ROOT/scripts/ksuinit" > "$TMP/lkm-only.out" 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ]
grep -Fq 'KSUINIT:DIRTYINIT_SELECTED' "$TMP/lkm-only.out"
grep -Fq 'KSUINIT:ROOT_SHELL_PENDING' "$TMP/lkm-only.out"
grep -Fq 'export KSU_ROOT_VECTOR=dirtyinit-init-context' "$HOME/.ksu-env.sh"
[ -f "$KSU_LKM_MARKER" ]

# KSU su may daemonize and inherit the caller's stdout. The resolver and
# verifier must capture to files rather than wait for an inherited pipe.
export KSU_TEST_SU_DAEMON=1
export KSU_TEST_DAEMON_PID_FILE="$TMP/ksuinit-daemon-pids"
export KSU_TEST_SU_FAIL=0
export KSU_SU_BIN="$TMP/su"
export KSU_SU_CANDIDATES="$TMP/su"
export KSU_RISH_BIN="$TMP/rish-unavailable"
touch "$KSU_LATE_LOAD_MARKER"
daemon_start=$SECONDS
bash "$ROOT/scripts/ksuinit" > "$TMP/daemon-capture.out" 2>&1
daemon_elapsed=$((SECONDS-daemon_start))
[ "$daemon_elapsed" -lt 3 ]
grep -Fq 'KSUINIT:KSU_ROOT_VERIFIED' "$TMP/daemon-capture.out"
while read -r daemon_pid; do kill "$daemon_pid" 2>/dev/null || true; done < "$KSU_TEST_DAEMON_PID_FILE"
export KSU_TEST_SU_DAEMON=0

# The default KSU-only profile must not probe or start the Sui bridge.
export BROCCOLI_INIT_PROFILE=ksu-only
export KSU_RISH_BIN="$TMP/rish-hang"
touch "$KSU_LATE_LOAD_MARKER"
bash "$ROOT/scripts/ksuinit" > "$TMP/sui-skipped.out" 2>&1
grep -Fq 'KSUINIT:SUI_CHECK_SKIPPED' "$TMP/sui-skipped.out"
! grep -Fq 'KSUINIT:SUI_RISH_RESPONDING' "$TMP/sui-skipped.out"
export BROCCOLI_INIT_PROFILE=full

echo 'KSUINIT_TESTS_PASS: KSU-root fast path, Sui pending, late-load marker, DirtyInit fallback, fail-closed, rish timeout'
