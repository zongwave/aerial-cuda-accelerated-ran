#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""xcheck_margin15_scorer_1228.py —— 用**评分器自己**复核「15µs 自加门」到底改过谁的判定（离线，0 板窗）。

`margin15_vs_spec_1228.py` 是另一把尺：它自己把轮 max 过两道线（A：`max<375`；B：`max<=360`），
算出"灰色带 9 轮"。这仍然是**工装口径**。本件不问工装说了什么，只问评分器：

    同一批档案，各过两遍 `score_run.py`，**只改 `--min-margin`（15 ⇒ 0）**，其余一字不动
    （不加任何 `--allow-*`，口径没被放宽，只是同一道题问两遍），然后逐轮比对判定。

于是能分开两件以前被混在一起说的事：
  * **读数层的差集**（`360 < max < 375`）—— 上一件算出来的 9 轮；
  * **判定层的差集** —— 其中真正进了分母、真的因为这道门从 PASS 变 FAIL 的有几轮。
    被**别的硬门**（配置指纹未归档、跑分壳身份未归档、时钟流水没覆盖）先挡成 NA 的轮，
    两道口径同判 NA ⇒ 这道门对它们**一个字节的影响都没有**。

三条不变式（任何一条破了 ⇒ rc=2，不是 NOTE）：
  I1 **单调**：同一轮在 15µs 下的 PASS 集合 ⊆ 0µs 下的 PASS 集合（把门关掉不可能把 PASS 变 FAIL）。
  I2 **在册零翻转**：在册各池（交付臂 F13、候选臂 C69、交付档 K=49）逐轮判定必须完全相同
     —— 这是「15µs 自加门不是卡住 K=50 的原因」这句话的判定层版本。它要是翻了，
     §5.5.104 的结论连同所有在册口径都得重读。
  I3 **不越权**：本脚本只并排评分器自己的两次真实输出，自己不判 PASS；判定权仍只在 `score_run.py`。

用法：`xcheck_margin15_scorer_1228.py [--ev <silicraft/airan/evidence>] [--local <logs/spike1226>]`
退出码：0 = 三条不变式全立；2 = 前置塌了 / 不变式破了（含读不到评分器、批次目录为空）。
"""
import argparse
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCORE = os.path.join(HERE, "score_run.py")
ROW = re.compile(r"^(\S+)\s+(PASS|FAIL|NA)\b")

# 在册池：这些批次里**任何一轮翻转**都判 I2 破。灰色带池不在这里，它只报数不判死。
INBOOK = [
    ("C69@K50 n=12", "patches1226/c69k50n30_1227", "zE50c69n_b"),
    ("C69@K50 前六轮", "patches1225/k50c69_1225", "zK50c69_r"),
    ("F13@K50 安静窗一", "patches1226/f13k50quiet_1226", "zE50f13q_b"),
    ("F13@K50 安静窗二", "patches1226/f13k50quiet2_1226", "zE50f13q2_b"),
    ("K=49 C69+F13 八发", "patches1226/c69k49_1228", "zF49"),
]
# 灰色带（上一件算出的 `360<max<375` 九轮）。E 栈那两发的正本分家：r6 在 patches_mig31，r8 在 patches_local1225。
GRAY = [
    ("E 栈 e5db91ea", "patches_mig31/k50E_1223", "zE_r", ["zE_r6"]),
    ("E 栈 e5db91ea(二)", "patches_local1225/dry1223", "zE_r", ["zE_r8"]),
    ("C16 候选 16", "patches1226/c16k50_1226", "zE50c16_b", []),
    ("混合工具链 90b64846", "@spike1226", "zA_r", []),
]


def rounds(ev, local, rel, prefix, only=()):
    root = local if rel == "@spike1226" else os.path.join(ev, rel)
    if not os.path.isdir(root):
        raise RuntimeError("批次目录不存在：%s" % root)
    out = []
    for x in sorted(os.listdir(root)):
        p = os.path.join(root, x)
        if not x.startswith(prefix) or not os.path.isfile(os.path.join(p, "result.json")):
            continue
        if only and x not in only:
            continue
        out.append(p)
    if not out:
        raise RuntimeError("批次为空（档案搬家？脚本跟着搬家过？）：%s/%s*" % (root, prefix))
    return out


def score(paths, margin):
    """跑一遍评分器，返回 {轮名: (判定, 该行 `⇒` 之后的原文依据)}。"""
    cmd = [sys.executable, SCORE, "--min-margin", str(margin)] + paths
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    out = {}
    for line in p.stdout.splitlines():
        m = ROW.match(line)
        if m:
            out[m.group(1)] = (m.group(2), line.split("⇒", 1)[1].strip() if "⇒" in line else "")
    if not out:
        raise RuntimeError("评分器对 %s 一行判定都没印，前置塌了" % paths[0])
    return p.returncode, out


def classify(v15, v0):
    """把两套判定并成三张清单：翻转 / 单调性回退 / 两口径同 NA。单列出来是为了能被自检逐点钉住。"""
    keys = sorted(set(v15) | set(v0))
    flip = [k for k in keys if v15.get(k) != v0.get(k)]
    regress = [k for k in keys if v15.get(k) == "PASS" and v0.get(k) != "PASS"]
    both_na = [k for k in keys if v15.get(k) == "NA" and v0.get(k) == "NA"]
    return flip, regress, both_na


def pair(label, paths, detail):
    rc15, a = score(paths, 15)
    rc0, b = score(paths, 0)
    keys = sorted(set(a) | set(b))
    v15 = {k: a[k][0] for k in keys}
    v0 = {k: b[k][0] for k in keys}
    flip, regress, both_na = classify(v15, v0)
    print("%-22s n=%-3d rc(15/0)=%d/%d  PASS(15)=%-2d PASS(0)=%-2d  翻转=%s  两口径同 NA=%d"
          % (label, len(keys), rc15, rc0, sum(1 for v in v15.values() if v == "PASS"),
             sum(1 for v in v0.values() if v == "PASS"), " ".join(flip) or "无", len(both_na)))
    if detail:
        for k in keys:
            tag = "翻转" if k in flip else ("同 NA ⇒ 这道门碰不到它" if k in both_na else "同判 " + v15[k])
            print("      %-14s 15µs=%-4s 字面预算=%-4s  %s" % (k, v15[k], v0[k], tag))
            if k in both_na:
                print("                    NA 原因：%s" % a[k][1][:220])
    return flip, regress, both_na


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ev", default=os.path.expanduser("~/wzong/workspace/silicraft/airan/evidence"))
    ap.add_argument("--local", default=os.path.expanduser("~/wzong/workspace/airan/logs/spike1226"))
    a = ap.parse_args()
    if not os.path.isfile(SCORE):
        print("rc=2 读不到评分器：%s" % SCORE)
        return 2

    print("# 判定层对照：同一批档案各过两遍 score_run.py，只把 --min-margin 从 15 改成 0（离线，0 板窗）")
    print("# 评分器正本 = %s" % SCORE)
    print()
    bad = []
    print("## 1 在册池（不变式 I2：这里必须逐轮判定完全相同）")
    inbook_flip = []
    try:
        for label, rel, pre in INBOOK:
            f, reg, _ = pair(label, rounds(a.ev, a.local, rel, pre), False)
            inbook_flip += ["%s/%s" % (label, x) for x in f]
            bad += ["I1 单调被破（15µs 下 PASS、字面预算下反而不是）：%s/%s" % (label, x) for x in reg]
    except RuntimeError as e:
        print("rc=2 %s" % e)
        return 2
    print("  ⇒ 在册池翻转轮数 = %d%s" % (len(inbook_flip), ("：" + " ".join(inbook_flip)) if inbook_flip else
          "（空 ⇒ 这道自加门在在册读数上从未改过任何一轮判定）"))
    if inbook_flip:
        bad.append("I2 在册零翻转被破：%s" % " ".join(inbook_flip))
    print()

    print("## 2 灰色带（上一件的 9 轮 `360<max<375`）：判定层里有多少**真的**被这道门改过")
    flips, nases, regs = [], [], []
    for label, rel, pre, only in GRAY:
        try:
            f, reg, na = pair(label, rounds(a.ev, a.local, rel, pre, only), True)
        except RuntimeError as e:
            print("rc=2 %s" % e)
            return 2
        flips += f
        nases += na
        regs += reg
    bad += ["I1 单调被破：%s" % x for x in regs]
    print("  ⇒ 9 轮里真被这道门改判 = %d 轮（%s）；两口径同为 NA = %d 轮（%s）"
          % (len(flips), " ".join(flips) or "无", len(nases), " ".join(nases) or "无"))
    print("  ⇒ 读法：剩下那些轮**不是**「15µs 放过了它们」，而是别的硬门先把它们挡在分母外，"
          "这道门对它们没有作用面")
    print()

    print("## 3 收口")
    if bad:
        for x in bad:
            print("FAIL %s" % x)
        print("rc=2 不变式被破 ⇒ 与 §5.5.104 的在册结论冲突，必须重读，不许引用那两句")
        return 2
    print("rc=0 三条不变式全立：I1 单调（无一轮在关掉门之后从 PASS 变差）｜"
          "I2 在册池逐轮判定完全相同｜I3 本件不判分")
    print("读数：灰色带 9 轮 = 判定层真改判 %d 轮 + 被别的硬门挡成分母外 %d 轮" % (len(flips), len(nases)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
