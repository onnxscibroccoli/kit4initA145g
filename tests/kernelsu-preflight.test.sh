#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/dirtyinit" <<'SH'
#!/bin/sh
case "$1" in
  id)
    n=0
    [ -f "$KSU_TEST_COUNT" ] && n="$(cat "$KSU_TEST_COUNT")"
    n=$((n+1))
    echo "$n" > "$KSU_TEST_COUNT"
    if [ "${KSU_TEST_RELAY_LOSS:-0}" = "1" ] && [ "$n" -gt 1 ]; then
      echo 'relay: connect(@dfi_init): Permission denied' >&2
      exit 1
    fi
    echo 'uid=0(root) gid=0(root) context=u:r:init:s0'
    ;;
  *) exit 0 ;;
esac
SH
cat > "$TMP/dexec" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$TMP/loader" <<'SH'
#!/bin/sh
echo "$*" >> "$KSU_TEST_LOADER_CALLS"
exit 0
SH
cat > "$TMP/rish" <<'SH'
#!/bin/sh
case "$*" in
  *dirtyinit*)
    echo 'uid=0(root) gid=0(root) groups=0(root) context=u:r:init:s0'
    ;;
  *)
    cat "$KSU_TEST_RISH_OUTPUT"
    ;;
esac
SH
chmod 0755 "$TMP/dirtyinit" "$TMP/dexec" "$TMP/loader" "$TMP/rish"

cat > "$TMP/ksu-good" <<'EOF'
0
u:r:ksu:s0
mnt:[4026533401]
mnt:[4026533401]
kernelsu 167936 0 - Live 0x0000000000000000 (O)
ksud samsung-v2.2 (uapi: 5)
android15-6.6
EOF
cat > "$TMP/ksu-bad-ns" <<'EOF'
0
u:r:ksu:s0
mnt:[111]
mnt:[222]
kernelsu 167936 0 - Live 0x0000000000000000 (O)
ksud samsung-v2.2 (uapi: 5)
android15-6.6
EOF

export BROCCOLI_DEXEC_BIN="$TMP/dirtyinit"
export KSU_DEXEC_BIN="$TMP/dexec"
export KSU_LOADER="$TMP/loader"
export KSU_RISH_BIN="$TMP/rish"
export KSU_TEST_COUNT="$TMP/dirtyinit.count"
export KSU_TEST_LOADER_CALLS="$TMP/loader.calls"
export KSU_TEST_RISH_OUTPUT="$TMP/ksu-good"
export KSU_TEST_RELAY_LOSS=1

# Gate 1: DirtyInit can hand off to a verified KSU root context after loading.
rm -f "$KSU_TEST_COUNT" "$KSU_TEST_LOADER_CALLS"
bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/handoff.out"
grep -Fq 'KSU:DIRTYINIT_DIRECT_DENIED' "$TMP/handoff.out"
grep -Fq 'KSU:VERIFIED' "$TMP/handoff.out"
grep -Fq 'uid=0 context=u:r:ksu:s0' "$TMP/handoff.out"

# Gate 2: check-only never asks the loader to insert the module.
export KSU_TEST_RELAY_LOSS=0
rm -f "$KSU_TEST_COUNT" "$KSU_TEST_LOADER_CALLS"
bash "$ROOT/scripts/kernelsu-preflight.sh" --check-only > "$TMP/check.out"
grep -Fq -- '--probe-only' "$KSU_TEST_LOADER_CALLS"
grep -Fq 'KSU:VERIFIED' "$TMP/check.out"

# Gate 3: mismatched PID 1 mount namespace must fail closed.
export KSU_TEST_RISH_OUTPUT="$TMP/ksu-bad-ns"
rm -f "$KSU_TEST_COUNT" "$KSU_TEST_LOADER_CALLS"
if bash "$ROOT/scripts/kernelsu-preflight.sh" --ensure > "$TMP/bad.out" 2>&1; then
  echo 'FAIL: namespace mismatch was accepted' >&2
  exit 1
fi
grep -Fq 'KSU:FAILED KSU rish mount namespace does not match PID 1' "$TMP/bad.out"

echo 'KERNELSU_PREFLIGHT_TESTS_PASS: handoff, check-only, namespace fail-closed'
