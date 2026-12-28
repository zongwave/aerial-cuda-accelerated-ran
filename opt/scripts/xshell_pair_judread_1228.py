#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""xshell_pair_judread_1228.py —— 同窗配对跨壳的判读执行器（正本判据 = opt/notes/xshell_pair_prereg_1228.md §2）

写在**任何一轮出数之前**（12-28）。判据的每一个阈值、每一条话术都抄自那份预登记，本脚本不新增判断：
  * 配对差 Δ_i = own_i − repo_i（正 = 自研壳读得慢）；
  * Q2 主判据只看两件：PDSCH 的 max、PUSCH1 的 med；阈值 ±2.0µs，两对必须同号才许写「方向确认」；
  * Q3 其余六件只入档，逐件印 Δ 与符号，不作判据；
  * Q4 不翻案：本脚本**不**与历史自研池比（那是 cross_shell_check.py 的活），只算同窗配对差。
fail-closed：四发缺任一发 / 任一发缺 summary.txt / 任一发缺四通道 / 凑不满两对 ⇒ 直接 rc=2，
绝不"有几发算几发"（12-27 那次把位级轮数进容量池的分母事故就是这个形状，见 lessons ㊷）。

判读表出数后一字不改；要改判据只能改预登记并**另起一棒**。
"""
import argparse
import os
import re
import statistics
import sys

CHANNELS = ("PDSCH", "PUSCH1", "PUSCH2", "PRACH")
# Q2 主判据的两件（通道, 统计量）；其余六件走 Q3
PRIMARY = (("PDSCH", "max"), ("PUSCH1", "med"))
THRESH = 2.0          # µs，预登记 Q2 写死
ROUNDS_PER_PAIR = 2   # own + repo
ROLES = ("own", "repo")

RE_CH = {ch: re.compile(rf"{ch} n=(\d+) med ([\d.]+)/max ([\d.]+)") for ch in CHANNELS}


def die(msg: str, rc: int = 2) -> "None":
    print(f"DIE: {msg}")
    raise SystemExit(rc)


def parse_round(tag_dir: str) -> dict:
    """从一发档案的 summary.txt 首行取四通道的 med/max 与最差余量。缺任何一件 ⇒ rc=2。"""
    p = os.path.join(tag_dir, "summary.txt")
    if not os.path.isfile(p):
        die(f"{os.path.basename(tag_dir)} 缺 summary.txt")
    with open(p, encoding="utf-8", errors="ignore") as f:
        text = f.read()
    head = text.splitlines()[0] if text else ""
    out = {"dir": os.path.basename(tag_dir), "med": {}, "max": {}, "n": {}}
    for ch in CHANNELS:
        m = RE_CH[ch].search(text)
        if not m:
            die(f"{out['dir']} 读不到 {ch} 的 med/max（判据不许按缺的数据降级）")
        out["n"][ch] = int(m.group(1))
        out["med"][ch] = float(m.group(2))
        out["max"][ch] = float(m.group(3))
    mm = re.search(r"最差余量 \+([\d.]+)", text)
    if not mm:
        die(f"{out['dir']} 读不到最差余量")
    out["margin"] = float(mm.group(1))
    out["verdict_pass"] = bool(re.search(rf"{out['dir']}\s+PASS|最差余量.*PASS", text))
    return out


def collect(root: str, arm: str, k: int, pairs: int) -> list:
    """按标签取 2*pairs 发；缺任一发 ⇒ rc=2。返回 [(pair_no, role, round_dict)]。"""
    rows = []
    for i in range(1, pairs + 1):
        for role in ROLES:
            tag = f"xpair_{arm}_k{k}_{role}{i}"
            # 仓库壳那两发的目录带 cap_repoN 的 `_r1` 后缀（它按 ${TAG}_r<i> 落盘，
            # 见 xshell_pair_1228.sh 的 [DRY] 提示）⇒ 两种目录名都认，但**只认这两个**，不猜第三个。
            cand = [os.path.join(root, tag), os.path.join(root, tag + "_r1")]
            d = next((c for c in cand if os.path.isdir(c)), None)
            if d is None:
                die(f"缺第 {i} 对的 {role} 发档案：{tag}（也没找到 {tag}_r1）")
            rows.append((i, role, parse_round(d)))
    return rows


def deltas(rows: list, pairs: int) -> dict:
    """{(channel, stat): [Δ_1, Δ_2, …]}，Δ = own − repo。"""
    by = {}
    for i, role, r in rows:
        by.setdefault(i, {})[role] = r
    out = {}
    for i in sorted(by):
        if not all(role in by[i] for role in ROLES):
            die(f"第 {i} 对不齐（own/repo 缺一个）")
        for ch in CHANNELS:
            for stat in ("med", "max"):
                out.setdefault((ch, stat), []).append(
                    by[i]["own"][stat][ch] - by[i]["repo"][stat][ch])
    return out


def verdict(ch: str, stat: str, ds: list) -> str:
    """预登记 Q2 的三选一 + 同号要求。"""
    mean = statistics.fmean(ds)
    same_sign = all(d > 0 for d in ds) or all(d < 0 for d in ds)
    tail = "（两对同号）" if same_sign else "（两对异号 ⇒ 方向不作数）"
    if abs(mean) <= THRESH:
        return (f"{ch}.{stat}: mean Δ {mean:+.1f}µs |Δ|≤{THRESH:.1f} "
                f"⇒ 该通道壳差在 2µs 内，可当同一把尺 {tail}")
    # 方向（预登记 Q2 改正后的口径）：Δ = own − repo，正 = own 耗时更大 = own 更慢 = 仓库壳更快
    if mean >= THRESH:
        faster = "仓库壳"
    elif mean <= -THRESH:
        faster = "自研壳"
    else:
        faster = None
    if faster is None:
        return (f"{ch}.{stat}: mean Δ {mean:+.1f}µs |Δ|≤{THRESH:.1f} "
                f"⇒ 该通道壳差在 2µs 内，可当同一把尺 {tail}")
    if not same_sign:
        return (f"{ch}.{stat}: mean Δ {mean:+.1f}µs 但两对异号 "
                f"⇒ 本轮分不出方向（更不许写方向确认）")
    return (f"{ch}.{stat}: mean Δ {mean:+.1f}µs ⇒ {faster}在这一通道读得更快，"
            f"量级 {abs(mean):.1f}µs，与窗无关 {tail}")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True, help="装着四发档案的目录")
    ap.add_argument("--arm", required=True, help="C69 或 F13（只影响标签）")
    ap.add_argument("--k", type=int, required=True)
    ap.add_argument("--pairs", type=int, default=2)
    args = ap.parse_args()
    if args.arm not in ("C69", "F13"):
        die("--arm 只能是 C69 或 F13")
    if args.pairs < 2:
        die("--pairs 至少 2（预登记 Q2 的两对；单对不许出判据）")
    if not os.path.isdir(args.root):
        die(f"--root 不存在：{args.root}")

    rows = collect(args.root, args.arm, args.k, args.pairs)
    ds = deltas(rows, args.pairs)

    print(f"# 同窗配对跨壳判读  arm={args.arm} K={args.k} 对数={args.pairs}")
    print(f"# Δ = own − repo（正 = 自研壳读得慢）；阈值 ±{THRESH:.1f}µs；正本 = xshell_pair_prereg_1228.md §2")
    for i, role, r in rows:
        print(f"  {r['dir']:28s} 最差余量 +{r['margin']:.1f}µs  "
              f"PDSCH {r['med']['PDSCH']:.1f}/{r['max']['PDSCH']:.1f}  "
              f"PUSCH1 {r['med']['PUSCH1']:.1f}/{r['max']['PUSCH1']:.1f}  "
              f"PUSCH2 {r['med']['PUSCH2']:.1f}/{r['max']['PUSCH2']:.1f}  "
              f"PRACH {r['med']['PRACH']:.1f}/{r['max']['PRACH']:.1f}")

    print("\n[Q2 主判据 —— 只有这两件是判据]")
    for ch, stat in PRIMARY:
        print("  " + verdict(ch, stat, ds[(ch, stat)]))

    print("\n[Q3 其余六件 —— 只入档，不作判据]")
    for ch in CHANNELS:
        for stat in ("med", "max"):
            if (ch, stat) in PRIMARY:
                continue
            v = ds[(ch, stat)]
            signs = "/".join("+" if d > 0 else ("-" if d < 0 else "0") for d in v)
            print(f"  {ch}.{stat:3s}: Δ = {' / '.join(f'{d:+.1f}' for d in v)} µs  符号 {signs}  "
                  f"mean {statistics.fmean(v):+.1f}µs")

    print("\n[Q4 口径提示] 本表只回答「壳与窗分开之后差多少」，"
          "不回答「与历史自研池比是否出带」——后者是 cross_shell_check.py（缺省口径 + --strict-loo）的活，"
          "两件都印、不许互相替换，也不许拿本表改写 §5.5.62 的在册结论。")
    print("[Q6 结论上限] 最多写「壳差在同窗配对下是 X µs（n=" + str(args.pairs) + " 对）」；"
          "不得据此说任何 K 跨壳已复现或可交付。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
