#!/usr/bin/env python3
"""k50_tail_rate_1226.py —— "这一档能不能**连续 N 轮**稳过 15µs 门槛"的**尾率**读数（离线，0 板窗）。

《调优报告》与台账里那些数一直在回答"某一轮过没过"，但交付要的是"**连续 6 轮都过**"。
这两个问题差着一个尾率：单轮越线概率 p 只要不是 0，P(N 轮全过) = (1−p)^N 就 < 1。
本工具把手里的轮次池算成 (p̂, Clopper–Pearson 精确 95% 区间, P(N 轮全过))，
把"能不能升档"从感觉变成带区间的数。

⚠ **这是读数不是判分**：判分仍然只有 `score_run.py`（15µs / 28·4·4·4 / 守卫 / 同指纹）。
本工具不改门槛，也不给 PASS/FAIL，它只回答"再跑 6 轮全过的把握有多大"。

口径与 `k50_pdsch_spike_census_1226.py` **同一把尺**（刻意复制而不是import，两边任一改动都要同步）：
  * 臂按 `so_attr` 里 libcuphy_ldpc.so 的 8 位 md5 认；仓库壳没有 so_attr ⇒ 走批次台账白名单；
  * 剔 golden（`--enable_ref_check`，样本 >1e5µs）、剔 n≠28 的轮、剔锁频臂前缀 `zE50lk`；
  * 越线线 = 预算 − 余量门槛 = 375 − 15 = 360µs；轮级判据用 **PDSCH max**（六轮 binding 一直是下行）。

自检：`--cross-summary` 把每一轮的 max/余量与该轮 `summary.txt` 里判分器写下的数对账
（超出**打印精度的半格** 0.05µs 才报不一致；半格本身算一致，理由见 `SUM_PRINT_TOL` 处的注释）。
"""
import argparse
import glob
import json
import math
import os
import re
import statistics as st

DL_POS = [0, 1, 2, 6, 7, 8, 9]
LDPC2ARM = {"fb83ddf9": "F13", "7206838a": "C69", "f6731185": "C16",
            "357f7bda": "C6", "81814e3a": "F13"}
REPO_ARM = {"cloneRepo_abB1_r1": "F13", "cloneRepo_abB2_r1": "F13",
            "cloneRepo_f13s_k50_r1": "F13", "cloneRepo_f13_k50_r1": "F13",
            "cloneRepo_f13e_k50_r1": "F13", "cloneRepo_f13e_k50_r2": "F13",
            "cloneRepo_c69b_k50_r1": "C69", "cloneRepo_c69c_k50_r1": "C69",
            "cloneRepo_c69c_k50_r2": "C69", "cloneRepo_c69d_k51_r1": "C69",
            "cloneRepo_c69d_k51_r2": "C69", "cloneRepo_c69d_k51_r3": "C69"}
SUM_PDSCH = re.compile(r"PDSCH n=(\d+) med ([\d.]+)/max ([\d.]+)\(\+?(-?[\d.]+)\)")

# 与 summary.txt 对账的容差。summary 只印**一位小数** ⇒ 一个如实四舍五入的读数与原始值最多差半个格 = 0.05µs，
# 而 0.05 这个边界**在浮点上是走不稳的**：330.8 − 330.75 = 0.050000000000011371 > 0.05 ⇒
# 12-27 收摊前预演时，`zE50c69n_b6`（原始 max 恰为 330.75，落在打印精度的半格上）被判"口径已漂 ⇒ 拒绝出表"。
# 所以边界让开一个浮点尘埃量：仍然抓得住任何 0.1µs 量级的真漂移（12-26 那版把余量写成 360−max 时一口气差 15µs）。
SUM_PRINT_TOL = 0.05 + 1e-6


def _binom_pmf(k, n, p):
    return math.comb(n, k) * (p ** k) * ((1.0 - p) ** (n - k))


def _binom_at_least(k, n, p):
    """P(X >= k)，对 p 单调递增。"""
    return sum(_binom_pmf(i, n, p) for i in range(k, n + 1))


def _binom_at_most(k, n, p):
    """P(X <= k)，对 p 单调递减。"""
    return sum(_binom_pmf(i, n, p) for i in range(0, k + 1))


def _bisect_mono_inv(f, lo, hi, increasing=True, iters=80):
    """在 [lo,hi] 上求 f(p)=0；f 单调（increasing 指明方向），纯二分。"""
    for _ in range(iters):
        mid = (lo + hi) / 2.0
        v = f(mid)
        if v == 0:
            return mid
        too_high = (v > 0) if increasing else (v < 0)
        if too_high:
            hi = mid
        else:
            lo = mid
    return (lo + hi) / 2.0


def clopper_pearson(k, n, alpha=0.05):
    """精确二项区间 Clopper–Pearson（纯标准库，n 很小 ⇒ 直接算和式不查表）。

    12‑26 第一版在这里翻过两次车（都靠自检式抽查抓住）：
      * 下界写成 `range(k-1, n+1)` ⇒ 算成了 P(X>=k−1)，k=1,n=22 给 0.0112（真值 0.00115）；
      * 上界判据写成 `cdf > 1-α/2` ⇒ 方向反了，k=0,n=10 给 0.0025（真值 0.3085）。
    定义钉死：**下界** p_L 满足 P_{p_L}(X>=k) = α/2；**上界** p_U 满足 P_{p_U}(X<=k) = α/2。
    """
    if n <= 0:
        return (None, None)
    a2 = alpha / 2.0
    lo = 0.0 if k == 0 else _bisect_mono_inv(lambda pp: _binom_at_least(k, n, pp) - a2, 0.0, 1.0, True)
    hi = 1.0 if k == n else _bisect_mono_inv(lambda pp: _binom_at_most(k, n, pp) - a2, 0.0, 1.0, False)
    return (lo, hi)


def load_rounds(root, k, budget, margin, drop):
    line = budget - margin
    out, mismatch = [], []
    for p in sorted(glob.glob(os.path.join(os.path.expanduser(root), "*", "result.json"))):
        d = os.path.dirname(p)
        tag = os.path.basename(d)
        if any(tag.startswith(x) for x in drop):
            continue
        try:
            j = json.load(open(p))
        except Exception:                                     # noqa: BLE001
            continue
        keys = [x for x in j if "+" in x]
        if not keys or not keys[0].startswith(k):
            continue
        v = [float(x) for x in j[keys[0]].get("PDSCH", [])]
        if len(v) != len(DL_POS) * 4 or max(v) > 1e5:          # n 不全 / golden(ref_check) 轮
            continue
        arm, sa = None, os.path.join(d, "so_attr")
        if os.path.isfile(sa):
            # ⚠ 与 k50_pdsch_spike_census_1226.py **逐字同尺**：so_attr 的真实行是
            #   `fb83ddf9 /home/…/libs/F13/libcuphy_ldpc.so`（md5 在前、路径很长）⇒ 必须用 \s+\S*；
            #   写成 `.{0,40}` 会整批认不出（12-26 第一版就这么把 6 轮 F13 自研壳丢进"臂未知"）。
            #   未知 md5 不写 None 而是**直接把 md5 当臂名**（可追溯）；没 so_attr 才走台账，再不行 "?"。
            m = re.search(r"([0-9a-f]{8})\s+\S*libcuphy_ldpc\.so", open(sa, errors="replace").read())
            if m:
                arm = LDPC2ARM.get(m.group(1), m.group(1))
        arm = arm or REPO_ARM.get(tag, "?")
        mx = max(v)
        # ⚠ 余量 = **预算 − max**（就是 summary.txt 里那个 (+xx.x)，与 score_run 同尺）；
        #   越线 = 余量 < 门槛 ⇔ max > 预算−门槛 = 360µs。
        #   12-26 第一版写成 (预算−门槛)−max ⇒ 与 summary 一口气差 15µs，全靠 --cross-summary 拦下。
        rec = {"tag": tag, "arm": arm, "k": keys[0], "max": mx, "med": st.median(v),
               "margin": budget - mx, "shell": "repo" if tag.startswith("cloneRepo") else "own"}
        out.append(rec)
        sp = os.path.join(d, "summary.txt")
        if os.path.isfile(sp):
            m = SUM_PDSCH.search(open(sp, encoding="utf-8", errors="replace").read())
            if m:
                smax, smar = float(m.group(3)), float(m.group(4))
                if abs(smax - mx) > SUM_PRINT_TOL or abs(smar - rec["margin"]) > SUM_PRINT_TOL:
                    # 打印要打到 0.01µs：%.1f 会把两个本来不等的数印成一模一样（当年那条报错就是这样，
                    # 屏幕上两边都是 330.8，看不出错在哪，只能回头读代码）。
                    mismatch.append("%s: 我算 max=%.2f/余量=%+.2f vs summary max=%.2f/余量=%+.2f（半格 = 0.05µs 以内算一致）"
                                    % (tag, mx, rec["margin"], smax, smar))
    return out, mismatch


def rate(recs, budget, margin, nneed):
    n = len(recs)
    fails = [r for r in recs if r["margin"] < margin]        # 等价 max > 预算−门槛 = 360µs
    if not n:
        return {"n": 0}
    lo, hi = clopper_pearson(len(fails), n)
    p = len(fails) / float(n)
    return {"n": n, "fails": len(fails), "p_hat": round(p, 4),
            "p_ci95": [None if lo is None else round(lo, 4), None if hi is None else round(hi, 4)],
            "worst_margin": round(min(r["margin"] for r in recs), 1),
            "med_max": round(st.median([r["max"] for r in recs]), 1),
            "all6": [round((1 - p) ** nneed, 3),
                     None if lo is None else round((1 - lo) ** nneed, 3),
                     None if hi is None else round((1 - hi) ** nneed, 3)],
            "fail_tags": [r["tag"] for r in fails]}


def main():
    ap = argparse.ArgumentParser(description="K=50 尾率与'连续 N 轮全过'的把握（读数，不判分）")
    ap.add_argument("--root", default=os.path.expanduser("~/wzong/workspace/airan/logs/spike1226"))
    ap.add_argument("--k", default="50")
    ap.add_argument("--arm", default="all", help="F13/C69/C16/all")
    ap.add_argument("--budget", type=float, default=375.0)
    ap.add_argument("--margin", type=float, default=15.0)
    ap.add_argument("--need", type=int, default=6, help="交付要连续几轮（缺省 6）")
    ap.add_argument("--drop", nargs="*", default=["zE50lk"])
    ap.add_argument("--cross-summary", action="store_true", help="与每轮 summary.txt 对账（口径自证）")
    a = ap.parse_args()

    recs, mism = load_rounds(a.root, a.k, a.budget, a.margin, a.drop)
    print("池：root=%s K=%s 预算=%.1f 门槛=%.1f ⇒ 越线线=%.1fµs" % (a.root, a.k, a.budget, a.margin, a.budget - a.margin))
    unk = sorted({str(r["arm"]) for r in recs if str(r["arm"]) == "?" or len(str(r["arm"])) == 8})
    print("解析出 %d 轮（已剔 golden / n≠28 / 锁频前缀）；池子里叫不出名字的臂：%s"
          % (len(recs), " ".join(unk) if unk else "无"))
    if a.cross_summary:
        if mism:
            print("⚠ 与 summary.txt 对账不一致 %d 轮（口径漂了，别用下面的数）：" % len(mism))
            for x in mism[:10]:
                print("   " + x)
        else:
            print("对账：与 summary.txt 逐轮一致（max 与余量都在打印精度的半格 0.05µs 内）⇒ 用的是同一把尺")
    print()
    ARMS = ["F13", "C69", "C16", "C6"]
    arms = ARMS if a.arm == "all" else [a.arm]
    arms += sorted({str(r["arm"]) for r in recs if str(r["arm"]) not in ARMS})
    for arm in arms:
        pool = [r for r in recs if r["arm"] == arm]
        for shell in ("own", "repo", "all"):
            sel = pool if shell == "all" else [r for r in pool if r["shell"] == shell]
            if not sel:
                continue
            s = rate(sel, a.budget, a.margin, a.need)
            lo6, hi6 = sorted(s["all6"][1:]) if None not in s["all6"][1:] else (None, None)
            print("%-4s 壳=%-4s n=%2d 越线=%d 尾率 p̂=%.1f%% (95%% CI %s) 最差余量=%+.1fµs 轮max中位=%.1f "
                  "⇒ P(%d 轮全过)=%.0f%% [%s]"
                  % (arm, shell, s["n"], s["fails"], 100 * s["p_hat"],
                     ("%.1f%%~%.1f%%" % (100 * s["p_ci95"][0], 100 * s["p_ci95"][1])) if s["p_ci95"][0] is not None else "n/a",
                     s["worst_margin"], s["med_max"], a.need, 100 * s["all6"][0],
                     ("%.0f%%~%.0f%%" % (100 * lo6, 100 * hi6)) if lo6 is not None else "n/a"))
            if s["fail_tags"]:
                print("      越线轮：%s" % " ".join(s["fail_tags"]))
    print()
    print("⚠ 三条必须带着说的限制：")
    print("  1) 轮间**独立性未证**（同窗轮次共享环境）⇒ (1−p)^N 是下界意义上的近似，真实相关性只会让区间更宽；")
    print("  2) n 很小 ⇒ 区间比点估计有用得多，只报 p̂ 就是骗人；")
    print("  3) 轮级判据取 PDSCH max（六轮 binding 一直是下行）；上行三链在在册轮里余量都 >60µs，"
          "但**本工具没验**——真要判交付仍以 score_run.py 为准。")

if __name__ == "__main__":
    main()
