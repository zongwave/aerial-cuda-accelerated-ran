#!/usr/bin/env python3
# nsh_pool_peek_1230.py —— 把 runs31/<tag>/so_attr 里的报告行汇总成池子统计（新壳读数专用，只读）。
# 口径与 report31.py 一致：每轮取 PDSCH 的 med/max 和"最差余量"，池子给中位/最好/最差/极差。
# 注意：这是过程区看数用的，**不产生判分**；判分仍以 tools/score_run.py + report31.py 为准。
# 用法： python3 nsh_pool_peek_1230.py <前缀> [<runs31 目录>]
import glob, os, re, statistics, sys

pre = sys.argv[1] if len(sys.argv) > 1 else "nsh50f13"
root = sys.argv[2] if len(sys.argv) > 2 else os.path.expanduser("~/wzong/workspace/airan/runs31")
RE = re.compile(r"keys=(\S+).*PDSCH n=(\d+) med ([\d.]+)/max ([\d.]+)\(([-+][\d.]+)\).*最差余量 ([-+][\d.]+)µs (\S+)")
rows = []
for d in sorted(glob.glob(os.path.join(root, pre + "*"))):
    sa = os.path.join(d, "so_attr")
    if not os.path.isfile(sa):
        continue
    txt = open(sa, encoding="utf-8", errors="replace").read()
    m = None
    for m in RE.finditer(txt):
        pass
    if not m:
        print(f"{os.path.basename(d):20s} 无 PDSCH 报告行（golden/失败轮？）")
        continue
    cfg = open(os.path.join(d, "cfg_provenance.txt"), encoding="utf-8", errors="replace").read().split("=")[1].split()[0][:8]
    uuid = re.search(r"uuid=(\S+)", txt)
    rows.append((os.path.basename(d), m.group(1), int(m.group(2)), float(m.group(3)), float(m.group(4)), float(m.group(6)), cfg, uuid.group(1) if uuid else "?"))
print(f"{'tag':20s} {'keys':6s} {'n':>3s} {'med':>7s} {'max':>7s} {'margin':>7s}  cfg_md5  uuid")
for r in rows:
    print(f"{r[0]:20s} {r[1]:6s} {r[2]:3d} {r[3]:7.1f} {r[4]:7.1f} {r[5]:+7.1f}  {r[6]}  {r[7][:13]}")
if rows:
    mx = [r[4] for r in rows]
    mg = [r[5] for r in rows]
    md = [r[3] for r in rows]
    print(f"\nn={len(rows)}  PDSCH max: 中位 {statistics.median(mx):.1f} 最好 {min(mx):.1f} 最差 {max(mx):.1f} 极差 {max(mx)-min(mx):.1f}")
    print(f"           余量:     中位 {statistics.median(mg):+.1f} 最差 {min(mg):+.1f}（guardband 要求 >=+15.0）")
    print(f"           med 中位 {statistics.median(md):.1f}")
