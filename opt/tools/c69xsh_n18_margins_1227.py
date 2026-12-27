#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""只读列表（原 optwork 草稿入库，路径改成仓库相对）：把 --root 下每轮的**复算最差余量**逐轮打出来（判据函数直接 import 自 fork 的
cross_shell_check.py / score_run.py，本文件不复制任何判据、不新设门槛）。
用途：棒 27.6 把 C69@K=50 同臂池从 6 轮扩到 18 轮后，需要知道每轮的余量落在哪，
才能核对 §5.5.58 第 3 条那个「三发仓库壳全 ≥ 六发自研壳最好值」的方向性说法在新池下还成不成立。
"""
import os
import sys

FORK = os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir, "scripts")
sys.path.insert(0, FORK)
import score_run                      # noqa: E402
import cross_shell_check as csc       # noqa: E402

root = sys.argv[1]
rows = []
budget = None
bname = None
for name in sorted(os.listdir(root)):
    d = os.path.join(root, name)
    if not os.path.isdir(d):
        continue
    txt, src = csc.stats_line(d, root, name)
    if not txt:
        print("%-28s 无统计行 ⇒ 跳过" % name)
        continue
    st = csc.parse_round(d, txt)
    idn = score_run.identity(d, name)
    b = csc.budget_from(d)
    if b and not budget:
        budget, bname = b, name
    rows.append((name, st, idn, src))
if not budget:
    print("NA：拿不到预算表")
    sys.exit(2)
print("预算表出处：%s/result.json ⇒ %s" % (bname, budget))
for name, st, idn, src in rows:
    mc, per = csc.recompute_margin(st["chans"], budget)
    shell = "仓库壳" if (idn.get("harness") or "").startswith("git:") else "自研壳"
    bl = csc.bitlevel_reason(os.path.join(root, name))
    flag = "位级轮" if bl else shell
    pm = " ".join("%s=%s" % (c, per.get(c)) for c in csc.CH)
    print("%-28s %-6s 复算最差余量 %s  PDSCHmax=%s  [%s]" % (
        name, flag, ("%+.1f" % mc) if mc is not None else "NA",
        st["chans"].get("PDSCH", {}).get("max"), pm))
