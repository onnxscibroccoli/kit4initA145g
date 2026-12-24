#!/usr/bin/env python3
"""Verify every undefined KSU LKM symbol resolves to a non-zero live kallsyms address."""
import json
import sys

if len(sys.argv) != 2:
    raise SystemExit("usage: verify-kernelsu-kallsyms.py <kernel-manifest.json>")
manifest = json.load(open(sys.argv[1], encoding="utf-8"))
needed = set(manifest["undef_symbols"])
found = {}
nonzero = 0
for line in sys.stdin:
    fields = line.split()
    if len(fields) != 3:
        continue
    address, symbol = fields[0], fields[2]
    base = symbol.split("$", 1)[0].split(".llvm.", 1)[0]
    if base in needed and base not in found:
        found[base] = address
        if address != "0000000000000000":
            nonzero += 1
missing = sorted(needed - set(found))
print(f"GATE_B_RESULT needed={len(needed)} found={len(found)} nonzero={nonzero} missing={len(missing)}")
if missing:
    print("MISSING=" + ",".join(missing), file=sys.stderr)
if missing or nonzero != len(needed):
    raise SystemExit(1)
