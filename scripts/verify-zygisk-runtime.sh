#!/system/bin/sh
# Read-only KernelSU / NeoZygisk / Sui runtime verifier.
# Does not install, move, enable, disable, or execute module lifecycle scripts.
set -u

MODULES=${MODULES_DIR:-/data/adb/modules}
UPDATES=${MODULES_UPDATE_DIR:-/data/adb/modules_update}
KSU_CLI=${KSU_CLI:-/data/adb/ksud}
LOG_LINES=${LOG_LINES:-250}

PASS=0
WARN=0
FAIL=0

pass() { echo "PASS: $*"; PASS=$((PASS + 1)); }
warn() { echo "NOT_PROVEN: $*"; WARN=$((WARN + 1)); }
fail() { echo "FAIL: $*"; FAIL=$((FAIL + 1)); }
prop() { sed -n "s/^$2=//p" "$1/module.prop" 2>/dev/null | head -n 1; }

echo "=== KernelSU / NeoZygisk / Sui runtime verification ==="
echo "DEVICE=$(getprop ro.product.model 2>/dev/null) ANDROID=$(getprop ro.build.version.release 2>/dev/null) SDK=$(getprop ro.build.version.sdk 2>/dev/null)"
echo "KERNEL=$(uname -r)"

if [ "$(id -u)" = 0 ]; then pass "root shell"; else fail "run this verifier through su -c"; fi

if grep -q '^kernelsu ' /proc/modules 2>/dev/null; then
    pass "KernelSU kernel module is live in /proc/modules"
elif [ -d /sys/module/kernelsu ]; then
    pass "KernelSU sysfs module interface exists"
else
    fail "KernelSU kernel interface not detected"
fi

NEO="$MODULES/zygisksu"
NEO_UP="$UPDATES/zygisksu"
SUI="$MODULES/zygisk-sui"
SUI_UP="$UPDATES/zygisk-sui"

echo "--- KernelSU module registry ---"
if [ -x "$KSU_CLI" ]; then
    LIST="$("$KSU_CLI" module list 2>&1)"
    printf '%s\n' "$LIST"
    if printf '%s\n' "$LIST" | grep -Fq '"update": "true"'; then warn "KernelSU registry reports a pending module update"; fi
    case "$LIST" in *'"id": "zygisksu"'*) pass "KernelSU registry contains NeoZygisk" ;; *) fail "NeoZygisk absent from KernelSU registry" ;; esac
    case "$LIST" in *'"id": "zygisk-sui"'*) pass "KernelSU registry contains Sui" ;; *) fail "Sui absent from KernelSU registry" ;; esac
else
    LIST=""
    warn "ksud CLI unavailable at $KSU_CLI"
fi

echo "--- NeoZygisk ---"
if [ -f "$NEO/module.prop" ]; then
    echo "NEO_MODULE_PROP_VERSION=$(prop "$NEO" version)"
else
    warn "NeoZygisk has no active module.prop"
fi
if [ -f "$NEO_UP/module.prop" ]; then
    echo "NEO_STAGED_VERSION=$(prop "$NEO_UP" version)"
fi
if [ -f "$NEO/update" ] || [ -d "$NEO_UP" ]; then
    warn "NeoZygisk update is staged; boot activation is pending"
fi
if [ -x "$NEO/bin/zygisk-ptrace64" ] && [ -f "$NEO/lib64/libzygisk.so" ]; then
    pass "NeoZygisk active payload exists"
else
    warn "NeoZygisk active tracer/library payload is absent"
fi
if [ -f "$NEO_UP/bin/zygisk-ptrace64" ] && [ -f "$NEO_UP/lib64/libzygisk.so" ]; then
    pass "NeoZygisk staged tracer and injector payload are complete"
fi

if [ -x "$NEO/bin/zygisk-ptrace64" ]; then
    echo "NEO_ACTIVE_TRACER_VERSION=$("$NEO/bin/zygisk-ptrace64" version 2>&1 | head -n 1)"
fi
if [ -f "$NEO_UP/late-load.sh" ] &&
   [ -x "$NEO_UP/bin/zygisk-ptrace64" ] &&
   [ -f "$NEO_UP/lib64/libzygisk.so" ]; then
    pass "NeoZygisk staged late-load candidate is complete"
    if [ ! -f "$NEO/late-load.sh" ]; then
        warn "active module payload is still pre-late-load; KernelSU activation is pending"
    fi
fi

# Do not infer late-load support from a running monitor or a version string.
# Calling the tracer with no arguments is read-only and prints its supported CLI.
if [ -x "$NEO/bin/zygisk-ptrace64" ]; then
    NEO_TRACER_USAGE="$("$NEO/bin/zygisk-ptrace64" 2>&1 || true)"
    if [ -f "$NEO/late-load.sh" ] &&
       grep -Fq 'stage late-load' "$NEO/late-load.sh" &&
       printf '%s\\n' "$NEO_TRACER_USAGE" | grep -Fq 'stage'; then
        pass "NeoZygisk exposes the late-load stage entrypoint"
    else
        warn "installed NeoZygisk lacks the late-load stage interface; use the pinned candidate build"
    fi
fi

echo "--- Sui ---"
if [ -f "$SUI/module.prop" ]; then
    echo "SUI_ACTIVE_VERSION=$(prop "$SUI" version)"
else
    warn "Sui has no active module.prop"
fi
if [ -f "$SUI_UP/module.prop" ]; then
    echo "SUI_STAGED_VERSION=$(prop "$SUI_UP" version)"
fi
if [ -f "$SUI/update" ] || [ -d "$SUI_UP" ]; then
    warn "Sui update is staged; boot activation is pending"
fi
if [ -f "$SUI/zygisk/arm64-v8a.so" ] && [ -x "$SUI/bin/sui_supervisor" ]; then
    pass "Sui active Zygisk payload and supervisor exist"
else
    warn "Sui active Zygisk payload or supervisor is absent"
fi
if [ -f "$SUI_UP/zygisk/arm64-v8a.so" ] && [ -f "$SUI_UP/sui.apk" ]; then
    pass "Sui staged native module and management APK are present"
fi

echo "--- Android process state ---"
for name in zygote zygote64 system_server com.android.systemui; do
    pids="$(pidof "$name" 2>/dev/null || true)"
    if [ -n "$pids" ]; then pass "$name PID(s): $pids"; else fail "$name process not found"; fi
done

echo "--- Runtime process/log evidence ---"
PS_OUT="$(ps -A 2>/dev/null)"
printf '%s\n' "$PS_OUT" | grep -iE 'zygisk-ptrace|zygiskd|sui_supervisor|sui-server' || true
if printf '%s\n' "$PS_OUT" | grep -qiE 'zygisk-ptrace64|zygiskd64'; then
    pass "NeoZygisk monitor/daemon process is visible"
else
    warn "NeoZygisk monitor/daemon process not visible"
fi
if printf '%s\n' "$PS_OUT" | grep -qiE 'sui_supervisor|sui-server'; then
    pass "Sui supervisor/server process is visible"
else
    warn "Sui supervisor/server process not visible"
fi

if command -v logcat >/dev/null 2>&1; then
    LOG="$(logcat -b all -d -t "$LOG_LINES" 2>/dev/null | grep -iE 'neozygisk|zygisk-ptrace|zygisk-sh|Sui:' || true)"
    if [ -n "$LOG" ]; then
        echo "$LOG"
        pass "recent Zygisk/Sui log evidence exists"
    else
        warn "no matching recent Zygisk/Sui log lines"
    fi
fi

echo "--- Acceptance boundary ---"
if [ -f "$NEO/update" ] || [ -f "$SUI/update" ] || [ ! -x "$NEO/bin/zygisk-ptrace64" ] || [ ! -f "$SUI/zygisk/arm64-v8a.so" ]; then
    warn "module activation requires the KernelSU-supported reboot update path"
fi
warn "system_server/SystemUI injection and Sui Binder permission round-trip require post-activation functional tests"
echo "SUMMARY pass=$PASS not_proven=$WARN fail=$FAIL"
if [ "$FAIL" -gt 0 ]; then exit 1; fi
[ "$WARN" -eq 0 ] || exit 2
exit 0
