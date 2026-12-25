#!/usr/bin/env python3
"""nvdisasm -c 的 SASS ⇒ 每个函数的总条数 + 每个"回边循环体"的条数（解析动态数用的原料）。"""
import re, sys, collections

def parse(path):
    fns = {}; cur = None
    for ln in open(path):
        if ".text." in ln and "----" in ln:
            cur = re.search(r"\.text\.(\w+)", ln).group(1); fns[cur] = []
        m = re.match(r"\s+/\*([0-9a-f]{4})\*/\s+(.*?);", ln)
        if m and cur: fns[cur].append((int(m.group(1), 16), m.group(2).strip()))
        m2 = re.match(r"^(\.L_x_\d+):", ln.strip())
        if m2 and cur and fns[cur]: fns[cur][-1] = (fns[cur][-1][0], "__LABEL__ " + m2.group(1))
    return fns

for path in sys.argv[1:]:
    fns = parse(path)
    print(f"### {path}")
    for f, ins in fns.items():
        labels = {}
        for i, (a, x) in enumerate(ins):
            if x.startswith("__LABEL__"): labels[x.split()[1]] = i
        body = [(a, x) for a, x in ins if not x.startswith("__LABEL__")]
        total = len(body)
        # 回边：BRA 目标是更靠前的 label
        loops = []
        for i, (a, x) in enumerate(ins):
            m = re.search(r"BRA `?\(\.L_x_\d+\)", x)
            if m:
                tgt = re.search(r"`?\((\.L_x_\d+)\)", x).group(1)
                if tgt in labels and labels[tgt] < i:
                    loops.append((labels[tgt], i))
        lstr = " ".join(f"[{s},{e}]={sum(1 for a,x in ins[s:e+1] if not x.startswith('__LABEL__'))}" for s, e in loops)
        print(f"  {f:6s} 总={total:5d}  回边循环体条数: {lstr or '（无）'}")
