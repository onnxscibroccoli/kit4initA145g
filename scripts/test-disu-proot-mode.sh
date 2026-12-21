#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NH="$ROOT/scripts/kit-nethunter"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0
ok() { pass=$((pass+1)); echo "ok $pass - $1"; }
fail() { echo "not ok - $1" >&2; exit 1; }

mkdir -p "$T/rootfs/bin" "$T/bin" "$T/lib" "$T/disu/bin" "$T/home"
printf '#!/bin/sh\nexit 0\n' > "$T/rootfs/bin/sh"
chmod 0755 "$T/rootfs/bin/sh"
printf 'fake proot binary\n' > "$T/bin/proot"
cat > "$T/bin/proot" <<'PROOT'
#!/bin/sh
{
  printf 'LD_PRELOAD=%s\n' "${LD_PRELOAD-}"
  printf 'LD_LIBRARY_PATH=%s\n' "${LD_LIBRARY_PATH-}"
  printf 'PROOT_TMP_DIR=%s\n' "${PROOT_TMP_DIR-}"
  printf 'ARGS=%s\n' "$*"
} > "$FAKE_PROOT_LOG"
PROOT
chmod 0755 "$T/bin/proot"
printf 'libtalloc fixture\n' > "$T/lib/libtalloc.so.2"
printf '#!/bin/sh\nexit 0\n' > "$T/disu/bin/su"
chmod 0755 "$T/disu/bin/su"
cat > "$T/fake-health" <<'HEALTH'
#!/bin/sh
[ "$DISU_EXPECTED_ADMIN_UID" = "$(id -u)" ] || exit 77
exit 0
HEALTH
cat > "$T/bin/disu-ctl" <<'CTL'
#!/bin/sh
[ "$1" = status ] && exit 0
exit 64
CTL
chmod 0755 "$T/fake-health" "$T/bin/disu-ctl"
PROOT_HASH="$(sha256sum "$T/bin/proot" | awk '{print $1}')"
LIB_HASH="$(sha256sum "$T/lib/libtalloc.so.2" | awk '{print $1}')"
COMMON=(
  "KIT_NH_HOME=$T/home"
  "KIT_NH_ROOTFS=$T/rootfs"
  "KIT_NH_PROOT=$T/bin/proot"
  "KIT_NH_PROOT_LIB_DIR=$T/lib"
  "KIT_NH_PROOT_TMP=$T/tmp"
  "KIT_NH_PROOT_SHA256=$PROOT_HASH"
  "KIT_NH_PROOT_LIB_SHA256=$LIB_HASH"
  "KIT_NH_DISU_BASE=$T/disu"
  "KIT_NH_SU_SHIM=$T/disu/bin/su"
  "KIT_NH_DISU_CTL=$T/bin/disu-ctl"
  "KIT_NH_DISU_HEALTH=$T/fake-health"
  "FAKE_PROOT_LOG=$T/proot.log"
)

env "${COMMON[@]}" bash "$NH" check --mode disu-proot >/dev/null && ok "disu-proot preflight verifies PRoot, library and broker health" || fail "disu-proot preflight"
out="$(env "${COMMON[@]}" bash "$NH" start --mode disu-proot)"
[[ "$out" == *'plan_mode=disu-proot'* && "$out" == *'plan_bind=/:/android'* ]] && ok "disu-proot dry-run exposes Android root at /android" || fail "disu-proot dry-run"
env "${COMMON[@]}" bash "$NH" start --mode disu-proot --execute -- /bin/sh -c 'id; su -c id' >/dev/null || fail "disu-proot execute dispatch"
grep -Fq 'LD_LIBRARY_PATH='"$T/lib" "$T/proot.log" && ok "PRoot receives pinned private library path" || fail "library path not propagated"
grep -Fq 'PROOT_TMP_DIR='"$T/tmp" "$T/proot.log" && ok "PRoot receives private writable temp directory" || fail "temp path not propagated"
grep -Fq -- '-b /:/android' "$T/proot.log" && ok "PRoot binds Android root at /android" || fail "Android root bind missing"
grep -Fq 'DISU_SOCKET=/android' "$T/proot.log" && ok "guest receives DISU socket path" || fail "DISU socket not propagated"
grep -Fq "PATH=/android$T/disu/bin:" "$T/proot.log" && ok "guest PATH contains the host DISU shim directory" || fail "DISU shim path missing"
if env "${COMMON[@]}" bash "$NH" start --mode disu-proot --bind /:/host >/dev/null 2>&1; then fail "custom binds must be rejected"; fi
ok "disu-proot rejects custom bind overrides"
echo "DISU_PROOT_MODE_TEST_PASS checks=$pass"
