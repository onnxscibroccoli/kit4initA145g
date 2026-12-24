#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/cache"

cat > "$TMP/dirtyinit" <<'SH'
#!/bin/sh
[ "$1" = id ] || exit 0
if [ "${KSU_TEST_DIRTYINIT_FAIL:-0}" = 1 ]; then exit 1; fi
echo 'uid=0(root) gid=0(root) context=u:r:init:s0'
SH
cat > "$TMP/rish-unavailable" <<'SH'
#!/bin/sh
echo 'Server is not running' >&2
exit 1
SH
cat > "$TMP/rish-good" <<'SH'
#!/bin/sh
cat "$KSU_TEST_RISH_OUTPUT"
SH
cat > "$TMP/rish-hang" <<'SH'
#!/bin/sh
sleep 10
cat "$KSU_TEST_RISH_OUTPUT"
SH
cat > "$TMP/init-good" <<'SH'
#!/bin/sh
echo 'KSU:LKM_VERIFIED native loader reports HAS_KSU_AFTER=1'
echo 'KSU:ROOT_HANDOFF_NOT_PROVEN rish unavailable'
exit 0
SH
cat > "$TMP/init-no-ksu" <<'SH'
#!/bin/sh
echo 'BOOTSTRAP COMPLETE'
exit 0
SH
chmod 0755 "$TMP/dirtyinit" "$TMP/rish-unavailable" "$TMP/rish-good" "$TMP/rish-hang" "$TMP/init-good" "$TMP/init-no-ksu"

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
export KSU_RISH_BIN="$TMP/rish-unavailable"
export KSU_INIT_ENTRYPOINT="$TMP/init-good"
export KSUINIT_LOG="$TMP/ksuinit.log"

# Fast path: healthy KSU exits before touching DirtyInit or ~/init.
export KSU_RISH_BIN="$TMP/rish-good"
export KSU_TEST_RISH_OUTPUT="$TMP/ksu-state"
set +e
bash "$ROOT/scripts/ksuinit" > "$TMP/fast.out" 2>&1
rc=$?
set -e
[ "$rc" -eq 0 ]
grep -Fq 'KSUINIT:ALREADY_INITIALIZED' "$TMP/fast.out"
[ ! -e "$TMP/ksuinit.log" ]

# Fallback: DirtyInit is verified, canonical init runs, LKM passes, but
# missing Sui/rish handoff is explicitly PARTIAL (exit 2), never COMPLETE.
export KSU_RISH_BIN="$TMP/rish-unavailable"
set +e
bash "$ROOT/scripts/ksuinit" > "$TMP/partial.out" 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ]
grep -Fq 'KSUINIT:PREREQUISITES_VERIFIED' "$TMP/partial.out"
grep -Fq 'KSUINIT:PARTIAL' "$TMP/partial.out"
! grep -Fq 'KSUINIT:COMPLETE' "$TMP/partial.out"

# An unresponsive Sui server must time out on both fast and post-init checks.
export KSU_RISH_BIN="$TMP/rish-hang"
export KSUINIT_RISH_TIMEOUT_SECONDS=1
export KSU_INIT_ENTRYPOINT="$TMP/init-good"
set +e
bash "$ROOT/scripts/ksuinit" > "$TMP/hang.out" 2>&1
rc=$?
set -e
[ "$rc" -eq 2 ]
grep -Fq 'KSUINIT:PARTIAL' "$TMP/hang.out"
unset KSUINIT_RISH_TIMEOUT_SECONDS

# A successful init without explicit LKM evidence must fail closed.
export KSU_INIT_ENTRYPOINT="$TMP/init-no-ksu"
set +e
bash "$ROOT/scripts/ksuinit" > "$TMP/no-ksu.out" 2>&1
rc=$?
set -e
[ "$rc" -eq 1 ]
grep -Fq 'without an explicit KSU:LKM_VERIFIED' "$TMP/no-ksu.out"

echo 'KSUINIT_TESTS_PASS: healthy-fast-path, DirtyInit fallback, partial-LKM state, fail-closed without LKM evidence'
