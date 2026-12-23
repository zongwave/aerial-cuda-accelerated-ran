#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""k_bound_1223.py —— 锁频口径的容量上限外推（选探针点用，**不是**验收工具）

为什么需要它（12-23 13:2x）：板上排了一条 K=43 的锁频探针，但"K≈43"是拿旧 Era 的
22/26 比例拍的，没有任何实测斜率支撑。单点探针一枚 ≈37 分钟板时，点选错了就只会买到
一条"FAIL"，既不能定上限也不能否证。本脚本把外推摊开成可审计的三条独立估计，
并直接给出**下一个该测的点**。

三条估计（都只用于**选点**，不用于对外宣称上限）：
  E1 max 斜率：用 boost 的 K 两点档求出各通道 `max` 的每小区斜率，按锁频比放大，
     从实测锁频 K=50 的 max 往回解到"最差余量 = 门槛"。
  E2 med 斜率：同上但用 `median`。PUSCH1/2 每通道只有 4 个样本，max 与 med 的**斜率**
     可以差 2 倍——这正是单点外推最不可信的地方，所以两条都给，取区间。
  E3 SM·µs 守恒：demand ∝ K ⇒ K* = K × 可用SM / 需求SM（需求取自 OPTIMIZATIONS §5.5.1）。

判据（CMCC 冻结，不许改）：PDSCH<=375 PUSCH1<=1250 PUSCH2<=1250 PRACH<=1196，逐 slot 取 max，
最差余量 >= 15us。
"""
import argparse, json, os, re, statistics as st, sys

BUDGET = {"PDSCH": 375.0, "PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0}
CH = list(BUDGET)
EXPECTED_N = {"PDSCH": 28, "PUSCH1": 4, "PUSCH2": 4, "PRACH": 4}


def read_archive(d):
    """返回 (K, {ch: [us...]})；样本口径与 score_run.py 一致（合并所有 UC+YY 键，剔 >1e5us）。"""
    rj = os.path.join(d, "result.json")
    if not os.path.isfile(rj) or os.path.getsize(rj) == 0:
        raise SystemExit("缺 result.json：%s" % d)
    j = json.load(open(rj, encoding="utf-8"))
    vals = {}
    for k, v in j.items():
        if not isinstance(v, dict):
            continue
        for ch in CH:
            a = v.get(ch)
            if isinstance(a, dict):
                a = a.get("exec_us") or a.get("us")
            if isinstance(a, list):
                a = [x for x in a if isinstance(x, (int, float)) and x <= 1e5]
                if a:
                    vals.setdefault(ch, []).extend(a)
    meta = ""
    for f in ("summary.txt", "harness_provenance.txt", "CLOCK_LOCK_NOTE.txt"):
        p = os.path.join(d, f)
        if os.path.isfile(p):
            meta += open(p, errors="ignore").read()
    mK = re.search(r"K=(\d+)", meta)
    if not mK:                      # 档案名兜底：zE50lk_r3 / cloneRepo_k49_r1
        b = os.path.basename(d.rstrip("/"))
        mK = re.search(r"[EeKk](\d{2})", b)
    if not mK:
        raise SystemExit("认不出 K：%s（档案里既没有 K= 也没法从名字推）" % d)
    return int(mK.group(1)), vals


def margins(f):
    return {c: BUDGET[c] - f(c) for c in CH if f(c) is not None}


def solve_K(k0, base, slope, gate):
    """从已知点 (k0, base) 沿 slope 往回走，解"所有通道最差余量 >= gate"的最大整数 K。"""
    for K in range(k0, 0, -1):
        worst = min(BUDGET[c] - (base[c] + slope[c] * (K - k0)) for c in base)
        if worst >= gate:
            return K
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pair", nargs=2, metavar=("K_LOW", "K_HIGH"), required=True,
                    help="boost 口径的两档档，用来定每小区斜率（必须同 build 同机）")
    ap.add_argument("--locked", nargs="+", required=True, help="锁频口径的档案（同一 K，取最差）")
    ap.add_argument("--gate", type=float, default=15.0)
    ap.add_argument("--ratio", type=float, default=None,
                    help="时钟比覆盖值；默认由 boost/锁频 的 PUSCH1 中位数实测反推")
    ap.add_argument("--sm-avail", type=int, default=92, help="L20 可用 SM 池")
    ap.add_argument("--planned", type=int, default=None,
                    help="板上已排队的探针点；给了就顺便判断这个点选得好不好")
    ap.add_argument("--sm-demand", type=float, default=None,
                    help="锁频口径 K 点的 SM 需求（折扣后），用于 E3；缺省则跳过 E3")
    a = ap.parse_args()

    klo, vlo = read_archive(a.pair[0])
    khi, vhi = read_archive(a.pair[1])
    if khi - klo != 1:
        raise SystemExit("斜率档要求相邻 K（%d/%d），否则斜率不是每小区" % (klo, khi))
    locked = [read_archive(d) for d in a.locked]
    K = locked[0][0]
    if any(k != K for k, _ in locked):
        raise SystemExit("锁频档案必须同一 K，否则没法取最差：%s" % [k for k, _ in locked])

    # 锁频点同一 K 多枚 ⇒ 逐通道取**最差**（最保守）
    lk = {c: max(max(v[c]) for k, v in locked if v.get(c)) for c in CH if any(v.get(c) for _, v in locked)}
    lk_med = {c: max(st.median(v[c]) for k, v in locked if v.get(c)) for c in CH if any(v.get(c) for _, v in locked)}
    bo50 = {c: max(max(v[c]) for k, v in [(klo, vlo), (khi, vhi)] if v.get(c)) for c in CH}

    print("== 输入（全部来自档案，不做手工修正）==")
    print("  boost 斜率档  K=%d %s / K=%d %s" % (klo, a.pair[0], khi, a.pair[1]))
    print("  锁频档        K=%d  %d 枚 %s" % (K, len(locked), [os.path.basename(d.rstrip('/')) for d in a.locked]))
    for c in CH:
        if vlo.get(c) and vhi.get(c) and lk.get(c):
            print("  %-7s boost med %.1f->%.1f (每小区 %+.1f)  boost max %.1f->%.1f (每小区 %+.1f)   锁频实测 max %.1f 余%+.1f"
                  % (c, st.median(vlo[c]), st.median(vhi[c]), st.median(vhi[c]) - st.median(vlo[c]),
                     max(vlo[c]), max(vhi[c]), max(vhi[c]) - max(vlo[c]), lk[c], BUDGET[c] - lk[c]))

    ratio = a.ratio
    if ratio is None:
        ratio = lk_med["PUSCH1"] / st.median(vhi["PUSCH1"])
        print("  时钟比（由 PUSCH1 中位数实测反推）= %.4f" % ratio)

    print("\n== 三条独立估计：锁频口径下 最差余量 >= %.0fus 的最大 K ==" % a.gate)
    out = {}
    for tag, key in (("E1 max 斜率", "max"), ("E2 med 斜率", "med")):
        src_lo, src_hi = (vlo, vhi)
        slope, base = {}, {}
        for c in CH:
            if not (src_lo.get(c) and src_hi.get(c) and lk.get(c)):
                continue
            per = (max(src_hi[c]) if key == "max" else st.median(src_hi[c])) - \
                  (max(src_lo[c]) if key == "max" else st.median(src_lo[c]))
            slope[c] = per * ratio          # 锁频下每小区的增量（SM 吞吐受限 ⇒ 随时钟线性）
            base[c] = lk[c] if key == "max" else lk_med[c]
        out[tag] = solve_K(K, base, slope, a.gate)
        binding = min(CH, key=lambda c: BUDGET[c] - (base[c] + slope[c] * (out[tag] - K)))
        print("  %-12s K* = %-3d   卡点通道 = %s" % (tag, out[tag], binding))
    if a.sm_demand:
        out["E3 SM·µs 守恒"] = int(K * a.sm_avail / a.sm_demand)
        print("  %-12s K* = %-3d   (%d SM 需求 / %d SM 可用)" % ("E3 SM·µs 守恒", out["E3 SM·µs 守恒"], a.sm_demand, a.sm_avail))

    band = sorted(v for v in out.values() if v > 0)
    lo, hi = band[0], band[-1]
    mid = int(round((lo + hi) / 2.0))
    print("\n== 判定 ==")
    print("  区间 K* ∈ [%d, %d]（区间宽度就是斜率不确定性本身，别把它当精度）" % (lo, hi))
    print("  下一个该测的点 = K=%d（区间中点：PASS 就往上夹，FAIL 就往上下夹，两种结果都缩半区间）" % mid)
    if a.planned is not None:
        if a.planned > hi:
            print("  ⚠ 已排探针 K=%d 比区间上界还高 %d 档 ⇒ 只会得到 FAIL，且 FAIL 不能定上限（白花一枚板时），建议换成 K=%d。"
                  % (a.planned, a.planned - hi, mid))
        elif a.planned < lo:
            print("  ⚠ 已排探针 K=%d 比区间下界还低 %d 档 ⇒ 大概率 PASS 但同样不能定上限，建议换成 K=%d。"
                  % (a.planned, lo - a.planned, mid))
        else:
            print("  已排探针 K=%d 落在区间内 ⇒ 保留。" % a.planned)
    return 0


if __name__ == "__main__":
    sys.exit(main())
