#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INIT="$ROOT/init"
! grep -Fq 'fsfreeze' "$INIT"
grep -Fq '/dev/.overlay' "$INIT"
grep -Fq '/sys/block/loop*/loop/backing_file' "$INIT"
grep -Fq 'live scratch image was not copied or fscked' "$INIT"
grep -Fq 'scratch image remains loop-attached' "$INIT"
GUARD_LINE="$(grep -nF 'Never copy or fsck a scratch image' "$INIT" | tail -1 | cut -d: -f1)"
COPY_LINE="$(grep -nF 'cp -p "$OVERLAY_IMAGE" "$TMP"' "$INIT" | tail -1 | cut -d: -f1)"
FSCK_LINE="$(grep -nF 'e2fsck -fn "$OVERLAY_IMAGE"' "$INIT" | tail -1 | cut -d: -f1)"
[ -n "$GUARD_LINE" ] && [ "$GUARD_LINE" -lt "$COPY_LINE" ] && [ "$GUARD_LINE" -lt "$FSCK_LINE" ]
echo "INIT_LIVE_IMAGE_SAFETY_TEST_PASS"
