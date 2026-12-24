#!/data/data/com.termux/files/usr/bin/bash
# SM-A146U KernelSU LKM loader using the already-running SamsungRootKit +
# DirtyInit relay. This is a post-DirtyInit action, not an early-boot loader.
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
STAGE_DIR="${KSU_STAGE_DIR:-$HOME/ksu-a146u-stage-51462036715}"
RUNTIME_DIR="${KSU_RUNTIME_DIR:-/data/local/tmp/ksu-a146u}"
DIRTYINIT="${BROCCOLI_DEXEC_BIN:-$HOME/dirtyinit-stable-v2}"
[ -x "$DIRTYINIT" ] || DIRTYINIT="$HOME/dirtyinit"
DEXEC="${KSU_DEXEC_BIN:-$HOME/dirtyinit-stable-v2}"
KO="$STAGE_DIR/kernelsu-a146u-ko/kernelsu-a146u.ko"
KO_SHA_FILE="$STAGE_DIR/kernelsu-a146u-ko/kernelsu-a146u.ko.sha256"
MANIFEST="$STAGE_DIR/kernelsu-a146u-ko/kernelsu-a146u-manifest.json"
LIB="$STAGE_DIR/libksud-a146u-so/out/a146u/libksud.so"
LIB_SHA_FILE="$STAGE_DIR/libksud-a146u-so/out/a146u/libksud.so.sha256"
JAR="$STAGE_DIR/ksu-a146u-loader-jar/ksu-a146u-loader.jar"
JAR_SHA_FILE="$STAGE_DIR/ksu-a146u-loader-jar/ksu-a146u-loader.jar.sha256"
LAUNCHER="$SCRIPT_DIR/launch-kernelsu-a146u-loader.sh"
GATE_B_SCRIPT="$SCRIPT_DIR/kernelsu-a146u-gate-b.sh"
CAPTURE_SCRIPT="$SCRIPT_DIR/kernelsu-a146u-capture.sh"
KALLSYMS_VERIFIER="$SCRIPT_DIR/verify-kernelsu-kallsyms.py"
MODE=load
PARAMS="${KSU_MODULE_PARAMS:-allow_shell=1 preserve_permissive=1}"

usage() {
  cat <<'EOF'
Usage: kernelsu-a146u-load.sh [--probe-only] [--stage-dir DIR] [--params PARAMS]
Requires SamsungRootKit already run and the DirtyInit relay already initialized.
All privileged operations use DirtyInit/DEXEC; stock app_process loads the
firmware-matched KSU LKM through the repo's JNI loader. No TWRP/boot writes.
EOF
}
while [ "$#" -gt 0 ]; do
  case "$1" in
    --probe-only) MODE=probe; shift ;;
    --stage-dir) STAGE_DIR="$2"; shift 2 ;;
    --params) PARAMS="$2"; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 64 ;;
  esac
done

fail() { echo "KSU_A146U_FAIL: $*" >&2; exit 1; }
log() { printf 'KSU_A146U:%s %s\n' "$1" "$2"; }
[ -x "$DIRTYINIT" ] || fail "DirtyInit relay client unavailable"
[ -x "$DEXEC" ] || fail "stable DirtyInit DEXEC unavailable"
IDENTITY="$("$DIRTYINIT" id 2>&1)" || fail "DirtyInit relay not initialized: $IDENTITY"
printf '%s\n' "$IDENTITY" | grep -Fq 'uid=0(root)' || fail "DirtyInit relay is not UID 0"
printf '%s\n' "$IDENTITY" | grep -Fq 'context=u:r:init:s0' || fail "DirtyInit relay is not u:r:init:s0"
[ -f "$KO" ] && [ -f "$KO_SHA_FILE" ] && [ -f "$MANIFEST" ] || fail "KSU kernel artifact set missing in $STAGE_DIR"
[ -f "$LIB" ] && [ -f "$LIB_SHA_FILE" ] && [ -f "$JAR" ] && [ -f "$JAR_SHA_FILE" ] && [ -f "$LAUNCHER" ] && [ -f "$GATE_B_SCRIPT" ] && [ -f "$CAPTURE_SCRIPT" ] && [ -f "$KALLSYMS_VERIFIER" ] || fail "KSU userspace/helper artifact set incomplete"
if ! printf '%s\\n' "$PARAMS" | grep -Eq '^[A-Za-z0-9_=,.-]+( [A-Za-z0-9_=,.-]+)*

check_sha() {
  local file="$1" sha_file="$2" label="$3" expected actual
  expected="$(awk '{print $1}' "$sha_file")"
  actual="$(sha256sum "$file" | awk '{print $1}')"
  [ -n "$expected" ] && [ "$actual" = "$expected" ] || fail "$label SHA-256 mismatch: actual=$actual expected=$expected"
  log SHA256 "$label=$actual"
}
check_sha "$KO" "$KO_SHA_FILE" KO
check_sha "$LIB" "$LIB_SHA_FILE" LIB
check_sha "$JAR" "$JAR_SHA_FILE" JAR

echo "=== Gate A: exact SM-A146U ABI / vermagic / CRC / CFI / SCS ==="
python3 "$SCRIPT_DIR/verify-kernelsu-ko-a146u.py" "$KO" --objdump "${LLVM_OBJDUMP:-llvm-objdump}" >/dev/null ||
  fail "full static ABI verifier rejected kernelsu.ko"
"$SCRIPT_DIR/kernelsu-a146u-stage.sh" "$KO" "$LIB" >/dev/null ||
  fail "vermagic/module_layout static preflight failed"
log PASS "Gate A static artifact verification"

"$DIRTYINIT" mkdir -p "$RUNTIME_DIR" || fail "cannot create runtime staging directory"
for pair in "$KO|kernelsu-a146u.ko|0644" "$LIB|libksud.so|0755" "$JAR|ksu-a146u-loader.jar|0644" "$LAUNCHER|launch.sh|0755" "$GATE_B_SCRIPT|gate-b.sh|0755" "$CAPTURE_SCRIPT|capture.sh|0755"; do
  src="${pair%%|*}"; rest="${pair#*|}"; name="${rest%%|*}"; mode="${rest##*|}"
  dst="$RUNTIME_DIR/$name"
  "$DIRTYINIT" cp "$src" "$dst" || fail "DirtyInit could not stage $name"
  "$DIRTYINIT" chmod "$mode" "$dst" || fail "DirtyInit could not chmod $name"
  expected="$(sha256sum "$src" | awk '{print $1}')"
  actual="$("$DIRTYINIT" sha256sum "$dst" | awk '{print $1}')"
  [ "$actual" = "$expected" ] || fail "staged artifact hash mismatch: $name"
done
log PASS "Runtime artifacts staged and hash-verified through DirtyInit"

PROBE_LOG="$RUNTIME_DIR/probe.log"
PROBE_RC="$RUNTIME_DIR/probe.rc"
"$DEXEC" dexec -d toolbox /system/bin/sh "$RUNTIME_DIR/capture.sh" "$PROBE_LOG" "$PROBE_RC" \
  /system/bin/sh "$RUNTIME_DIR/launch.sh" "$RUNTIME_DIR/ksu-a146u-loader.jar" \
  --probe --lib "$RUNTIME_DIR/libksud.so" || fail "DEXEC app_process probe launch failed"
PROBE_OUTPUT="$("$DIRTYINIT" cat "$PROBE_LOG" 2>/dev/null || cat "$PROBE_LOG" 2>/dev/null || true)"
PROBE_EXIT="$("$DIRTYINIT" cat "$PROBE_RC" 2>/dev/null | tr -d '[:space:]' || cat "$PROBE_RC" 2>/dev/null | tr -d '[:space:]' || true)"
printf '%s\n' "$PROBE_OUTPUT"
[ "$PROBE_EXIT" = "0" ] || fail "app_process native probe exit=$PROBE_EXIT"
if printf '%s\n' "$PROBE_OUTPUT" | grep -Fq 'HAS_KSU_BEFORE=1'; then
  log ALREADY_LOADED "native libksud probe confirms KernelSU already active"
  exit 0
fi
printf '%s\n' "$PROBE_OUTPUT" | grep -Fq 'HAS_KSU_BEFORE=0' || fail "native probe did not report a valid KernelSU state"
if [ "$MODE" = probe ]; then
  log PROBE_ONLY "KernelSU not loaded; no module insertion attempted"
  exit 0
fi

echo "=== Gate B: DirtyInit DEXEC kallsyms resolution (235 required symbols) ==="
TMP_DIR="$RUNTIME_DIR/gate-b"
KALLSYMS="$TMP_DIR/kallsyms"
GATE_RC="$TMP_DIR/rc"
RESTORE_RC="$TMP_DIR/restore.rc"
"$DIRTYINIT" mkdir -p "$TMP_DIR"
KPTR_ORIG="$("$DIRTYINIT" cat /proc/sys/kernel/kptr_restrict | tr -d '[:space:]')"
case "$KPTR_ORIG" in 0|1|2) ;; *) fail "unexpected kptr_restrict value: $KPTR_ORIG" ;; esac
"$DEXEC" dexec -d toolbox /system/bin/sh "$RUNTIME_DIR/gate-b.sh" "$KALLSYMS" "$GATE_RC" "$RESTORE_RC" ||
  fail "DirtyInit DEXEC Gate B execution failed"
GATE_STATUS="$("$DIRTYINIT" cat "$GATE_RC" 2>/dev/null | tr -d '[:space:]' || true)"
RESTORE_STATUS="$("$DIRTYINIT" cat "$RESTORE_RC" 2>/dev/null | tr -d '[:space:]' || true)"
KPTR_AFTER="$("$DIRTYINIT" cat /proc/sys/kernel/kptr_restrict | tr -d '[:space:]')"
[ "$GATE_STATUS" = "0" ] && [ "$RESTORE_STATUS" = "0" ] && [ "$KPTR_AFTER" = "$KPTR_ORIG" ] ||
  fail "Gate B incomplete or kptr_restrict not restored: gate=$GATE_STATUS restore=$RESTORE_STATUS before=$KPTR_ORIG after=$KPTR_AFTER"
"$DIRTYINIT" cat "$KALLSYMS" | python3 "$KALLSYMS_VERIFIER" "$MANIFEST" ||
  fail "Gate B did not resolve all required kernel symbols"
log PASS "Gate B resolved 235 symbols; kptr_restrict restored to $KPTR_ORIG"
"$DIRTYINIT" rm -f "$KALLSYMS" "$GATE_RC" "$RESTORE_RC"

echo "=== Gate C: DEFEX-safe app_process JNI LKM load ==="
LOAD_LOG="$RUNTIME_DIR/load.log"
LOAD_RC="$RUNTIME_DIR/load.rc"
"$DEXEC" dexec -d toolbox /system/bin/sh "$RUNTIME_DIR/capture.sh" "$LOAD_LOG" "$LOAD_RC" \
  /system/bin/sh "$RUNTIME_DIR/launch.sh" "$RUNTIME_DIR/ksu-a146u-loader.jar" \
  --load --lib "$RUNTIME_DIR/libksud.so" --ko "$RUNTIME_DIR/kernelsu-a146u.ko" --params "$PARAMS" ||
  fail "DirtyInit DEXEC app_process loader launch failed"
LOAD_OUTPUT="$("$DIRTYINIT" cat "$LOAD_LOG" 2>/dev/null || cat "$LOAD_LOG" 2>/dev/null || true)"
LOAD_EXIT="$("$DIRTYINIT" cat "$LOAD_RC" 2>/dev/null | tr -d '[:space:]' || cat "$LOAD_RC" 2>/dev/null | tr -d '[:space:]' || true)"
printf '%s\n' "$LOAD_OUTPUT"
# If module initialization affects the DEXEC relay before capture.sh can
# write its RC file, the DEXEC wrapper's zero exit plus JNI LOAD_RC=0 is the
# available evidence. The preflight independently verifies the KSU root handoff.
if [ -z "$LOAD_EXIT" ] && printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'LOAD_RC=0'; then
  LOAD_EXIT=0
  log WARNING "capture rc file missing; DEXEC wrapper returned success and JNI reported LOAD_RC=0"
fi
[ "$LOAD_EXIT" = "0" ] || fail "app_process loader exit=$LOAD_EXIT"
printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'LOAD_RC=0' || fail "JNI loader did not report LOAD_RC=0"
printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'HAS_KSU_AFTER=1' || fail "JNI loader did not confirm KernelSU after load"
log VERIFIED "LOAD_RC=0 HAS_KSU_AFTER=1 DEXEC_CAPTURE_EXIT=$LOAD_EXIT"
exit 0
; then
  fail "unsafe module params syntax"
fi

check_sha() {
  local file="$1" sha_file="$2" label="$3" expected actual
  expected="$(awk '{print $1}' "$sha_file")"
  actual="$(sha256sum "$file" | awk '{print $1}')"
  [ -n "$expected" ] && [ "$actual" = "$expected" ] || fail "$label SHA-256 mismatch: actual=$actual expected=$expected"
  log SHA256 "$label=$actual"
}
check_sha "$KO" "$KO_SHA_FILE" KO
check_sha "$LIB" "$LIB_SHA_FILE" LIB
check_sha "$JAR" "$JAR_SHA_FILE" JAR

echo "=== Gate A: exact SM-A146U ABI / vermagic / CRC / CFI / SCS ==="
python3 "$SCRIPT_DIR/verify-kernelsu-ko-a146u.py" "$KO" --objdump "${LLVM_OBJDUMP:-llvm-objdump}" >/dev/null ||
  fail "full static ABI verifier rejected kernelsu.ko"
"$SCRIPT_DIR/kernelsu-a146u-stage.sh" "$KO" "$LIB" >/dev/null ||
  fail "vermagic/module_layout static preflight failed"
log PASS "Gate A static artifact verification"

"$DIRTYINIT" mkdir -p "$RUNTIME_DIR" || fail "cannot create runtime staging directory"
for pair in "$KO|kernelsu-a146u.ko|0644" "$LIB|libksud.so|0755" "$JAR|ksu-a146u-loader.jar|0644" "$LAUNCHER|launch.sh|0755" "$GATE_B_SCRIPT|gate-b.sh|0755" "$CAPTURE_SCRIPT|capture.sh|0755"; do
  src="${pair%%|*}"; rest="${pair#*|}"; name="${rest%%|*}"; mode="${rest##*|}"
  dst="$RUNTIME_DIR/$name"
  "$DIRTYINIT" cp "$src" "$dst" || fail "DirtyInit could not stage $name"
  "$DIRTYINIT" chmod "$mode" "$dst" || fail "DirtyInit could not chmod $name"
  expected="$(sha256sum "$src" | awk '{print $1}')"
  actual="$("$DIRTYINIT" sha256sum "$dst" | awk '{print $1}')"
  [ "$actual" = "$expected" ] || fail "staged artifact hash mismatch: $name"
done
log PASS "Runtime artifacts staged and hash-verified through DirtyInit"

PROBE_LOG="$RUNTIME_DIR/probe.log"
PROBE_RC="$RUNTIME_DIR/probe.rc"
"$DEXEC" dexec -d toolbox /system/bin/sh "$RUNTIME_DIR/capture.sh" "$PROBE_LOG" "$PROBE_RC" \
  /system/bin/sh "$RUNTIME_DIR/launch.sh" "$RUNTIME_DIR/ksu-a146u-loader.jar" \
  --probe --lib "$RUNTIME_DIR/libksud.so" || fail "DEXEC app_process probe launch failed"
PROBE_OUTPUT="$("$DIRTYINIT" cat "$PROBE_LOG" 2>/dev/null || cat "$PROBE_LOG" 2>/dev/null || true)"
PROBE_EXIT="$("$DIRTYINIT" cat "$PROBE_RC" 2>/dev/null | tr -d '[:space:]' || cat "$PROBE_RC" 2>/dev/null | tr -d '[:space:]' || true)"
printf '%s\n' "$PROBE_OUTPUT"
[ "$PROBE_EXIT" = "0" ] || fail "app_process native probe exit=$PROBE_EXIT"
if printf '%s\n' "$PROBE_OUTPUT" | grep -Fq 'HAS_KSU_BEFORE=1'; then
  log ALREADY_LOADED "native libksud probe confirms KernelSU already active"
  exit 0
fi
printf '%s\n' "$PROBE_OUTPUT" | grep -Fq 'HAS_KSU_BEFORE=0' || fail "native probe did not report a valid KernelSU state"
if [ "$MODE" = probe ]; then
  log PROBE_ONLY "KernelSU not loaded; no module insertion attempted"
  exit 0
fi

echo "=== Gate B: DirtyInit DEXEC kallsyms resolution (235 required symbols) ==="
TMP_DIR="$RUNTIME_DIR/gate-b"
KALLSYMS="$TMP_DIR/kallsyms"
GATE_RC="$TMP_DIR/rc"
RESTORE_RC="$TMP_DIR/restore.rc"
"$DIRTYINIT" mkdir -p "$TMP_DIR"
KPTR_ORIG="$("$DIRTYINIT" cat /proc/sys/kernel/kptr_restrict | tr -d '[:space:]')"
case "$KPTR_ORIG" in 0|1|2) ;; *) fail "unexpected kptr_restrict value: $KPTR_ORIG" ;; esac
"$DEXEC" dexec -d toolbox /system/bin/sh "$RUNTIME_DIR/gate-b.sh" "$KALLSYMS" "$GATE_RC" "$RESTORE_RC" ||
  fail "DirtyInit DEXEC Gate B execution failed"
GATE_STATUS="$("$DIRTYINIT" cat "$GATE_RC" 2>/dev/null | tr -d '[:space:]' || true)"
RESTORE_STATUS="$("$DIRTYINIT" cat "$RESTORE_RC" 2>/dev/null | tr -d '[:space:]' || true)"
KPTR_AFTER="$("$DIRTYINIT" cat /proc/sys/kernel/kptr_restrict | tr -d '[:space:]')"
[ "$GATE_STATUS" = "0" ] && [ "$RESTORE_STATUS" = "0" ] && [ "$KPTR_AFTER" = "$KPTR_ORIG" ] ||
  fail "Gate B incomplete or kptr_restrict not restored: gate=$GATE_STATUS restore=$RESTORE_STATUS before=$KPTR_ORIG after=$KPTR_AFTER"
"$DIRTYINIT" cat "$KALLSYMS" | python3 "$KALLSYMS_VERIFIER" "$MANIFEST" ||
  fail "Gate B did not resolve all required kernel symbols"
log PASS "Gate B resolved 235 symbols; kptr_restrict restored to $KPTR_ORIG"
"$DIRTYINIT" rm -f "$KALLSYMS" "$GATE_RC" "$RESTORE_RC"

echo "=== Gate C: DEFEX-safe app_process JNI LKM load ==="
LOAD_LOG="$RUNTIME_DIR/load.log"
LOAD_RC="$RUNTIME_DIR/load.rc"
"$DEXEC" dexec -d toolbox /system/bin/sh "$RUNTIME_DIR/capture.sh" "$LOAD_LOG" "$LOAD_RC" \
  /system/bin/sh "$RUNTIME_DIR/launch.sh" "$RUNTIME_DIR/ksu-a146u-loader.jar" \
  --load --lib "$RUNTIME_DIR/libksud.so" --ko "$RUNTIME_DIR/kernelsu-a146u.ko" --params "$PARAMS" ||
  fail "DirtyInit DEXEC app_process loader launch failed"
LOAD_OUTPUT="$("$DIRTYINIT" cat "$LOAD_LOG" 2>/dev/null || cat "$LOAD_LOG" 2>/dev/null || true)"
LOAD_EXIT="$("$DIRTYINIT" cat "$LOAD_RC" 2>/dev/null | tr -d '[:space:]' || cat "$LOAD_RC" 2>/dev/null | tr -d '[:space:]' || true)"
printf '%s\n' "$LOAD_OUTPUT"
# If module initialization affects the DEXEC relay before capture.sh can
# write its RC file, the DEXEC wrapper's zero exit plus JNI LOAD_RC=0 is the
# available evidence. The preflight independently verifies the KSU root handoff.
if [ -z "$LOAD_EXIT" ] && printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'LOAD_RC=0'; then
  LOAD_EXIT=0
  log WARNING "capture rc file missing; DEXEC wrapper returned success and JNI reported LOAD_RC=0"
fi
[ "$LOAD_EXIT" = "0" ] || fail "app_process loader exit=$LOAD_EXIT"
printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'LOAD_RC=0' || fail "JNI loader did not report LOAD_RC=0"
printf '%s\n' "$LOAD_OUTPUT" | grep -Fq 'HAS_KSU_AFTER=1' || fail "JNI loader did not confirm KernelSU after load"
log VERIFIED "LOAD_RC=0 HAS_KSU_AFTER=1 DEXEC_CAPTURE_EXIT=$LOAD_EXIT"
exit 0
