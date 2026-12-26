#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PATCH="$ROOT/patches/rustdesk-1.5.5-android-no-sysv-shm.patch"
WF="$ROOT/.github/workflows/rustdesk-android-no-sysv-capture.yml"
FAST_WF="$ROOT/.github/workflows/rustdesk-no-sysv-fast.yml"
grep -q 'xcb_get_image(' "$PATCH"
grep -q 'xcb_get_image_reply(' "$PATCH"
grep -q 'fallback: Option<Vec<u8>>' "$PATCH"
grep -q 'shmget' "$PATCH"
grep -q 'c8fcee54fa301850cbe22190e0c2dc38ba4f67bf' "$WF"
grep -q 'cargo build --locked --lib' "$WF"
grep -q 'liblibrustdesk.so' "$WF"
grep -Fq 'scrap = { path = "libs/scrap" }' "$WF"
grep -q 'Disable the unused scrap Wayland' "$WF"
echo "RUSTDESK_NO_SYSV_PATCH_STATIC=PASS"
grep -q 'rustdesk-src/Cargo.lock' "$WF"
grep -q 'Normalize generated bridge artifact layout' "$WF"
INSTALL="$ROOT/scripts/install-rustdesk-no-sysv-library.sh"
grep -q 'ALLOW_RUSTDESK_LIBRARY_REPLACE' "$INSTALL"
grep -q 'readelf -h' "$INSTALL"
grep -q 'ldd' "$INSTALL"
grep -q 'rollback_stock' "$INSTALL"
bash -n "$INSTALL"
set +e
ALLOW_RUSTDESK_LIBRARY_REPLACE=NO "$INSTALL" >/dev/null 2>&1
rc=$?
set -e
test "$rc" -eq 20
echo "RUSTDESK_INSTALL_GUARD_STATIC=PASS"
grep -q 'librustdesk.so.sha256' "$WF"
grep -q 'path: rustdesk-artifact/' "$WF"
grep -q 'libyuv-dev' "$WF"
grep -q 'LIBYUV_STATIC' "$WF"
grep -q 'libyuv.pc' "$WF"
grep -q 'LIBYUV_LINKAGE' "$WF"

grep -q "Provide libyuv pkg-config metadata" "$WF"
grep -q "PKG_CONFIG_PATH=.*usr/lib/aarch64-linux-gnu/pkgconfig" "$WF"
grep -q "pkg-config --static --libs --cflags libyuv" "$WF"
grep -q "Provide libyuv pkg-config metadata" "$FAST_WF"
grep -q "PKG_CONFIG_PATH=.*usr/lib/aarch64-linux-gnu/pkgconfig" "$FAST_WF"
grep -q "pkg-config --static --libs --cflags libyuv" "$FAST_WF"
echo "RUSTDESK_LIBYUV_PKGCONFIG_STATIC=PASS"
