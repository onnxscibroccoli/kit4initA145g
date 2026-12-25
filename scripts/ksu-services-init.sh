#!/data/data/com.termux/files/usr/bin/bash
# Reattach approved hosts, OverlayFS, DISU, ad-block DNS and Kali after KSU rollback.
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INIT="${BROCCOLI_INIT_ENTRYPOINT:-$SCRIPT_DIR/../init}"
HOME_INIT="$HOME/init"
SU_BIN="${KSU_SU_BIN:-$(command -v su)}"
IMAGE="${BROCCOLI_OVERLAY_IMAGE:-/data/media/0/overlay_scratch.img}"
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

# Install the same supported launcher at both requested direct-home path
# (~/nh-disu) and the conventional ~/bin path. Preserve replaced copies.
install_nh_disu() {
  local destination="$1"
  if [ -f "$destination" ] && ! cmp -s "$SCRIPT_DIR/nh-disu" "$destination"; then
    cp -p "$destination" "$destination.pre-ksu-hosts-dns-kali-$(date +%Y%m%d%H%M%S)"
    install -m 700 "$SCRIPT_DIR/nh-disu" "$destination"
  elif [ ! -e "$destination" ]; then
    install -m 700 "$SCRIPT_DIR/nh-disu" "$destination"
  elif [ ! -x "$destination" ]; then
    chmod 700 "$destination"
  fi
}
install_nh_disu "$HOME/nh-disu"
BIN_DIR="$HOME/bin"
mkdir -p "$BIN_DIR"
install_nh_disu "$BIN_DIR/nh-disu"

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
export KSU_SU_BIN="$SU_BIN"
export BROCCOLI_INIT_PROFILE=full
export BROCCOLI_DIRTYINIT_BIN="$SCRIPT_DIR/dirtyinit-ksu-wrapper"
export BROCCOLI_DEXEC_BIN="$SCRIPT_DIR/dexec-ksu-wrapper"
export BROCCOLI_OVERLAY_IMAGE="$IMAGE"
export BROCCOLI_DNS_START="$SCRIPT_DIR/start-broccoli-dns-ksu-aware.sh"
export BROCCOLI_KSU_PREFLIGHT="$SCRIPT_DIR/kernelsu-preflight-check-only.sh"
export KSU_SKIP_SUI_CHECK=1
echo "KSU_SERVICES_PREFLIGHT_PASS: root verified; Sui/NeoZygisk remain disabled; SELinux=$MODE"
echo "KALI_LAUNCHERS_INSTALLED: $HOME/nh-disu $HOME/bin/nh-disu"
exec "$BASH" "$INIT"
