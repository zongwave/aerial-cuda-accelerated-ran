#!/usr/bin/env python3
"""f13_k50_cell_ceiling_1227.py —— K=50 同臂同壳池的**逐格收益天花板**离线重放（读数，不判分）。

要回答的问题只有一个，而它决定还要不要烧板窗：
  「把某一格（帧×DL 位次）的 PDSCH 时间削掉 δ 微秒，**整轮的 max** 会掉多少？」
交付门槛看的是**整轮最差那一格**（余量 = 预算 − max），不是平均水位。所以某一格值不值得优化，
不取决于它自己多慢，而取决于：
  1. 它在多少轮里**就是**那根 max（命中率）；
  2. 它掉下来以后**第二名会不会立刻补位**（runner-up gap）；
  3. 于是它有一个**收益天花板** = 把这一格整个拿掉，轮 max 中位最多能降多少。
天花板 < 需要买回的 µs ⇒ 这一格再怎么优化也升不了档。

口径与 `k50_tail_rate_1226.py` **逐字同尺**：轮次池、臂识别（只认 so_attr 里 libcuphy_ldpc.so 的
8 位 md5）、28 样本硬门、与 summary.txt 对账，全部直接调它的 `load_rounds()`，不在这里复制判据。

⚠ 槽号口径（12-27 复核，本工具默认 vectors 实测口径）：
  跑分实读 `vectors-50.yaml` 的 `slots:`（正本 md5 `a7473e84`）= 每帧
  `slot0=PUSCH|PRACH, slot1=PUSCH, slot2..8=PDSCH(7 根), slot9=空`（UUDDDDDDDS）
  ⇒ **DL 位次 j 的真实槽号 = 2 + j**（与 `pdsch_slot_position.py` 12-23 的勘误表一致）。
  而 `k50_pdsch_spike_census_1226.py` 里的 `DL_POS=[0,1,2,6,7,8,9]` **不是** vectors 的 DL 槽位
  （j=5 给"槽8"，vectors 实为槽7；j≤2 更是错两位）⇒ 用它印过槽号的段落（§5.5.65/5.5.66 的
  "i=19 = 帧2槽8"）与本源差 1 槽。本工具默认按 vectors 出标签，`--slotmap dlpos` 可复现旧标签对照。

⚠ 这是**离线重放既有 result.json**，不是 GPU 实测；输出是**读数**，判定权在 `score_run.py`。
"""
import argparse
import json
import os
import statistics as st
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from k50_tail_rate_1226 import DL_POS, load_rounds                       # noqa: E402

NCELL = len(DL_POS) * 4           # 28 根 PDSCH 样本 = 7 根/帧 × 4 帧
NFR = 4


def slot_of_j(j, slotmap="vectors"):
    """DL 位次 j（0..6）→ 帧内真实槽号。vectors = 正本口径；dlpos = 复现旧标签用。"""
    if slotmap == "vectors":
        return 2 + j
    if slotmap == "dlpos":
        return DL_POS[j]
    raise ValueError("slotmap 只认 vectors/dlpos，收到 %r" % slotmap)


def label(i, slotmap="vectors"):
    j, f = i % 7, i // 7
    return "帧%d槽%d(j%d)" % (f, slot_of_j(j, slotmap), j)


def load_vectors(root, k, budget, margin, drop, arm, shell, slotmap="vectors"):
    """池的**定义**复用 load_rounds()（含臂识别 / 28 样本门 / summary 对账），这里只把向量补回来。"""
    recs, mismatch = load_rounds(root, k, budget, margin, drop)
    if mismatch:
        raise SystemExit("与 summary.txt 对账不过 ⇒ 口径已漂，拒绝出表：\n  " + "\n  ".join(mismatch))
    out = []
    for r in [x for x in recs if (arm == "all" or x["arm"] == arm)
              and (shell == "all" or x["shell"] == shell)]:
        p = os.path.join(os.path.expanduser(root), r["tag"], "result.json")
        v = [float(x) for x in json.load(open(p))[r["k"]]["PDSCH"]]
        if len(v) != NCELL:
            continue
        if abs(max(v) - r["max"]) > 1e-6:          # 同一次读取的自证，防止池与向量错位
            raise SystemExit("%s: 向量 max=%.1f 与池记录 max=%.1f 不一致" % (r["tag"], max(v), r["max"]))
        out.append({"tag": r["tag"], "v": v, "max": r["max"], "margin": r["margin"],
                    "med": r["med"], "shell": r["shell"]})
    return out


def med_round_max(rounds, cells, delta):
    """把每轮里 cells 这些格各减 delta（下限 0），取整轮 max，再对轮取中位。"""
    ms = []
    for r in rounds:
        v = list(r["v"])
        for c in cells:
            v[c] = max(0.0, v[c] - delta)
        ms.append(max(v))
    return st.median(ms)


def argmax_of(r):
    best = 0
    for i, x in enumerate(r["v"]):
        if x > r["v"][best]:
            best = i
    return best


def runnerup_gap(r):
    v = sorted(r["v"], reverse=True)
    return v[0] - v[1]


def cell_stats(rounds):
    """逐格跨轮统计：med / p90 / max / σ。"""
    rows = {}
    for i in range(NCELL):
        col = sorted(r["v"][i] for r in rounds)
        p90 = col[min(len(col) - 1, int(round(0.90 * (len(col) - 1))))]
        rows[i] = {"med": st.median(col), "p90": p90, "max": col[-1], "sd": st.pstdev(col)}
    return rows


def ceiling(rounds, med0, cell, target):
    """单格天花板：把该格减 δ（δ→∞ = 整个拿掉）后轮 max 中位的最优读数 + 达标所需 δ。"""
    floor_g = med_round_max(rounds, [cell], 9999.0)
    need_delta = None
    for cand in [x * 0.5 for x in range(0, 641)]:
        if med_round_max(rounds, [cell], cand) <= target:
            need_delta = cand
            break
    return {"gain": med0 - floor_g, "floor": floor_g, "delta": need_delta}


def oracle_curve(rounds, target, deltas=(0, 2, 4, 8, 12, 16, 20, 26, 32, 40)):
    """每轮只削它自己最差那一格 δ ⇒ 「总能精准打中最差格」的乐观极限。"""
    def at(delta):
        ms = []
        for r in rounds:
            v = list(r["v"])
            v[argmax_of(r)] = max(0.0, v[argmax_of(r)] - delta)
            ms.append(max(v))
        return st.median(ms)
    curve = [(d, at(d)) for d in deltas]
    best = None
    for cand in [x * 0.5 for x in range(0, 1601)]:
        if at(cand) <= target:
            best = cand
            break
    return curve, best


def greedy_set(rounds, med0, delta, target, cap=NCELL):
    """每格都减同一个 δ，贪心挑"最少要几格一起减"才能把轮 max 中位压到 target。"""
    chosen, cur = [], med0
    while cur > target and len(chosen) < cap:
        best, bi = None, None
        for i in range(NCELL):
            if i in chosen:
                continue
            m = med_round_max(rounds, chosen + [i], delta)
            if best is None or m < best:
                best, bi = m, i
        if bi is None:
            break
        chosen.append(bi)
        cur = best
    return chosen, cur, cur <= target


def main():
    ap = argparse.ArgumentParser(description="K=50 逐格收益天花板（离线重放，读数非判分）")
    ap.add_argument("--root", action="append", default=[],
                    help="档案根目录（可重复）；其下每轮一个目录含 result.json")
    ap.add_argument("--arm", default="F13", help="F13/C69/C16/…/all（臂只认 so_attr 的 ldpc md5）")
    ap.add_argument("--shell", default="own", choices=["own", "repo", "all"], help="跑分壳")
    ap.add_argument("--k", default="50")
    ap.add_argument("--budget", type=float, default=375.0, help="单槽预算（来自 CMCC 配置，勿改）")
    ap.add_argument("--margin", type=float, default=15.0, help="交付余量门槛（勿改）")
    ap.add_argument("--target", type=float, default=334.0,
                    help="目标：轮 max 中位要 ≤ 这个数才扛得住已观测最小事件抬升")
    ap.add_argument("--event", type=float, default=26.0, help="已观测最小事件抬升（µs），仅用于说明")
    ap.add_argument("--slotmap", default="vectors", choices=["vectors", "dlpos"],
                    help="槽号口径：vectors=正本（2+j）；dlpos=复现旧标签对照")
    ap.add_argument("--drop", nargs="*", default=["zE50lk"])
    ap.add_argument("--top", type=int, default=8)
    a = ap.parse_args()
    if not a.root:
        raise SystemExit("至少要给一个 --root")
    L = lambda i: label(i, a.slotmap)                                   # noqa: E731

    rounds = []
    for root in a.root:
        rounds += load_vectors(root, a.k, a.budget, a.margin, a.drop, a.arm, a.shell, a.slotmap)
    if not rounds:
        raise SystemExit("池为空（n=0）⇒ 拒绝输出空表")
    line = a.budget - a.margin
    med0 = st.median([r["max"] for r in rounds])
    fails = [r for r in rounds if r["margin"] < a.margin]
    need = med0 - a.target

    print("=" * 78)
    print("K=%s 臂=%s 壳=%s 池 n=%d 轮（离线重放 result.json，**不是 GPU 实测**；判定权在 score_run.py）"
          % (a.k, a.arm, a.shell, len(rounds)))
    print("槽号口径=%s（vectors 正本 = DL 位次 j → 槽 2+j）" % a.slotmap)
    print("线：预算 %.0f − 门槛 %.0f = %.0fµs｜轮 max 中位 %.1fµs｜越线 %d/%d"
          % (a.budget, a.margin, line, med0, len(fails), len(rounds)))
    print("目标：轮 max 中位 ≤ %.1fµs ⇒ 需要买回 **%.1fµs**"
          "（已观测最小事件抬升 +%.0fµs，故 ≤ 预算−门槛−抬升 才谈得上扛住）"
          % (a.target, need, a.event))

    hits, gaps = {}, []
    for r in rounds:
        i = argmax_of(r)
        hits[i] = hits.get(i, 0) + 1
        gaps.append(runnerup_gap(r))
    gaps.sort()
    print("\n[1] 每轮最差格落在哪（决定轮 max 的就是这一格）")
    for i, c in sorted(hits.items(), key=lambda x: (-x[1], x[0])):
        print("    %-14s %d/%d 轮" % (L(i), c, len(rounds)))
    print("    runner-up gap（最差格与第二名的差）min/中位/max = %.1f / %.1f / %.1fµs"
          % (gaps[0], st.median(gaps), gaps[-1]))
    print("    ⇒ gap 中位 %.1fµs：**第一名掉不到这个数第二名就补位** ⇒ 单格收益被它压住"
          % st.median(gaps))

    stats = cell_stats(rounds)
    print("\n[2] 逐格水位（跨 %d 轮；7 根 DL 槽加载同一个 h5 ⇒ 位次差只来自排程/争用/流水线相位）"
          % len(rounds))
    print("    %-14s %8s %8s %8s %7s %8s" % ("格", "med", "p90", "max", "σ", "最差次数"))
    order = sorted(stats, key=lambda i: -stats[i]["med"])
    for i in order[:a.top]:
        s = stats[i]
        print("    %-14s %8.1f %8.1f %8.1f %7.1f %8d"
              % (L(i), s["med"], s["p90"], s["max"], s["sd"], hits.get(i, 0)))

    print("\n[3] 单格收益天花板（该格减 δ → 轮 max 中位；δ→∞ = 把该格整个拿掉）")
    print("    %-14s %8s %10s %12s  %s" % ("格", "命中率", "天花板", "达标需 δ", "结论"))
    verdict = {}
    for i in order[:a.top]:
        ce = ceiling(rounds, med0, i, a.target)
        verdict[i] = ce
        if ce["delta"] is None:
            txt = "不可达（被补位）"
        else:
            txt = "可达" if ce["delta"] <= need + 0.5 else "可达但要 %.0fµs（>需买回 %.1f）" % (ce["delta"], need)
        print("    %-14s %6.0f%% %8.1fµs %10sµs  %s"
              % (L(i), 100.0 * hits.get(i, 0) / len(rounds), ce["gain"],
                 "-" if ce["delta"] is None else "%.1f" % ce["delta"], txt))
    if len(order) >= 2:
        t2 = order[:2]
        floor2 = med_round_max(rounds, t2, 9999.0)
        d2 = None
        for cand in [x * 0.5 for x in range(0, 641)]:
            if med_round_max(rounds, t2, cand) <= a.target:
                d2 = cand
                break
        print("    两格联削 %s + %s：天花板 %.1fµs，达标需 δ=%s（两格同减）"
              % (L(t2[0]), L(t2[1]), med0 - floor2, "-" if d2 is None else "%.1fµs" % d2))

    curve, d_or = oracle_curve(rounds, a.target)
    print("\n[4] oracle 上界（每轮只削它自己最差那一格 δ ⇒ 「总能精准打中最差格」的乐观极限）")
    print("    %8s %14s" % ("δ µs", "轮 max 中位"))
    for d, m in curve:
        print("    %8.0f %14.1f%s" % (d, m, "   ← 达标" if m <= a.target else ""))
    print("    ⇒ 中位达标需 δ=%s（需买回 %.1fµs；单格天花板见 [3]）"
          % ("不可达" if d_or is None else "%.1fµs" % d_or, need))

    print("\n[5] 达标要动多少格（每格都减同一个 δ ⇒ 最少几格一起减才能把轮 max 中位压到 %.1fµs）"
          % a.target)
    for delta in sorted({4.0, 6.0, 10.0, round(need, 1)}):
        chosen, cur, ok = greedy_set(rounds, med0, delta, a.target)
        head = ",".join(L(i) for i in chosen[:8]) + ("…" if len(chosen) > 8 else "")
        if ok:
            print("    每格减 %5.1fµs ⇒ 最少 %2d 格一起减达标（→ %.1fµs）：%s"
                  % (delta, len(chosen), cur, head))
        else:
            print("    每格减 %5.1fµs ⇒ **全 %d 格都减也达不到**（只能到 %.1fµs，还差 %.1fµs）"
                  % (delta, len(chosen), cur, cur - a.target))
    print("    全链同减（28 格一起）：需 %.1fµs = 轮 max 中位的 %.1f%%（δ→轮 max 中位近似 1:1）"
          % (need, 100.0 * need / med0))
    print("    ⇒ 口径：**这是整条下行链的水位问题，不是某一格的问题**；最大单格天花板 %.1fµs 远小于需买回的 %.1fµs"
          % (max(v["gain"] for v in verdict.values()), need))
    print("\n提醒：以上是**离线重放**读数，不含任何新测；n=%d 的池不能当通过率用。" % len(rounds))


if __name__ == "__main__":
    main()
