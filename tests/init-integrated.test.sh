#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/bin"
cat > "$TMP/ksu-su" <<'SU'
#!/usr/bin/env bash
if [ "${1:-}" = "-M" ]; then printf '0\\nu:r:ksu:s0\\n'; exit 0; fi
if [ "${1:-}" = "-c" ]; then printf '0\\nu:r:ksu:s0\\n'; exit 0; fi
exit 2
SU
cat > "$TMP/check" <<'CHECK'
#!/usr/bin/env bash
printf '%s\\n' "$@" > "$TEST_CHECK_ARGS"
printf '%s\\n' "${KSU_SKIP_SUI_CHECK:-0}" > "$TEST_SKIP_SUI"
CHECK
cat > "$TMP/services" <<'SERVICES'
#!/usr/bin/env bash
printf '%s\\n' "${KSU_SU_BIN:-}" > "$TEST_SERVICES_SU"
printf '%s\\n' "${KSU_SKIP_SUI_CHECK:-0}" > "$TEST_SERVICES_SUI"
printf '%s\\n' "${BROCCOLI_INIT_PROFILE:-}" > "$TEST_SERVICES_PROFILE"
touch "$TEST_SERVICES_CALLED"
SERVICES
chmod 755 "$TMP/ksu-su" "$TMP/check" "$TMP/services"
export HOME="$TMP/home" KSU_SU_BIN="$TMP/ksu-su" KSU_SU_CANDIDATES="$TMP/ksu-su"
export BROCCOLI_KSU_CHECK="$TMP/check" BROCCOLI_KSU_SERVICES_INIT="$TMP/services"
export TEST_CHECK_ARGS="$TMP/check.args" TEST_SKIP_SUI="$TMP/skip-sui"
export TEST_SERVICES_SU="$TMP/services.su" TEST_SERVICES_SUI="$TMP/services.sui"
export TEST_SERVICES_PROFILE="$TMP/services.profile" TEST_SERVICES_CALLED="$TMP/services.called"
unset BROCCOLI_INIT_PROFILE || true
bash "$ROOT/init" > "$TMP/integrated.log"
grep -Fxq -- '--check-only' "$TEST_CHECK_ARGS"
grep -Fxq '1' "$TEST_SKIP_SUI"
grep -Fxq "$TMP/ksu-su" "$TEST_SERVICES_SU"
grep -Fxq '1' "$TEST_SERVICES_SUI"
[ -f "$TEST_SERVICES_CALLED" ]
grep -Fq 'services-starting' "$TMP/integrated.log"
# DirtyInit fallback: when KSU su is absent, verify the init-context relay,
# run the firmware-matched ensure stage, then require a working KSU su handoff.
mkdir -p "$TMP/fallback-home" "$TMP/fallback-bin"
cat > "$TMP/fallback-bin/su" <<'SU'
#!/usr/bin/env bash
[ -f "$TEST_KSU_LOADED" ] || exit 1
printf '0\nu:r:ksu:s0\n'
SU
cat > "$TMP/dirtyinit" <<'DIRTY'
#!/usr/bin/env bash
[ "${1:-}" = id ] || exit 90
echo 'uid=0(root) gid=0(root) context=u:r:init:s0'
DIRTY
cat > "$TMP/ensure" <<'ENSURE'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$TEST_ENSURE_ARGS"
touch "$TEST_KSU_LOADED"
ENSURE
chmod 755 "$TMP/fallback-bin/su" "$TMP/dirtyinit" "$TMP/ensure"
export HOME="$TMP/fallback-home" PATH="$TMP/fallback-bin:$PATH"
export KSU_DIRTYINIT="$TMP/dirtyinit" BROCCOLI_DEXEC_BIN="$TMP/dirtyinit"
export BROCCOLI_KSU_ENSURE="$TMP/ensure" BROCCOLI_KSU_CHECK="$TMP/check"
export BROCCOLI_KSU_SERVICES_INIT="$TMP/services"
export KSU_SU_CANDIDATES="$TMP/fallback-bin/su"
export TEST_KSU_LOADED="$TMP/ksu-loaded" TEST_ENSURE_ARGS="$TMP/ensure.args"
export TEST_SERVICES_CALLED="$TMP/fallback-services.called"
unset KSU_SU_BIN || true
bash "$ROOT/init" > "$TMP/fallback.log"
grep -Fxq -- '--ensure' "$TEST_ENSURE_ARGS"
grep -Fq 'relay-verified' "$TMP/fallback.log"
grep -Fxq "$TMP/fallback-bin/su" "$TEST_SERVICES_SU"
[ -f "$TEST_SERVICES_CALLED" ]
# No boot-hook integration is added by the manual entrypoint.
! grep -Eq 'termux-boot|Termux:Boot|boot-receiver' "$ROOT/init"
echo "INIT_INTEGRATED_TEST_PASS: KSU fast path and DirtyInit fallback attach services; Sui checks skipped; no boot hooks"
