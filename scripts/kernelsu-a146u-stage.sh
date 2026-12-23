#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail

# Non-destructive staging & preflight verification helper for SM-A146U KernelSU LKM.
# Does NOT modify broccoli-core, DISU broker, or /system/etc/hosts.
# Does NOT invoke insmod or init_module automatically.

KO_PATH="${1:-}"
LIB_PATH="${2:-}"
EXPECTED_VERMAGIC="6.6.127-android15-8-abA146USQUKEZJ3-4k SMP preempt mod_unload modversions aarch64"

if [ -z "$KO_PATH" ] || [ ! -f "$KO_PATH" ]; then
  echo "Usage: $0 <path-to-kernelsu.ko> [path-to-libksud.so]" >&2
  exit 2
fi

echo "=== SM-A146U KernelSU Preflight (READ-ONLY) ==="
echo "Kernel release: $(uname -r)"
echo "Module file:    $KO_PATH ($(wc -c < "$KO_PATH") bytes)"
echo "Module SHA-256: $(sha256sum "$KO_PATH" | awk '{print $1}')"

python3 - "$KO_PATH" "$EXPECTED_VERMAGIC" <<'PY'
import struct, sys
p, expected = sys.argv[1], sys.argv[2]
b = open(p, "rb").read()
assert b[:4] == b"\x7fELF" and b[4] == 2 and b[5] == 1, "Not ELF64 LE"
e_type, e_machine = struct.unpack_from("<HH", b, 16)
assert e_type == 1 and e_machine == 183, f"Bad ELF type/machine: {e_type}/{e_machine}"
e_shoff = struct.unpack_from("<Q", b, 40)[0]
e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", b, 58)
def sh(i): return struct.unpack_from("<IIQQQQIIQQ", b, e_shoff + i * e_shentsize)
shstr_off = sh(e_shstrndx)[4]
secs = {}
for i in range(e_shnum):
    s = sh(i)
    end = b.index(b"\x00", shstr_off + s[0])
    secs[b[shstr_off + s[0]:end].decode()] = s
off, sz = secs[".modinfo"][4], secs[".modinfo"][5]
vm = [x.decode("utf-8", "replace").split("=", 1)[1] for x in b[off:off+sz].split(b"\x00") if x.startswith(b"vermagic=")]
assert vm and vm[0] == expected, f"vermagic mismatch: {vm}"
voff, vsz = secs["__versions"][4], secs["__versions"][5]
found_ml = None
for pos in range(voff, voff + vsz, 64):
    crc = struct.unpack_from("<Q", b, pos)[0] & 0xffffffff
    nm = b[pos+8:pos+64].split(b"\x00", 1)[0].decode("utf-8", "replace")
    if nm == "module_layout":
        found_ml = crc
assert found_ml == 0x93b4d7ac, f"module_layout CRC mismatch: {found_ml}"
print(f"Preflight OK: vermagic={vm[0]!r}, module_layout=0x{found_ml:08x}")
PY

if [ -n "$LIB_PATH" ] && [ -f "$LIB_PATH" ]; then
  echo "libksud.so:     $LIB_PATH ($(wc -c < "$LIB_PATH") bytes)"
  echo "libksud SHA-256:$(sha256sum "$LIB_PATH" | awk '{print $1}')"
fi

echo "Preflight passed. No module was loaded."
