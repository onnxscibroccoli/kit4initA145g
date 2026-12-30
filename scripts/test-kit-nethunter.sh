#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NH="$ROOT/scripts/kit-nethunter"
HELPER="$ROOT/scripts/kit-nethunter-root-helper"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
bash -n "$NH"
sh -n "$HELPER"
bash -n "$ROOT/init"
grep -Fq 'toybox chroot' "$HELPER"
grep -Fq 'nameserver %s' "$HELPER"
ROOTFS="$T/rootfs"
mkdir -p "$ROOTFS/bin" "$ROOTFS/etc" "$ROOTFS/usr/bin" "$T/disu/bin" "$T/bin" "$T/lib"
printf '#!/bin/sh\nexit 0\n' > "$ROOTFS/bin/sh"
printf '#!/bin/sh\nexit 0\n' > "$ROOTFS/bin/bash"
printf '#!/bin/sh\nexec "$@"\n' > "$ROOTFS/usr/bin/env"
chmod 0755 "$ROOTFS/bin/sh" "$ROOTFS/bin/bash" "$ROOTFS/usr/bin/env"
cat > "$T/disu/bin/su" <<'SU'
#!/bin/sh
printf 'uid=0(root) gid=0(root) groups=0(root)\nCapEff:\t000001ffffffffff\nDISU_CHROOT_PROBE_RC=0\n'
SU
chmod 0755 "$T/disu/bin/su"
cat > "$T/bin/disu-ctl" <<'CTL'
#!/bin/sh
case "$*" in *" status") printf 'admin_uid=%s manager_uid=10348 allow_all_cli=false grants=0\n' "$(id -u)" ;; *) exit 64 ;; esac
CTL
cat > "$T/health" <<'HEALTH'
#!/bin/sh
[ -S "$DISU_BASE/su.sock" ] || exit 1
[ "$DISU_EXPECTED_ADMIN_UID" = "$(id -u)" ] || exit 77
exit 0
HEALTH
chmod 0755 "$T/bin/disu-ctl" "$T/health"
python3 - "$T/disu/su.sock" <<'PY'
import socket, sys
s=socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(sys.argv[1])
s.close()
PY
printf '#!/bin/sh\nexit 0\n' > "$T/bin/proot"
chmod 0755 "$T/bin/proot"
printf 'fake libtalloc\n' > "$T/lib/libtalloc.so.2"
PROOT_SHA="$(sha256sum "$T/bin/proot" | awk '{print $1}')"
LIB_SHA="$(sha256sum "$T/lib/libtalloc.so.2" | awk '{print $1}')"
export KIT_NH_HOME="$T/home" KIT_NH_ROOTFS="$ROOTFS"
export KIT_NH_DISU_BASE="$T/disu" DISU_SOCKET="$T/disu/su.sock"
export KIT_NH_DISU_SU="$T/disu/bin/su" KIT_NH_DISU_CTL="$T/bin/disu-ctl"
export KIT_NH_DISU_HEALTH="$T/health" KIT_NH_PROOT="$T/bin/proot"
export KIT_NH_PROOT_LIB_DIR="$T/lib" KIT_NH_PROOT_LIB="$T/lib/libtalloc.so.2"
export KIT_NH_PROOT_TMP="$T/proot-tmp"
export KIT_NH_PROOT_SHA256="$PROOT_SHA" KIT_NH_PROOT_LIB_SHA256="$LIB_SHA"

status="$("$NH" status)"
grep -Fq 'status=READY_FOR_PREFLIGHT' <<<"$status"
"$NH" check --mode root | grep -Fq 'KIT_NETHUNTER_PREFLIGHT_PASS mode=root'
"$NH" check --mode proot | grep -Fq 'KIT_NETHUNTER_PREFLIGHT_PASS mode=proot'
"$NH" mounts | grep -Fq "no active mounts under $ROOTFS"

root_dry="$("$NH" start --mode root --dry-run -- id)"
grep -Fq 'DRY_RUN mode=root uid=0 gid=0 android_root_bind=yes' <<<"$root_dry"
grep -Fq "$T/disu/bin/su -u 0 -g 0 -c" <<<"$root_dry"
grep -Fq 'kit-nethunter-root-helper' <<<"$root_dry"

proot_dry="$("$NH" start --mode proot --dry-run -- id)"
grep -Fq 'DRY_RUN mode=proot guest_uid=0_emulated' <<<"$proot_dry"
grep -Fq -- '-b /:/android' <<<"$proot_dry"
grep -Fq "DISU_SOCKET=/android$T/disu/su.sock" <<<"$proot_dry"
grep -Fq "PATH=/android$T/disu/bin:" <<<"$proot_dry"
grep -Fq "LD_LIBRARY_PATH=$T/lib" <<<"$proot_dry"
grep -Fq "$T/proot-tmp/resolv.conf:/etc/resolv.conf" <<<"$proot_dry"

# Exercise the real resolver-file writer with the fake PRoot executable.
"$NH" start --mode proot -- /bin/true >/dev/null
grep -Fxq 'nameserver 127.0.0.1' "$T/proot-tmp/resolv.conf"
grep -Fxq 'nameserver 1.1.1.1' "$T/proot-tmp/resolv.conf"
grep -Fxq 'nameserver 1.0.0.1' "$T/proot-tmp/resolv.conf"
if grep -Fxq 'nameserver ::1' "$T/proot-tmp/resolv.conf"; then echo 'FAIL dead IPv6 loopback resolver emitted' >&2; exit 1; fi
KIT_NH_DNS_SERVER=1.1.1.1 "$NH" start --mode proot -- /bin/true >/dev/null
grep -Fxq 'nameserver 1.1.1.1' "$T/proot-tmp/resolv.conf"
if grep -Fxq 'nameserver 127.0.0.1' "$T/proot-tmp/resolv.conf"; then echo 'FAIL explicit DNS override ignored' >&2; exit 1; fi

stop_dry="$("$NH" stop --dry-run)"
grep -Fq 'DRY_RUN action=stop' <<<"$stop_dry"
grep -Fq 'reverse_unmount_order=' <<<"$stop_dry"
grep -Fq 'check_root_chroot' "$ROOT/scripts/kit-nethunter"
grep -Fq 'DEFEX SafePlace SIGKILLs the Kali chroot child' "$ROOT/scripts/kit-nethunter"
grep -Fq 'nameserver 1.1.1.1' "$ROOT/scripts/kit-nethunter"
grep -Fq 'nameserver 1.0.0.1' "$ROOT/scripts/kit-nethunter"
grep -Fq 'nameserver 1.1.1.1' "$ROOT/scripts/kit-nethunter-root-helper"
grep -Fq 'nameserver 1.0.0.1' "$ROOT/scripts/kit-nethunter-root-helper"
grep -Fq 'No mounts were created' "$ROOT/scripts/kit-nethunter"
grep -Fq 'probe_rc="$(printf' "$ROOT/scripts/kit-nethunter"
grep -Fq 'for name in data vendor product system_ext apex storage sdcard metadata odm mnt' "$ROOT/scripts/kit-nethunter-root-helper"
if grep -Fq '"$ROOTFS/android/system"' "$ROOT/scripts/kit-nethunter-root-helper"; then echo 'FAIL redundant Android /system bind retained' >&2; exit 1; fi
if "$NH" start --mode user --dry-run >/dev/null 2>&1; then echo 'FAIL legacy user mode accepted' >&2; exit 1; fi
if KIT_NH_PROOT_SHA256="$(printf '0%.0s' $(seq 64))" "$NH" start --mode proot --dry-run >/dev/null 2>&1; then echo 'FAIL bad PRoot hash accepted' >&2; exit 1; fi
if "$NH" check --mode root --rootfs / >/dev/null 2>&1; then echo 'FAIL unsafe rootfs accepted' >&2; exit 1; fi
if "$NH" check --mode root --rootfs "$T/missing" >/dev/null 2>&1; then echo 'FAIL missing rootfs accepted' >&2; exit 1; fi
if "$NH" start --mode root --rootfs "$ROOTFS" --bind /:/host --dry-run >/dev/null 2>&1; then echo 'FAIL bind override accepted' >&2; exit 1; fi
grep -Fq 'reconcile_disu_broker' "$ROOT/init"
grep -Fq 'SCRIPT_DIR="$HOME/kit4initA145g"' "$ROOT/init"
grep -Fq 'disu-register-manager-uid' "$ROOT/init"
grep -Fq 'disu-broker-start' "$ROOT/init"
grep -Fq 'bin/libdisu_pty.so' "$ROOT/init"
grep -Fq 'bin/disu-ctl' "$ROOT/init"
grep -Fq 'DISU_DEXEC_BIN="$BROCCOLI_DEXEC_BIN"' "$ROOT/init"
grep -Fq 'expires_at=0' "$ROOT/companion/app/src/main/java/com/onnxscibroccoli/disumanager/SuPromptActivity.kt"
echo 'KIT_NETHUNTER_AND_INIT_TESTS_PASS'
