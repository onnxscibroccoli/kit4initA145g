#!/usr/bin/env bash
# Off-device BIST for scripts/verify-rustdesk-server-kxv1-artifact.sh using mock ELF fixtures.
set -Eeuo pipefail
ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
VERIFIER="$ROOT/scripts/verify-rustdesk-server-kxv1-artifact.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

bash -n "$VERIFIER"

# Minimal ELF64 little-endian image: machine 183 = AArch64, 62 = x86-64.
# Optional PT_INTERP / PT_DYNAMIC(DT_NEEDED) program headers and an rdkx-spl marker string.
make_elf() {
  python3 - "$@" <<'PY'
import struct, sys
out, machine, interp, needed, marker = sys.argv[1], int(sys.argv[2]), sys.argv[3] == "1", sys.argv[4] == "1", sys.argv[5] == "1"
EHSIZE, PHSIZE = 64, 56
phnum = (1 if interp else 0) + (1 if needed else 0)
payload = EHSIZE + PHSIZE * phnum
phdrs, body = [], bytearray()
if interp:
    s = b"/lib/ld-musl-aarch64.so.1\x00"
    phdrs.append((3, payload + len(body), len(s))); body += s
if needed:
    d = struct.pack("<qQ", 1, 0) + struct.pack("<qQ", 0, 0)
    phdrs.append((2, payload + len(body), len(d))); body += d
if marker:
    body += b"\x00rdkx-spl\x00"
ehdr = b"\x7fELF" + bytes([2, 1, 1, 0]) + b"\x00" * 8
ehdr += struct.pack("<HHIQQQIHHHHHH", 2, machine, 1, 0, EHSIZE if phnum else 0, 0, 0, EHSIZE, PHSIZE, phnum, 0, 0, 0)
data = bytearray(ehdr)
for ptype, off, size in phdrs:
    data += struct.pack("<IIQQQQQQ", ptype, 4, off, 0, 0, size, size, 8)
data += body
open(out, "wb").write(data)
PY
}

GOOD="$TMP/good-hbbs"
make_elf "$GOOD" 183 0 0 1

manifest() {
  cat > "$1/build-manifest.txt" <<'EOF'
SERVER_SOURCE_REV=691a45e851f68fd7144d5936990a7f7eab9278b4
HBB_COMMON_REV=4aa4ed26519b15ede45ca3fa5b955c687b4cd3ae
TARGET=aarch64-unknown-linux-musl
KX_VERSION_LATEST=pub const KX_VERSION_LATEST: u32 = 1;
OPENSSL=VENDORED_STATIC
ED25519=1.5.3
SIGNATURE=1.6.4
OPENSSL_PATCH_SHA256=0000000000000000000000000000000000000000000000000000000000000000
EOF
}

setup() {
  local d="$TMP/$1"
  rm -rf "$d"; mkdir -p "$d"
  cp "$GOOD" "$d/hbbs"; cp "$GOOD" "$d/hbbr"
  chmod 0755 "$d/hbbs" "$d/hbbr"
  manifest "$d"
  printf 'hbbs 1.1.17\n' > "$d/hbbs-version.txt"
  printf 'hbbr 1.1.17\n' > "$d/hbbr-version.txt"
  printf 'vendored openssl patch fixture\n' > "$d/rustdesk-server-kxv1-vendored-openssl.patch"
  (cd "$d" && sha256sum hbbs hbbr > SHA256SUMS)
  printf '%s\n' "$d"
}

resign() { (cd "$1" && sha256sum hbbs hbbr > SHA256SUMS); }

expect() {
  local name="$1" want="$2" dir="$3" rc=0
  bash "$VERIFIER" "$dir" > "$TMP/$name.out" 2>&1 || rc=$?
  if [[ "$want" == pass && "$rc" -eq 0 ]] && grep -Fq 'RUSTDESK_SERVER_KXV1_ARTIFACT=PASS' "$TMP/$name.out"; then
    echo "PASS $name (rc=$rc)"; return 0
  fi
  if [[ "$want" == fail && "$rc" -eq "$4" ]] && ! grep -Fq 'RUSTDESK_SERVER_KXV1_ARTIFACT=PASS' "$TMP/$name.out"; then
    echo "PASS $name (rc=$rc)"; return 0
  fi
  echo "FAIL $name: rc=$rc expected $want ${4:-0}" >&2
  cat "$TMP/$name.out" >&2
  return 1
}

d="$(setup happy)"; expect happy pass "$d"

d="$(setup no_exec_bit)"; chmod 0644 "$d/hbbs" "$d/hbbr"; expect no_exec_bit pass "$d"

d="$(setup missing_binary)"; rm -f "$d/hbbr"; expect missing_binary fail "$d" 10

d="$(setup not_aarch64)"; make_elf "$d/hbbs" 62 0 0 1; resign "$d"; expect not_aarch64 fail "$d" 11

d="$(setup has_interp)"; make_elf "$d/hbbr" 183 1 0 1; resign "$d"; expect has_interp fail "$d" 12

d="$(setup has_needed)"; make_elf "$d/hbbs" 183 0 1 1; resign "$d"; expect has_needed fail "$d" 13

# Real KX-v1 hbbs/hbbr from run 52009369059 contain no rdkx-spl string (dead-code eliminated),
# so a binary without that marker must still pass.
d="$(setup no_rdkx_marker)"; make_elf "$d/hbbs" 183 0 0 0; make_elf "$d/hbbr" 183 0 0 0; resign "$d"; expect no_rdkx_marker pass "$d"

d="$(setup bad_server_rev)"
sed -i 's/^SERVER_SOURCE_REV=.*/SERVER_SOURCE_REV=0000000000000000000000000000000000000000/' "$d/build-manifest.txt"
expect bad_server_rev fail "$d" 1

d="$(setup missing_server_rev)"
sed -i '/^SERVER_SOURCE_REV=/d' "$d/build-manifest.txt"
expect missing_server_rev fail "$d" 1

d="$(setup bad_checksum)"; printf 'tamper' >> "$d/hbbs"; expect bad_checksum fail "$d" 1

d="$(setup stock_hash_documented)"
grep -Fq 'd578cfea73b9c2da0638bc688d1b3cbee92b53098cf3f4dfdf3c8f29488bf8b0' "$VERIFIER"
grep -Fq '41d9096c3b994890f9dc84a7f441c07e56b116ed57ebf82e65eebd890d29412e' "$VERIFIER"
grep -Fq 'SERVER_SOURCE_REV=691a45e851f68fd7144d5936990a7f7eab9278b4' "$VERIFIER"
echo "PASS stock_hash_documented"

STOCK_DIR="/workspace/rra1/official/arm64v8"
if [[ -s "$STOCK_DIR/hbbs" && -s "$STOCK_DIR/hbbr" ]]; then
  d="$(setup stock_binaries)"
  cp "$STOCK_DIR/hbbs" "$d/hbbs"
  cp "$STOCK_DIR/hbbr" "$d/hbbr"
  resign "$d"
  expect stock_binaries fail "$d" 15
else
  echo "SKIP stock_binaries (official 1.1.16 binaries not present)"
fi

echo "RUSTDESK_SERVER_KXV1_VERIFIER_STATIC=PASS"
