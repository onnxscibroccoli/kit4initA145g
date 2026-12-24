#!/data/data/com.termux/files/usr/bin/bash
# Post-SamsungRootKit / post-DirtyInit KernelSU reconcile.
# DirtyInit is the bootstrap privilege provider; after KSU loads, rish must
# prove the KSU root domain and PID 1 mount namespace before success is reported.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MODE="${1:---ensure}"
case "$MODE" in --ensure|--check-only) ;; *) echo "Usage: $0 [--ensure|--check-only]" >&2; exit 64 ;; esac
DIRTYINIT="${BROCCOLI_DEXEC_BIN:-$HOME/dirtyinit-stable-v2}"
[ -x "$DIRTYINIT" ] || DIRTYINIT="$HOME/dirtyinit"
DEXEC="${KSU_DEXEC_BIN:-$HOME/dirtyinit-stable-v2}"
LOADER="${KSU_LOADER:-$SCRIPT_DIR/kernelsu-a146u-load.sh}"
RISH_BIN="${KSU_RISH_BIN:-$(command -v rish || true)}"
log() { printf 'KSU:%s %s\n' "$1" "$2"; }
die() { log FAILED "$*"; exit 1; }

[ -x "$DIRTYINIT" ] || die "DirtyInit relay unavailable; run SamsungRootKit and initialize DirtyInit first"
[ -x "$DEXEC" ] || die "stable DirtyInit DEXEC unavailable"
IDENTITY="$("$DIRTYINIT" id 2>&1)" || die "DirtyInit identity check failed"
printf '%s\n' "$IDENTITY" | grep -Fq 'uid=0(root)' || die "DirtyInit relay is not UID 0"
printf '%s\n' "$IDENTITY" | grep -Fq 'context=u:r:init:s0' || die "DirtyInit relay is not in u:r:init:s0"
[ -x "$LOADER" ] || die "firmware-matched KernelSU loader missing: $LOADER"

if [ "$MODE" = "--check-only" ]; then
  "$LOADER" --probe-only || die "KernelSU native probe failed"
else
  "$LOADER" || die "KernelSU DEXEC loader did not verify active module"
fi

# The DirtyInit abstract socket may deny direct access from the untrusted
# Termux app domain after KSU loads. Verify KSU root first, then verify that
# the same DirtyInit relay remains callable from the KSU/Shizuku rish domain.
if "$DIRTYINIT" id >/dev/null 2>&1; then
  log DIRTYINIT_RETAINED "DirtyInit relay remains reachable after KSU reconcile"
else
  log DIRTYINIT_DIRECT_DENIED "Termux app domain cannot connect to @dfi_init directly; validating the same relay through KSU rish"
fi

[ -n "$RISH_BIN" ] && [ -x "$RISH_BIN" ] || die "rish is unavailable; cannot verify KSU root handoff"
KSU_STATE="$("$RISH_BIN" -c 'id -u; id -Z; readlink /proc/self/ns/mnt; readlink /proc/1/ns/mnt; grep -E "^kernelsu[[:space:]]" /proc/modules || true; /data/adb/ksud -V; /data/adb/ksud boot-info current-kmi' 2>&1)" ||
  die "rish could not inspect KernelSU state: $KSU_STATE"
UID_NOW="$(printf '%s\n' "$KSU_STATE" | sed -n '1p')"
CTX_NOW="$(printf '%s\n' "$KSU_STATE" | sed -n '2p')"
SELF_NS="$(printf '%s\n' "$KSU_STATE" | sed -n '3p')"
PID1_NS="$(printf '%s\n' "$KSU_STATE" | sed -n '4p')"
[ "$UID_NOW" = "0" ] || die "KSU rish UID is not 0: $UID_NOW"
[ "$CTX_NOW" = "u:r:ksu:s0" ] || die "KSU rish SELinux context mismatch: $CTX_NOW"
[ -n "$SELF_NS" ] && [ "$SELF_NS" = "$PID1_NS" ] || die "KSU rish mount namespace does not match PID 1: self=$SELF_NS pid1=$PID1_NS"
printf '%s\n' "$KSU_STATE" | grep -Eq '^kernelsu[[:space:]]' || die "KernelSU module not visible in /proc/modules through KSU context"
printf '%s\n' "$KSU_STATE" | grep -Fq 'ksud samsung-v2.2 (uapi: 5)' || die "expected Samsung KernelSU ksud version not available"
printf '%s\n' "$KSU_STATE" | grep -Fxq 'android15-6.6' || die "ksud current KMI is not android15-6.6"
printf '%s\n' "$KSU_STATE"
log KSU_ROOT_VERIFIED "kernelsu LKM active; uid=0 context=u:r:ksu:s0; ksud samsung-v2.2; KMI=android15-6.6; mount namespace=$SELF_NS matches PID 1"

# The untrusted Termux app domain may be denied direct access to @dfi_init
# after the KSU transition. Verify the same DirtyInit client through KSU rish.
DIRTYINIT_HANDOFF="$("$RISH_BIN" -c "$HOME/dirtyinit id" 2>&1)" ||
  die "KSU root works but DirtyInit relay is not reachable through rish: $DIRTYINIT_HANDOFF"
printf '%s\n' "$DIRTYINIT_HANDOFF" | grep -Fq 'uid=0(root)' ||
  die "DirtyInit handoff did not return uid=0: $DIRTYINIT_HANDOFF"
printf '%s\n' "$DIRTYINIT_HANDOFF" | grep -Fq 'context=u:r:init:s0' ||
  die "DirtyInit handoff did not return u:r:init:s0: $DIRTYINIT_HANDOFF"
printf '%s\n' "$DIRTYINIT_HANDOFF"
log VERIFIED "KernelSU root and PID 1 namespace verified; DirtyInit @dfi_init relay remains usable through KSU rish"
