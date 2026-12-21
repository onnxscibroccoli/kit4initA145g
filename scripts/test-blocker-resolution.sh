#!/usr/bin/env bash
# Host regression for theorized blocker-resolution helpers.
# PARTIALLY DEVICE-VERIFIED. Uses temporary fixture directories only.
set -euo pipefail
cd "$(dirname "$0")/.."
pass=0
ok() { pass=$((pass+1)); }
fail() { echo "FAIL: $*" >&2; exit 1; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# --- kit-nethunter ---
export KIT_NH_HOME="$T/nh"
export KIT_NH_ROOTFS="$KIT_NH_HOME/kali-arm64"
mkdir -p "$KIT_NH_HOME"
NH=scripts/kit-nethunter
out=$(bash $NH status)
[[ "$out" == *'status=PARTIAL_DEVICE_VERIFIED'* ]] && ok || fail "status label"
if bash $NH check >/dev/null 2>&1; then fail "check should fail without rootfs"; fi; ok
mkdir -p "$KIT_NH_HOME/kali-arm64/bin"
# A sentinel "installer" that would create a marker if executed.
printf '#!/bin/sh\ntouch "%s/installer-ran"\n' "$T" > "$KIT_NH_HOME/install-nethunter-termux"
chmod +x "$KIT_NH_HOME/install-nethunter-termux"
printf '#!/bin/sh\ntouch "%s/rootfs-sh-ran"\n' "$T" > "$KIT_NH_HOME/kali-arm64/bin/sh"
chmod +x "$KIT_NH_HOME/kali-arm64/bin/sh"
bash $NH check >/dev/null && ok || fail "check should pass with fixture rootfs"
bash $NH status >/dev/null
[ ! -e "$T/installer-ran" ] && [ ! -e "$T/rootfs-sh-ran" ] && ok || fail "inspection executed untrusted content"
out="$(bash $NH start --mode user)"
out=$(echo "$out")
[[ "$out" == *'dry run only'* ]] && ok || fail "user start must be dry-run by default"
set +e
bash $NH start --mode user --execute >/dev/null 2>&1
rc=$?
set -e
[ "$rc" -eq 78 ] && ok || fail "user execution must fail closed until bind lifecycle exists"
out=$(echo "$out")
[[ "$out" == *'plan_bind=/sdcard:/sdcard'* ]] && ok || fail "allowlisted binds planned"
if bash $NH start --mode user --bind /:/ >/dev/null 2>&1; then fail "bind of / must be rejected"; fi; ok
if bash $NH start --mode disu-root >/dev/null 2>&1; then fail "disu-root without grant id must be refused"; fi; ok
if bash $NH start --mode disu-root --grant-id 'bad id;' >/dev/null 2>&1; then fail "malformed grant id must be refused"; fi; ok
if bash $NH start --mode disu-root --grant-id req-1 --scope all >/dev/null 2>&1; then fail "unsupported scope must be refused"; fi; ok
# Broker status unavailable -> refuse.
if KIT_NH_DISU_CTL="$T/no-such-ctl" bash $NH start --mode disu-root --grant-id req-1 >/dev/null 2>&1; then fail "missing broker must refuse"; fi; ok
cat > "$T/fake-ctl-deny" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$T/fake-ctl-deny"
if KIT_NH_DISU_CTL="$T/fake-ctl-deny" bash $NH start --mode disu-root --grant-id req-1 >/dev/null 2>&1; then fail "broker status failure must refuse"; fi; ok
cat > "$T/fake-ctl-ok" <<'EOF'
#!/bin/sh
echo "status ok"
EOF
chmod +x "$T/fake-ctl-ok"
out="$(KIT_NH_DISU_CTL="$T/fake-ctl-ok" bash $NH start --mode disu-root --grant-id req-1)"
out=$(echo "$out")
[[ "$out" == *'plan_authorization=DISU su shim'* ]] && ok || fail "disu-root plan"
cat > "$T/fake-su-marker" <<EOF
#!/bin/sh
touch "$T/su-was-invoked"
exit 0
EOF
chmod +x "$T/fake-su-marker"
set +e
KIT_NH_DISU_CTL="$T/fake-ctl-ok" KIT_NH_SU="$T/fake-su-marker" bash $NH start --mode disu-root --grant-id req-1 --execute >/dev/null 2>&1
rc=$?
set -e
[ "$rc" -eq 78 ] && ok || fail "disu-root execution must fail closed until bind lifecycle exists"
[ ! -e "$T/su-was-invoked" ] && ok || fail "blocked execution invoked su"
if bash $NH start --mode root >/dev/null 2>&1; then fail "unknown mode must be rejected"; fi; ok

# --- stage-busybox ---
SB=scripts/stage-busybox
export KIT_TOOLS_DIR="$T/tools/bin"
printf 'fake busybox\n' > "$T/bb"
sum="$(sha256sum "$T/bb" | awk '{print $1}')"
if bash $SB --source "$T/bb" >/dev/null 2>&1; then fail "missing sha must fail"; fi; ok
if bash $SB --source "$T/bb" --sha256 "$(printf '0%.0s' $(seq 64))" >/dev/null 2>&1; then fail "bad sha must fail"; fi; ok
bash $SB --source "$T/bb" --sha256 "$sum" >/dev/null && ok || fail "staging with correct sha"
[ -x "$KIT_TOOLS_DIR/busybox" ] && ok || fail "staged binary missing"
if bash $SB --source "$T/bb" --sha256 "$sum" >/dev/null 2>&1; then fail "overwrite without --replace must fail"; fi; ok
printf 'fake busybox v2\n' > "$T/bb2"
sum2="$(sha256sum "$T/bb2" | awk '{print $1}')"
bash $SB --source "$T/bb2" --sha256 "$sum2" --replace >/dev/null && ok || fail "replace"
bash $SB --rollback >/dev/null && ok || fail "rollback"
cmp -s "$T/bb" "$KIT_TOOLS_DIR/busybox" && ok || fail "rollback restored previous"

# --- system-bind-plan ---
BP=scripts/system-bind-plan
out=$(bash $BP /system/bin/toybox)
[[ "$out" == *'plan_stage=/dev/.overlay/system_bind/planned/bin/toybox'* ]] && ok || fail "bind plan"
if bash $BP /system/etc/hosts >/dev/null 2>&1; then fail "hosts must require maintenance flag"; fi; ok
bash $BP --maintenance-hosts /system/etc/hosts >/dev/null && ok || fail "hosts maintenance plan"
if bash $BP /vendor/etc/x >/dev/null 2>&1; then fail "non-/system target must be rejected"; fi; ok
if bash $BP /system/../data/x >/dev/null 2>&1; then fail "traversal must be rejected"; fi; ok
if bash $BP /system/etc/ >/dev/null 2>&1; then fail "directory target must be rejected"; fi; ok

# --- module-activation-gate ---
MG=scripts/module-activation-gate
printf 'M3=PASS\nM4=PASS\nM5=PASS\nM6=PASS\n' > "$T/all-pass"
out=$(bash $MG "$T/all-pass")
[[ "$out" == *'eligible_for_review'* ]] && ok || fail "all gates pass -> eligible"
printf 'M3=PASS\nM4=NOT_PROVEN\nM5=PASS\nM6=PASS\n' > "$T/m4"
if bash $MG "$T/m4" >/dev/null 2>&1; then fail "unpassed gate must block"; fi; ok
printf 'M3=PASS\nM4=PASS\nM5=PASS\nM6=PASS\nhosts_override=yes\n' > "$T/hosts"
if bash $MG "$T/hosts" >/dev/null 2>&1; then fail "hosts override must block"; fi; ok
if bash $MG "$T/missing" >/dev/null 2>&1; then fail "missing status must block"; fi; ok

# --- read-only reporters ---
if DISU_BASE="$T/disu" DISU_CTL="$T/no-such" bash scripts/disu-broker-health >/dev/null 2>&1; then fail "missing broker socket/CLI must fail health gate"; fi; ok
out=$(bash scripts/dns-ipv6-capability)
[[ "$out" == *'changes_made=none'* ]] && ok || fail "ipv6 read-only"

# Filtering defaults regression still holds.
bash scripts/test-filtering-defaults.sh >/dev/null && ok || fail "filtering defaults"


# --- DISU broker health gate ---
mkdir -p "$T/disu-base" "$T/fake-bin"
python3 - "$T/disu-base/su.sock" <<'PY'
import socket, sys
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.bind(sys.argv[1])
sock.close()
PY
cat > "$T/fake-bin/disu-ctl" <<'EOF'
#!/bin/sh
[ "$1" = status ] || exit 64
printf '%s\\n' "$FAKE_STATUS"
exit 0
EOF
chmod +x "$T/fake-bin/disu-ctl"
GOOD_STATUS="admin_uid=10347 manager_uid=10411 allow_all_cli=false grants=3 transport=app_process"
out=$(PATH="$T/fake-bin:$PATH" DISU_CTL="$T/fake-bin/disu-ctl" DISU_BASE="$T/disu-base" DISU_EXPECTED_ADMIN_UID=10347 FAKE_STATUS="$GOOD_STATUS" bash scripts/disu-broker-health)
[[ "$out" == *'admin_uid=10347'* ]] && ok || fail "healthy broker status must pass"
if PATH="$T/fake-bin:$PATH" DISU_CTL="$T/fake-bin/disu-ctl" DISU_BASE="$T/disu-base" DISU_EXPECTED_ADMIN_UID=9999 FAKE_STATUS="$GOOD_STATUS" bash scripts/disu-broker-health >/dev/null 2>&1; then fail "wrong broker admin UID must fail"; fi; ok
if PATH="$T/fake-bin:$PATH" DISU_CTL="$T/fake-bin/disu-ctl" DISU_BASE="$T/disu-base" DISU_EXPECTED_ADMIN_UID=10347 FAKE_STATUS="admin_uid=10347 manager_uid=10411 allow_all_cli=true grants=3" bash scripts/disu-broker-health >/dev/null 2>&1; then fail "allow_all_cli=true must fail"; fi; ok
if PATH="$T/fake-bin:$PATH" DISU_CTL="$T/fake-bin/disu-ctl" DISU_BASE="$T/no-socket" DISU_EXPECTED_ADMIN_UID=10347 FAKE_STATUS="$GOOD_STATUS" bash scripts/disu-broker-health >/dev/null 2>&1; then fail "missing broker socket must fail"; fi; ok
bash scripts/test-disu-broker-start.sh
bash scripts/test-disu-proot-mode.sh
echo "BLOCKER_RESOLUTION_SHELL_TEST_PASS checks=$pass"
