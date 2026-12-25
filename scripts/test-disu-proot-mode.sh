#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NH="$ROOT/scripts/kit-nethunter"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/rootfs/bin" "$T/rootfs/etc" "$T/disu/bin" "$T/bin" "$T/lib"
printf '#!/bin/sh\nexit 0\n' > "$T/rootfs/bin/sh"
chmod 0755 "$T/rootfs/bin/sh"
printf '#!/bin/sh\nexit 0\n' > "$T/disu/bin/su"
chmod 0755 "$T/disu/bin/su"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/proot"
chmod 0755 "$T/bin/proot"
printf 'test lib\n' > "$T/lib/libtalloc.so.2"
cat > "$T/bin/disu-ctl" <<'CTL'
#!/bin/sh
case "$*" in *" status") echo "admin_uid=$(id -u) manager_uid=12345 allow_all_cli=false grants=0" ;; *) exit 64 ;; esac
CTL
cat > "$T/health" <<'HEALTH'
#!/bin/sh
[ -S "$DISU_BASE/su.sock" ] || exit 1
[ "$DISU_EXPECTED_ADMIN_UID" = "$(id -u)" ] || exit 77
exit 0
HEALTH
chmod +x "$T/bin/disu-ctl" "$T/health"
python3 - "$T/disu/su.sock" <<'PY'
import socket, sys
s=socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); s.bind(sys.argv[1]); s.close()
PY
export KIT_NH_HOME="$T/home" KIT_NH_ROOTFS="$T/rootfs"
export KIT_NH_DISU_BASE="$T/disu" DISU_SOCKET="$T/disu/su.sock"
export KIT_NH_DISU_SU="$T/disu/bin/su" KIT_NH_DISU_CTL="$T/bin/disu-ctl"
export KIT_NH_DISU_HEALTH="$T/health" KIT_NH_PROOT="$T/bin/proot"
export KIT_NH_PROOT_LIB_DIR="$T/lib" KIT_NH_PROOT_LIB="$T/lib/libtalloc.so.2"
export KIT_NH_PROOT_TMP="$T/tmp"
export KIT_NH_PROOT_SHA256="$(sha256sum "$T/bin/proot" | awk '{print $1}')"
export KIT_NH_PROOT_LIB_SHA256="$(sha256sum "$T/lib/libtalloc.so.2" | awk '{print $1}')"
"$NH" check --mode proot | grep -Fq 'KIT_NETHUNTER_PREFLIGHT_PASS mode=proot'
out="$("$NH" start --mode proot --dry-run -- /bin/sh -c 'id; su -c id')"
grep -Fq 'guest_uid=0_emulated' <<<"$out"
grep -Fq -- '-b /:/android' <<<"$out"
grep -Fq "DISU_SOCKET=/android$T/disu/su.sock" <<<"$out"
grep -Fq 'LD_LIBRARY_PATH='"$T/lib" <<<"$out"
grep -Fq 'PROOT_TMP_DIR='"$T/tmp" <<<"$out"
grep -Fq "$T/tmp/resolv.conf:/etc/resolv.conf" <<<"$out"
alias_out="$("$NH" start --mode disu-proot --rootfs "$T/rootfs" --dry-run -- id)"
grep -Fq 'DRY_RUN mode=proot guest_uid=0_emulated' <<<"$alias_out"
echo 'DISU_PROOT_MODE_TEST_PASS'
