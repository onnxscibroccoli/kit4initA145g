#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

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
  *--probe-only*) echo 'HAS_KSU_BEFORE=1' ;;
  *) echo 'LOAD_RC=0'; echo 'HAS_KSU_AFTER=1' ;;
esac
SH
cat > "$TMP/rish-good" <<'SH'
#!/bin/sh
cat "$KSU_TEST_RISH_OUTPUT"
SH
cat > "$TMP/rish-unavailable" <<'SH'
#!/bin/sh
echo 'Server is not running' >&2
exit 1
SH
cat > "$TMP/rish-hang" <<'SH'
#!/bin/sh
sleep 10
cat "$KSU_TEST_RISH_OUTPUT"
SH
chmod 0755 "$TMP/dirtyinit" "$TMP/loader" "$TMP/rish-good" "$TMP/rish-unavailable" "$TMP/rish-hang"

cat > "$TMP/good" <<'EOF'
0
u:r:ksu:s0
mnt:[4026533401]
mnt:[4026533401]
kernelsu 167936 0 - Live 0x0000000000000000 (O)
ksud samsung-v2.2 (uapi: 5)
android15-6.6
EOF
cat > "$TMP/bad-ns" <<'EOF'
0
u:r:ksu:s0
mnt:[111]
mnt:[222]
kernelsu 167936 0 - Live 0x0000000000000000 (O)
ksud samsung-v2.2 (uapi: 5)
android15-6.6
EOF

export BROCCOLI_DEXEC_BIN="$TMP/dirtyinit"
export KSU_LOADER="$TMP/loader"
export KSU_RISH_BIN="$TMP/rish-unavailable"

# LKM initialization remains successful while Sui/rish is unavailable, but
# the script must explicitly leave root handoff unproven.
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/unavailable.out"
grep -Fq 'KSU:LKM_VERIFIED' "$TMP/unavailable.out"
grep -Fq 'KSU:ROOT_HANDOFF_NOT_PROVEN' "$TMP/unavailable.out"
grep -Fq 'KSU:INITIALIZED' "$TMP/unavailable.out"

# A live rish connection must pass the complete KSU identity + namespace gate.
export KSU_RISH_BIN="$TMP/rish-good"
export KSU_TEST_RISH_OUTPUT="$TMP/good"
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/good.out"
grep -Fq 'KSU:VERIFIED' "$TMP/good.out"

# Namespace mismatch leaves the separate root-handoff gate unproven without
# undoing or blocking the already verified LKM initialization.
export KSU_TEST_RISH_OUTPUT="$TMP/bad-ns"
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/bad.out"
grep -Fq 'KSU:LKM_VERIFIED' "$TMP/bad.out"
grep -Fq 'KSU:ROOT_HANDOFF_NOT_PROVEN' "$TMP/bad.out"

# A stuck rish endpoint must be bounded; it cannot hang the init transaction.
export KSU_RISH_BIN="$TMP/rish-hang"
export KSU_RISH_TIMEOUT_SECONDS=1
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/hang.out"
grep -Fq 'KSU:LKM_VERIFIED' "$TMP/hang.out"
grep -Fq 'KSU:ROOT_HANDOFF_NOT_PROVEN' "$TMP/hang.out"
unset KSU_RISH_TIMEOUT_SECONDS

# Check-only must use the non-mutating native probe path.
export KSU_RISH_BIN="$TMP/rish-unavailable"
bash "$ROOT/scripts/kernelsu-preflight.sh" --check-only > "$TMP/check.out"
grep -Fq 'HAS_KSU_BEFORE=1' "$TMP/check.out"

echo 'KERNELSU_PREFLIGHT_TESTS_PASS: init-context, DEXEC LKM, rish-unavailable separation, root handoff, namespace handoff not-proven, check-only'
