#!/system/bin/sh
# Capture a child command's output/status to files readable by the Termux caller.
set -u
LOG="${1:?missing log path}"
RC="${2:?missing rc path}"
shift 2
"$@" > "$LOG" 2>&1
STATUS=$?
echo "$STATUS" > "$RC"
chmod 0644 "$LOG" "$RC" 2>/dev/null || true
exit 0
