#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/rish-probe" <<'SH'
#!/bin/sh
[ -f "$KSUINIT_TEST_STATE" ] || exit 1
cat "$KSUINIT_TEST_STATE"
SH
cat > "$TMP/dirtyinit-good" <<'SH'
#!/bin/sh
[ "$1" = id ] || exit 2
echo 'uid=0(root) gid=0(root) context=u:r:init:s0'
SH
cat > "$TMP/init-ok" <<'SH'
#!/bin/sh
echo invoked >> "$KSUINIT_TEST_INIT_CALLS"
cp "$KSUINIT_TEST_STATE_GOOD" "$KSUINIT_TEST_STATE"
SH
chmod 0755 "$TMP/rish-probe" "$TMP/dirtyinit-good" "$TMP/init-ok"

cat > "$TMP/state-good" <<'EOF'
0
u:r:ksu:s0
mnt:[4026533401]
mnt:[4026533401]
kernelsu 167936 1 - Live 0x0 (O)
ksud samsung-v2.2 (uapi: 5)
android15-6.6
EOF
export KSU_RISH_BIN="$TMP/rish-probe"
export KSU_DIRTYINIT="$TMP/dirtyinit-good"
export KSU_INIT_ENTRYPOINT="$TMP/init-ok"
export KSUINIT_TEST_STATE="$TMP/state"
export KSUINIT_TEST_STATE_GOOD="$TMP/state-good"
export KSUINIT_TEST_INIT_CALLS="$TMP/init.calls"

# Healthy KSU must be idempotent and must not rerun the full bootstrap.
cp "$KSUINIT_TEST_STATE_GOOD" "$KSUINIT_TEST_STATE"
HOME="$TMP" bash "$ROOT/scripts/ksuinit" > "$TMP/healthy.out"
grep -Fq 'KSUINIT:ALREADY_INITIALIZED' "$TMP/healthy.out"
[ ! -e "$KSUINIT_TEST_INIT_CALLS" ]

# Missing KSU + valid DirtyInit must dispatch canonical init and verify the
# resulting KSU state before reporting success.
rm -f "$KSUINIT_TEST_STATE"
HOME="$TMP" bash "$ROOT/scripts/ksuinit" > "$TMP/recover.out"
grep -Fq 'KSUINIT:PREREQUISITES_VERIFIED' "$TMP/recover.out"
grep -Fq 'KSUINIT:COMPLETE' "$TMP/recover.out"
[ -f "$KSUINIT_TEST_INIT_CALLS" ]

# Invalid DirtyInit must fail closed and must not invoke ~/init.
rm -f "$KSUINIT_TEST_INIT_CALLS" "$KSUINIT_TEST_STATE"
cat > "$TMP/dirtyinit-bad" <<'SH'
#!/bin/sh
echo 'relay: connect(@dfi_init): Permission denied' >&2
exit 1
SH
chmod 0755 "$TMP/dirtyinit-bad"
export KSU_DIRTYINIT="$TMP/dirtyinit-bad"
if HOME="$TMP" bash "$ROOT/scripts/ksuinit" > "$TMP/fail.out" 2>&1; then
  echo 'FAIL: unavailable DirtyInit was accepted' >&2
  exit 1
fi
grep -Fq 'KSUINIT:FAILED DirtyInit relay is not reachable' "$TMP/fail.out"
[ ! -e "$KSUINIT_TEST_INIT_CALLS" ]

echo 'KSUINIT_TESTS_PASS: healthy-idempotent, recovery-dispatch-and-postcondition, missing-relay-fail-closed'
