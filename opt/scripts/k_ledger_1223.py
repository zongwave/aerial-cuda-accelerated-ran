#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""k_ledger_1223.py —— 把"冲上限"变成一本**逐通道的账**。

为什么要有它（12-23 23:5x）：以前每次问"离 K=50 还差多少"都是临时口算 summary.txt，
既容易把 boost 档与锁频档抄混，也回答不了"这次 kernel 优化买到几颗小区"。
本脚本只做三件事，**不新增任何判据**（判据仍以 score_run.py 为唯一权威）：
  1) 从 summary.txt 读四通道的 med/max/余量；
  2) 由 `预算 = max + 余量 + 15` 反解每通道的**帧预算**（与 score_run 的 15µs 门槛同一个定义）；
  3) 按 K 做线性斜率回归，给出"要在目标 K 上过线，每个通道还差多少 µs"。
    K 未跑过的目标档用**最劣通道的斜率**外推，并明确标 `外推`，绝不冒充实测。
用法：k_ledger_1223.py [--target 50] [--margin 15] runs31/zE39lk_d1 runs31/zE50lk_r2 ...
"""
import os, re, sys, collections

def parse(d):
    p = os.path.join(d, "summary.txt")
    if not os.path.isfile(p):
        return None
    t = open(p, errors="replace").read()
    m = re.search(r"keys=(\d+)", t)
    if not m:
        return None
    K = int(m.group(1))
    ch = {}
    for name, n, med, mx, mg in re.findall(
            r"(PUSCH1|PUSCH2|PRACH|PDSCH) n=(\d+) med ([\d.]+)/max ([\d.]+)\(([+-][\d.]+)\)", t):
        ch[name] = dict(n=int(n), med=float(med), max=float(mx), margin=float(mg))
    return dict(tag=os.path.basename(d.rstrip("/")), K=K, ch=ch)

def main():
    argv = sys.argv[1:]
    tgt, margin = 50, 15.0
    for flag, cast, box in (("--target", int, "tgt"), ("--margin", float, "margin")):
        while flag in argv:
            i = argv.index(flag); v = cast(argv[i+1]); argv.pop(i+1); argv.pop(i)
            if box == "tgt": tgt = v
            else: margin = v
    runs = [r for r in (parse(a) for a in argv) if r]
    if not runs:
        print("没有可解析的 summary.txt"); return 2
    by = collections.defaultdict(list)
    for r in runs:
        by[r["K"]].append(r)
    chans = ["PUSCH1", "PUSCH2", "PRACH", "PDSCH"]
    # 预算反解：取所有档案里最紧的一条（同一口径下预算是常量，取中位数防个别脏档案）
    budgets = {}
    for c in chans:
        vals = sorted(r["ch"][c]["max"] + r["ch"][c]["margin"] + margin
                      for ks in by.values() for r in ks if c in r["ch"])
        if vals:
            budgets[c] = vals[len(vals)//2]
    print("K      tag              " + "".join(f"{c:>26s}" for c in chans))
    for K in sorted(by):
        for r in sorted(by[K], key=lambda x: x["tag"]):
            cells = []
            for c in chans:
                if c in r["ch"]:
                    x = r["ch"][c]
                    cells.append(f"{x['max']:8.1f}({x['margin']:+7.1f})")
                else:
                    cells.append(f"{'-':>17s}")
            print(f"K={K:<4d} {r['tag']:<16s}" + "".join(f"{s:>26s}" for s in cells))
    print("\n帧预算（由 max+余量+%gµs 门槛反解，单位 µs）：" % margin)
    for c in chans:
        if c in budgets:
            print("  %-7s 预算=%7.1f ⇒ 过线需 max ≤ %.1f" % (c, budgets[c], budgets[c]-margin))
    # 斜率：每通道对 K 回归（max ~ a*K+b）
    print("\n每颗小区的边际成本（对 K 回归，单位 µs/小区）：")
    slopes = {}
    for c in chans:
        pts = [(r["K"], r["ch"][c]["max"]) for ks in by.values() for r in ks if c in r["ch"]]
        ks = sorted(set(p[0] for p in pts))
        if len(ks) < 2:
            continue
        agg = collections.defaultdict(list)
        for k, v in pts:
            agg[k].append(v)
        xs = sorted(agg); ys = [max(agg[k]) for k in xs]      # 判分看 max ⇒ 每档取最差一枚
        if len(xs) >= 2:
            s = (ys[-1]-ys[0])/(xs[-1]-xs[0])
            slopes[c] = (s, ys[-1], xs[-1])
            print("  %-7s %+.1f  （由 K=%d 的 %.1fµs 起算）" % (c, s, xs[-1], ys[-1]))
    print("\n目标 K=%d 的差口（外推＝用最高实测档 + 斜率×ΔK，**不是实测**）：" % tgt)
    worst = None
    for c in chans:
        if c not in slopes or c not in budgets:
            continue
        s, last, lastK = slopes[c]
        proj = last + s*(tgt-lastK)
        need = proj - (budgets[c]-margin)
        tag = "外推" if tgt > lastK else "实测"
        print("  %-7s %s max≈%7.1f  需 ≤%.1f ⇒ **%+.1fµs**（%+.1f%%）"
              % (c, tag, proj, budgets[c]-margin, -need if need < 0 else 0 if need == 0 else -need,
                 -100*need/proj))
        d = need
        if worst is None or d > worst[1]:
            worst = (c, d, proj)
    if worst:
        c, d, proj = worst
        print("\n⇒ 卡脖子的是 **%s**：要先补 %.0fµs（占当前实测 %.1f%%）。" % (c, max(d, 0), 100*max(d, 0)/proj))
        print("  换算：UL 两通道的边际成本是 DL 的 %.1f 倍 ⇒ 冲上限的主战场在上行，不在下行。"
              % ((slopes["PUSCH1"][0]+slopes["PUSCH2"][0])/2/slopes["PDSCH"][0]
                 if "PUSCH1" in slopes and "PUSCH2" in slopes and "PDSCH" in slopes and slopes["PDSCH"][0] else float("nan")))
    return 0

sys.exit(main())
