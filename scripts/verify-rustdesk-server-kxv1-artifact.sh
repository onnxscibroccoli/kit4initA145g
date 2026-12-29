#!/usr/bin/env bash
set -euo pipefail

DIR="${1:-.}"
cd "$DIR"

# Stock RustDesk Server OSS 1.1.16 ARM64 binaries deployed on the device, as recorded in
# docs/RUSTDESK-KXV1-RELAY-ROOT-CAUSE-20261226.md. A candidate matching either hash is rejected.
STOCK_HBBS_SHA256="d578cfea73b9c2da0638bc688d1b3cbee92b53098cf3f4dfdf3c8f29488bf8b0"
STOCK_HBBR_SHA256="41d9096c3b994890f9dc84a7f441c07e56b116ed57ebf82e65eebd890d29412e"

for tool in readelf sha256sum grep; do
  command -v "$tool" >/dev/null 2>&1 || { echo "FAIL: required tool $tool is not installed" >&2; exit 9; }
done

# Downloaded artifacts (for example from actions/upload-artifact) can lose execute bits.
# Verification only reads the files, so require a nonempty regular file, not +x.
for bin in hbbs hbbr; do
  [[ -f "$bin" && -s "$bin" ]] || { echo "FAIL: missing $bin" >&2; exit 10; }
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
  if [[ ! -x "$bin" ]]; then
    echo "NOTE: $bin is not executable (execute bit lost in transit); content checks do not need it" >&2
  fi
  bin_sha="$(sha256sum "$bin" | awk '{print $1}')"
  if [[ "$bin" == hbbs && "$bin_sha" == "$STOCK_HBBS_SHA256" ]] || \
     [[ "$bin" == hbbr && "$bin_sha" == "$STOCK_HBBR_SHA256" ]]; then
    echo "FAIL: $bin is the stock RustDesk Server 1.1.16 binary" >&2
    exit 15
  fi
done

grep -Fxq 'SERVER_SOURCE_REV=691a45e851f68fd7144d5936990a7f7eab9278b4' build-manifest.txt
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
