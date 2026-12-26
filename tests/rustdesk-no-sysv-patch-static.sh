#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PATCH="$ROOT/patches/rustdesk-1.5.5-android-no-sysv-shm.patch"
WF="$ROOT/.github/workflows/rustdesk-android-no-sysv-capture.yml"
grep -q 'xcb_get_image(' "$PATCH"
grep -q 'xcb_get_image_reply(' "$PATCH"
grep -q 'fallback: Option<Vec<u8>>' "$PATCH"
grep -q 'shmget' "$PATCH"
grep -q 'c8fcee54fa301850cbe22190e0c2dc38ba4f67bf' "$WF"
grep -q 'cargo build --locked --lib' "$WF"
grep -q 'liblibrustdesk.so' "$WF"
echo "RUSTDESK_NO_SYSV_PATCH_STATIC=PASS"
