#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail

# Fail-closed DEFEX-safe live verification & RAM-only loader for SM-A146U KernelSU LKM.
# Does NOT modify broccoli-core, DISU broker, init, or /system/etc/hosts.
# Zero block/boot partition writes; normal reboot restores stock state.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
STAGE_DIR="${KSU_STAGE_DIR:-$HOME/ksu-a146u-stage}"
RUNTIME_DIR="${KSU_RUNTIME_DIR:-/data/local/tmp/ksu-a146u}"
DIRTYINIT="${BROCCOLI_DEXEC_BIN:-$HOME/dirtyinit-stable-v2}"
[ -x "$DIRTYINIT" ] || DIRTYINIT="$HOME/dirtyinit"

RUN_ID=""
MODE="load"          # probe | load
USE_DEXEC=0
RUN_PHASE3=0
PARAMS="allow_shell=1 preserve_permissive=1"

usage() {
  cat <<'EOF'
Usage: scripts/kernelsu-a146u-load.sh [options]
  --download <run_id>   Download CI artifacts from GitHub Actions run_id into $STAGE_DIR
  --stage-dir <dir>     Staging directory (default: ~/ksu-a146u-stage)
  --probe-only          Run Gate A + Gate B + app_process --probe only (NO init_module)
  --dexec               Launch /system/bin/app_process via DirtyInit dexec -d toolbox instead of su -c
  --enforce             Allow KernelSU late-load to flip SELinux to Enforcing (omits preserve_permissive=1)
  --params <str>        Explicit module params passed to init_module (default: "allow_shell=1 preserve_permissive=1")
  --phase3-hooks        Opt-in: run Phase 3 lifecycle hooks (post-fs-data/services/boot-completed) if active
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --download) RUN_ID="$2"; shift 2 ;;
    --stage-dir) STAGE_DIR="$2"; shift 2 ;;
    --probe-only) MODE="probe"; shift ;;
    --dexec) USE_DEXEC=1; shift ;;
    --enforce) PARAMS="allow_shell=1"; shift ;;
    --params) PARAMS="$2"; shift 2 ;;
    --phase3-hooks) RUN_PHASE3=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 64 ;;
  esac
done

fail() { echo "KSU_A146U_FAIL: $*" >&2; exit 1; }

if [ -n "$RUN_ID" ]; then
  echo "=== Downloading CI artifacts from run $RUN_ID ==="
  rm -rf "$STAGE_DIR" && mkdir -p "$STAGE_DIR"
  gh run download "$RUN_ID" -R onnxscibroccoli/kit4initA145g -D "$STAGE_DIR"
fi

KO="$STAGE_DIR/kernelsu-a146u-ko/kernelsu-a146u.ko"
KO_SHA_FILE="$STAGE_DIR/kernelsu-a146u-ko/kernelsu-a146u.ko.sha256"
MANIFEST="$STAGE_DIR/kernelsu-a146u-ko/kernelsu-a146u-manifest.json"
LIB="$STAGE_DIR/libksud-a146u-so/out/a146u/libksud.so"
LIB_SHA_FILE="$STAGE_DIR/libksud-a146u-so/out/a146u/libksud.so.sha256"
JAR="$STAGE_DIR/ksu-a146u-loader-jar/ksu-a146u-loader.jar"
JAR_SHA_FILE="$STAGE_DIR/ksu-a146u-loader-jar/ksu-a146u-loader.jar.sha256"

for f in "$KO" "$KO_SHA_FILE" "$MANIFEST" "$LIB" "$LIB_SHA_FILE" "$JAR" "$JAR_SHA_FILE"; do
  [ -f "$f" ] || fail "Missing required artifact file: $f"
done

echo "=== Gate A: SHA-256 + ELF/Vermagic/CRC Preflight ==="
check_sha() {
  local file="$1" shafile="$2" label="$3"
  local expected actual
  expected="$(awk '{print $1}' "$shafile")"
  actual="$(sha256sum "$file" | awk '{print $1}')"
  echo "${label}_SHA256=$actual"
  [ "$actual" = "$expected" ] || fail "${label} SHA-256 mismatch: actual=$actual expected=$expected"
}
check_sha "$KO" "$KO_SHA_FILE" "KO"
check_sha "$LIB" "$LIB_SHA_FILE" "LIB"
check_sha "$JAR" "$JAR_SHA_FILE" "JAR"

"$SCRIPT_DIR/kernelsu-a146u-stage.sh" "$KO" "$LIB"

echo "=== Root Transport Preflight ==="
set +e
SU_ID="$(su -c 'id' 2>&1)"
SU_RC=$?
set -e
if [ "$SU_RC" -ne 0 ]; then
  echo "SU_PREFLIGHT_OUT=$SU_ID" >&2
  if [ "$SU_RC" -eq 126 ]; then
    fail "su returned exit 126 (Permission denied). If SELinux was flipped to Enforcing by a prior load without preserve_permissive=1, reboot once + run manual DirtyInit + ./init to restore Permissive SELinux, then re-run this script."
  fi
  fail "su preflight failed (rc=$SU_RC)"
fi
echo "SU_ID=$SU_ID"

echo "=== Gate B: Temporary kptr_restrict=1 Non-Zero Kallsyms Resolution ==="
KPTR_ORIG="$(su -c 'cat /proc/sys/kernel/kptr_restrict')"
echo "kptr_before=$KPTR_ORIG"
set +e
GATE_B_OUT="$(su -c '
  ORIG=$(cat /proc/sys/kernel/kptr_restrict)
  trap "echo $ORIG > /proc/sys/kernel/kptr_restrict" EXIT
  echo 1 > /proc/sys/kernel/kptr_restrict
  cat /proc/kallsyms
' | python3 -c '
import json, sys
needed = set(json.load(open(sys.argv[1]))["undef_symbols"])
found = {}
nonzero = 0
for line in sys.stdin:
    parts = line.split()
    if len(parts) != 3:
        continue
    addr, sym = parts[0], parts[2]
    base = sym.split("$", 1)[0].split(".llvm.", 1)[0]
    if base in needed and base not in found:
        found[base] = addr
        if addr != "0000000000000000":
            nonzero += 1
missing = len(needed - set(found))
print(f"GATE_B_RESULT: needed={len(needed)} found={len(found)} nonzero={nonzero} missing={missing}")
if nonzero != len(needed) or missing != 0:
    sys.exit(1)
' "$MANIFEST")"
GATE_B_EXIT=$?
set -e
KPTR_AFTER="$(su -c 'cat /proc/sys/kernel/kptr_restrict')"
echo "$GATE_B_OUT"
echo "kptr_after=$KPTR_AFTER"
if [ "$KPTR_AFTER" != "$KPTR_ORIG" ]; then
  su -c "echo '$KPTR_ORIG' > /proc/sys/kernel/kptr_restrict" || true
  fail "kptr_restrict mismatch after Gate B: before=$KPTR_ORIG after=$KPTR_AFTER"
fi
[ "$GATE_B_EXIT" -eq 0 ] || fail "Gate B kallsyms verification failed (exit=$GATE_B_EXIT)"

echo "=== Staging Verified Runtime Artifacts to $RUNTIME_DIR (0644/0755) ==="
su -c "mkdir -p '$RUNTIME_DIR' && chmod 0755 '$RUNTIME_DIR'"
su -c "cp '$KO' '$RUNTIME_DIR/kernelsu-a146u.ko' && chmod 0644 '$RUNTIME_DIR/kernelsu-a146u.ko'"
su -c "cp '$LIB' '$RUNTIME_DIR/libksud.so' && chmod 0755 '$RUNTIME_DIR/libksud.so'"
su -c "cp '$JAR' '$RUNTIME_DIR/ksu-a146u-loader.jar' && chmod 0644 '$RUNTIME_DIR/ksu-a146u-loader.jar'"
su -c "cp '$SCRIPT_DIR/launch-kernelsu-a146u-loader.sh' '$RUNTIME_DIR/launch.sh' && chmod 0755 '$RUNTIME_DIR/launch.sh'"

echo "=== Gate C: DEFEX-Safe /system/bin/app_process Execution (mode=$MODE dexec=$USE_DEXEC params='$PARAMS') ==="
set +e
if [ "$USE_DEXEC" -eq 1 ]; then
  if [ "$MODE" = "probe" ]; then
    "$DIRTYINIT" dexec -d toolbox /system/bin/sh "$RUNTIME_DIR/launch.sh" "$RUNTIME_DIR/ksu-a146u-loader.jar" --probe --lib "$RUNTIME_DIR/libksud.so"
  else
    "$DIRTYINIT" dexec -d toolbox /system/bin/sh "$RUNTIME_DIR/launch.sh" "$RUNTIME_DIR/ksu-a146u-loader.jar" --load --lib "$RUNTIME_DIR/libksud.so" --ko "$RUNTIME_DIR/kernelsu-a146u.ko" --params "$PARAMS"
  fi
  LOAD_EXIT=$?
else
  if [ "$MODE" = "probe" ]; then
    su -c "/system/bin/sh '$RUNTIME_DIR/launch.sh' '$RUNTIME_DIR/ksu-a146u-loader.jar' --probe --lib '$RUNTIME_DIR/libksud.so'"
  else
    su -c "KSU_LOAD_PARAMS='$PARAMS' /system/bin/sh '$RUNTIME_DIR/launch.sh' '$RUNTIME_DIR/ksu-a146u-loader.jar' --load --lib '$RUNTIME_DIR/libksud.so' --ko '$RUNTIME_DIR/kernelsu-a146u.ko'"
  fi
  LOAD_EXIT=$?
fi
set -e
echo "APP_PROCESS_EXIT=$LOAD_EXIT"

echo "=== External Post-Run Verification (DISU su continuity check) ==="
set +e
su -c 'echo "EXT_SELINUX=$(cat /sys/fs/selinux/enforce 2>/dev/null || echo unreadable)"; echo "EXT_KPTR=$(cat /proc/sys/kernel/kptr_restrict 2>/dev/null || echo unreadable)"; grep -i ksu /proc/modules || echo "EXT_PROC_MODULES=no_ksu_in_proc_modules"; id'
EXT_SU_RC=$?
set -e
echo "EXT_SU_RC=$EXT_SU_RC"
/data/local/tmp/ksud --version 2>&1 || true

if [ "$RUN_PHASE3" -eq 1 ] && [ "$LOAD_EXIT" -eq 0 ] && [ "$MODE" = "load" ]; then
  echo "=== Opt-In Phase 3 Lifecycle Hooks ==="
  for stage in post-fs-data services boot-completed; do
    echo "PHASE3_STAGE=$stage (available when /data/adb/ksu/bin/ksud is staged)"
  done
fi

exit "$LOAD_EXIT"
