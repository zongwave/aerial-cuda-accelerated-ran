#!/usr/bin/env python3
# dlrm_sass_summary_1223.py —— 从 cuobjdump -sass 的文本里抠出
#   fused_dl_rm_and_modulation<0> 的 ① 静态指令数 ②整数流水线族指令数
#   ③ 最长"纯整数连续段"（gold32 那 31 次串行 GF(2) 模乘就是它，含 BREV 是身份指纹）
# 用法：cuobjdump -sass xxx.o > sass.txt && python3 dlrm_sass_summary_1223.py sass.txt [核名前缀]
import re, sys

path = sys.argv[1]
pref = sys.argv[2] if len(sys.argv) > 2 else '_Z26fused_dl_rm_and_modulationILb0E'
segs, cur = {}, None
for L in open(path, errors='replace'):
    m = re.search(r'Function : (\S+)', L)
    if m:
        cur = m.group(1); segs[cur] = []; continue
    if cur is not None and re.match(r'\s+/\*[0-9a-f]{4,}\*/', L):
        t = L.split('*/', 1)[-1].strip()
        if t and not t.startswith('//'): segs[cur].append(t)
ALU = {'IMAD','LOP3','SHF','IADD3','ISETP','SEL','LOP','IADD','LOP32I','PRMT','IMADSP','IMC'}
hit = False
for k in sorted(segs):
    if not k.startswith(pref): continue
    hit = True
    body = segs[k]
    op = [re.sub(r'^@!?U?P\d+\s+', '', t).split()[0].split('.')[0] for t in body]
    best = (0, 0, 0); i = 0
    while i < len(op):
        if op[i] in ALU:
            j = i
            while j + 1 < len(op) and op[j+1] in ALU: j += 1
            if j - i + 1 > best[1]: best = (i, j - i + 1, j)
            i = j + 1
        else: i += 1
    st, ln, en = best
    print(f"{k}")
    print(f"  静态 SASS = {len(body)}  整数流水线族 = {sum(1 for o in op if o in ALU)}")
    print(f"  最长纯整数连续段 = {ln} 条 @ [{st},{en}]  含 BREV={any('BREV' in body[x] for x in range(st, en + 1))}")
    # gold32 窗口：以每条 BREV 为锚，取 [-40,+320]，数 IMAD/LOP3/SHF（基线实测 ≈256）
    bestw = 0
    for i, o in enumerate(op):
        if 'BREV' not in body[i]:
            continue
        w = range(max(0, i - 40), min(len(op), i + 320))
        bestw = max(bestw, sum(1 for x in w if op[x] in ('IMAD', 'LOP3', 'SHF')))
    print(f"  gold32 窗口(BREV±) IMAD/LOP3/SHF = {bestw}")
if not hit: print(f"没找到核名前缀 {pref}", file=sys.stderr); sys.exit(2)
