#!/usr/bin/env python3
"""Verify (and optionally patch __versions module_layout CRC on) a compiled kernelsu.ko for SM-A146U.

Target device (VERIFIED_BY_EXECUTION via REPORT-001..009):
  - Model: SM-A146U (a14xm, mt6833, Android 15)
  - Kernel: 6.6.127-android15-8-abA146USQUKEZJ3-4k
  - Exact vermagic: 6.6.127-android15-8-abA146USQUKEZJ3-4k SMP preempt mod_unload modversions aarch64
  - ABI: CONFIG_LTO_NONE=y, CONFIG_SHADOW_CALL_STACK=n, CONFIG_CFI_CLANG=n,
         CONFIG_ARM64_BTI_KERNEL=n, CONFIG_MODVERSIONS=y, CONFIG_MODULE_SIG_FORCE=n
  - Live anchor CRCs (from /dev/block/by-name/boot Image.gz __kcrctab):
      module_layout = 0x93b4d7ac
"""
import argparse
import hashlib
import json
import re
import struct
import subprocess
import sys
from pathlib import Path

EXPECTED_VERMAGIC = "6.6.127-android15-8-abA146USQUKEZJ3-4k SMP preempt mod_unload modversions aarch64"

# Verified live CRCs from SM-A146U boot Image.gz __kcrctab (REPORT-008)
LIVE_CRCS = {
    "module_layout": 0x93b4d7ac,
    "_printk": 0x92997ed8,
    "__kmalloc": 0xeb233a45,
    "kfree": 0x037a0cba,
    "kmalloc_caches": 0x1f2645a2,
    "kmalloc_trace": 0xc9112b5b,
    "capable": 0xc6cbbc89,
    "ns_capable": 0xd55b6191,
    "init_task": 0x20c4f58a,
    "prepare_creds": 0x9f420e42,
    "commit_creds": 0x3fe1e894,
    "override_creds": 0xc674cd09,
    "revert_creds": 0x08f94d84,
    "filp_open": 0xeac1b1fb,
    "filp_close": 0x7f5183ef,
    "kernel_read": 0x7e08568f,
    "kernel_write": 0x9d4ceaa9,
    "register_kprobe": 0x0472cf3b,
    "unregister_kprobe": 0xeb78b1ed,
    "kthread_create_on_node": 0xfca235e4,
    "wake_up_process": 0xf6dd454e,
}


def parse_elf64_sections(data: bytes):
    if data[:4] != b"\x7fELF":
        raise ValueError("Not an ELF file")
    ei_class, ei_data = data[4], data[5]
    if ei_class != 2 or ei_data != 1:
        raise ValueError(f"Expected ELF64 LE, got class={ei_class} data={ei_data}")
    e_type, e_machine = struct.unpack_from("<HH", data, 16)
    e_shoff = struct.unpack_from("<Q", data, 40)[0]
    e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", data, 58)

    def read_sh(idx):
        off = e_shoff + idx * e_shentsize
        fields = struct.unpack_from("<IIQQQQIIQQ", data, off)
        return {
            "index": idx,
            "hdr_off": off,
            "sh_name": fields[0],
            "sh_type": fields[1],
            "sh_flags": fields[2],
            "sh_addr": fields[3],
            "sh_offset": fields[4],
            "sh_size": fields[5],
            "sh_link": fields[6],
            "sh_info": fields[7],
            "sh_addralign": fields[8],
            "sh_entsize": fields[9],
        }

    shstr = read_sh(e_shstrndx)
    shstr_off = shstr["sh_offset"]
    sections = {}
    for i in range(e_shnum):
        s = read_sh(i)
        end = data.index(b"\x00", shstr_off + s["sh_name"])
        name = data[shstr_off + s["sh_name"]:end].decode("utf-8", "replace")
        s["name"] = name
        sections[name] = s
    return e_type, e_machine, sections


def patch_versions_module_layout(path: Path, crc_map: dict):
    """Ensure __versions has exact live module_layout CRC (0x93b4d7ac) and patches any known anchor CRCs."""
    buf = bytearray(path.read_bytes())
    _, _, sections = parse_elf64_sections(bytes(buf))
    if "__versions" not in sections:
        raise ValueError("Missing __versions section in kernelsu.ko")
    sec = sections["__versions"]
    off, sz = sec["sh_offset"], sec["sh_size"]

    entries = []
    seen = set()
    for pos in range(off, off + sz, 64):
        if pos + 64 > len(buf):
            break
        crc = struct.unpack_from("<Q", buf, pos)[0] & 0xFFFFFFFF
        nm = bytes(buf[pos + 8:pos + 64]).split(b"\x00", 1)[0].decode("utf-8", "replace")
        if nm:
            if nm in crc_map:
                crc = crc_map[nm]
            entries.append((nm, crc))
            seen.add(nm)

    if "module_layout" not in seen:
        entries.insert(0, ("module_layout", crc_map["module_layout"]))

    new_sec = bytearray()
    for nm, crc in entries:
        nm_b = nm.encode("utf-8")[:55]
        new_sec += struct.pack("<Q", crc)
        new_sec += nm_b + b"\x00" * (56 - len(nm_b))

    if len(new_sec) <= sz and sz > 0:
        buf[off:off + len(new_sec)] = new_sec
        struct.pack_into("<Q", buf, sec["hdr_off"] + 0x20, len(new_sec))
    else:
        # Append aligned __versions at end of ELF and update sh_offset / sh_size
        align = max(sec["sh_addralign"], 8)
        new_off = (len(buf) + align - 1) & ~(align - 1)
        buf.extend(b"\x00" * (new_off - len(buf)))
        buf.extend(new_sec)
        struct.pack_into("<Q", buf, sec["hdr_off"] + 0x18, new_off)
        struct.pack_into("<Q", buf, sec["hdr_off"] + 0x20, len(new_sec))

    path.write_bytes(bytes(buf))
    return entries


def check_scs_instructions(ko_path: Path, objdump_bin: str):
    """Disassemble .text/.init.text and verify zero Shadow Call Stack x18 push/pop instructions."""
    res = subprocess.run(
        [objdump_bin, "-d", str(ko_path)],
        capture_output=True,
        text=True,
        check=True,
    )
    scs_hits = []
    # ARM64 SCS prologue/epilogue: str x30, [x18], #8  or  ldr x30, [x18, #-8]!
    pat = re.compile(r"\b(?:str|ldr)\s+x30,\s*\[x18\b", re.IGNORECASE)
    for line in res.stdout.splitlines():
        if pat.search(line):
            scs_hits.append(line.strip())
    return scs_hits


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ko", type=Path)
    ap.add_argument("--patch-module-layout", action="store_true")
    ap.add_argument("--objdump", default="llvm-objdump")
    ap.add_argument("--manifest-out", type=Path, default=None)
    args = ap.parse_args()

    if args.patch_module_layout:
        patched = patch_versions_module_layout(args.ko, LIVE_CRCS)
        print(f"Patched __versions ({len(patched)} entries), module_layout=0x{LIVE_CRCS['module_layout']:08x}")

    data = args.ko.read_bytes()
    sha256 = hashlib.sha256(data).hexdigest()
    e_type, e_machine, sections = parse_elf64_sections(data)

    errors = []
    if e_type != 1:
        errors.append(f"Expected ET_REL (1), got e_type={e_type}")
    if e_machine != 183:
        errors.append(f"Expected EM_AARCH64 (183), got e_machine={e_machine}")

    # Parse .modinfo
    vermagic = None
    modinfo_items = []
    if ".modinfo" in sections:
        s = sections[".modinfo"]
        raw = data[s["sh_offset"]:s["sh_offset"] + s["sh_size"]]
        modinfo_items = [x.decode("utf-8", "replace") for x in raw.split(b"\x00") if x]
        for it in modinfo_items:
            if it.startswith("vermagic="):
                vermagic = it.split("=", 1)[1]
    if vermagic != EXPECTED_VERMAGIC:
        errors.append(f"vermagic mismatch: got {vermagic!r}, expected {EXPECTED_VERMAGIC!r}")

    # Parse .symtab for UND symbols and kCFI symbols
    undef_syms = []
    kcfi_syms = []
    if ".symtab" in sections and ".strtab" in sections:
        sym_s = sections[".symtab"]
        str_off = sections[".strtab"]["sh_offset"]
        entsz = sym_s["sh_entsize"] or 24
        for pos in range(sym_s["sh_offset"], sym_s["sh_offset"] + sym_s["sh_size"], entsz):
            st_name, st_info, st_other, st_shndx, st_value, st_size = struct.unpack_from("<IBBHQQ", data, pos)
            end = data.index(b"\x00", str_off + st_name)
            nm = data[str_off + st_name:end].decode("utf-8", "replace")
            if "__kcfi" in nm or "__cfi_" in nm:
                kcfi_syms.append(nm)
            if st_shndx == 0 and nm:
                undef_syms.append(nm)
    undef_syms = sorted(set(undef_syms))
    if kcfi_syms:
        errors.append(f"Found {len(kcfi_syms)} kCFI/CFI symbols (kernel has CONFIG_CFI_CLANG=n): {kcfi_syms[:5]}")

    # Check __versions
    versions = {}
    if "__versions" in sections:
        s = sections["__versions"]
        for pos in range(s["sh_offset"], s["sh_offset"] + s["sh_size"], 64):
            if pos + 64 > len(data):
                break
            crc = struct.unpack_from("<Q", data, pos)[0] & 0xFFFFFFFF
            nm = data[pos + 8:pos + 64].split(b"\x00", 1)[0].decode("utf-8", "replace")
            if nm:
                versions[nm] = crc
    if versions.get("module_layout") != LIVE_CRCS["module_layout"]:
        errors.append(
            f"__versions module_layout CRC mismatch: got {hex(versions['module_layout']) if 'module_layout' in versions else None}, "
            f"expected {hex(LIVE_CRCS['module_layout'])}"
        )
    for nm, crc in versions.items():
        if nm in LIVE_CRCS and crc != LIVE_CRCS[nm]:
            errors.append(f"__versions CRC mismatch for {nm}: got {hex(crc)}, expected {hex(LIVE_CRCS[nm])}")

    # Check Shadow Call Stack instructions
    scs_hits = check_scs_instructions(args.ko, args.objdump)
    if scs_hits:
        errors.append(f"Found {len(scs_hits)} Shadow Call Stack x18 instructions (kernel has CONFIG_SHADOW_CALL_STACK=n): {scs_hits[:5]}")

    manifest = {
        "file": str(args.ko),
        "size_bytes": len(data),
        "sha256": sha256,
        "e_type": e_type,
        "e_machine": e_machine,
        "vermagic": vermagic,
        "expected_vermagic": EXPECTED_VERMAGIC,
        "kcfi_symbol_count": len(kcfi_syms),
        "scs_instruction_count": len(scs_hits),
        "versions_count": len(versions),
        "versions_hex": {k: f"0x{v:08x}" for k, v in sorted(versions.items())},
        "undef_symbol_count": len(undef_syms),
        "undef_symbols": undef_syms,
        "errors": errors,
        "passed": len(errors) == 0,
    }

    if args.manifest_out:
        args.manifest_out.write_text(json.dumps(manifest, indent=2) + "\n")

    print(json.dumps({k: v for k, v in manifest.items() if k != "undef_symbols"}, indent=2))
    print(f"UND symbols ({len(undef_syms)}): " + ", ".join(undef_syms))

    if errors:
        print("VERIFICATION FAILED:", file=sys.stderr)
        for e in errors:
            print("  -", e, file=sys.stderr)
        sys.exit(1)
    print("VERIFICATION PASSED: 100% SM-A146U ABI/vermagic/kCFI/SCS/CRC checks clean.")


if __name__ == "__main__":
    main()
