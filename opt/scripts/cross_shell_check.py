#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""cross_shell_check.py —— "换个跑分壳能不能跑出同一个数"的机械判据（替代 ±3µs 那句拍脑袋）。
RULE_VERSION = "2026-12-23b"

为什么要有这一支（12-23 05:4x UTC，写在跨壳 K=50 那一轮出数**之前**，md5 落档可核）：
  原先 `cap_repo50_score_1223.sh` 的跨壳结论是 |本轮最差余量 − zE_r* 中位数| ≤ 3.0µs。
  这条把两种完全不同的失败混成一句话：
    ① 壳/二进制真的不一样 ⇒ 数值系统性偏移（这才是跨壳要防的事）；
    ② 同一条臂自己的轮次抖动（实测 zE_r1..r9 同二进制同配置，最差余量 5.3~20.7µs，
       散布 15.4µs；PDSCH max 354.3~369.7µs，散布 15.4µs）。
  按老规则，基线中位 16.6 ⇒ 只接受 [13.6, 19.6]，而**同臂自己 9 轮里有 3 轮落在这个窗口外**
  ⇒ 超过 1/3 的概率把"主机争用抖了一下"误报成"注入开关里有非空转的，回去查源码"。
  规则本身错的，不是结果可疑。

新规则（先把尺子钉死，再看数）：
  1) **同臂**由 `score_run.identity()` 机械判定，不靠人挑轮：
     同 `.so` 归一指纹 + 同 bench + 同 K + 同卡 uuid + 同**有效**配置指纹，且 **harness 不同**
     （harness 不同正是"跨壳"的定义；指纹四维必须全同，否则比的就不是同一个负载）。
  2) 逐通道（PUSCH1/PUSCH2/PRACH/PDSCH 的 med 与 max）比**基线组的中位数**，
     容差 = **基线组自己的散布 (max−min)**。即"跨壳那一轮离基线中位的距离，不许超过同臂
     自己反复跑能抖出来的距离"。这是唯一有实测依据的容差来源。
  3) 容量门与一致性门**分开报**：最差余量 < 15µs ⇒ 说"本轮自己没到线"，
     不许顺手写成"仓库路径复现不出"；反之数值落带外才说"两壳不一致"。
  4) 基线组不足 3 轮 / 目标轮身份不全 ⇒ 判"判不了"（NA），不猜。
  参照轮（缺 cfg/harness 归档、按硬门本来就不计入交付的那些）**只列不折**进分布。

v2026-12-23b 增补（同一天，仍在跨壳轮出数之前）：仓库自带壳 tip `a9341d1` **既不写逐通道统计行，
  也不写 `result.json.constraints`**（实测 `cloneE2_golden_k50/summary.txt` 只有 rc/ref_check 两行）
  ⇒ ① 统计行三级来源：summary.txt → report31_stats.txt → 现场调 `report31.py --only` 现算；
     ② 余量一律用 `constraints` **复算**（预算表读自同臂基线轮的 result.json，出处照打），
        并和壳自己报告的数对账；复算与 report31 在 zE_r7 上逐通道吻合（见 `recompute_margin` 注）。
"""
from __future__ import annotations

import argparse
import hashlib
import io
import os
import json
import re
import statistics
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import score_run  # noqa: E402  同一支 scorer ⇒ 身份/口径与交付判据逐字同源

RULE_VERSION = "2026-12-23b"
CH = ("PUSCH1", "PUSCH2", "PRACH", "PDSCH")
CH_RE = re.compile(r"(PUSCH1|PUSCH2|PRACH|PDSCH)\s+n=(\d+)\s+med\s+([0-9.]+)/max\s+([0-9.]+)")
MARGIN_RE = re.compile(r"最差余量\s*([+-][0-9.]+)")
LOAD_RE = re.compile(r"load5\s+([0-9.]+)~([0-9.]+)\(avg([0-9.]+)")
STATS_CH = ("PUSCH1", "PDSCH")          # 交付档 K=50 上贴线的两通道，单独显眼一些


def stats_line(rundir, root=None, tag=None):
    """逐通道统计行（`PUSCH1 n=4 med …/max …` + `最差余量 …`）的三个来源，按可信度排：
      1) 轮目录 `summary.txt`（自研壳 run31.sh 自己写的）；
      2) 轮目录 `report31_stats.txt`（判读链在轮外补写的）；
      3) **仓库自带壳（tip a9341d1）那侧根本没有这行** —— 实测它的 summary.txt 只有
         `rc=0 mode=… bench=…` + ref_check 结果 ⇒ 现场调 `report31.py --only <轮>` 现算。
         这不是"放宽"：同一支 report31.py、同一份 result.json，只是把记账补上。
    """
    for name in ("summary.txt", "report31_stats.txt"):
        p = os.path.join(rundir, name)
        if os.path.isfile(p):
            txt = io.open(p, encoding="utf-8", errors="replace").read()
            if MARGIN_RE.search(txt) and CH_RE.search(txt):
                return txt, name
    if root and tag:
        try:
            out = subprocess.run([sys.executable, os.path.join(os.path.dirname(
                os.path.abspath(__file__)), "report31.py"),
                "--root", root, "--only", tag],
                capture_output=True, text=True, timeout=240).stdout
        except Exception as e:                                     # noqa: BLE001
            return None, "report31.py 调不动(%s)" % e.__class__.__name__
        if out and MARGIN_RE.search(out) and CH_RE.search(out):
            return out, "现算:report31.py"
    return None, None


def budget_from(rundir):
    """CMCC 冻结预算表（PDSCH 375 / PUSCH1·2 1250 / PRACH 1196 …），**从档案里读**不手填：
    result.json 的 `constraints`。仓库自带壳（a9341d1）不落这个字段 ⇒ 拿同臂基线轮的表当尺子，
    并在结论里写明表是从哪一轮读的（跨壳比的是同一份冻结配置，预算本来就该一样）。"""
    p = os.path.join(rundir, "result.json")
    try:
        j = json.load(io.open(p, encoding="utf-8"))
    except Exception:                                              # noqa: BLE001
        return None
    c = j.get("constraints") if isinstance(j, dict) else None
    return c if isinstance(c, dict) and c else None


def recompute_margin(stats, budget):
    """余量 = min(预算[通道] − 该通道 max)。与 report31 的口径逐位对得上
    （实测 zE_r7：1250-1219.8=30.2 / 1250-1198.3=51.7 / 1196-373.8=822.2 / 375-357.4=17.6
      ⇒ 最差 +17.6，与它打印的 `最差余量 +17.6µs` 一致）。
    复算的目的是：仓库壳那侧没有 constraints ⇒ 没有独立算的余量就不该引用它的数。"""
    out = {}
    for c, v in stats.items():
        if c in budget:
            out[c] = float(budget[c]) - v["max"]
    return (min(out.values()) if out else None), out


def parse_round(rundir, txt=None):
    """从统计行里取逐通道 med/max、报告余量、load5。取不到返回 None。"""
    if txt is None:
        txt, _ = stats_line(rundir)
        if txt is None:
            return None
    m = MARGIN_RE.search(txt)
    chans = {}
    for cm in CH_RE.finditer(txt):
        chans[cm.group(1)] = {"n": int(cm.group(2)), "med": float(cm.group(3)),
                              "max": float(cm.group(4))}
    if not chans:
        return None
    ld = LOAD_RE.search(txt)
    return {"margin": float(m.group(1)) if m else None, "chans": chans,
            "load5": (float(ld.group(1)), float(ld.group(2)), float(ld.group(3))) if ld else None}


def arm_key(idn):
    """同臂键：harness **故意不参与**（跨壳比的就是 harness 不同）。任何一维缺失 ⇒ None（不猜）。"""
    if not all(idn.get(k) for k in ("so_key", "bench", "K", "gpu", "cfgeff")):
        return None
    return (idn["so_key"], idn["bench"], idn["K"], idn["gpu"], idn["cfgeff"])


def dist(vals):
    return {"n": len(vals), "med": statistics.median(vals), "min": min(vals), "max": max(vals),
            "spread": max(vals) - min(vals)}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True, help="runs31 根目录")
    ap.add_argument("--target", required=True, help="跨壳那一轮的目录名")
    ap.add_argument("--min-margin", type=float, default=15.0)
    ap.add_argument("--tol", type=float, default=1.0,
                    help="容差 = 基线组自身散布 x tol（缺省 1.0，即'不许抖得比同臂自己更凶'）")
    ap.add_argument("--budget-from", default=None,
                    help="预算表取自哪一轮的 result.json.constraints（缺省：目标轮有就用它，"
                         "否则用同臂基线里第一个有的——仓库壳不落该字段）")
    a = ap.parse_args()

    print("=== 跨壳一致性判据 v%s（本脚本 md5=%s）===" % (
        RULE_VERSION, hashlib.md5(open(os.path.abspath(__file__), "rb").read()).hexdigest()[:8]))
    tgt_dir = os.path.join(a.root, a.target)
    tgt_txt, tgtsrc = stats_line(tgt_dir, a.root, a.target)
    if tgt_txt is None:
        print("NA：目标轮 %s 拿不到逐通道统计行（试过 summary.txt/report31_stats.txt/report31.py 现算：%s）"
              "⇒ 判不了" % (a.target, tgtsrc or "都没有"))
        return 2
    tgt_stats = parse_round(tgt_dir, tgt_txt)
    if not all(c in tgt_stats["chans"] for c in CH):
        print("NA：目标轮缺通道 %s（统计行来源 %s）⇒ 四通道不齐不做跨壳结论"
              % ("/".join(c for c in CH if c not in tgt_stats["chans"]), tgtsrc))
        return 2
    tgt_id = score_run.identity(tgt_dir, a.target)
    tkey = arm_key(tgt_id)
    if not tkey:
        miss = [k for k in ("so_key", "bench", "K", "gpu", "cfgeff") if not tgt_id.get(k)]
        print("NA：目标轮身份缺 %s ⇒ 不知道在跟谁比，判不了" % ",".join(miss))
        return 2
    if tgt_id.get("so_conflicts"):
        print("NA：目标轮 .so 指纹自相矛盾 %s ⇒ 先修档案" % "; ".join(tgt_id["so_conflicts"]))
        return 2
    if not tgt_id.get("harness"):
        # 目标轮自己说不出是哪版壳跑的 ⇒ 这一轮根本不构成"跨壳"，NA（fail closed，
        # 12-23 自检 D 抓出来的洞：原先只打一句 ⚠ 就继续下 ✓，等于自己给自己放行）
        print("NA：目标轮 harness 身份未归档（既没有 harness_md5= 也没有 e2_head=）"
              "⇒ 不知道跑分壳是哪一版，无从谈\u201c跨壳\u201d")
        return 2

    rounds = {}          # name -> (stats, idn)
    for name in sorted(os.listdir(a.root)):
        d = os.path.join(a.root, name)
        if not os.path.isdir(d):
            continue
        txt, _ = stats_line(d)
        st = parse_round(d, txt) if txt else None
        if not st:
            continue
        rounds[name] = (st, score_run.identity(d, name))
    rounds[a.target] = (tgt_stats, tgt_id)

    base, ref = [], []
    for name in sorted(rounds):
        if name == a.target:
            continue
        st, idn = rounds[name]
        if arm_key(idn) == tkey and idn.get("harness") and idn["harness"] != tgt_id.get("harness"):
            base.append((name, st, idn["harness"]))
        elif idn.get("so_key") == tgt_id["so_key"] and idn.get("K") == tgt_id["K"]:
            ref.append((name, st))          # 同库同 K 但身份不全/同壳 ⇒ 只作参照

    print("目标轮 %s：so=%s bench=%s K=%s gpu=%s cfg_eff=%s harness=%s（统计行来源 %s）" % (
        a.target, tgt_id["so_key"], tgt_id["bench"], tgt_id["K"], tgt_id["gpu"][:13],
        tgt_id["cfgeff"], tgt_id["harness"] or "未归档", tgtsrc))
    print("同臂基线（同 so/bench/K/卡/有效配置，harness 不同）n=%d：%s" % (
        len(base), ", ".join("%s[%s]" % (n, h) for n, _, h in base)))
    if len(base) < 3:
        print("NA：同臂基线不足 3 轮 ⇒ 容差算不出来，判不了（不拿单轮当基线）")
        return 2

    # 预算表：目标轮有就用它；仓库自带壳不落 constraints ⇒ 退回同臂基线轮（同一份冻结配置）
    bsrc = None
    budget = budget_from(tgt_dir)
    if budget:
        bsrc = a.target + "/result.json"
    else:
        for n in ([a.budget_from] if a.budget_from else []) + [n for n, _, _ in base]:
            budget = budget_from(os.path.join(a.root, n))
            if budget:
                bsrc = "%s/result.json" % n
                break
    if not budget:
        print("NA：拿不到 CMCC 冻结预算表（目标轮与同臂基线的 result.json 里都没有 constraints）"
              "⇒ 余量算不出来，判不了")
        return 2
    print("预算表：PDSCH=%s PUSCH1=%s PUSCH2=%s PRACH=%s（读自 %s ⇒ 余量一律**复算**，"
          "不引用壳自己打印的数）" % (budget.get("PDSCH"), budget.get("PUSCH1"),
                                       budget.get("PUSCH2"), budget.get("PRACH"), bsrc))

    def marg(name):
        st = rounds[name][0]
        mc, _ = recompute_margin(st["chans"], budget)
        return mc

    bad = []
    print("--- 逐通道对照（容差 = 基线自身散布 x%.1f）---" % a.tol)
    for c in CH:
        for stat in ("med", "max"):
            vals = [st["chans"][c][stat] for n, st, _ in base if c in st["chans"]]
            if len(vals) < 3:
                print("  %-7s %-3s 跳过（基线不足）" % (c, stat))
                continue
            d = dist(vals)
            x = tgt_stats["chans"][c][stat]
            delta = x - d["med"]
            tol = a.tol * d["spread"]
            ok = abs(delta) <= tol
            if not ok:
                bad.append("%s.%s 偏 %.1fµs(容差 %.1f)" % (c, stat, delta, tol))
            print("  %-7s %-3s 目标 %8.1f | 基线中位 %8.1f [%8.1f, %8.1f] 散布 %5.1f | Δ%+6.1f %s" % (
                c, stat, x, d["med"], d["min"], d["max"], d["spread"], delta,
                "OK" if ok else "✗带外"))

    bm = [marg(n) for n, _, _ in base]
    if any(x is None for x in bm):
        print("NA：有基线轮算不出余量 ⇒ 判不了")
        return 2
    bmargin = dist(bm)
    tm = marg(a.target)
    tm_report = tgt_stats["margin"]
    agree = ""
    if tm is not None and tm_report is not None:
        agree = "（与壳侧报告的 %+.1fµs 差 %.1f ⇒ %s）" % (
            tm_report, abs(tm - tm_report), "复算口径一致" if abs(tm - tm_report) <= 0.05 else "口径不一致，以复算为准")
    m_ok = tm is not None and tm >= a.min_margin
    in_band = bmargin["min"] <= tm <= bmargin["max"]
    print("--- 容量门与一致性门（分开报，不混）---")
    print("  最差余量：本轮 %+.1fµs%s（门限 ≥%.1f）基线组 n=%d 中位 %+.1f 带 [%+.1f, %+.1f] 散布 %.1f ⇒ %s" % (
        tm if tm is not None else float("nan"), agree, a.min_margin, bmargin["n"], bmargin["med"],
        bmargin["min"], bmargin["max"], bmargin["spread"], "过线" if m_ok else "未过线"))
    print("  落在同臂自身带内：%s（同臂自己就抖 %.1fµs ⇒ 单看 Δ中位 %.1fµs 说明不了壳的问题）" % (
        "是" if in_band else "否", bmargin["spread"], abs(tm - bmargin["med"])))
    if tgt_stats["load5"]:
        bl = [st["load5"] for _, st, _ in base if st["load5"]]
        if bl:
            print("  主机负载：本轮 load5 avg %.1f 峰 %.1f | 基线 avg %.1f~%.1f 峰 %.1f~%.1f" % (
                tgt_stats["load5"][2], tgt_stats["load5"][1],
                min(x[2] for x in bl), max(x[2] for x in bl),
                min(x[1] for x in bl), max(x[1] for x in bl)))
    if ref:
        print("--- 参照轮（身份不全或同壳 ⇒ 不折进分布，别拿来凑数）---")
        for n, st in ref:
            print("  %s margin %+.1fµs" % (n, marg(n) if marg(n) is not None else st["margin"]))

    if bad:
        print("结论：✗ 跨壳不一致 —— 带外项：%s" % "; ".join(bad))
        print("      这是**两壳系统性差异**的信号（不是抖动），查注入开关/编译宏/env 三处。")
        return 1
    if not m_ok:
        print("结论：⚠ 两壳数值一致（逐通道都在同臂散布内），但**本轮自己没到 %.0fµs 线**" % a.min_margin)
        print("      ⇒ 只能说'仓库路径复现出同一组数'，**不能**写成 K=%s 通过；补一轮再看。" % tgt_id["K"])
        return 1
    print("结论：✓ 跨壳一致 —— 逐通道偏差都在同臂自身散布内，且本轮最差余量过线"
          "（同臂带 [%+.1f, %+.1f]，本轮 %+.1f%s）" % (
              bmargin["min"], bmargin["max"], tm,
              "" if in_band else "，略高于同臂带，属更好"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
