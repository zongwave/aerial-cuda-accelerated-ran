#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""neighbor_press_1226.py -- 每一帧里，谁在 DL 链的时间窗内跑（离线，不碰板）

给 DL 链的 own 时间膨胀"点名"：按核统计 ①本帧总时长 ②与 DL 链并集重叠的时长 ③块数/线程形状。
形状一栏专门看 block=24 这类"占块不占线程"的核——它抢的是 SM 的 block 槽与发射口，不是显存带宽。
"""
import collections
import sqlite3
import sys

DL = ("fused_dl_rm", "fused_post_rm", "crcDownlink", "ldpc_encode", "fused_dmrs", "restructure_rate")
TOOL = ("delay_", "convert_kernel", "get_sm_id", "get_ptimer", "graphs_empty", "memcpyRssi", "memsetRssi")


def is_tool(n):
    return any(t in n for t in TOOL)


def short(n):
    return n.split("<")[0].split("::")[-1][:30]


def uni(iv):
    out = []
    for s, e in sorted(iv):
        if out and s <= out[-1][1]:
            out[-1][1] = max(out[-1][1], e)
        else:
            out.append([s, e])
    return out


db = sys.argv[1]
c = sqlite3.connect(db)
rows = c.execute("select s.value,k.start,k.end,k.gridX,k.gridY,k.gridZ,k.blockX,k.registersPerThread "
                 "from CUPTI_ACTIVITY_KIND_KERNEL k join StringIds s on s.id=k.demangledName "
                 "order by k.start").fetchall()
ev = [r for r in rows if not is_tool(r[0])]
dlu = uni([(r[1], r[2]) for r in ev if any(k in r[0] for k in DL)])
nf = 1
for a, b in zip(dlu, dlu[1:]):
    if b[0] - a[1] > 1e9:
        nf += 1
dur = collections.Counter()
ov = collections.Counter()
cnt = collections.Counter()
shape = {}
for r in ev:
    if any(k in r[0] for k in DL):
        continue
    n = short(r[0])
    dur[n] += (r[2] - r[1]) / 1e3
    cnt[n] += 1
    shape[n] = "%dx%dx%d/%dT r%d" % (r[3], r[4], r[5], r[6], r[7])
    ov[n] += sum(max(0, min(b[1], r[2]) - max(b[0], r[1])) for b in dlu) / 1e3
print("帧数=%d  DL 链并集窗合计 = %.1f us/帧" % (
    nf, sum(b[1] - b[0] for b in dlu) / 1e3 / nf))
print("%-30s %10s %12s %12s %8s  %s" % ("核名", "总us/帧", "与DL重叠us/帧", "重叠占自身%", "枚/帧", "形状 grid/block"))
for n, v in ov.most_common(14):
    print("%-30s %10.1f %12.1f %11.0f%% %8.1f  %s" % (
        n, dur[n] / nf, v / nf, 100.0 * v / max(1.0, dur[n]), cnt[n] / nf, shape[n]))
print("\n== 全帧每枚核的总时长 top14（含 DL，看整卡时间都花在哪）")
alld = collections.Counter()
for r in ev:
    alld[short(r[0])] += (r[2] - r[1]) / 1e3
for n, v in alld.most_common(14):
    print("  %-30s %8.1f us/帧  %s" % (n, v / nf, shape.get(n, "DL")))
print("\n整卡合计 %.1f us/帧；DL 链 %.1f us/帧（= %.0f%%）" % (
    sum(alld.values()) / nf, sum(b[1] - b[0] for b in dlu) / 1e3 / nf,
    100.0 * sum(b[1] - b[0] for b in dlu) / (sum(alld.values()) / 1e3)))
