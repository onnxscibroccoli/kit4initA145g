#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INIT="$ROOT/init"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home"
cat > "$TMP/dirtyinit" <<'SH'
#!/usr/bin/env bash
if [ "$1" = id ]; then
  if [ "$FAKE_DIRTYINIT_BAD_IDENTITY" = 1 ]; then
    echo "uid=10347(u0_a347) gid=10347(u0_a347) context=u:r:untrusted_app_27:s0"
  else
    echo "uid=0(root) gid=0(root) groups=3009(readproc) context=u:r:init:s0"
  fi
  exit 0
fi
exit 90
SH
cat > "$TMP/su-invalid" <<'SH'
#!/usr/bin/env bash
echo "not a KernelSU root shell"
exit 1
SH
cat > "$TMP/ksu-su" <<'SH'
#!/usr/bin/env bash
printf '0\nu:r:ksu:s0\n'
SH
cat > "$TMP/preflight" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$TEST_CAPTURE"
printf '%s\n' "$KSU_SKIP_SUI_CHECK" > "$TEST_SUI_SKIP_CAPTURE"
printf '%s\n' "${KSU_SU_BIN:-}" > "$TEST_KSU_SU_CAPTURE"
printf '%s\n' "${KSU_SU_CANDIDATES:-}" > "$TEST_KSU_CANDIDATES_CAPTURE"
exit "$TEST_PREFLIGHT_RC"
SH
cat > "$TMP/dns-start" <<'SH'
#!/usr/bin/env bash
touch "$TEST_DNS_CALLED"
SH
chmod 0755 "$TMP/dirtyinit" "$TMP/su-invalid" "$TMP/ksu-su" "$TMP/preflight" "$TMP/dns-start"
export HOME="$TMP/home"
export KSU_DIRTYINIT="$TMP/dirtyinit"
export BROCCOLI_DEXEC_BIN="$TMP/dirtyinit"
export KSU_SU_BIN="$TMP/su-invalid"
export KSU_SU_CANDIDATES="$TMP/su-invalid"
export BROCCOLI_KSU_PREFLIGHT="$TMP/preflight"
export BROCCOLI_DNS_START="$TMP/dns-start"
export TEST_CAPTURE="$TMP/preflight.args"
export TEST_SUI_SKIP_CAPTURE="$TMP/sui-skip.env"
export TEST_KSU_SU_CAPTURE="$TMP/ksu-su.env"
export TEST_KSU_CANDIDATES_CAPTURE="$TMP/ksu-candidates.env"
export TEST_DNS_CALLED="$TMP/dns.called"
export FAKE_DIRTYINIT_BAD_IDENTITY=0
export TEST_PREFLIGHT_RC=0
BROCCOLI_INIT_PROFILE=ksu-only bash "$INIT" > "$TMP/success.log"
grep -Fxq -- '--ensure' "$TEST_CAPTURE"
grep -Fxq '1' "$TEST_SUI_SKIP_CAPTURE"
[ ! -e "$TEST_DNS_CALLED" ]
grep -Fq 'KSU-only profile' "$TMP/success.log"
rm -f "$TEST_CAPTURE"
# Existing KSU root must be preferred even when DirtyInit is no longer usable.
export KSU_SU_BIN="$TMP/ksu-su"
export KSU_SU_CANDIDATES="$TMP/ksu-su"
export KSU_DIRTYINIT="$TMP/missing-dirtyinit"
export BROCCOLI_DEXEC_BIN="$TMP/missing-dexec"
BROCCOLI_INIT_PROFILE=ksu-only FAKE_DIRTYINIT_BAD_IDENTITY=1 bash "$INIT" > "$TMP/ksu-fast-path.log"
grep -Fq 'provider=' "$TMP/ksu-fast-path.log"
grep -Fxq "$TMP/ksu-su" "$TEST_KSU_SU_CAPTURE"
grep -Fxq "$TMP/ksu-su" "$TEST_KSU_CANDIDATES_CAPTURE"
grep -Fxq -- '--check-only' "$TEST_CAPTURE"
export KSU_SU_BIN="$TMP/su-invalid"
export KSU_SU_CANDIDATES="$TMP/su-invalid"
export KSU_DIRTYINIT="$TMP/dirtyinit"
export BROCCOLI_DEXEC_BIN="$TMP/dirtyinit"
rm -f "$TEST_CAPTURE"
set +e
BROCCOLI_INIT_PROFILE=ksu-only FAKE_DIRTYINIT_BAD_IDENTITY=1 bash "$INIT" > "$TMP/identity-fail.log" 2>&1
identity_rc=$?
set -e
[ "$identity_rc" -ne 0 ]
[ ! -e "$TEST_CAPTURE" ]
set +e
BROCCOLI_INIT_PROFILE=ksu-only TEST_PREFLIGHT_RC=17 bash "$INIT" > "$TMP/preflight-fail.log" 2>&1
preflight_rc=$?
set -e
[ "$preflight_rc" -ne 0 ]
grep -Fq 'KernelSU preflight/load failed' "$TMP/preflight-fail.log"
echo "INIT_KSU_ONLY_TEST_PASS: default KSU-only; no optional startup; identity and preflight failures fail closed"
