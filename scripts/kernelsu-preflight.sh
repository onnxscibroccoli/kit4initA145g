#!/data/data/com.termux/files/usr/bin/bash
# Verify KernelSU's kernel module and enter PID 1's mount namespace through su --mount-master.
# This does not mount a filesystem: KernelSU is a kernel module, not a mountpoint.
set -Eeuo pipefail

MODE="${1:---ensure}"
case "$MODE" in --ensure|--check-only) ;; *) echo "Usage: $0 [--ensure|--check-only]" >&2; exit 64 ;; esac

SU_BIN="${KSU_SU_BIN:-$(command -v su || true)}"
KSUD="${KSU_KSUD_BIN:-/data/adb/ksud}"
log() { printf 'KSU:%s %s\n' "$1" "$2"; }
die() { log FAILED "$*"; exit 1; }

[ -n "$SU_BIN" ] && [ -x "$SU_BIN" ] || die "su client unavailable; cannot inspect or initialize KernelSU"
module_loaded() {
  grep -qE '^kernelsu[[:space:]]' /proc/modules 2>/dev/null ||
    [ -d /sys/module/kernelsu ]
}
ksud_executable() { "$SU_BIN" -c "test -x $KSUD" >/dev/null 2>&1; }
root_uid() { "$SU_BIN" -c 'id -u' 2>/dev/null | tr -d '\r'; }
root_context() { "$SU_BIN" -c 'id -Z' 2>/dev/null | tr -d '\r'; }

# If the KSU LKM is absent, only attempt ksud late-load when an independent
# root provider already grants uid 0. Never try raw insmod or execute ksud
# through DirtyInit's u:r:init:s0 relay (documented SELinux exec limitation).
if ! module_loaded; then
  if [ "$MODE" = "--check-only" ]; then
    die "KernelSU LKM absent from /proc/modules and /sys/module"
  fi
  UID_NOW="$(root_uid || true)"
  CTX_NOW="$(root_context || true)"
  [ "$UID_NOW" = "0" ] || die "KernelSU LKM absent and no independent uid=0 executor; a Termux process cannot load a kernel module without an existing privileged provider"
  [ "$CTX_NOW" != "u:r:ksu:s0" ] || die "inconsistent state: KSU context exists but kernelsu LKM is absent"
  ksud_executable || die "KernelSU LKM absent and ksud late-load binary unavailable at $KSUD"
  log RECOVERY "KernelSU LKM absent; attempting documented ksud late-load through existing independent root provider"
  LOAD_OUTPUT="$("$SU_BIN" -c "$KSUD late-load" 2>&1)" || {
    printf '%s\n' "$LOAD_OUTPUT" >&2
    module_loaded || die "ksud late-load failed and kernelsu LKM remains absent"
  }
  [ -z "$LOAD_OUTPUT" ] || printf '%s\n' "$LOAD_OUTPUT"
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    module_loaded && break
    sleep 1
  done
  module_loaded || die "ksud late-load returned but kernelsu LKM did not appear in /proc/modules"
  log INITIALIZED "KernelSU LKM loaded by ksud late-load"
else
  log ALREADY_LOADED "kernelsu module present in /proc/modules or /sys/module"
fi

UID_NOW="$(root_uid || true)"
[ "$UID_NOW" = "0" ] || die "KernelSU module is present but su did not grant uid=0"
CTX_NOW="$(root_context || true)"
[ "$CTX_NOW" = "u:r:ksu:s0" ] || die "unexpected root SELinux context: ${CTX_NOW:-unavailable}"

ksud_executable || die "ksud binary unavailable: $KSUD"
KSU_VERSION="$("$SU_BIN" --mount-master -c "$KSUD -V" 2>/dev/null)" || die "ksud version probe failed in PID 1 mount namespace"
printf '%s\n' "$KSU_VERSION" | grep -qi 'ksud' || die "unexpected ksud version output: $KSU_VERSION"

NS_OUTPUT="$("$SU_BIN" --mount-master -c 'printf "%s\\n%s\\n" "$(readlink /proc/self/ns/mnt)" "$(readlink /proc/1/ns/mnt)"' 2>/dev/null)" || die "su --mount-master failed"
MASTER_NS="$(printf '%s\n' "$NS_OUTPUT" | sed -n '1p')"
PID1_NS="$(printf '%s\n' "$NS_OUTPUT" | sed -n '2p')"
[ -n "$MASTER_NS" ] && [ "$MASTER_NS" = "$PID1_NS" ] || die "master mount namespace mismatch: self=$MASTER_NS PID1=$PID1_NS"

"$SU_BIN" --mount-master -c "test -x $KSUD && test -d /data/adb/ksu" >/dev/null 2>&1 ||
  die "KernelSU userspace files are not accessible in PID 1 mount namespace"

log VERIFIED "module=kernelsu uid=$UID_NOW context=$CTX_NOW version=$KSU_VERSION master_ns=$MASTER_NS pid1_ns=$PID1_NS"
log NOTE "KernelSU is loaded, not mounted as a filesystem; --mount-master enters PID 1's mount namespace"
