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

! grep -Fq '[ -x "$p/bin/bash" ]' "$ROOT/scripts/kit-nethunter" || fail "central preflight must not require host-side bash execute access"
! grep -Fq '[ -x "$p/bin/sh" ]' "$ROOT/scripts/kit-nethunter" || fail "central preflight must validate shell entry presence, not host execute access"
grep -Fq 'if [ -e "$rootfs/bin/bash" ] || [ -L "$rootfs/bin/bash" ]; then' "$ROOT/scripts/kit-nethunter" || fail "default guest shell selection must inspect shell entry presence"
! grep -Fq 'set -- /bin/bash --login' "$ROOT/scripts/nh-disu" || fail "nh-disu must delegate default shell selection"
! grep -Fq 'set -- /bin/bash --login' "$ROOT/scripts/termux-kali-shell" || fail "Termux wrapper must delegate default shell selection"
pass "rootfs checks and default shell selection do not depend on unprivileged execute-bit probing"

# The historical preflight accepted an existing shell entry and let PRoot do
# the real guest exec. A host-side -x check would reject this 0644 fixture.
ROOTFS_FIXTURE="$(mktemp -d)"
trap 'rm -rf "$ROOTFS_FIXTURE"' EXIT
mkdir -p "$ROOTFS_FIXTURE/etc" "$ROOTFS_FIXTURE/bin"
: > "$ROOTFS_FIXTURE/bin/bash"
chmod 0644 "$ROOTFS_FIXTURE/bin/bash"
STATUS="$(KIT_NH_ROOTFS="$ROOTFS_FIXTURE" bash "$ROOT/scripts/kit-nethunter" status)"
grep -Fxq 'rootfs_shell=/bin/bash' <<< "$STATUS" || fail "existing bash entry must pass rootfs status without execute-bit probing"
pass "rootfs status accepts a present shell entry regardless of host execute bit"

grep -Fq 'context=u:r:init:s0' "$ROOT/scripts/ksu-services-init.sh" || fail "KSU services attach must verify the init-domain relay"
! grep -Fq 'export BROCCOLI_DIRTYINIT_BIN="$SCRIPT_DIR/dirtyinit-ksu-wrapper"' "$ROOT/scripts/ksu-services-init.sh" || fail "KSU wrapper must not replace the init-domain DirtyInit relay"
! grep -Fq 'export BROCCOLI_DEXEC_BIN="$SCRIPT_DIR/dexec-ksu-wrapper"' "$ROOT/scripts/ksu-services-init.sh" || fail "KSU DEXEC wrapper must not replace the manual stable DEXEC relay"
pass "KSU verification and DirtyInit init-domain relay remain separate"

echo "ALL_TESTS_PASSED"
