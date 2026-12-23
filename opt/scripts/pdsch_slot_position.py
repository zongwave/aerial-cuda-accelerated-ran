#!/usr/bin/env python3
"""PDSCH 的 28 根样本按**帧内位次**对齐摊开：尾巴到底是"结构"还是"随机"。

⚠ 口径已勘误（12-23 07:4x）：**别按 `DDDSUUDDDD` 想当然**。跑分实读的 `vectors-50.yaml` 里
  `slots:` 一节是 **slot0=PUSCH+PRACH、slot1=PUSCH、slot2..8=PDSCH(7 根)、slot9=空**
  （= `UUDDDDDDDS`，与 CMCC 图案 `DDDSUUDDDD` 只差一个循环移位）。
  而 **7 根 DL 槽加载的是同一个 h5**（`PEAK54_REF_DL_PDSCH_gNB_CUPHY_s0p0.h5`，各 50 小区）
  ⇒ **每根 DL 槽的 workload 逐字节相同** ⇒ 位次之间的差异**只能来自调度/争用/流水线相位**。

样本号 i = 帧号*7 + 帧内第 j 根 DL（j=0 ⇒ pattern slot2 = UL 之后第一根 DL；j=6 ⇒ pattern slot8 = DL 段最后一根）。
"""
import argparse, glob, json, os, statistics as st

ap = argparse.ArgumentParser(description="PDSCH 帧内位次摊账（workload 相同 => 位次差即排程差）")
ap.add_argument("--root", default=os.path.expanduser("~/wzong/workspace/airan/runs31"),
                help="档案根目录（其下每轮一个目录，含 result.json）")
ap.add_argument("--budget", type=float, default=375.0, help="该链的单槽预算（us），来自 CMCC 配置，勿改")
ap.add_argument("--per-frame", type=int, default=7, help="每帧 PDSCH 槽数（本配置 slot2..8 = 7）")
ap.add_argument("--frames", type=int, default=4, help="每轮帧数（28/7 = 4）")
ap.add_argument("--chain", default="PDSCH")
ap.add_argument("--runs", nargs="*", default=[], help="只统计这些轮次目录名；缺省=全部")
a = ap.parse_args()
ROOT, BUD = a.root, a.budget
NF, NFR = a.per_frame, a.frames
POS = ["j0(slot2,UL后1)", "j1(slot3)", "j2(slot4)", "j3(slot5)", "j4(slot6)", "j5(slot7)", "j6(slot8,DL末)"]
data = {}
WANT = set(a.runs)
for p in sorted(glob.glob(os.path.join(ROOT, "*", "result.json"))):
    tag = os.path.basename(os.path.dirname(p))
    if WANT and tag not in WANT:
        continue
    d = json.load(open(p))
    k = [x for x in d if "+" in x][0]
    v = [float(x) for x in d[k][a.chain]]
    if len(v) != NF * NFR:
        continue
    data[tag] = v
if not data:
    raise SystemExit("no result.json matched under %s (n=0) => 拒绝输出空表" % ROOT)
print("E è K=50ï¼n=%d 轮；实读 vectors-50.yaml ⇒ slot2..8 共 7 根 PDSCH（同一 h5，逐字节同 workload）\n" % len(data))
print("%-12s %8s %8s %8s %8s %8s   %s" % ("帧内位次", "min", "med", "max", "span", "余量@max", "各轮该位的值"))
for r in range(NF):
    col = [v[r + 7 * f] for v in data.values() for f in range(NFR)]
    print("%-12s %8.1f %8.1f %8.1f %8.1f %+8.1f   %s"
          % (POS[r], min(col), st.median(col), max(col), max(col) - min(col), BUD - max(col),
             " ".join("%.0f" % x for x in sorted(col))))
print("\n--- 每轮的『最差那根』落在哪个帧内位次 ---")
hit = {}
for tag in sorted(data):
    v = data[tag]
    i = max(range(NF * NFR), key=lambda j: v[j])
    r = i % NF
    hit[r] = hit.get(r, 0) + 1
    print("  %-10s max=%.1f 在样本#%-2d ⇒ 帧内位次 %-10s（余量 %+.1f）" % (tag, v[i], i, POS[r], BUD - v[i]))
print("\n  帧内位次被点名为『全轮最惨』的次数：", {POS[k]: v for k, v in sorted(hit.items())})
print("\n--- 帧间漂移（同一位次跨 4 帧的均值）：查是不是某一帧整体被拖慢 ---")
for f in range(NFR):
    col = [v[f * NF + r] for v in data.values() for r in range(NF)]
    print("  帧 %d：med %.1f  mean %.1f  max %.1f" % (f, st.median(col), st.mean(col), max(col)))
