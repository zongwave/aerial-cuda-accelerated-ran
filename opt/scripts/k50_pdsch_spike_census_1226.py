#!/usr/bin/env python3
"""K=50 PDSCH **单点 vs 结构** 普查（离线，0 板窗）。

问两件事（12-26 之前没有数字）：
  1) 唯一那发真越线（cloneRepo_abB2_r1 槽8 379.9us）所在的**位次**，在全体档案里到底贵不贵；
  2) 现役臂的"形状"（每根 DL 槽相对本轮中位的固定代价）在轮与轮之间到底稳不稳。

模型：sample(i) ≈ 轮级中位 + 位次形状 + 残差 ⇒ 残差就是"纯随机项"。
判据（写死在代码里，不读环境变量）：预算 375us、余量门槛 15us ⇒ 越线线 360us。
口径：**boost + cap 模式 + n=28 完整**；剔 golden/--enable_ref_check 轮（样本 >1e5us）与锁频臂。

位次↔槽号沿用 pdsch_slot_position.py / §5.5.6x 的 DL_POS=[0,1,2,6,7,8,9]，
即 槽 = DL_POS[i % 7]（i = result.json 里 PDSCH 的样本号），本页不新造映射。
"""
import argparse
import collections
import glob
import json
import os
import re
import statistics as st

DL_POS = [0, 1, 2, 6, 7, 8, 9]          # 实读 vectors 的 DL 槽位（与 pdsch_slot_position.py 同）
LDPC2ARM = {"fb83ddf9": "F13", "7206838a": "C69", "f6731185": "C16",
            "357f7bda": "C6", "81814e3a": "F13"}
# 仓库壳轮次没有 so_attr ⇒ 臂只能按批次台账给（每批 log 的 arm 行），别凭目录名猜
REPO_ARM = {"cloneRepo_abB1_r1": "F13", "cloneRepo_abB2_r1": "F13",
            "cloneRepo_f13s_k50_r1": "F13", "cloneRepo_f13_k50_r1": "F13",
            "cloneRepo_f13e_k50_r1": "F13", "cloneRepo_f13e_k50_r2": "F13",
            "cloneRepo_c69b_k50_r1": "C69", "cloneRepo_c69c_k50_r1": "C69",
            "cloneRepo_c69c_k50_r2": "C69", "cloneRepo_c69d_k51_r1": "C69",
            "cloneRepo_c69d_k51_r2": "C69", "cloneRepo_c69d_k51_r3": "C69"}

ap = argparse.ArgumentParser(description="PDSCH 单点/结构分离（残差 = 样本 − 轮中位 − 位次形状）")
ap.add_argument("--root", default=os.path.expanduser("~/wzong/workspace/airan/runs31"))
ap.add_argument("--arm", default="F13", help="池子选哪枚臂（F13/C69/C16/...）；all=不分臂")
ap.add_argument("--k", default="50", help="小区数（49/50/51）")
ap.add_argument("--budget", type=float, default=375.0, help="CMCC 配置的 PDSCH 预算（us），勿改")
ap.add_argument("--margin", type=float, default=15.0, help="交付余量门槛（us），勿改")
ap.add_argument("--drop", nargs="*", default=["zE50lk"], help="目录名前缀黑名单（lk=锁频口径）")
a = ap.parse_args()
LINE = a.budget - a.margin

rows = []
for p in sorted(glob.glob(os.path.join(os.path.expanduser(a.root), "*", "result.json"))):
    d = os.path.dirname(p)
    tag = os.path.basename(d)
    if any(tag.startswith(x) for x in a.drop):
        continue
    try:
        j = json.load(open(p))
    except Exception:
        continue
    keys = [x for x in j if "+" in x]
    if not keys or not keys[0].startswith(a.k):
        continue
    v = [float(x) for x in j[keys[0]].get("PDSCH", [])]
    if len(v) != len(DL_POS) * 4 or max(v) > 1e5:      # n 不全 / golden(ref_check) 轮
        continue
    arm, sa = None, os.path.join(d, "so_attr")
    if os.path.exists(sa):
        m = re.search(r"([0-9a-f]{8})\s+\S*libcuphy_ldpc\.so", open(sa, errors="replace").read())
        if m:
            arm = LDPC2ARM.get(m.group(1), m.group(1))
    arm = arm or REPO_ARM.get(tag, "?")
    if a.arm != "all" and arm != a.arm:
        continue
    txt = ""
    sp = os.path.join(d, "summary.txt")
    if os.path.exists(sp):
        txt = open(sp, errors="replace").read()
    m = re.search(r"load5 n=\d+ min=([\d.]+) avg=([\d.]+) max=([\d.]+)", txt)
    rows.append(dict(tag=tag, shell=("repo" if tag.startswith("cloneRepo") else "self"),
                     v=v, med=st.median(v), mx=max(v), jmax=DL_POS[v.index(max(v)) % len(DL_POS)],
                     lavg=float(m.group(2)) if m else None, lmax=float(m.group(3)) if m else None))
if not rows:
    raise SystemExit("池为空（arm=%s k=%s root=%s）⇒ 拒绝输出空表" % (a.arm, a.k, a.root))

N = len(DL_POS)
pool = {j: [x for r in rows for x in r["v"][j::N]] for j in range(N)}
base = st.median([r["med"] for r in rows])
shape = {j: st.median(pool[j]) - base for j in range(N)}
res = []
for r in rows:
    for i, x in enumerate(r["v"]):
        res.append((x - r["med"] - shape[i % N], r["tag"], i, x))
res.sort()
arr = sorted(e for e, _, _, _ in res)

print("池 = %s @K=%s：%d 轮 × 28 = %d 样本（自研壳 %d / 仓库壳 %d）；越线线 = %.0f − %.0f = %.1fus"
      % (a.arm, a.k, len(rows), 28 * len(rows),
         sum(1 for r in rows if r["shell"] == "self"), sum(1 for r in rows if r["shell"] == "repo"),
         a.budget, a.margin, LINE))
print("轮级中位的池值 %.1fus；每位次形状（该位次中位 − 池轮中位，us）：" % base)
print("  " + "  ".join("槽%d %+.1f" % (DL_POS[j], shape[j]) for j in range(N)))

print("\n逐轮 max 落在哪根槽：", dict(sorted(collections.Counter(
    "槽%d" % r["jmax"] for r in rows).items())))

devs = [(st.median(r["v"][j::N]) - st.median(pool[j]), r["tag"], DL_POS[j]) for r in rows for j in range(N)]
print("\n每轮每位次中位 − 池内该位次中位（形状稳定性，n=%d 个数）：min %+.1f / p50 %+.1f / max %+.1f"
      % (len(devs), min(d for d, _, _ in devs), st.median([d for d, _, _ in devs]), max(d for d, _, _ in devs)))
worst = sorted(devs, key=lambda x: -abs(x[0]))[:5]
print("  偏离最大的 5 个：" + "  ".join("%s/槽%d %+.1f" % (t, s, d) for d, t, s in worst))

print("\n残差（扣掉轮级水平与位次形状之后的纯随机项，n=%d）：" % len(arr))
print("  min %+.1f / p50 %+.1f / p90 %+.1f / p99 %+.1f / max %+.1f"
      % (arr[0], arr[len(arr) // 2], arr[int(0.90 * (len(arr) - 1))],
         arr[int(0.99 * (len(arr) - 1))], arr[-1]))
print("  最大的 5 个：")
for e, t, i, x in res[-5:][::-1]:
    print("    %+7.1f  %s i=%d 槽%d/帧%d  %.1fus" % (e, t, i, DL_POS[i % N], i // N, x))

over = [(r, i, x) for r in rows for i, x in enumerate(r["v"]) if x > LINE]
print("\n越线（>%.0fus）样本：%d 个 / %d ⇒ %.2f%%" % (LINE, len(over), len(arr), 100.0 * len(over) / len(arr)))
for r, i, x in sorted(over, key=lambda t: -t[2]):
    print("  %s %s i=%d 槽%d/帧%d %.1fus（余量 %+.1f）轮级中位 %.1f 该位次池 p90 %.1f 残差 %+.1f  load5 avg/max %s/%s"
          % (r["tag"], r["shell"], i, DL_POS[i % N], i // N, x, a.budget - x, r["med"],
             sorted(pool[i % N])[int(0.9 * (len(pool[i % N]) - 1))],
             x - r["med"] - shape[i % N],
             "%.1f" % r["lavg"] if r["lavg"] else "-", "%.1f" % r["lmax"] if r["lmax"] else "-"))

print("\n逐轮一览（按 max 降序）：")
print("%-26s %-5s %8s %8s %9s %-6s %9s %9s" % ("轮", "壳", "med", "max", "余量", "最差槽", "load5avg", "load5max"))
for r in sorted(rows, key=lambda x: -x["mx"]):
    print("%-26s %-5s %8.1f %8.1f %+9.1f 槽%-4d %9s %9s"
          % (r["tag"], r["shell"], r["med"], r["mx"], a.budget - r["mx"], r["jmax"],
             "%.1f" % r["lavg"] if r["lavg"] else "-", "%.1f" % r["lmax"] if r["lmax"] else "-"))
