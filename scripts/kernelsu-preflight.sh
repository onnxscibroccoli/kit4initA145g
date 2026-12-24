#!/data/data/com.termux/files/usr/bin/bash
# KernelSU reconcile after SamsungRootKit + DirtyInit.
# DirtyInit owns the init-context privilege handoff; app_process/ksuinit performs
# the firmware-matched LKM load through DEXEC. rish is a separate Sui acceptance gate.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MODE="${1:---ensure}"
case "$MODE" in
  --ensure|--check-only) ;;
  *) echo "Usage: $0 [--ensure|--check-only]" >&2; exit 64 ;;
esac

DIRTYINIT="${BROCCOLI_DEXEC_BIN:-$HOME/dirtyinit-stable-v2}"
[ -x "$DIRTYINIT" ] || DIRTYINIT="$HOME/dirtyinit"
LOADER="${KSU_LOADER:-$SCRIPT_DIR/kernelsu-a146u-load.sh}"
RISH_BIN="${KSU_RISH_BIN:-$(command -v rish || true)}"

log() { printf 'KSU:%s %s\n' "$1" "$2"; }
die() { log FAILED "$*"; exit 1; }

[ -x "$DIRTYINIT" ] || die "DirtyInit relay unavailable; run SamsungRootKit and initialize DirtyInit first"
[ -x "$HOME/dirtyinit-stable-v2" ] || die "stable DirtyInit DEXEC binary unavailable"
[ -x "$LOADER" ] || die "firmware-matched KernelSU loader missing: $LOADER"

IDENTITY="$("$DIRTYINIT" id 2>&1)" || die "DirtyInit identity check failed: $IDENTITY"
printf '%s\n' "$IDENTITY" | grep -Fq 'uid=0(root)' || die "DirtyInit relay is not UID 0"
printf '%s\n' "$IDENTITY" | grep -Fq 'context=u:r:init:s0' || die "DirtyInit relay is not u:r:init:s0"
log INIT_CONTEXT_VERIFIED "uid=0 context=u:r:init:s0"

if [ "$MODE" = "--check-only" ]; then
  LOAD_OUTPUT="$("$LOADER" --probe-only 2>&1)" || {
    printf '%s\n' "$LOAD_OUTPUT" >&2
    die "KernelSU native probe failed"
  }
  printf '%s\n' "$LOAD_OUTPUT"
  printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'HAS_KSU_BEFORE=1' ||
    die "KernelSU is not active; --check-only did not insert a module"
  log LKM_VERIFIED "native libksud probe reports HAS_KSU_BEFORE=1"
else
  LOAD_OUTPUT="$("$LOADER" 2>&1)" || {
    printf '%s\n' "$LOAD_OUTPUT" >&2
    die "DirtyInit DEXEC KernelSU loader failed"
  }
  printf '%s\n' "$LOAD_OUTPUT"
  if printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'HAS_KSU_AFTER=1' ||
     printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'KSU_ALREADY_LOADED=1' ||
     printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'ALREADY_LOADED'; then
    log LKM_VERIFIED "native libksud confirms KernelSU is active"
  else
    die "loader returned success without an explicit active-KernelSU result"
  fi
fi

# Root handoff is intentionally a separate gate. Sui may be unavailable while
# KernelSU's LKM is already loaded; do not misreport that as an LKM load failure.
if [ -n "$RISH_BIN" ] && [ -x "$RISH_BIN" ]; then
  if KSU_STATE="$("$RISH_BIN" -c 'id -u; id -Z; readlink /proc/self/ns/mnt; readlink /proc/1/ns/mnt; grep -E "^kernelsu[[:space:]]" /proc/modules || true; /data/adb/ksud -V; /data/adb/ksud boot-info current-kmi' 2>&1)"; then
    UID_NOW="$(printf '%s\n' "$KSU_STATE" | sed -n '1p')"
    CTX_NOW="$(printf '%s\n' "$KSU_STATE" | sed -n '2p')"
    SELF_NS="$(printf '%s\n' "$KSU_STATE" | sed -n '3p')"
    PID1_NS="$(printf '%s\n' "$KSU_STATE" | sed -n '4p')"
    [ "$UID_NOW" = "0" ] || die "KSU rish UID mismatch: $UID_NOW"
    [ "$CTX_NOW" = "u:r:ksu:s0" ] || die "KSU rish SELinux context mismatch: $CTX_NOW"
    [ -n "$SELF_NS" ] && [ "$SELF_NS" = "$PID1_NS" ] ||
      die "KSU rish mount namespace mismatch: self=$SELF_NS pid1=$PID1_NS"
    printf '%s\n' "$KSU_STATE" | grep -Eq '^kernelsu[[:space:]]' ||
      die "KernelSU module not visible through KSU rish"
    printf '%s\n' "$KSU_STATE" | grep -Fq 'ksud samsung-v2.2 (uapi: 5)' ||
      die "unexpected ksud version"
    printf '%s\n' "$KSU_STATE" | grep -Fxq 'android15-6.6' ||
      die "unexpected KernelSU KMI"
    printf '%s\n' "$KSU_STATE"
    log VERIFIED "UID 0, u:r:ksu:s0, live LKM, KMI android15-6.6, PID 1 mount namespace"
    exit 0
  else
    log ROOT_HANDOFF_NOT_PROVEN "rish exists but Sui Binder/server is unavailable; LKM remains independently verified"
  fi
else
  log ROOT_HANDOFF_NOT_PROVEN "rish unavailable; Sui/SystemServer Binder gate remains separate"
fi

log INITIALIZED "KernelSU LKM initialized through DirtyInit DEXEC; root-manager handoff not yet proven"
exit 0
