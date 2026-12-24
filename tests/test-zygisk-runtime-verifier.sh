#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/verify-zygisk-runtime.sh"

test -f "$SCRIPT"
sh -n "$SCRIPT"
bash -n "$SCRIPT"

for token in '/proc/modules' '/data/adb/modules_update' 'zygote64' 'system_server' 'com.android.systemui' 'update' 'late-load.sh' 'stage late-load'; do
  grep -Fq "$token" "$SCRIPT" || {
    echo "FAIL: verifier missing required probe: $token" >&2
    exit 1
  }
done

if grep -Eq '^[[:space:]]*(mv|cp|rm|reboot|setenforce)([[:space:]]|$)' "$SCRIPT"; then
  echo "FAIL: read-only verifier contains a mutating command" >&2
  exit 1
fi

echo "PASS: verifier syntax and read-only guard checks"
