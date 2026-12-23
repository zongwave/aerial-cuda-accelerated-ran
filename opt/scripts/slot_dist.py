#!/usr/bin/env python3
"""slot_dist.py —— 把每一轮 result.json 里**逐 slot 的原始耗时**按通道摊开，算跨轮包络与 z 分。

为什么需要（12-23）：CMCC 口径每个通道每轮只有 4 个（PDSCH 28 个）slot 样本，
`med` 是"中间两个的平均"⇒ 单轮抽样本身就有 ±20µs 量级的抖动。跨壳对照出现"med 带外、
max 带内"这种组合时，光看 med 分不清是**系统性偏置**还是**抽样落在快的那几个 slot**，
而这决定 K=50 交付档换不换。本脚本只回答一件事：
  **这一轮的逐 slot 值，落在同臂那些轮的逐 slot 包络之内还是之外？**
（系统性偏置 ⇒ 整条分布平移，包络外；抽样 ⇒ 包络内，只是中位数换了位置。）

⚠ 本脚本**不参与 PASS/FAIL**，也不替代任何判据：容量门与一致性门的权威判据是
  `opt/scripts/cross_shell_check.py`（预登记版本，出数前定稿），逐轮硬门是 `score_run.py`。
  这里只出**描述性统计**，用来解释"带外"那一条该往哪个方向查。

用法：
    python3 opt/scripts/slot_dist.py --root runs31 [--target cloneRepo_k50_r1] [--k 50]
                                     [--base zE_r1 ... ] [--channels PRACH,PUSCH1]
数据源：runs31/<tag>/result.json  结构 = {testConfig, "<K>+00": {通道: [每 slot µs]}, constraints}
"""
import argparse
import glob
import json
import os
import statistics as st
import sys

CH_DEFAULT = ("PRACH", "PUSCH1", "PUSCH2", "PDSCH")


def slots(blk, ch):
    out = []
    for x in blk.get(ch, []) or []:
        try:
            out.append(float(x))
        except (TypeError, ValueError):
            pass
    return out


# 位级 golden / ref_check 轮**不证容量**（与 score_run.py 同一条规矩）：它的样本是
# 正确性扫描，耗时量级完全不同（实测 PRACH med 6128µs vs 容量轮 345~391µs），
# 混进包络会把包络撑到毫无意义。这里按 summary.txt 的字样剔掉，并照实报剔了谁。
GOLDEN_RE = ("ref_check", "mode=golden", "GOLDEN", "golden")


def is_golden(rundir):
    try:
        txt = open(os.path.join(rundir, "summary.txt"), encoding="utf-8",
                   errors="ignore").read()
    except OSError:
        return False
    return any(g in txt for g in GOLDEN_RE)


def load(root):
    rows = []
    for p in sorted(glob.glob(os.path.join(root, "*", "result.json"))):
        rundir = os.path.dirname(p)
        tag = os.path.basename(rundir)
        try:
            d = json.load(open(p, encoding="utf-8"))
        except Exception as e:
            print("跳过 %s: %s" % (tag, e), file=sys.stderr)
            continue
        keys = [k for k in d if "+00" in k and isinstance(d[k], dict)]
        if not keys:
            continue
        if is_golden(rundir):
            print("剔除 %s：summary.txt 显示是位级 golden/ref_check 轮 ⇒ 不证容量" % tag,
                  file=sys.stderr)
            continue
        rows.append({"tag": tag, "k": keys[0].split("+")[0], "blk": d[keys[0]]})
    return rows


def arm(tag):
    """按目录名前缀认臂：zE_* / zA_* / cloneRepo_* / cloneE2_* …（同一支壳跑出来的同前缀）"""
    for pre in ("zE", "zA", "zB", "zC", "zD"):
        if tag.startswith(pre + "_"):
            return pre
    i = tag.rfind("_r")
    return tag[:i] if i > 0 else tag


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True, help="runs31 目录")
    ap.add_argument("--target", help="要解释的那一轮（不填=全部平铺）")
    ap.add_argument("--k", default="50", help="keys 里的 cell 数，如 50 / 49")
    ap.add_argument("--base", nargs="*", default=None, help="基线轮（缺省=同臂=与 target 同前缀的轮）")
    ap.add_argument("--channels", default=",".join(CH_DEFAULT))
    a = ap.parse_args()

    rows = [r for r in load(a.root) if r["k"] == a.k]
    if not rows:
        print("没找到 K=%s 的 result.json（root=%s）" % (a.k, a.root), file=sys.stderr)
        return 2
    chs = [c for c in a.channels.split(",") if c]

    print("K=%s 共 %d 轮：%s" % (a.k, len(rows), " ".join(r["tag"] for r in rows)))
    print("（臂按目录前缀认：%s）" % " ".join(sorted({arm(r["tag"]) for r in rows})))
    print("⚠ 描述性统计，不参与判定；判据 = cross_shell_check.py / score_run.py\n")

    trow = next((r for r in rows if r["tag"] == a.target), None) if a.target else None
    if a.target and not trow:
        print("⚠ --target %s 不在 K=%s 里（目录名拼错 / 那轮没落 result.json）" % (a.target, a.k), file=sys.stderr)
        return 2

    for ch in chs:
        per = [(r["tag"], slots(r["blk"], ch)) for r in rows]
        per = [(t, v) for t, v in per if v]
        if not per:
            print("%-8s 无数据" % ch)
            continue
        n = len(per[0][1])
        print("### %s（每轮 n=%d）" % (ch, n))
        for t, v in per:
            star = "  ← target" if (a.target and t == a.target) else ""
            print("  %-20s med=%-8.1f max=%-8.1f  %s%s"
                  % (t, st.median(v), max(v), "[" + ", ".join("%.1f" % x for x in v) + "]", star))
        if not a.target:
            print()
            continue
        if a.base:
            base = [(t, v) for t, v in per if t in a.base]
        else:
            base = [(t, v) for t, v in per if arm(t) == arm(a.target) and t != a.target]
        if len(base) < 3:
            print("  基线轮不足 3（同臂=「%s」）⇒ 只平铺，不下包络结论"
                  % (arm(a.target)))
            print()
            continue
        tv = dict(per)[a.target]
        bmed = [st.median(v) for _, v in base]
        bslot = [x for _, v in base for x in v]
        sd = st.pstdev(bmed)
        z = ((st.median(tv) - st.median(bmed)) / sd) if sd > 0 else float("nan")
        barm = "显式 --base" if a.base else ("同臂 " + arm(a.target))
        print("  基线 %d 轮（%s）：med 带 [%.1f, %.1f] 中位 %.1f sd=%.2fµs；"
              "**逐 slot 包络** [%.1f, %.1f]（包络是 %d 个样本的极值，轮数越多包络越宽 ⇒ "
              "新轮偶尔探出 1~2µs 属常态，别当成机理）"
              % (len(base), barm, min(bmed), max(bmed), st.median(bmed), sd,
                 min(bslot), max(bslot), len(bslot)))
        below = [x for x in tv if x < min(bslot)]
        above = [x for x in tv if x > max(bslot)]
        verdict = ("整条分布在基线包络**内** ⇒ 与「抽样落在快的 slot」一致，"
                   "不足以主张系统性平移"
                   if not below and not above else
                   "有 slot 落到基线包络**外**（低 %d 个 / 高 %d 个）⇒ 才需要查机理"
                   % (len(below), len(above)))
        print("  target：med Δ vs 基线中位 = %+.1fµs（= %+.2fσ）；%s"
              % (st.median(tv) - st.median(bmed), z, verdict))
        print("  max Δ = %+.1fµs（交付门看 max，不看 med）"
              % (max(tv) - max([max(v) for _, v in base])))
        print()
    return 0


if __name__ == "__main__":
    sys.exit(main())
