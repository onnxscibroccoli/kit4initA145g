#!/data/data/com.termux/files/usr/bin/bash
# Reattach approved hosts, OverlayFS, DISU, ad-block DNS and Kali after KSU rollback.
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INIT="${BROCCOLI_INIT_ENTRYPOINT:-$SCRIPT_DIR/../init}"
HOME_INIT="$HOME/init"
SU_BIN="${KSU_SU_BIN:-$(command -v su)}"
IMAGE="${BROCCOLI_OVERLAY_IMAGE:-/sdcard/overlay_scratch.img}"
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
# Provide the explicitly requested home-level invocation as well as ~/bin.
# Preserve any unrelated pre-existing file/link before installing the alias.
HOME_NH_DISU="$HOME/nh-disu"
if [ -L "$HOME_NH_DISU" ]; then
  if [ "$(readlink "$HOME_NH_DISU")" != "$NH_DISU" ]; then
    mv "$HOME_NH_DISU" "$HOME_NH_DISU.pre-ksu-hosts-dns-kali-$(date +%Y%m%d%H%M%S)"
    ln -s "$NH_DISU" "$HOME_NH_DISU"
  fi
elif [ -e "$HOME_NH_DISU" ]; then
  if ! cmp -s "$NH_DISU" "$HOME_NH_DISU"; then
    cp -p "$HOME_NH_DISU" "$HOME_NH_DISU.pre-ksu-hosts-dns-kali-$(date +%Y%m%d%H%M%S)"
    rm -f "$HOME_NH_DISU"
    ln -s "$NH_DISU" "$HOME_NH_DISU"
  fi
else
  ln -s "$NH_DISU" "$HOME_NH_DISU"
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
export KSU_SU_BIN="$SU_BIN"
# Restore Android character devices required by NSS/Firefox before DNS services.
bash "$SCRIPT_DIR/ensure-kali-chroot-devices.sh"
export BROCCOLI_INIT_PROFILE=full
export BROCCOLI_DIRTYINIT_BIN="$SCRIPT_DIR/dirtyinit-ksu-wrapper"
export BROCCOLI_DEXEC_BIN="$SCRIPT_DIR/dexec-ksu-wrapper"
export BROCCOLI_OVERLAY_IMAGE="$IMAGE"
export BROCCOLI_DNS_START="$SCRIPT_DIR/start-broccoli-dns-ksu-aware.sh"
export BROCCOLI_KSU_PREFLIGHT="$SCRIPT_DIR/kernelsu-preflight-check-only.sh"
export KSU_SKIP_SUI_CHECK=1
# Start the bounded app/server OOM guard only after manual KSU root and
# disabled-module gates pass. No Termux:Boot or automatic root reattach is used.
OOM_GUARD_INSTALLER="$SCRIPT_DIR/install-broccoli-app-oom-guard-service.sh"
if [ -x "$OOM_GUARD_INSTALLER" ]; then
  if "$OOM_GUARD_INSTALLER"; then
    echo "APP_OOM_GUARD=RUNIT_SUPERVISED"
  else
    echo "APP_OOM_GUARD=NOT_STARTED (non-fatal; inspect OOM guard logs)"
  fi
else
  echo "APP_OOM_GUARD=NOT_INSTALLED"
fi

# Hold a user-space partial wakelock while Termux runit is active so the
# supervised RDC/server tree can continue while ChatGPT is foreground.
RUNTIME_WAKELOCK_INSTALLER="$SCRIPT_DIR/install-broccoli-runtime-wakelock-service.sh"
if [ -x "$RUNTIME_WAKELOCK_INSTALLER" ]; then
  if "$RUNTIME_WAKELOCK_INSTALLER"; then
    echo "RUNTIME_WAKELOCK=RUNIT_SUPERVISED"
  else
    echo "RUNTIME_WAKELOCK=NOT_STARTED (non-fatal; inspect wakelock service log)"
  fi
else
  echo "RUNTIME_WAKELOCK=NOT_INSTALLED"
fi

DESKTOP_OOM_GUARD_INSTALLER="$SCRIPT_DIR/install-broccoli-desktop-oom-guard-service.sh"
if [ -x "$DESKTOP_OOM_GUARD_INSTALLER" ]; then
  if "$DESKTOP_OOM_GUARD_INSTALLER"; then
    echo "DESKTOP_OOM_GUARD=RUNIT_SUPERVISED"
  else
    echo "DESKTOP_OOM_GUARD=NOT_STARTED (non-fatal; inspect desktop guard logs)"
  fi
else
  echo "DESKTOP_OOM_GUARD=NOT_INSTALLED"
fi
echo "KSU_SERVICES_PREFLIGHT_PASS: root verified; Sui/NeoZygisk remain disabled; SELinux=$MODE"
exec "$BASH" "$INIT"
