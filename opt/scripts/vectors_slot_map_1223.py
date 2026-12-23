#!/usr/bin/env python3
"""把 bench 实读的 `vectors-K.yaml` 的 `slots:` 摊成**每帧每槽跑了哪些信道**，
并给出 PDSCH 样本号 → 帧内槽号 的映射（12-23）。

为什么需要（12-23 17:5x 差点用错轴）：CMCC 的 `pp54_*.yaml` 里写着 `tdd_pattern: dddsuudddd`，
而仓库里 `pdsch_slot_position.py` 的注释说跑分实读的 vectors 是 `UUDDDDDDDS`。
**跑分真正读的是 vectors-K.yaml 的 `slots:`**（CMCC yaml 的 tdd_pattern 只是 harness 侧描述），
所以"slot4/slot5/slot7"这类说法必须以 vectors 为准，否则 §5.5.7/§5.5.8 定位到的位次会指错槽。
口径：样本号 i = 帧号*每帧PDSCH槽数 + 帧内第 j 根；本脚本把 j 翻成**帧内真实槽号**。
"""
import argparse, sys
try:
    import yaml
except ImportError:
    sys.exit("缺 pyyaml：pip install pyyaml 或换到有它的机器上跑")

ap = argparse.ArgumentParser(description="vectors-K.yaml 的槽位图 + PDSCH 样本号→槽号映射")
ap.add_argument("vectors", nargs="?", default="vectors-39.yaml")
ap.add_argument("--slots-per-frame", type=int, default=10)
a = ap.parse_args()

d = yaml.safe_load(open(a.vectors))
sl = d.get("slots")
if not isinstance(sl, list):
    sys.exit(f"{a.vectors} 里没有 slots 列表（读到的是 {type(sl).__name__}）")
print(f"{a.vectors}: slots 条目数 = {len(sl)}（= 整次跑的槽数；帧数 = {len(sl)}//{a.slots_per_frame} = {len(sl)//a.slots_per_frame}）")

pat = []
for e in sl:
    keys = []
    if isinstance(e, dict):
        for ch, v in e.items():
            keys.append(f"{ch}x{len(v) if isinstance(v, list) else 1}")
    pat.append("|".join(keys) if keys else "空")
for f in range(len(sl)//a.slots_per_frame):
    print(f" 帧{f}: " + "  ".join(f"[{s % a.slots_per_frame}]{pat[s]}" for s in range(f*a.slots_per_frame, (f+1)*a.slots_per_frame)))

pd = [i for i, e in enumerate(sl) if isinstance(e, dict) and "PDSCH" in e]
nf = len(sl)//a.slots_per_frame
print(f"\nPDSCH 槽全局序号({len(pd)} 个): {pd}")
for f in range(nf):
    lst = [i % a.slots_per_frame for i in pd if i//a.slots_per_frame == f]
    print(f" 帧{f}: 样本 j0..j{len(lst)-1} -> 帧内槽号 {lst}")
print("\n每个 PDSCH 槽的 TV 文件（同一枚 ⇒ 位次之间的差异只能来自排程/争用，不是 workload）：")
for i in pd:
    files = sl[i]["PDSCH"]
    uniq = sorted(set(files)) if isinstance(files, list) else [files]
    print(f"  槽{i:3d}（帧{i//a.slots_per_frame} 槽{i%a.slots_per_frame}）条目 {len(files) if isinstance(files,list) else 1}  文件 {len(uniq)} 枚: {', '.join(x.split('/')[-1] for x in uniq)}")
