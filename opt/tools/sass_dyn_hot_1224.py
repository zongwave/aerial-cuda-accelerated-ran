#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""sass_dyn_hot_1224.py —— ncu **SourceCounters** 逐 SASS 行的**动态**指令归因（回答"这 64.3M 条到底花在哪"）。

为什么现在才做：`dlrm_sass_summary_1223.py` 数的是**静态**码（49,000 条里整数段多长），
静态能证"哪段是扰码循环"，但**证不了"哪段贵"**——§5.5.13 那句"gold32 占 22.6%"就是把静态占比当动态用，
后来被候选 1 的"静态换表 49,000→49,008 条却几乎不动时间"当场推翻（§5.5.15）。
唯一能终结"猜哪段贵"的数据 = ncu `--section SourceCounters`（逐指令 inst_executed）。
档案已在树里：`runs31/ncu_src_1223/rows_dedup.json`（= [[地址, SASS 文本, 该行 inst_executed], …]）。

⚠ 三条读数纪律（不然这张表会被误用）：
  1) 这里的单位是 **warp 级指令**，与 metric `inst_executed` **同单位**（本脚本会自检：求和必须 ≈ 该 metric）。
  2) **count == warps 的行 = 每个 warp 走一次 = 公共路径**；**count > warps = 循环体**（倍数 = 每 warp 迭代数）；
     **0 < count < warps = 分支只被一部分 warp 走**。静态 49,000 条里绝大多数是**没被执行**的分支 ⇒
     "静态条数多"和"动态贵"是两回事（这条就是这个脚本存在的全部理由）。
  3) 本表只说**指令在哪**，不说**省下来就省时间**。发射口占用（`sm__inst_executed…pct_of_peak`）才是汇率：
     §5.5.21 量到这颗核 issue = 71.7% ⇒ 才允许按"接近 1:1"估。分类走 `dl_p3_census_1224.py`。

用法：python3 sass_dyn_hot_1224.py rows_dedup.json [--metric 64330656] [--top 12] [--min-share 0.5]
"""
import argparse
import collections
import json
import re
import sys

ap = argparse.ArgumentParser()
ap.add_argument("rows", help="ncu SourceCounters 导出的 rows_dedup.json")
ap.add_argument("--metric", type=float, default=64330656.0, help="对照用：ncu metric inst_executed")
ap.add_argument("--top", type=int, default=12)
ap.add_argument("--min-share", type=float, default=0.5, help="热点区间最低占比%%（低于就不打印）")
ap.add_argument("--warps", type=int, default=0, help="显式给每 warp 计数基数（默认取非零计数众数）")
ap.add_argument("--dump", nargs=2, type=int, default=None, metavar=("START_IDX","N"),
                    help="打印第 N 个热点区间的逐行 SASS（编号按占比降序，从 1 开始）")
a = ap.parse_args()

rows = json.load(open(a.rows))
tot = sum(r[2] for r in rows)
print("行数(静态) = %d    动态 inst_executed 合计 = %.6g    （metric 对照 %.6g ⇒ 差 %.2f%%）"
      % (len(rows), tot, a.metric, 100.0 * (tot - a.metric) / a.metric))
if abs(tot - a.metric) / a.metric > 0.02:
    print("⚠ 与 metric 差 >2%% ⇒ 这份档案可能不是同一次采集，下面的百分比先别引用")

addrs = sorted(r[0] for r in rows)
byaddr = {r[0]: r for r in rows}
cnt = [r[2] for r in rows]
# warps（每 warp 走一次的行的计数）= **非零计数的众数**，并且必须能整除常见网格几何。
# ⚠ 不要用"最小非零值"：那是一条只被少数 warp 走的分支（本档案里 = 1092，2% 的 warp），
#    拿它当基数会把 fac 整体放大 ~49 倍，把公共路径误读成深层循环（本轮踩过，写死在这）。
nz = [c for c in cnt if c > 0]
mode = collections.Counter(nz).most_common(1)[0][0] if nz else 0
warps = a.warps or mode
iw = tot / warps
print("推断 warps = %d%s    ⇒ **%.1f instr/warp**（对照 §5.5.13 记的 1205.8 ⇒ 必须同量级，否则基数错了）"
      % (warps, "" if a.warps else "（非零计数众数；grid 152×39 × block 288/32 = 53352）", iw))
if not (300 <= iw <= 5000):
    print("⚠ instr/warp 明显不在合理量级 ⇒ 基数可疑，别引用下面的 fac")

def op_of(text):
    t = re.sub(r"^@!?U?P\d+\s+", "", text.strip())
    return t.split()[0].split(".")[0] if t.split() else "?"


# ---- 1) 三类行的分布 ----
zero = [r for r in rows if r[2] == 0]
# ⚠ 分箱必须**互斥且覆盖**（12-24 修）：原先 common 写的是 `0<count<=1.05W`，把 part 那 98 条
#    又算了一遍 ⇒ "静态 810 条被执行"却打出 641+98+169=908 条，公共路径虚高 98 条 / 0.68 个百分点。
#    这类"分段求和 > 全集"的错误在人眼里看不出来，所以底下直接加自检，不靠眼睛。
common = [r for r in rows if warps * 0.95 <= r[2] <= warps * 1.05]
loop = [r for r in rows if r[2] > warps * 1.05]
part = [r for r in rows if 0 < r[2] < warps * 0.95]
_bins = [zero, common, loop, part]
assert sum(len(b) for b in _bins) == len(rows), "分箱没有正好覆盖静态行：%s" % [len(b) for b in _bins]
assert abs(sum(sum(r[2] for r in b) for b in _bins) - tot) < 1e-6 * max(tot, 1), "分箱动态求和 != 合计"
print("\nA) 静态 49k 条里：")
for tag, sel in (("未被执行(count=0)", zero), ("公共路径(≈1×/warp)", common),
                 ("部分分支(0<count<0.95×warps)", part), ("循环体(count>1.05×warps)", loop)):
    s = sum(r[2] for r in sel)
    print("   %-28s 静态 %-7d 动态 %-12.6g 占 %.2f%%" % (tag, len(sel), s, 100.0 * s / tot))

# ---- 2) opcode 直方图（动态）----
hist = collections.Counter()
histn = collections.Counter()
for r in rows:
    hist[op_of(r[1])] += r[2]
    histn[op_of(r[1])] += 1
print("\nB) 动态指令按 opcode（占总数）")
cum = 0.0
for op, v in hist.most_common(16):
    cum += 100.0 * v / tot
    print("   %-10s 动态 %-12.6g 占 %5.2f%%  累计 %5.2f%%   （静态行数 %d）" % (op, v, 100.0 * v / tot, cum, histn[op]))

# ---- 3) 热点区间：按地址连续性聚块（块内允许 count 小，但按动态量归并）----
STEP = 16
regions = []
cur = None
prev = None
for ad in addrs:
    if prev is not None and ad - prev == STEP and byaddr[ad][2] > 0 and byaddr[prev][2] > 0:
        cur.append(ad)
    else:
        if cur:
            regions.append(cur)
        cur = [ad] if byaddr[ad][2] > 0 else None
    prev = ad
if cur:
    regions.append(cur)
scored = []
for reg in regions:
    s = sum(byaddr[x][2] for x in reg)
    if s <= 0:
        continue
    fac = s / warps / len(reg)
    oh = collections.Counter(op_of(byaddr[x][1]) for x in reg)
    scored.append((s, reg[0], reg[-1], len(reg), fac, oh))
scored.sort(key=lambda x: -x[0])
print("\nC) 动态热点区间（按地址连续性聚块；fac = 该块平均每条执行了多少次 per warp）")
print("   %-10s %-4s %-14s %6s %7s  %s" % ("占总数", "静态条", "地址范围", "fac", "instr/warp", "opcode 前 6"))
shown = 0
for s, a0, a1, n, fac, oh in scored:
    share = 100.0 * s / tot
    if share < a.min_share or shown >= a.top:
        break
    shown += 1
    sig = " ".join("%s:%d" % (k, v) for k, v in oh.most_common(6))
    print("   %5.2f%%   %-4d 0x%x-0x%x %6.2f %10.1f  %s" % (share, n, a0, a1, fac, s / warps, sig))

print('\nD) 读法：只有 fac≈1 的大块（公共路径）才是「每个 warp 都要付」的钱；fac 大的块是循环体，')
print('   减它要先问「每次迭代都必要吗」。省下来能不能兑现看发射口占用（§5.5.21：本核 issue 71.7% ⇒ 接近 1:1）。')

if a.dump:
    idx, _n = a.dump
    if not (1 <= idx <= len(scored)):
        raise SystemExit("区间编号超出范围（共 %d 块）" % len(scored))
    s_, a0, a1, n_, fac_, oh_ = scored[idx - 1]
    print("\n=== 热点 #%d 逐行（0x%x-0x%x，静态 %d 条，占 %.2f%%，%.1f instr/warp）===" %
          (idx, a0, a1, n_, 100.0 * s_ / tot, s_ / warps))
    for ad in addrs:
        if a0 <= ad <= a1 and byaddr[ad][2] > 0:
            c = byaddr[ad][2]
            print("  %8.3f/warp  ×%-8.3f  %s" % (c / warps, c / float(warps), byaddr[ad][1][:78]))
