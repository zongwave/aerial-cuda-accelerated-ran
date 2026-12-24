#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""dl_p3_census_1224.py —— 下行/上行链的**每槽成本 × 指令密度**普查（P3：找"下一颗该动的核"）。

与归因门的分工（别混）：
  * `ncu_gate_1224.py` 是**判据**：一臂一核、同 grid、过/不过，判死用。
  * 本脚本是**普查**：不判任何人生死，只回答"板时下一份该花在哪个核上"。所以它**没有门槛**，
    只有排序和分类；任何"收益"都要回到归因门 + 板上容量轮去结。

两份档案，各答一半（这是刻意的，别再拿单边下结论）：
  A) nsys 的 per-kernel 汇总（sqlite3 聚合，见下面的取数 SQL）⇒ **谁贵**（每槽 µs、每帧 µs、枚数）。
     ⚠ nsys 里混着**工装核**（`delay_kernel_us` / `delay_ns_wait_until` / `get_sm_id_kernel` /
       ref_check 的 `convert_kernel`），它们的 µs 是**节拍与对拍**，不是负载 ⇒ 默认剔除并单列。
  B) ncu 的 per-launch metric ⇒ **贵在哪**（指令数、发射口占用、LSU 占用、占用率、寄存器、溢出）。
     取数口径沿用 `ncu_gate_1224.py`：三行表头（**第 2 行是单位行**，绝不许当数据）、
     NA 永不放行、偶数枚 launch 取真中位、`Grid Size` 必须一起打印（**grid.y = 小区数**，
     不同 grid 的绝对量**不可比**，只能在同一 grid 内谈构成）。

分类口径（写死，避免"看着像带宽受限"）：
  ISSUE  sm__inst_executed.sum.pct ≥ 60  ⇒ 发射口接近打满 ⇒ **减串行指令按接近 1:1 兑现**
  LSU    pipe_lsu ≥ 85                  ⇒ LSU 打满 ⇒ 减指令不兑现，要减**访存指令条数**
  LATENT 两者都低                        ⇒ 延迟/依赖受限 ⇒ 减指令**不**兑现，先动占用/预取/依赖
  （LATENT 这一档就是 §5.5.13 的老教训：省了模乘却没省时间。）

取数 SQL（板上 0 GPU，直接跑）：
  sqlite3 -csv runs31/<prof轮>/prof.sqlite "SELECT s.value,COUNT(*),SUM(k.end-k.start),MIN(k.end-k.start),
    AVG(k.end-k.start),MAX(k.end-k.start) FROM CUPTI_ACTIVITY_KIND_KERNEL k
    JOIN StringIds s ON k.demangledName=s.id GROUP BY s.value ORDER BY 3 DESC;"
"""
import argparse
import csv
import io
import os
import re
import statistics as st
import sys

# ---- 工装核（节拍 / 对拍 / 诊断）：不是负载，单列不参与排序 ----
HARNESS = (re.compile(r"delay_kernel_us"), re.compile(r"delay_ns_wait_until"),
           re.compile(r"get_sm_id_kernel"), re.compile(r"convert_kernel"))
# ---- 链归属（本配置：slot2..8 = 7 根 DL，slot0 = PUSCH+PRACH，slot1 = PUSCH）----
CHAIN = [
    (re.compile(r"Pdsch|dl_rm|rate_matching|crcDownlink|ldpc_encode|fused_dmrs|prepare_crc|"
                r"pdschDmrs|dlfbfw|ssb", re.I), "DL"),
    (re.compile(r"pusch|Pusch|ldpc2|eqMmse|ch_est|chEst|noiseIntf|rsrp|rssi|SoftDemap|de_rate", re.I), "UL"),
    (re.compile(r"prach", re.I), "PRACH"),
]
# ncu 里要打印的 metric（缺一个就打印 NA，绝不静默补 0）
METRICS = [
    ("inst_executed", "inst"),
    ("gpu__time_duration.sum", "us"),
    ("sm__inst_executed.sum.pct_of_peak_sustained_elapsed", "issue%"),
    ("sm__inst_executed_pipe_lsu.avg.pct_of_peak_sustained_elapsed", "lsu%"),
    ("sm__pipe_fma_cycles_active.avg.pct_of_peak_sustained_elapsed", "fma%"),
    ("sm__inst_executed_pipe_xu.sum.pct_of_peak_sustained_elapsed", "xu%"),
    ("dram__throughput.avg.pct_of_peak_sustained_elapsed", "dram%"),
    ("launch__registers_per_thread", "regs"),
    ("launch__occupancy_limit_registers", "occ_lim_reg"),
    ("sm__warps_active.avg.pct_of_peak_sustained_active", "warps%"),
    ("derived__local_spilling_requests", "spill"),
]
NA = ("", "NA", "N/A", "n/a", None)


def chain_of(name):
    for rx, c in CHAIN:
        if rx.search(name):
            return c
    return "?"


def is_harness(name):
    return any(rx.search(name) for rx in HARNESS)


def short(name, w=46):
    n = re.sub(r"\s*\(.*$", "", name)
    n = re.sub(r"\s*<.*$", "", n)
    return (n[:w - 1] + "…") if len(n) > w else n


def read_ncu_launches(path, kernel=None):
    """ncu csv：第 1 行 metric 名、第 2 行**单位**、第 3 行起数据。返回 [dict]，NA 保留原样。"""
    raw = open(path, encoding="utf-8", errors="replace").read()
    rows = list(csv.reader(io.StringIO(raw)))
    if len(rows) < 3 or "Kernel Name" not in rows[0]:
        raise SystemExit("%s 不是 ncu raw csv（或只有错误行）⇒ 拒绝分析，不猜" % path)
    hdr, units, data = rows[0], rows[1], rows[2:]
    data = [r for r in data if len(r) >= len(hdr) - 2]
    if not data:
        raise SystemExit("%s 没有数据行 ⇒ 拒绝分析" % path)
    # 单位行的自检：数据行里若整行都是单位符号，说明 csv 只有两行表头，绝不能当样本
    bad = [r for r in data if sum(1 for c in r if c.strip() in NA) > len(hdr) * 0.8]
    if len(bad) == len(data):
        raise SystemExit("%s 的数据行全是空/NA ⇒ 这份档案没采到数（NA 永不放行）" % path)
    recs = [dict(zip(hdr, r)) for r in data]
    if kernel:
        recs = [r for r in recs if kernel in r.get("Kernel Name", "")]
    return recs


def med(recs, metric):
    vals = []
    for r in recs:
        v = r.get(metric, "")
        if v in NA:
            continue
        try:
            vals.append(float(v.replace(",", "")))
        except ValueError:
            pass
    if not vals:
        return None, 0
    # 偶数枚取真中位（两枚 202.304/202.688 不能被"取第一个"糊过去）
    return st.median(vals), len(vals)


def classify(m):
    iss, lsu = m.get("issue%"), m.get("lsu%")
    if lsu is not None and lsu >= 85:
        return "LSU"
    if iss is not None and iss >= 60:
        return "ISSUE"
    if iss is None and lsu is None:
        return "?"
    return "LATENT"


def main():
    ap = argparse.ArgumentParser(description="下行/上行链 每槽成本 × 指令密度 普查（无门槛，只排序）")
    ap.add_argument("--ksum", action="append", default=[], metavar="LABEL=CSV",
                    help="nsys per-kernel 汇总（列序 = name,count,total_ns,min_ns,avg_ns,max_ns）")
    ap.add_argument("--ncu", action="append", default=[], metavar="LABEL=CSV[:核名子串]",
                    help="ncu sol_raw.csv；给核名子串时只统计该核")
    ap.add_argument("--frames", type=int, default=4, help="档案里的帧数（本轮 nsys = 4 帧）")
    ap.add_argument("--exclude", default="", help="逗号分隔的核名子串，整行剔除（默认剔工装核）")
    ap.add_argument("--top", type=int, default=18)
    a = ap.parse_args()
    if not a.ksum:
        raise SystemExit("至少要一份 --ksum（没有'谁贵'就没有排序）")
    ex = [x for x in a.exclude.split(",") if x.strip()]
    frames = a.frames

    print("=" * 108)
    print("A) 每槽/每帧成本（nsys；工装核单列）")
    for spec in a.ksum:
        label, path = spec.split("=", 1)
        rows = list(csv.reader(open(path, encoding="utf-8", errors="replace")))
        keep, harness = [], []
        for r in rows:
            if len(r) < 6:
                continue
            name, n, tot, mn, avg, mx = r[0], int(r[1]), float(r[2]), float(r[3]), float(r[4]), float(r[5])
            if any(x in name for x in ex):
                continue
            row = (name, n, tot / 1e3, mn / 1e3, avg / 1e3, mx / 1e3)
            (harness if is_harness(name) else keep).append(row)
        keep.sort(key=lambda x: -x[2])
        tot_all = sum(x[2] for x in keep)
        print("\n--- %s  负载核 %d 种，合计 %.1f ms；工装/对拍核 %d 种，合计 %.1f ms（不参与排序）"
              % (label, len(keep), tot_all / 1e3, len(harness), sum(x[2] for x in harness) / 1e3))
        print("%-4s %-46s %5s %6s %9s %9s %9s   %s" %
              ("链", "核", "枚数", "枚/帧", "均µs/枚", "maxµs", "µs/帧", "占总"))
        for name, n, tot, mn, avg, mx in keep[:a.top]:
            print("%-4s %-46s %5d %6.1f %9.1f %9.1f %9.1f   %4.1f%%" %
                  (chain_of(name), short(name), n, n / float(frames), avg, mx, tot / frames,
                   100.0 * tot / tot_all))
        for name, n, tot, mn, avg, mx in harness:
            print("  (工装) %-42s n=%-4d 合计 %9.1f µs  均 %9.1f µs" % (short(name), n, tot, avg))

    print("\n" + "=" * 108)
    print("B) 贵在哪（ncu per-launch；grid.y=小区数 ⇒ 只在同 grid 内谈构成）")
    print("%-26s %-30s %-12s %10s %8s %7s %6s %6s %5s %6s %5s %6s  %s" %
          ("档案", "核", "grid", "inst", "µs", "Minst/µs", "issue%", "lsu%", "regs", "occ_lim", "warps%", "spill", "分类"))
    for spec in a.ncu:
        label, rest = spec.split("=", 1)
        path, _, kern = rest.partition(":")
        recs = read_ncu_launches(path, kern or None)
        names = sorted(set(r.get("Kernel Name", "") for r in recs))
        for nm in names:
            sub = [r for r in recs if r.get("Kernel Name") == nm]
            grid = sub[0].get("Grid Size", "?").replace(" ", "")
            m, cnt = {}, {}
            for metric, tag in METRICS:
                v, c = med(sub, metric)
                m[tag], cnt[tag] = v, c
            inst, dur = m.get("inst"), m.get("us")
            per_us = (inst / 1e6 / dur) if (inst and dur) else None
            def f(x, d=1):
                return "NA" if x is None else ("%.*f" % (d, x))
            print("%-26s %-30s %-12s %10s %8s %7s %6s %6s %5s %6s %6s %5s  %s (n=%d)" %
                  (label, short(nm, 30), grid, f(inst / 1e6, 2) if inst else "NA", f(dur, 1),
                   f(per_us, 2), f(m.get("issue%")), f(m.get("lsu%")), f(m.get("regs"), 0),
                   f(m.get("occ_lim_reg"), 0), f(m.get("warps%")), f(m.get("spill"), 0),
                   classify(m), cnt.get("inst", 0)))
    print("\n注：Minst/µs 只是**形状**指标（同一颗核内比较有意义）；跨核/跨 grid 比大小 = §5.5.16 的老错账。")
    print("    分类是**排序提示**，不是判据：ISSUE 才值得动指令，LATENT 要先动占用/依赖，LSU 要动访存条数。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
