#!/usr/bin/env bash
# Run INSIDE the Kali PRoot guest after ~/init has started the DISU broker.
# This verifies the real host-root path, not PRoot's emulated UID 0.
set -Eeuo pipefail

fail() { echo "KALI_DISU_UID0_FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

guest_uid="$(id -u)"
[ "$guest_uid" = 0 ] || fail "expected PRoot guest UID 0, got $guest_uid"
pass "Kali PRoot guest is UID 0 (emulated)"

su_path="$(command -v su || true)"
[ -n "$su_path" ] || fail "su not found in Kali PATH"
[ "$su_path" = /android/data/local/tmp/disu/bin/su ] || fail "PATH resolved su to $su_path; expected the Android DISU shim"
[ -x "$su_path" ] || fail "Android DISU shim is not executable"
pass "Kali PATH resolves the Android DISU shim"

[ "\${DISU_SOCKET:-}" = /android/data/local/tmp/disu/su.sock ] || fail "unexpected or missing DISU_SOCKET: \${DISU_SOCKET:-unset}"
[ -S "$DISU_SOCKET" ] || fail "guest-visible DISU socket inode is missing"
pass "Kali guest points to the Android-bound DISU socket"

host_identity="$("$su_path" -c 'id; id -Z')" || fail "DISU broker request failed"
printf '%s\n' "$host_identity"
printf '%s\n' "$host_identity" | grep -Eq 'uid=0\(root\).*gid=0\(root\)' || fail "DISU child did not return actual Android UID/GID 0"
printf '%s\n' "$host_identity" | grep -Fq 'u:r:toolbox:s0' || fail "DISU child did not execute in the proven toolbox SELinux context"
pass "Kali-originated DISU request returned Android host UID/GID 0 in toolbox context"

echo "KALI_DISU_UID0_ACCEPTED"
