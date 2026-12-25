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
  printf '0\nu:r:ksu:s0\n'
  exit 0
fi
if [ "$1" = "-c" ]; then
  case "$2" in
    getenforce) echo "${FAKE_SELINUX_MODE:-Permissive}"; exit 0 ;;
    *) exit 0 ;;
  esac
fi
exit 64
SH
cat > "$TMP/home/init" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$BROCCOLI_INIT_PROFILE" "$BROCCOLI_DIRTYINIT_BIN" "$BROCCOLI_DEXEC_BIN" "$BROCCOLI_OVERLAY_IMAGE" "$BROCCOLI_DNS_START" "$BROCCOLI_KSU_PREFLIGHT" "$KSU_SKIP_SUI_CHECK" "$KSU_SU_BIN" > "$KSU_SERVICES_CAPTURE"
SH
chmod 755 "$TMP/fake-su" "$TMP/home/init"
export HOME="$TMP/home" KSU_SU_BIN="$TMP/fake-su" KSU_SERVICES_CAPTURE="$TMP/capture"
export BROCCOLI_INIT_ENTRYPOINT="$TMP/home/init"
export BROCCOLI_OVERLAY_IMAGE="$TMP/overlay.img"
bash "$ROOT/scripts/ksu-services-init.sh" > "$TMP/pass.log"
grep -Fxq 'full' "$TMP/capture"
grep -Fxq "$ROOT/scripts/dirtyinit-ksu-wrapper" "$TMP/capture"
grep -Fxq "$ROOT/scripts/dexec-ksu-wrapper" "$TMP/capture"
grep -Fxq "$TMP/overlay.img" "$TMP/capture"
grep -Fxq "$ROOT/scripts/start-broccoli-dns-ksu-aware.sh" "$TMP/capture"
grep -Fxq "$ROOT/scripts/kernelsu-preflight-check-only.sh" "$TMP/capture"
grep -Fxq '1' "$TMP/capture"
# Enforcing is a hard stop unless the operator explicitly opts in.
rm -f "$KSU_SERVICES_CAPTURE"
set +e
FAKE_SELINUX_MODE=Enforcing bash "$ROOT/scripts/ksu-services-init.sh" > "$TMP/enforcing.log" 2>&1
rc=$?
set -e
[ "$rc" -eq 77 ]
[ ! -e "$KSU_SERVICES_CAPTURE" ]
grep -Fq 'BROCCOLI_SETENFORCE_PERMISSIVE=1' "$TMP/enforcing.log"
echo "KSU_SERVICES_INIT_TEST_PASS: root gate, disabled-module gate, explicit SELinux opt-in, wrapper wiring"
