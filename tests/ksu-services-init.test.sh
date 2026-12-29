#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home"
: > "$TMP/overlay.img"

cat > "$TMP/fake-su" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = "-M" ] && [ "$2" = "-c" ]; then
  case "$3" in
    getenforce) echo "${FAKE_SELINUX_MODE:-Permissive}"; exit 0 ;;
    'id -u; id -Z') printf '0\nu:r:ksu:s0\n'; exit 0 ;;
    *) exit 0 ;;
  esac
fi
exit 64
SH

cat > "$TMP/home/dirtyinit" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = id ] || exit 64
printf 'uid=0(root) gid=0(root) context=%s\n' "${FAKE_DIRTYINIT_CONTEXT:-u:r:init:s0}"
SH
cat > "$TMP/home/dirtyinit-stable-v2" <<'SH'
#!/usr/bin/env bash
exit 0
SH
cat > "$TMP/home/init" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$BROCCOLI_INIT_PROFILE" "$BROCCOLI_DIRTYINIT_BIN" "$BROCCOLI_DEXEC_BIN" "$BROCCOLI_OVERLAY_IMAGE" "$BROCCOLI_DNS_START" "$BROCCOLI_KSU_PREFLIGHT" "$KSU_SKIP_SUI_CHECK" "$KSU_SU_BIN" > "$KSU_SERVICES_CAPTURE"
SH
chmod 755 "$TMP/fake-su" "$TMP/home/dirtyinit" "$TMP/home/dirtyinit-stable-v2" "$TMP/home/init"

export HOME="$TMP/home" KSU_SU_BIN="$TMP/fake-su" KSU_SERVICES_CAPTURE="$TMP/capture"
export BROCCOLI_INIT_ENTRYPOINT="$TMP/home/init"
export BROCCOLI_OVERLAY_IMAGE="$TMP/overlay.img"
unset BROCCOLI_DIRTYINIT_BIN BROCCOLI_DEXEC_BIN

bash "$ROOT/scripts/ksu-services-init.sh" > "$TMP/pass.log"
grep -Fxq 'full' "$TMP/capture"
grep -Fxq "$TMP/home/dirtyinit" "$TMP/capture"
grep -Fxq "$TMP/home/dirtyinit-stable-v2" "$TMP/capture"
grep -Fxq "$TMP/overlay.img" "$TMP/capture"
grep -Fxq "$ROOT/scripts/start-broccoli-dns-ksu-aware.sh" "$TMP/capture"
grep -Fxq "$ROOT/scripts/kernelsu-preflight-check-only.sh" "$TMP/capture"
grep -Fxq '1' "$TMP/capture"
grep -Fq 'DirtyInit uid=0/u:r:init:s0 relay verified' "$TMP/pass.log"

# KSU root alone is NOT a substitute for the manually initialized init-domain relay.
rm -f "$KSU_SERVICES_CAPTURE"
set +e
FAKE_DIRTYINIT_CONTEXT=u:r:ksu:s0 bash "$ROOT/scripts/ksu-services-init.sh" > "$TMP/wrong-context.log" 2>&1
rc=$?
set -e
[ "$rc" -eq 77 ]
[ ! -e "$KSU_SERVICES_CAPTURE" ]
grep -Fq 'DirtyInit relay context mismatch' "$TMP/wrong-context.log"

# An absent manual relay must fail closed before the full initializer executes.
rm -f "$KSU_SERVICES_CAPTURE"
set +e
BROCCOLI_DIRTYINIT_BIN="$TMP/missing-dirtyinit" bash "$ROOT/scripts/ksu-services-init.sh" > "$TMP/missing-relay.log" 2>&1
rc=$?
set -e
[ "$rc" -eq 69 ]
[ ! -e "$KSU_SERVICES_CAPTURE" ]

# Enforcing is a hard stop unless the operator explicitly opts in.
rm -f "$KSU_SERVICES_CAPTURE"
set +e
FAKE_SELINUX_MODE=Enforcing bash "$ROOT/scripts/ksu-services-init.sh" > "$TMP/enforcing.log" 2>&1
rc=$?
set -e
[ "$rc" -eq 77 ]
[ ! -e "$KSU_SERVICES_CAPTURE" ]
grep -Fq 'BROCCOLI_SETENFORCE_PERMISSIVE=1' "$TMP/enforcing.log"

echo "KSU_SERVICES_INIT_TEST_PASS: KSU gate, init-domain relay gate, no KSU/DirtyInit context substitution, SELinux opt-in"
