#!/data/data/com.termux/files/usr/bin/bash
# Reattach approved hosts, OverlayFS, DISU, ad-block DNS and Kali after KSU rollback.
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INIT="${BROCCOLI_INIT_ENTRYPOINT:-$SCRIPT_DIR/../init}"
HOME_INIT="$HOME/init"
SU_BIN="${KSU_SU_BIN:-$(command -v su)}"
IMAGE="${BROCCOLI_OVERLAY_IMAGE:-/data/media/0/overlay_scratch.img}"
DIRTYINIT_BIN="${BROCCOLI_DIRTYINIT_BIN:-$HOME/dirtyinit}"
DEXEC_BIN="${BROCCOLI_DEXEC_BIN:-$HOME/dirtyinit-stable-v2}"
[ -x "$INIT" ] || { echo "Missing repository init entrypoint: $INIT" >&2; exit 69; }

# Keep ~/init aligned with the repository entrypoint while preserving the
# previous copy for rollback/audit.
if [ -f "$HOME_INIT" ] && ! cmp -s "$INIT" "$HOME_INIT"; then
  BACKUP="$HOME/init.pre-ksu-hosts-dns-kali-$(date +%Y%m%d%H%M%S)"
  cp -p "$HOME_INIT" "$BACKUP"
  cp -p "$INIT" "$HOME_INIT"
  chmod 755 "$HOME_INIT"
elif [ ! -e "$HOME_INIT" ]; then
  cp -p "$INIT" "$HOME_INIT"
  chmod 755 "$HOME_INIT"
fi

BIN_DIR="$HOME/bin"
NH_DISU="$BIN_DIR/nh-disu"
mkdir -p "$BIN_DIR"
if [ -f "$NH_DISU" ] && ! cmp -s "$SCRIPT_DIR/nh-disu" "$NH_DISU"; then
  cp -p "$NH_DISU" "$NH_DISU.pre-ksu-hosts-dns-kali-$(date +%Y%m%d%H%M%S)"
  cp -p "$SCRIPT_DIR/nh-disu" "$NH_DISU"
  chmod 700 "$NH_DISU"
elif [ ! -e "$NH_DISU" ]; then
  cp -p "$SCRIPT_DIR/nh-disu" "$NH_DISU"
  chmod 700 "$NH_DISU"
fi

[ -x "$SU_BIN" ] || { echo "KernelSU su binary unavailable" >&2; exit 69; }
ROOT_PROBE="$(timeout 8 "$SU_BIN" -M -c 'id -u; id -Z' 2>&1)" || {
  echo "KernelSU root verification failed: $ROOT_PROBE" >&2; exit 77;
}
printf '%s\n' "$ROOT_PROBE" | head -n1 | grep -Fxq '0' || {
  echo "KernelSU su did not return UID 0" >&2; exit 77;
}
printf '%s\n' "$ROOT_PROBE" | grep -Fq 'u:r:ksu:s0' || {
  echo "KernelSU SELinux context mismatch" >&2; exit 77;
}

# Do not re-enable either Zygisk module during the rollback recovery path.
"$SU_BIN" -M -c 'for m in /data/adb/modules/zygisk-sui /data/adb/modules/zygisksu; do
  [ ! -d "$m" ] || [ -f "$m/disable" ] || { echo "module is enabled: $m" >&2; exit 42; }
done' || {
  echo "Refusing services attach while Sui/NeoZygisk module disable markers are absent" >&2
  exit 77
}
MODE="$("$SU_BIN" -M -c getenforce 2>/dev/null | tail -n 1)"
if [ "$MODE" = "Enforcing" ]; then
  if [ "${BROCCOLI_SETENFORCE_PERMISSIVE:-0}" = "1" ]; then
    "$SU_BIN" -M -c 'setenforce 0'
    MODE="$("$SU_BIN" -M -c getenforce 2>/dev/null | tail -n 1)"
  else
    echo "SELinux is Enforcing; the current hosts bind requires Permissive on this firmware." >&2
    echo "If explicitly approved, rerun with BROCCOLI_SETENFORCE_PERMISSIVE=1." >&2
    exit 77
  fi
fi
[ "$MODE" = "Permissive" ] || { echo "Unexpected SELinux mode: $MODE" >&2; exit 77; }
"$SU_BIN" -M -c "test -f '$IMAGE'" || { echo "Scratch image missing: $IMAGE" >&2; exit 69; }

# IMPORTANT: KSU and DirtyInit are different privilege contexts.
# KSU verifies the LKM/root provider, but it must not replace the manually
# initialized DirtyInit relay for the integrated bootstrap. DISU's broker
# reconciler intentionally requires uid=0 in u:r:init:s0 for relay inspection
# and staging, then starts app_process in toolbox through stable DEXEC.
[ -x "$DIRTYINIT_BIN" ] || {
  echo "Manual DirtyInit relay client missing: $DIRTYINIT_BIN" >&2
  echo "Run SamsungRootKit, start DirtyInit manually in Termux, then retry ~/init." >&2
  exit 69
}
[ -x "$DEXEC_BIN" ] || {
  echo "Stable DirtyInit DEXEC binary missing: $DEXEC_BIN" >&2
  exit 69
}
RELAY_IDENTITY="$("$DIRTYINIT_BIN" id 2>&1)" || {
  echo "Manual DirtyInit relay unavailable: $RELAY_IDENTITY" >&2
  exit 77
}
printf '%s\n' "$RELAY_IDENTITY" | grep -Fq 'uid=0(root)' || {
  echo "DirtyInit relay did not return UID 0: $RELAY_IDENTITY" >&2
  exit 77
}
printf '%s\n' "$RELAY_IDENTITY" | grep -Fq 'context=u:r:init:s0' || {
  echo "DirtyInit relay context mismatch; KSU su -c is not a substitute for the init relay: $RELAY_IDENTITY" >&2
  exit 77
}

export KSU_SU_BIN="$SU_BIN"
export BROCCOLI_INIT_PROFILE=full
# Preserve the exact manually initialized relay and its stable DEXEC client.
# Do not route these commands through dirtyinit-ksu-wrapper/dexec-ksu-wrapper:
# those change the SELinux caller domain and violate disu-broker-start's gate.
export BROCCOLI_DIRTYINIT_BIN="$DIRTYINIT_BIN"
export BROCCOLI_DEXEC_BIN="$DEXEC_BIN"
export BROCCOLI_OVERLAY_IMAGE="$IMAGE"
export BROCCOLI_DNS_START="$SCRIPT_DIR/start-broccoli-dns-ksu-aware.sh"
export BROCCOLI_KSU_PREFLIGHT="$SCRIPT_DIR/kernelsu-preflight-check-only.sh"
export KSU_SKIP_SUI_CHECK=1
echo "KSU_SERVICES_PREFLIGHT_PASS: KSU root verified; DirtyInit uid=0/u:r:init:s0 relay verified; Sui/NeoZygisk remain disabled; SELinux=$MODE"
exec "$BASH" "$INIT"
