#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""selftest_cross_shell_1224.py —— 证明 cross_shell_check.py 的两条新门**真的会咬人**。

为什么要有这个文件（12-24 复审原话的直接后果）：
  "跨壳那版把 golden 位级轮折进了基线组 ⇒ PRACH 散布被撑到 7942µs，判据偏松"
  —— 这种事**只有合成反例能证明它不会再发生**。每一例都是"把一个本来会 PASS 的档案改坏一处"，
  看结论有没有从 ✓ 翻掉；光靠人读一遍输出等于没门。

    python3 opt/scripts/selftest_cross_shell_1224.py     # 全过 ⇒ 0；任何一例翻车 ⇒ 1
"""
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
CHECK = os.path.join(HERE, "cross_shell_check.py")
sys.path.insert(0, HERE)
import selftest_score_run as sr        # noqa: E402  复用"合格档案"的造档器，不另造一套口径

H_AR = ("harness_md5=" + "a" * 32 + " /abs/tools/run31.sh mtime=2026-12-22T14:12:23Z 回溯归档\n")
H_RP = "repo_head=a9341d1\ne2_head=a9341d1\ne2_tracked_dirty=0\n"
BUDGET = {"PDSCH": 375.0, "PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0}


def mk(root, tag, pdsch_max, prach_max=None, pusch1_max=1163.0, harness=H_AR,
       ref=False, no_pdsch=False, med_lag=20.0):
    """造一轮**身份完整**的档案：身份五维来自 selftest_score_run.make_run，
    逐通道统计行写进 summary.txt（cross_shell 只吃这一行 + result.json 的 constraints）。"""
    d = sr.make_run(root, tag, harness=None if harness == H_RP else harness, ref=ref)
    if harness == H_RP:
        # 仓库自带壳那侧的身份不是 md5 而是 commit（score_run 的第二优先级来源）
        io.open(os.path.join(d, "repo_provenance.txt"), "w", encoding="utf-8").write(harness)
    prach_max = prach_max if prach_max is not None else 334.0
    chans = [("PUSCH1", 4, pusch1_max - 39.0, pusch1_max),
             ("PUSCH2", 4, 1099.8, 1139.2),
             ("PRACH", 4, prach_max - 30.0, prach_max)]
    if not no_pdsch:
        chans.append(("PDSCH", 28, pdsch_max - med_lag, pdsch_max))
    worst = min(BUDGET[c] - mx for c, _, _, mx in chans)
    txt = ("%s | 最差余量 %+.1fµs\n"
           % (" | ".join("%s n=%d med %.1f/max %.1f" % ccc for ccc in chans), worst))
    with io.open(os.path.join(d, "summary.txt"), "a", encoding="utf-8") as f:
        f.write(txt)
    p = os.path.join(d, "result.json")
    j = json.load(io.open(p, encoding="utf-8"))
    j["constraints"] = dict(BUDGET)
    json.dump(j, io.open(p, "w", encoding="utf-8"))
    return d


def run(root, target, extra=()):
    r = subprocess.run([sys.executable, CHECK, "--root", root, "--target", target] + list(extra),
                       capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def spread_of(out, chan, stat):
    """从人读的那行里把"散布"抠出来（%5.1f/留一 %5.1f 两段）。"""
    for line in out.splitlines():
        if line.strip().startswith(chan) and stat in line.split()[:3]:
            m = re.search(r"散布\s+([0-9.]+)/留一\s+([0-9.]+)", line)
            if m:
                return float(m.group(1)), float(m.group(2))
    return None


def main():
    cases = []
    root = tempfile.mkdtemp(prefix="xshell-")
    try:
        # ---------- 基准组：四枚同臂容量轮（散布 2.2µs）+ 一枚位级轮（PRACH 9110）+ 目标轮 ----------
        mk(root, "b1", 348.0, prach_max=334.0); mk(root, "b2", 349.0, prach_max=336.0)
        mk(root, "b3", 347.0, prach_max=331.0); mk(root, "b4", 349.2, prach_max=338.0)
        mk(root, "goldk50", 348.0, prach_max=9110.0, ref=True)
        mk(root, "repoR1", 347.5, harness=H_RP)
        rc, out = run(root, "repoR1")
        cases.append(("01 位级轮被机械剔除 ⇒ 基线 n=4 且 rc=0",
                      rc == 0 and "基线组 n=4" in out and "位级轮" in out, out))
        sp = spread_of(out, "PRACH", "max")
        cases.append(("02 剔除生效 ⇒ PRACH.max 散布 7.0（把 9110 那枚折进来会被撑到 8776）",
                      sp is not None and abs(sp[0] - 7.0) < 0.05, "%s" % (sp,)))
        sp2 = spread_of(out, "PDSCH", "max")
        cases.append(("02b PDSCH.max 散布 = 2.2（四枚容量轮自己的散布）",
                      sp2 is not None and abs(sp2[0] - 2.2) < 0.05, "%s" % (sp2,)))

        # ---------- 03 目标轮自己是位级轮 ⇒ 判不了 ----------
        rc, out = run(root, "goldk50")
        cases.append(("03 目标轮=位级轮 ⇒ NA（位级轮只证位级）",
                      rc == 2 and "位级轮只证位级" in out, out))

        # ---------- 04 剔完不足 3 轮 ⇒ NA，不拿单轮当基线 ----------
        r2 = os.path.join(tempfile.mkdtemp(prefix="xshell2-"), "runs")
        os.makedirs(r2)
        mk(r2, "b1", 348.0); mk(r2, "b2", 349.0)
        mk(r2, "goldk50", 348.0, prach_max=9110.0, ref=True)
        mk(r2, "repoR1", 347.5, harness=H_RP)
        rc, out = run(r2, "repoR1")
        cases.append(("04 剔除后同臂基线只剩 2 轮 ⇒ NA（不是放行）",
                      rc == 2 and "不足 3 轮" in out, out))

        # ---------- 05/06 留一法：带被一枚离群轮撑开 ----------
        r3 = os.path.join(tempfile.mkdtemp(prefix="xshell3-"), "runs")
        os.makedirs(r3)
        mk(r3, "b1", 348.0); mk(r3, "b2", 349.0); mk(r3, "b3", 349.2)
        mk(r3, "outlier", 330.0)                      # 单独把带宽从 1.2 撑到 19.2
        mk(r3, "repoR1", 340.0, harness=H_RP)         # Δ-8.5：单轮撑开的带装得下，留一法装不下
        rc, out = run(r3, "repoR1")
        cases.append(("05 缺省只报不判 ⇒ rc=0 但明写⚠撑带 + 留一法带外",
                      rc == 0 and "撑带" in out and "带外" in out, out))
        rc2, out2 = run(r3, "repoR1", ["--strict-loo"])
        cases.append(("05b --strict-loo ⇒ 同一份档案判不一致（rc=1）",
                      rc2 == 1 and "跨壳不一致" in out2, out2))

        # ---------- 07 缺通道轮不折进基线 ----------
        r4 = os.path.join(tempfile.mkdtemp(prefix="xshell4-"), "runs")
        os.makedirs(r4)
        mk(r4, "b1", 348.0); mk(r4, "b2", 349.0); mk(r4, "b3", 347.0)
        mk(r4, "nopdsch", 348.0, no_pdsch=True)
        mk(r4, "repoR1", 347.5, harness=H_RP)
        rc, out = run(r4, "repoR1")
        cases.append(("07 缺通道轮 ⇒ 不折进基线（理由：缺通道 PDSCH）",
                      rc == 0 and "缺通道 PDSCH" in out and "基线组 n=3" in out, out))

        # ---------- 08 回归：干净档案仍 ✓，且没有撑带提示 ----------
        rc, out = run(root, "repoR1")
        cases.append(("08 回归：干净档案 ✓ 且不报撑带（新门不把能过的档案打回去）",
                      rc == 0 and "✓ 跨壳一致" in out and "撑带" not in out, out))
    finally:
        shutil.rmtree(root, ignore_errors=True)

    bad = 0
    print("=== cross_shell_check 合成档案自检（**不是 GPU 实测**）===")
    for name, ok, out in cases:
        bad += 0 if ok else 1
        print("  %-2s %s" % ("OK" if ok else "BAD", name))
        if not ok:
            print("      ---- 实际输出 ----")
            for line in out.splitlines():
                print("      %s" % line)
    print("\n自检 %d 例：%d 过 / %d 败" % (len(cases), len(cases) - bad, bad))
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
