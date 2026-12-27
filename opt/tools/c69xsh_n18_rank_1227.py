#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""只读探索性统计：三发仓库壳的复算最差余量，在 18 轮自研壳同臂池里的**名次/百分位**，
外加两组均值差的**精确置换**（C(21,3)=1330 全枚举，不是抽样）。

数字抄自 `opt/tools/c69xsh_n18_margins_1227.py` 的逐轮输出（正本表见
`opt/notes/c69xsh_n18_replay_1227.md` §2，档案 `c69xshn18_1227/out/list_margins_n21.txt`）。

⚠ 定位：**不是判据、不是门槛**，只用来核对 §5.5.58 第 3 条那句「三发全 ≥ 六发最好值」
   在池扩到 18 轮之后还成不成立。跨壳一致性判定一律以 `opt/scripts/cross_shell_check.py` 为准。
"""
import itertools
import statistics

own = {
    "zE50c69p_b1": 43.2, "zE50c69p_b2": 44.2, "zE50c69p_b3": 36.1, "zE50c69p_b4": 43.2,
    "zE50c69p_b5": 40.2, "zE50c69p_b6": 42.2, "zE50c69p_b7": 41.2, "zE50c69p_b8": 43.2,
    "zE50c69p_b9": 39.1, "zE50c69p_b10": 41.2, "zE50c69p_b11": 38.1, "zE50c69p_b12": 39.1,
    "zK50c69_r1": 39.1, "zK50c69_r2": 41.2, "zK50c69_r3": 39.1, "zK50c69_r4": 41.2,
    "zK50c69_r5": 42.2, "zK50c69_r6": 40.2,
}
repo = {"cloneRepo_c69b_k50_r1": 42.2, "cloneRepo_c69c_k50_r1": 43.2, "cloneRepo_c69c_k50_r2": 42.2}

o = sorted(own.values())
n = len(o)
print("自研壳池 n=%d：中位 %.1f  带 [%+.1f, %+.1f]  散布 %.1f  sd %.2f" % (
    n, statistics.median(o), o[0], o[-1], o[-1] - o[0], statistics.stdev(o)))
print("自研壳池升序：" + " ".join("%.1f" % x for x in o))
for name, v in sorted(repo.items()):
    below = sum(1 for x in o if x < v)
    equal = sum(1 for x in o if abs(x - v) < 1e-9)
    above = sum(1 for x in o if x > v)
    print("%-24s %+.1f ⇒ 池内 低 %d / 同 %d / 高 %d ⇒ 严格低于它的占 %.1f%%" % (
        name, v, below, equal, above, 100.0 * below / n))

rv = list(repo.values())
obs = statistics.mean(rv) - statistics.mean(o)
pool = o + rv
N = len(pool)
K = len(rv)
ge = 0
tot = 0
for combo in itertools.combinations(range(N), K):
    s = set(combo)
    a = [pool[i] for i in range(N) if i in s]
    b = [pool[i] for i in range(N) if i not in s]
    d = statistics.mean(a) - statistics.mean(b)
    tot += 1
    if abs(d) >= abs(obs) - 1e-9:
        ge += 1
print("均值差 obs = %+.3fµs（仓库壳 %+.3f vs 自研壳 %+.3f）" % (
    obs, statistics.mean(rv), statistics.mean(o)))
print("精确置换：全枚举 %d 组，双侧 |差| >= |obs| 的 %d 组 ⇒ p = %.4f" % (tot, ge, ge / tot))
print("说明：本节只算名次/百分位与均值差置换，不构成判定；跨壳结论以 opt/scripts/cross_shell_check.py 为准。")
