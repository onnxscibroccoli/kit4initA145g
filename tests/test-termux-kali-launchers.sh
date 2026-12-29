#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

bash -n "$ROOT/scripts/termux-kali-shell"
bash -n "$ROOT/scripts/nh-disu"
bash -n "$ROOT/scripts/kit-nethunter"
bash -n "$ROOT/scripts/setup-xfce-kali-dock.sh"
bash -n "$ROOT/scripts/ksu-services-init.sh"
pass "shell syntax"

grep -Fq 'Exec=xfce4-terminal --hold --command="/bin/bash --login"' "$ROOT/desktop/kali-terminal.desktop" || fail "Kali launcher must open an in-guest login shell"
! grep -Fq 'termux-kali-shell' "$ROOT/desktop/kali-terminal.desktop" || fail "Kali desktop launcher must not re-enter Termux or nest PRoot"
! grep -Fq 'kit-nethunter' "$ROOT/desktop/kali-terminal.desktop" || fail "Kali desktop launcher must not invoke host PRoot startup"
pass "Kali launcher stays inside the existing guest"

grep -Fq '/android/data/local/tmp/disu/bin/su' "$ROOT/desktop/android-root-terminal.desktop" || fail "Android root launcher must use Android-bound DISU path"
grep -Fq '/android/data/local/tmp/disu/su.sock' "$ROOT/desktop/android-root-terminal.desktop" || fail "Android root launcher must set guest-visible DISU socket"
pass "Android root launcher uses guest-visible host DISU path"

grep -Fq '/android/data/data/com.termux/files/home/kit4initA145g/desktop' "$ROOT/scripts/setup-xfce-kali-dock.sh" || fail "setup script missing Termux repo bind path"
grep -Fq 'desktop-file-validate' "$ROOT/scripts/setup-xfce-kali-dock.sh" || fail "setup script missing optional desktop validation"
pass "XFCE installer resolves host repo through PRoot /android bind"

! grep -Fq '[ -x "$ROOTFS/bin/bash" ]' "$ROOT/scripts/nh-disu" || fail "nh-disu must not make a host-side bash-only rootfs check"
! grep -Fq '[ -x "$ROOTFS/bin/bash" ]' "$ROOT/scripts/termux-kali-shell" || fail "Termux wrapper must not make a host-side bash-only rootfs check"
grep -Fq 'start --mode disu-proot --' "$ROOT/scripts/nh-disu" || fail "Kali entrypoint must retain historical disu-proot mode"
grep -Fq 'exec bash "$NH_DISU"' "$ROOT/scripts/termux-kali-shell" || fail "Termux wrapper must delegate to the canonical nh-disu entrypoint"
pass "PRoot entrypoint uses historical disu-proot path with centralized rootfs checks"

grep -Fq 'context=u:r:init:s0' "$ROOT/scripts/ksu-services-init.sh" || fail "KSU services attach must verify the init-domain relay"
! grep -Fq 'export BROCCOLI_DIRTYINIT_BIN="$SCRIPT_DIR/dirtyinit-ksu-wrapper"' "$ROOT/scripts/ksu-services-init.sh" || fail "KSU wrapper must not replace the init-domain DirtyInit relay"
! grep -Fq 'export BROCCOLI_DEXEC_BIN="$SCRIPT_DIR/dexec-ksu-wrapper"' "$ROOT/scripts/ksu-services-init.sh" || fail "KSU DEXEC wrapper must not replace the manual stable DEXEC relay"
pass "KSU verification and DirtyInit init-domain relay remain separate"

echo "ALL_TESTS_PASSED"
