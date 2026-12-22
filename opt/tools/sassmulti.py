#!/usr/bin/env python3
"""Per-kernel SASS instruction census across N artifacts (.o or .so).

Usage: sassmulti.py A.o B.o C.so ...
Prints only kernels whose instruction count differs across the artifacts
(or that are missing from some artifact, shown as '-').
"""
import re, subprocess, sys
CU = "/usr/local/cuda-12.8/bin/cuobjdump"

def census(art):
    out = subprocess.run([CU, "-sass", art], capture_output=True, text=True).stdout
    b = {}; cur = None
    for ln in out.split("\n"):
        m = re.search(r"Function : (\S+)", ln)
        if m:
            cur = re.sub(r"_ZN3?(crc|ldpc|rm)?\d*", "", m.group(1)); b[cur] = 0
        elif cur and re.match(r"\s+/\*[0-9a-f]{4,}\*/", ln):
            b[cur] += 1
    return b

names = [a.split("/")[-1] for a in sys.argv[1:]]
data = [census(a) for a in sys.argv[1:]]
keys = sorted(set().union(*[set(d) for d in data]))
rows = []
for k in keys:
    vals = [d.get(k) for d in data]
    if len(set(v for v in vals if v is not None)) > 1 or None in vals:
        rows.append((k, vals))
print("%-56s %s" % ("kernel", " ".join("%10s" % n[:10] for n in names)))
for k, vals in rows:
    print("%-56s %s" % (k[:56], " ".join("%10s" % ("-" if v is None else v) for v in vals)))
print("kernels_total=%d differing=%d" % (len(keys), len(rows)))
