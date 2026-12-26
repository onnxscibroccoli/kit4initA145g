#!/usr/bin/env bash
set -euo pipefail

DIR="${1:-.}"
cd "$DIR"

for bin in hbbs hbbr; do
  [[ -s "$bin" && -x "$bin" ]] || { echo "FAIL: missing executable $bin" >&2; exit 10; }
  elf_header="$(readelf -h "$bin")"
  grep -Fq 'AArch64' <<<"$elf_header" || { echo "FAIL: $bin is not AArch64" >&2; exit 11; }
  program_headers="$(readelf -l "$bin")"
  if grep -q 'INTERP' <<<"$program_headers"; then
    echo "FAIL: $bin has a dynamic interpreter; expected static musl" >&2
    exit 12
  fi
  dynamic_section="$(readelf -d "$bin" 2>/dev/null || true)"
  if grep -q '(NEEDED)' <<<"$dynamic_section"; then
    echo "FAIL: $bin has DT_NEEDED dependencies; expected static musl" >&2
    exit 13
  fi
done

grep -Fq 'TARGET=aarch64-unknown-linux-musl' build-manifest.txt
grep -Fq 'HBB_COMMON_REV=4aa4ed26519b15ede45ca3fa5b955c687b4cd3ae' build-manifest.txt
grep -Fq 'KX_VERSION_LATEST=pub const KX_VERSION_LATEST: u32 = 1;' build-manifest.txt
grep -Fq 'OPENSSL=VENDORED_STATIC' build-manifest.txt
grep -Fq 'ED25519=1.5.3' build-manifest.txt
grep -Fq 'SIGNATURE=1.6.4' build-manifest.txt
grep -q '^OPENSSL_PATCH_SHA256=' build-manifest.txt
test -s rustdesk-server-kxv1-vendored-openssl.patch
grep -Eq '1\.1\.17' hbbs-version.txt
grep -Eq '1\.1\.17' hbbr-version.txt
sha256sum -c SHA256SUMS

echo 'RUSTDESK_SERVER_KXV1_ARTIFACT=PASS'
