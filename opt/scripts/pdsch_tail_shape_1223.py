#!/usr/bin/env python3
"""PDSCH 尾部的**形状**：尾部到底是哪个"帧内位次 × 第几帧"贡献的（CPU-only，只读 result.json）。

为什么做（12-23 17:2x）：K=50 升级卡住的那 15us 结构性余量要买回来，就得知道**该拆哪一根槽**。
之前口头假设是"UL 之后的第一根 DL 槽最慢"（D#6）。本脚本用既有档案否掉了它：
按**本轮中位归零**（消掉档位/锁频口径差）之后，j0(UL后第一根 DL) 反而是**偏快**的一档，
尖峰**只**出现在 j2/j3/j5。

方法论（两条都是踩出来的，别再改回去）：
 1) **必须先按本轮中位归零**。第一版拿"帧1..3 的中位"当基线，于是得出"尖峰集中在帧0、
    帧0 是全局暂态"——那是**假象**：基线本身不含帧0，尖峰又在四帧都有，帧0 就被系统性抬高。
    归零后重测，帧0 的过表征依然成立（p=4e-5），但**位次**才是主因（p=8e-6），且
    帧0 的超额几乎全压在 j2/j3 两格上（不是整帧平移）。
 2) **尖峰阈值用"本轮中位 +10us"**，不用绝对预算。绝对预算(375)会把"整轮偏慢"和
   "个别槽被拖"混成一件事；档位 K 不同、锁频口径不同，绝对值根本不可比。

口径（只读，都不许动）：每帧 7 根 PDSCH = pattern slot2..8（同一 h5 ⇒ workload 逐字节相同），
样本号 i = 帧号*7 + 位次 j，PDSCH 预算 375us 来自 CMCC 配置。
"""
import argparse, glob, json, math, os, statistics as st

POS = ["j0(slot2,UL后1)", "j1(slot3)", "j2(slot4)", "j3(slot5)", "j4(slot6)", "j5(slot7)", "j6(slot8,DL末)"]

ap = argparse.ArgumentParser(description="PDSCH 尾部形状：位次 x 帧 交叉表 + 显著性")
ap.add_argument("--root", default=os.path.expanduser("~/wzong/workspace/airan/runs31"))
ap.add_argument("--runs", nargs="*", default=[], help="缺省=全部 28 样本的轮次")
ap.add_argument("--per-frame", type=int, default=7)
ap.add_argument("--frames", type=int, default=4)
ap.add_argument("--chain", default="PDSCH")
ap.add_argument("--spike", type=float, default=10.0, help="尖峰阈值：本轮中位 + N us")
ap.add_argument("--coupling", action="store_true",
                help="加一段暴露系数回归：d(该 DL 槽偏离)/d(同帧 UL 通道偏离)。"
                     "尾部是被 UL 拖的还是 DL 自己慢的，只有这个能分开")
ap.add_argument("--ul", default="PUSCH1", help="coupling 回归用的 UL 通道名（PUSCH1/PUSCH2/PRACH）")
ap.add_argument("--max-plausible", type=float, default=2000.0,
                help="单样本可信上限 us：超过就当我们读的**不是容量轮**。"
                     "实测 golden 轮（ref_check 打开）里 PDSCH 记到 6.8e7us，会把中位/均值整片带偏")
a = ap.parse_args()

rounds = []
for p in sorted(glob.glob(os.path.join(a.root, "*", "result.json"))):
    tag = p.rstrip("/").split("/")[-2]
    if a.runs and tag not in a.runs:
        continue
    try:
        d = json.load(open(p))
    except Exception as e:
        print(f"{tag:26} 跳过（result.json 读不了：{e}）")
        continue
    key = [x for x in d if x != "testConfig"]
    if not key:
        continue
    ch = d[key[0]].get(a.chain) or []
    if len(ch) != a.per_frame * a.frames:
        continue
    if max(ch) > a.max_plausible or st.median(ch) > a.max_plausible:
        print(f"{tag:26} 跳过：样本里有 >{a.max_plausible:g}us 的值（max={max(ch):.1f}）"
              f"⇒ 不像容量轮（golden/中断轮），留着会把中位带偏")
        continue
    ulv = d[key[0]].get(a.ul) or []
    rounds.append((tag, ch, ulv))
if not rounds:
    print("没有 28 样本的可解析轮次")
    raise SystemExit(2)

n = len(rounds)
N = n * a.per_frame * a.frames
sp = [(t, i // a.per_frame, i % a.per_frame, v)
      for t, ch, _u in rounds for i, v in enumerate(ch) if v - st.median(ch) > a.spike]
S = len(sp)
print(f"n={n} 轮，样本 {N}，尖峰(>本轮中位+{a.spike:g}us) {S} 个（占比 {100*S/N:.1f}%）")

cnt = [sum(1 for x in sp if x[2] == j) for j in range(a.per_frame)]
print(f"\n位次尖峰计数（期望均摊 {S/a.per_frame:.1f}）：")
for j in range(a.per_frame):
    offs = [ch[f*a.per_frame+j] - st.median(ch) for _, ch, _u in rounds for f in range(a.frames)]
    print(f"  {POS[j]:16} 偏移均值 {st.mean(offs):+6.2f}  中位 {st.median(offs):+6.2f}  尖峰 {cnt[j]:3d}")
if S:
    jhot = max(range(a.per_frame), key=lambda j: cnt[j])
    p_pos = sum(math.comb(S, c) * (1/a.per_frame)**c * (1-1/a.per_frame)**(S-c) for c in range(cnt[jhot], S + 1))
    print(f"  最挤的 {POS[jhot]} 独占 {cnt[jhot]}/{S} => 单侧二项 p={p_pos:.2e}（零假设=按位次均摊）")

t0 = N // a.frames
c0 = sum(1 for x in sp if x[1] == 0)
rate = S / N
p_f = sum(math.comb(t0, c) * rate**c * (1-rate)**(t0-c) for c in range(c0, t0 + 1)) if S else 1.0
print(f"\n帧号：帧0 尖峰 {c0}/{S}；按总体尖峰率 {rate:.3f} 均摊期望 {t0*rate:.1f} => 单侧二项 p={p_f:.2e}")
print("  （只有帧0 一格过表征 = 暂态；某几列整列过表征 = 结构性位次。两者可以叠加。）")

print("\n位次 x 帧 交叉表（尖峰个数）：" + "  ".join(f"帧{f}" for f in range(a.frames)))
for j in range(a.per_frame):
    row = [sum(1 for x in sp if x[2] == j and x[1] == f) for f in range(a.frames)]
    print(f"  {POS[j]:16}" + " ".join(f"{v:4d}" for v in row))

print("\n每轮『最差一根』落在哪：")
for t, ch, _u in rounds:
    i = ch.index(max(ch))
    print(f"  {t:26} max={max(ch):7.1f}  帧{i//a.per_frame}/{POS[i%a.per_frame]}")


# ============ 暴露系数回归：DL 槽的偏离里有多少是"同帧 UL  overrun"传过来的 ============
# 为什么必须做（12-23 17:4x 实测）：位次交叉表只说"slot5/slot7/slot4 有尖峰"，**没说为什么**。
# 把同帧 UL 通道按本轮中位归零后做一元回归，三类东西立刻分开：
#   斜率明显 > 0 且 r 很高  ⇒ 该槽被同帧 UL 拖（争用），砍 UL 会按斜率传导过来；
#   斜率 ≈ 0 但仍过表征    ⇒ 该槽自己有问题（DL 链内部/排程），砍 UL 一点用没有；
#   只在帧0 出现且斜率 ≈ 0 ⇒ 跑分窗口开头的暂态，跟稳态容量优化是两件事。
# 滞后检验（同帧 vs 上一帧）是用来**排除"整帧都慢"这个共同因子**的：
# 若上一帧也相关，说明测的是"慢帧"而不是"同帧争用"，斜率就不能当传导系数用。
def _lr(x, y):
    n = len(x)
    if n < 4:
        return float("nan"), float("nan"), float("nan")
    mx, my = sum(x)/n, sum(y)/n
    sxx = sum((v-mx)**2 for v in x); syy = sum((v-my)**2 for v in y)
    sxy = sum((u-mx)*(v-my) for u, v in zip(x, y))
    if sxx <= 0 or syy <= 0:
        return float("nan"), float("nan"), float("nan")
    b = sxy/sxx
    r = sxy/(sxx*syy)**0.5
    resid = max(0.0, (syy - b*b*sxx)/(n-2))**0.5
    return b, r, resid

if a.coupling:
    with_ul = [(t, ch, [v - st.median(u[:a.frames]) for v in u[:a.frames]])
               for t, ch, u in rounds if len(u) >= a.frames]
    if len(with_ul) != len(rounds):
        print(f"\n（coupling 只用 {len(with_ul)}/{len(rounds)} 轮：其余缺 {a.ul} 的 {a.frames} 个样本）")
    recs = []
    for t, ch, uld in with_ul:
        m = st.median(ch)
        for f in range(a.frames):
            recs.append({"f": f, "ul": uld[f], "lag": (uld[f-1] if f else None),
                         "dl": [ch[f*a.per_frame+j] - m for j in range(a.per_frame)]})
    print(f"\n=== 暴露系数（{a.ul} 同帧偏离 → 各 DL 槽偏离；n={len(recs)} 帧，已按本轮中位归零）===")
    steady = [r for r in recs if r["f"]]
    for j in range(a.per_frame):
        b, r, res = _lr([x["ul"] for x in recs], [x["dl"][j] for x in recs])
        bs, rs, _ = _lr([x["ul"] for x in steady], [x["dl"][j] for x in steady])
        flag = "  <= 被 UL 拖" if (r == r and abs(r) > 0.8) else ""
        print(f"  {POS[j]:16} 斜率 {b:+6.3f} r={r:+.3f} 残差sd={res:5.1f}   仅稳态帧 斜率 {bs:+6.3f} r={rs:+.3f}{flag}")
    lag = [(x["lag"], x["dl"]) for x in recs if x["lag"] is not None]
    for j in range(a.per_frame):
        b, r, _ = _lr([u for u, _ in lag], [d[j] for _, d in lag])
        if r == r and abs(r) > 0.8:
            print(f"  ⚠ {POS[j]} 对**上一帧** {a.ul} 也相关（r={r:+.3f}）⇒ "
                  f"同帧斜率可能混了「慢帧」共同因子，别当传导系数用")
    print(f"  同帧 {a.ul} 偏离均值：帧0 {st.mean([x['ul'] for x in recs if x['f']==0]):+.1f}us"
          f" / 帧1..{a.frames-1} {st.mean([x['ul'] for x in steady]):+.1f}us")
