#!/usr/bin/env python3
"""check_overlap.py : 从 bench 原生打印的 per-worker SM-ID 列表直接判"是否真不相交"。
   用法: check_overlap.py <smids文件...>   （文件格式 = grep -A1 'SM Id counts' buffer-50.txt）"""
import sys, re
for f in sys.argv[1:]:
    txt = open(f, errors="replace").read()
    sets, names = [], []
    req = {m[0]: (m[1], m[2]) for m in re.findall(r"(PDSCH|PUSCH|PRACH)\s+ctx\[\d+\]\s+SM allocated: \d+\s+\(requested split_start: (\d+), SM count: (\d+)\)", txt)}
    for m in re.finditer(r"Worker\[(\d)\]: SM Id counts (\d+)\n([0-9 ]+)", txt):
        ids = set(int(x) for x in m.group(3).split())
        sets.append((m.group(1), int(m.group(2)), ids))
    lbl = {"0": "PRACH", "1": "PDSCH", "2": "PUSCH"}
    print("== %s" % f.split("/")[-1])
    for w, n, ids in sets:
        print("   %s worker%s 声明%d 实际列表%d  min=%s max=%s" % (lbl.get(w, "?"), w, n, len(ids), min(ids) if ids else "-", max(ids) if ids else "-"))
    pair = [(a, b) for a in sets for b in sets if a[0] < b[0] and {a[0], b[0]} != {"0"}]
    for a, b in pair:
        inter = a[2] & b[2]
        na, nb = lbl.get(a[0], a[0]), lbl.get(b[0], b[0])
        if {na, nb} == {"PRACH", "PRACH"}:
            continue
        tag = "DISJOINT" if not inter else "overlap=%d" % len(inter)
        if na == "PRACH" or nb == "PRACH":
            print("   %s∩%s = %d (%s: PRACH 恒为全池，不计不相交判据)" % (na, nb, len(inter), tag))
        else:
            print("   ** %s∩%s = %d  =>  %s" % (na, nb, len(inter), tag))
    if req:
        print("   requested:", " ".join("%s=(start %s,count %s)" % (k, v[0], v[1]) for k, v in sorted(req.items())))
