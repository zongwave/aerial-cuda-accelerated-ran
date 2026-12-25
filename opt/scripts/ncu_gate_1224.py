#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ncu_gate_1224.py —— ncu **归因门**硬判器（候选 kernel 改动 vs 基线，同一枚核）。

为什么要有这个文件（12-24，两条都是真实事故，不是假想敌）：
  ① `f1gate_1223.sh` 读 `sol_raw.csv` 用的是"第一行当表头 + 第二行当数据"的普通 csv.DictReader 读法。
     但 ncu 导出的 csv 是**三行表头**：第 1 行 = metric 名，第 2 行 = **单位**，第 3 行起才是数据。
     于是它把"inst_executed=NA"当作可以放行的信息打印完就走 ⇒ 归因门形同虚设。
  ② `f13chain_1224.sh` 的 S1 只在 `ncu` 的 shell rc≠0 时置 `F1NCU_OK=0`，
     **从来没有把 `inst_executed`/`pipe_lsu` 两个数和判据比过一次** ⇒ 门永远为真，下游 S5/S6 照跑（脏对照）。
  ③ 判据本身写死成绝对数 `inst_executed ≤ 5.6e7`，而基线是 **grid=(152,39,1)**、
     复采臂默认 `VECTORS_K=50` ⇒ **grid.y 不同 = 小区数不同 = 干的活不同**，两数不可比。
     本脚本把"口径必须一致"写成硬门：**grid 不同直接判 rc=4（不可比），绝不用一个换算完的数冒充判定**；
     确需换算时用 `--per-cell`，它会把"这是换算后的口径"打进输出并在 verdict 行里标 `PERCELL`。

退出码语义（12-24 定稿：**"没料"与"用错"必须分开**）：
  0=PASS  1=门槛不过（这是**候选**的问题）  2=核名/过滤词问题  3=档案里的数读不出来
  4=口径不可比（grid 不同等）  5=样本不足=不可判定  **8=没料**（档案缺失/采集空 ⇒ 重采，
  既不是候选退化也不是门用错）  **9=门自己用错了**（不认识的参数、缺 --base/--cand ⇒ 同步工具）
  为什么补 8：12-24 c4ncu/c6ncu 两棒 ncu 因抢锁 rc=4 没起 ⇒ 目录里没有 sol_raw.csv ⇒ 门回 rc=9，
  下游照旧念成"门脚本用法错 ⇒ 先同步 tools/ncu_gate"，白追了半小时工具同步，真因是**没采到数**。

硬门（任何一条不过 ⇒ 退出码非 0，不解释、不放行）：
  G1 两个档案里都能按 `--kernel`（子串）找到 ≥1 行；且两侧命中的 **kernel 名必须完全一致**      rc=2
  G2 必需 metric（`inst_executed`、`sm__inst_executed_pipe_lsu.sum.pct…`、`gpu__time_duration.sum`、
     `Grid Size`）存在且能转成数 —— **NA/空/单位行当数据 ⇒ 直接 rc=3**（"读不到"永远不是通过）      rc=3
  G3 两侧 `Grid Size` 必须逐维相等；否则 rc=4，除非显式二选一：
     · `--per-cell`（按小区数归一后再比，输出打 PERCELL）；
     · `--cells-axis <x|y|z> --decomp-changed`（**候选本意就是改分块**：声明哪根轴是小区数，
       门硬查该轴两侧相等 ⇒ 干的活相同 ⇒ 绝对指令数与绝对时长都可比，阈值一个不放宽；
       该轴不等照样 rc=4。12-25 加，因为候选 12（每块 SEG 可配）天生改 grid.x，
       旧 G3 把它和“档没对齐”混为一谈，判出 rc=4 让归因门白等一轮）                             rc=4
  G4 `inst_executed ≤ 基线 × --max-inst-ratio`（比值 <1 = 必须更少；相等 1.0 也算不过 `--strict`）  rc=1
  G5 `pipe_lsu < --max-lsu`（**严格小于**）                                                      rc=1
  G6 可选：`--max-dur-ratio`（时长比）、`--max-dur-us`（**绝对**时长上限 µs，只有 G3 已判同 grid
     才允许，否则等于把 §5.5.16 批评过的"绝对数门槛"又请回来）、`--max-regs`、
     `--require-no-spill`（溢出请求=0）、`--min-occ-limit-blocks N`（按寄存器算的每 SM 块数 ≥ N）  rc=1
  G4-例外 `--inst-not-registered`：这一臂**没有预登记**指令数门时用它显式声明"不判 G4"，
     输出行写 `UNREGISTERED` 并进 JSON，**绝不打印 PASS**；默认仍强制判 G4。

为什么加 G6d/G6e（12-24，S3 的真实情况，不是假想敌）：`f13chain_1224.sh` 把 F3（上行软解调提占用）
的四条判据写在注释和日志文本里 —— `regs<=48 / spill=0 / occ_limit_reg=4 / dur<=268.5us` ——
**但脚本从头到尾没拿这四个数比过一次**，与 §5.5.16 抓到的 S1 完全同形状。这里把它们做成机器门。
自检：`--selftest` 造合成档案跑 14 例（含"单位行不许当数据""NA 必须 FAIL""grid 不同必须 FAIL"）⇒ 全过 rc=0。
用法：
  ncu_gate_1224.py --base <csv|目录> --cand <csv|目录> [--kernel fused_dl_rm_and_modulation]
                   [--max-inst-ratio 0.8706] [--max-lsu 85] [--max-dur-ratio 0.95]
                   [--max-dur-us 268.5] [--max-regs N] [--require-no-spill]
                   [--min-occ-limit-blocks N] [--inst-not-registered] [--min-launch N] [--per-cell]
                   [--cells-axis y] [--decomp-changed] [--json]
  G7 可选 `--min-launch N`：任一侧 launch 数 < N ⇒ **rc=5 不可判定**（样本不足以判时长门）。

退出码：0=过 / 1=数值不过 / 2=找不到核或两侧核名不一致 / 3=metric 缺失或非数 / 4=口径(grid)不可比
       / 5=样本（launch 数）不足 ⇒ 不可判定 / 9=用法错
"""
import io
import json
import os
import re
import sys
import csv
import tempfile

M_INST = "inst_executed"
M_LSU = "sm__inst_executed_pipe_lsu.sum.pct_of_peak_sustained_elapsed"
M_DUR = "gpu__time_duration.sum"
M_REGS = "launch__registers_per_thread"
M_SPILL = "derived__local_spilling_requests"
M_GRID = "Grid Size"
M_BLOCK = "Block Size"        # 只用于 G3 留痕（候选改分块时 block 常一起变）
M_KNAME = "Kernel Name"
M_OCC_LIMIT_REG = "launch__occupancy_limit_registers"
K_UL_FAKE = "void eqMmseSoftDemapKernel<float, __half, __half, float, 4, 16383, 0>(Params)"


class GateFail(Exception):
    def __init__(self, rc, msg):
        super().__init__(msg)
        self.rc = rc
        self.msg = msg


def csv_path(p):
    """允许传目录：目录里找 sol_raw.csv（只认这一张，避免拿错文件）。"""
    if os.path.isdir(p):
        q = os.path.join(p, "sol_raw.csv")
        if not os.path.isfile(q):
            raise GateFail(8, "%s 目录里没有 sol_raw.csv ⇒ **没料**（八成是 ncu 采集没起/采空）"
                             "，不是候选判死，也不是门用错（那是 rc=9）" % p)
        return q
    if not os.path.isfile(p):
        raise GateFail(8, "档案不存在：%s ⇒ **没料**，不是候选判死（用法错才是 rc=9）" % p)
    return p


def read_launches(path, kernel):
    """返回 [{metric: 原始字符串}]，只保留"是数据行且 Kernel Name 含 kernel"的记录。

    ncu csv 常见排布是 0=metric 名 / 1=单位 / 2..=数据，但**单位行的有无随 ncu 版本而变**
    （§5.5 里就同时存在带单位行和不带单位行两种导出），所以这里**不靠物理行号**，
    而靠"这行像不像数据"判：单位行/空行的特征 = inst、dur、lsu 三列**同时**都不是数
    （那时它们装的是 us/%/inst 这类单位串）。
    个别列为空的 **NA 行不算单位行**：留给 num(must=True) 报 rc=3，绝不被悄悄跳过。
    """
    with io.open(csv_path(path), encoding="utf-8", errors="replace") as f:
        rows = list(csv.reader(f))
    if len(rows) < 2:
        raise GateFail(3, "%s 不足两行 ⇒ 这不是完整 ncu csv" % path)
    hdr = [h.strip().strip('"') for h in rows[0]]
    if M_KNAME not in hdr:
        raise GateFail(3, "%s 表头里没有 %s 列 ⇒ 不是 kernel 级导出，别拿汇总表当明细" % (path, M_KNAME))

    def is_number(s):
        s = (s or "").strip().strip('"').replace(",", "")
        if s == "":
            return False
        try:
            float(s)
            return True
        except ValueError:
            return False

    out = []
    for i, r in enumerate(rows[1:], start=1):
        if len(r) < len(hdr):
            continue
        rec = dict(zip(hdr, r))
        kn = (rec.get(M_KNAME) or "").strip()
        if kernel not in kn:
            continue
        if not any(is_number(rec.get(k)) for k in (M_INST, M_DUR, M_LSU)):
            continue          # 单位行 / 空行
        rec["_row"] = i
        out.append(rec)
    if not out:
        raise GateFail(2, "%s 里找不到 kernel 名含 %r 的数据行（输入共 %d 行）" % (path, kernel, len(rows) - 1))
    return out


def num(rec, key, must=True):
    v = (rec.get(key) or "").strip().strip('"')
    if v == "":
        if must:
            raise GateFail(3, "metric %s 缺失或为空（NA 不算通过）" % key)
        return None
    try:
        return float(v.replace(",", ""))
    except ValueError:
        raise GateFail(3, "metric %s = %r 不是数（八成是把单位行当成数据了）" % (key, v))


def grid_of(rec):
    g = (rec.get(M_GRID) or "").strip().strip("()")
    parts = [x.strip() for x in g.split(",") if x.strip() != ""]
    if len(parts) != 3:
        raise GateFail(3, "Grid Size = %r 解析不出三维" % (rec.get(M_GRID),))
    try:
        return tuple(int(float(x)) for x in parts)
    except ValueError:
        raise GateFail(3, "Grid Size = %r 含非数" % (rec.get(M_GRID),))


def pick(recs, label, note):
    """多枚 launch 时取**时长中位数**（同一枚核多次 launch 只有 warmup / 重放抖动差异）。

    12-24 修的真问题：原来取 `sorted[len//2]`，**偶数枚时取到的是偏大的那一枚**，
    于是同一对档案可以判出 −9.76% / −10.9% / −11.2% 三个不同的"收益"（实测见 §5.5.17）。
    现在：偶数枚取中间两枚的**平均**（真中位），并把**所有 launch 的时长和离散度**打进输出，
    让"门差比档案自身的抖动还小"这种情形读者一眼能看出来。
    """
    with_dur = [r for r in recs if (r.get(M_DUR) or "").strip()]
    if not with_dur:
        raise GateFail(3, "%s：命中的记录里 %s 全空" % (label, M_DUR))
    vals = sorted(num(r, M_DUR) for r in with_dur)
    n = len(vals)
    med = vals[n // 2] if n % 2 else 0.5 * (vals[n // 2 - 1] + vals[n // 2])
    spread = (vals[-1] - vals[0]) / med * 100.0 if med else 0.0
    note.append("%s: launch=%d 时长=%s ⇒ 中位 %.3fus（档案内离散 %.2f%%）" % (
        label, n, "/".join("%.3f" % v for v in vals), med, spread))
    # 代表行 = 时长最接近中位的那一枚（用于取 regs/spill/occ 等其它 metric）。
    # ⚠ 偶数枚时"两枚一样近"是常态 ⇒ 平手必须**确定性地**取时长较小那枚，
    #    否则判据结果会随 csv 行序变（12-24 自检里真踩到：cand 行序不同判出 264.192 / 269.216 两个数）。
    best = sorted(with_dur, key=lambda r: (abs(num(r, M_DUR) - med), num(r, M_DUR)))[0]
    best["_median_dur"] = med
    return best


def summarize(path, kernel, tag, note=None):
    note = note if note is not None else []
    recs = read_launches(path, kernel)
    names = set((r.get(M_KNAME) or "").strip() for r in recs)
    if len(names) > 1:
        raise GateFail(2, "%s：--kernel=%r 同时命中多枚不同核 %s ⇒ 收窄过滤词，别混着比"
                       % (tag, kernel, sorted(n[:48] for n in names)))
    r = pick(recs, tag, note)
    d = {"tag": tag, "path": path, "kernel": list(names)[0], "n_launch": len(recs),
         "grid": grid_of(r), "block": (r.get(M_BLOCK) or "").strip().strip("()"),
         "inst": num(r, M_INST), "lsu": num(r, M_LSU), "dur": num(r, M_DUR),
         "regs": num(r, M_REGS, must=False), "spill": num(r, M_SPILL, must=False),
         "occ_reg": num(r, M_OCC_LIMIT_REG, must=False),
         "dur_all": sorted(num(x, M_DUR) for x in recs if (x.get(M_DUR) or "").strip())}
    # 时长一律用**中位数**（代表行的原始时长只留作追溯），保证偶数枚时结果与 csv 行序无关
    d["dur"] = r.get("_median_dur", d["dur"])
    return d


def ratio(a, b):
    return a / b if b else float("inf")


def run_gate(args):
    # 口径声明本身也要有门：selftest 与其它脚本可以直接喂 dict，绕过 parse_args 的校验
    if args.get("decomp_changed") and not args.get("cells_axis"):
        raise GateFail(9, "--decomp-changed 必须同时给 --cells-axis <x|y|z>（不声明就无法验证“干的活相同”）")
    if args.get("decomp_changed") and args.get("per_cell"):
        raise GateFail(9, "--decomp-changed 与 --per-cell 互斥：同一轮只能用一种口径")
    if args.get("cells_axis") and args["cells_axis"] not in ("x", "y", "z"):
        raise GateFail(9, "cells_axis=%r 不是 x|y|z" % (args["cells_axis"],))
    launch_note = []
    base = summarize(args["base"], args["kernel"], "base", launch_note)
    cand = summarize(args["cand"], args["kernel"], "cand", launch_note)
    lines, fails = [], []

    if base["kernel"] != cand["kernel"]:
        raise GateFail(2, "两侧命中的核名不一致：base=%r cand=%r ⇒ 不是同一枚核，比较无意义"
                       % (base["kernel"][:48], cand["kernel"][:48]))

    pc = bool(args.get("per_cell"))
    lines.append("核名        : %s" % cand["kernel"][:72])
    lines.append("base        : %s  launch=%d grid=%s" % (base["path"], base["n_launch"], base["grid"]))
    lines.append("cand        : %s  launch=%d grid=%s" % (cand["path"], cand["n_launch"], cand["grid"]))
    for l in launch_note:
        lines.append("              " + l)
    if args.get("min_launch") is not None:
        short = ["%s=%d" % (t, d["n_launch"]) for t, d in (("base", base), ("cand", cand))
                 if d["n_launch"] < args["min_launch"]]
        if short:
            raise GateFail(5, "launch 数不足（要求 ≥%d：%s）⇒ 时长门在此样本量下**不可判定**，"
                              "先补采再谈判据（§5.5.17：n=2 时同一对档案能判出三个收益）"
                           % (args["min_launch"], ", ".join(short)))

    # ---- G3 口径一致 ----
    # “grid 不同”有两种**完全不同**的成因，旧版一律 rc=4 会把合法比较一起堵死：
    #   (a) 档没对齐（小区数不同 ⇒ 干的活不同）⇒ 绝对数确实不可比；
    #   (b) 候选本意就是改分块（每块多干几枚 TB ⇒ grid.x/Block Size 变，小区数不变）⇒ 干的活相同，
    #       绝对指令数与绝对时长**仍然可比**，这正是候选 12 这类“每块 SEG 可配”改动的正常形状。
    # 区分它们不能靠猜：必须由调用方显式声明小区数在哪根轴（--cells-axis）并声明 (b)（--decomp-changed），
    # 门再硬查该轴两侧相等；不等照样 rc=4。
    axname = args.get("cells_axis") or "y"
    ax = {"x": 0, "y": 1, "z": 2}[axname]
    dc = bool(args.get("decomp_changed"))
    b_cells, c_cells = base["grid"][ax], cand["grid"][ax]
    if base["grid"] == cand["grid"]:
        lines.append("G3 口径      : PASS 同 grid %s" % (base["grid"],))
    elif dc and b_cells == c_cells and b_cells > 0:
        lines.append("G3 口径      : PASS 声明改分块：小区数(轴 %s)两侧同为 %d，grid %s→%s、block %s→%s"
                     " ⇒ 干的活相同，绝对指令数/绝对时长仍可比（阈值未放宽）" % (
                         axname.upper(), b_cells, base["grid"], cand["grid"],
                         base.get("block") or "?", cand.get("block") or "?"))
    else:
        msg = ("grid 不同：base=%s cand=%s（按 %s 轴数小区数 = %s vs %s）⇒ 小区数不同则干的活不同，绝对指令数"
               "**不可比**（口径门，先补齐同档再谈判据）；若候选本就是改分块而小区数相同，"
               "用 --cells-axis <轴> --decomp-changed 显式声明" % (base["grid"], cand["grid"], axname.upper(), b_cells, c_cells))
        if not pc:
            raise GateFail(4, msg)
        lines.append("G3 口径      : WARN(显式 --per-cell 放行) " + msg)
    base_cells = b_cells or 1
    cand_cells = c_cells or 1
    bi = base["inst"] / (base_cells if pc else 1)
    ci = cand["inst"] / (cand_cells if pc else 1)

    # ---- G4 指令数 ----
    r_inst = ratio(ci, bi)
    if args.get("inst_not_registered"):
        lines.append("G4 指令数    : UNREGISTERED(本臂未预登记此门 ⇒ 不判) base=%.0f cand=%.0f 比=%.4f%s"
                     " ⇒ 要判请给 --max-inst-ratio" % (bi, ci, r_inst,
                     "  [PERCELL 每小区归一]" if pc else ""))
    else:
        ok4 = r_inst <= args["max_inst_ratio"] + 1e-12
        if args.get("strict") and abs(r_inst - args["max_inst_ratio"]) < 1e-12:
            ok4 = False
        lines.append("G4 指令数    : %s  base=%.0f cand=%.0f 比=%.4f（门 ≤%.4f）%s" % (
            "PASS" if ok4 else "FAIL", bi, ci, r_inst, args["max_inst_ratio"],
            "  [PERCELL 每小区归一]" if pc else ""))
        if not ok4:
            fails.append("G4 指令数比 %.4f > %.4f" % (r_inst, args["max_inst_ratio"]))

    # ---- G5 LSU 反噬 ----
    ok5 = cand["lsu"] < args["max_lsu"]
    lines.append("G5 LSU 反噬  : %s  base=%.2f%% cand=%.2f%%（门 <%g%%）" % (
        "PASS" if ok5 else "FAIL", base["lsu"], cand["lsu"], args["max_lsu"]))
    if not ok5:
        fails.append("G5 pipe_lsu %.2f%% ≥ %g%%" % (cand["lsu"], args["max_lsu"]))

    # ---- G6 可选 ----
    if args.get("max_dur_ratio") is not None:
        r_dur = ratio(cand["dur"] / (cand_cells if pc else 1), base["dur"] / (base_cells if pc else 1))
        ok = r_dur <= args["max_dur_ratio"]
        lines.append("G6a 时长     : %s  base=%.3f cand=%.3f 比=%.4f（门 ≤%.4f）" % (
            "PASS" if ok else "FAIL", base["dur"], cand["dur"], r_dur, args["max_dur_ratio"]))
        if not ok:
            fails.append("G6a 时长比 %.4f > %.4f" % (r_dur, args["max_dur_ratio"]))
    if args.get("max_dur_us") is not None:
        if base["grid"] != cand["grid"] and not (dc and b_cells == c_cells and b_cells > 0):
            raise GateFail(4, "--max-dur-us 是绝对数门槛但两侧口径不可比（base=%s cand=%s，小区数轴 %s = %s vs %s）"
                              "⇒ 干的活不同，绝对数无意义（补齐同档；或声明 --cells-axis/--decomp-changed；"
                              "或改用 --max-dur-ratio）" % (base["grid"], cand["grid"], axname.upper(), b_cells, c_cells))
        ok = cand["dur"] <= args["max_dur_us"] + 1e-9
        lines.append("G6d 时长上限 : %s  base=%.3fus cand=%.3fus（门 ≤%.1fus）" % (
            "PASS" if ok else "FAIL", base["dur"], cand["dur"], args["max_dur_us"]))
        if not ok:
            fails.append("G6d 时长 %.3fus > %.1fus" % (cand["dur"], args["max_dur_us"]))
    if args.get("min_occ_limit_blocks") is not None:
        for tag, d in (("cand", cand), ("base", base)):
            if d["occ_reg"] is None:
                raise GateFail(3, "要查占用率但 %s 没有 %s（没有 base 就无从知道有没有提上去）" % (tag, M_OCC_LIMIT_REG))
        ok = cand["occ_reg"] >= args["min_occ_limit_blocks"]
        lines.append("G6e 占用块数 : %s  base=%.0f 块/SM cand=%.0f 块/SM（门 ≥%d）" % (
            "PASS" if ok else "FAIL", base["occ_reg"], cand["occ_reg"], args["min_occ_limit_blocks"]))
        if not ok:
            fails.append("G6e occ_limit_registers %.0f < %d" % (cand["occ_reg"], args["min_occ_limit_blocks"]))
    if args.get("max_regs") is not None:
        if cand["regs"] is None:
            raise GateFail(3, "要查 regs 但 cand 没有 %s" % M_REGS)
        ok = cand["regs"] <= args["max_regs"]
        lines.append("G6b 寄存器   : %s  base=%s cand=%s（门 ≤%d）" % (
            "PASS" if ok else "FAIL", base["regs"], cand["regs"], args["max_regs"]))
        if not ok:
            fails.append("G6b regs %g > %d" % (cand["regs"], args["max_regs"]))
    if args.get("require_no_spill"):
        for tag, d in (("base", base), ("cand", cand)):
            if d["spill"] is None:
                raise GateFail(3, "要查 spill 但 %s 没有 %s" % (tag, M_SPILL))
        ok = cand["spill"] == 0
        lines.append("G6c 寄存器溢出: %s  cand=%.0f（门 =0）" % ("PASS" if ok else "FAIL", cand["spill"]))
        if not ok:
            fails.append("G6c 局部溢出请求 %.0f ≠ 0" % cand["spill"])

    verdict = "PASS" if not fails else "FAIL"
    lines.append("VERDICT      : %s%s%s%s" % (verdict, " [PERCELL]" if pc else "",
                                            " [DECOMP 轴%s=%d]" % (axname.upper(), b_cells)
                                            if (dc and base["grid"] != cand["grid"]) else "",
                                            "" if not fails else " ⇒ " + "；".join(fails)))
    return (0 if not fails else 1), lines, {"base": base, "cand": cand,
            "inst_ratio": r_inst, "lsu_cand": cand["lsu"], "per_cell": pc, "verdict": verdict,
            "inst_gate": "unregistered" if args.get("inst_not_registered") else "judged",
            "cells_axis": axname, "decomp_changed": dc, "cells": [b_cells, c_cells],
            "grid": [base["grid"], cand["grid"]], "block": [base.get("block"), cand.get("block")],
            "fails": fails}


# ------------------------------------------------------------------ selftest
def write_fake(path, kernel, grid, inst, lsu, dur, regs=56, spill=0, drop=None, units_row=True):
    hdr = [M_KNAME, M_GRID, M_INST, M_LSU, M_DUR, M_REGS, M_SPILL, "Stream"]
    unit = ["", "", "inst", "%", "us", "thread/byte/block", "request", ""]
    def row(vals):
        return ['"%s"' % x for x in vals]
    body = [row([kernel, "(%d, %d, 1)" % grid, "%.6f" % inst, "%.6f" % lsu, "%.6f" % dur,
                 str(regs), str(spill), "78"]),
            row(["void crcDownlinkPdschCodeBlocksKernel", "(%d, %d, 1)" % grid, "99999999", "99", "999", "99", "9", "79"])]
    out = [",".join(hdr)]
    if units_row:
        out.append(",".join(row(unit)))
    out += [",".join(r) for r in body]
    with io.open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")


def selftest():
    tmp = tempfile.mkdtemp(prefix="ncu_gate_st_")
    def fp(name):
        return os.path.join(tmp, name)
    K = "void fused_dl_rm_and_modulation<0>(dlRateMatchingDescr *)"
    cases = []

    def case(name, expect_rc, args):
        cases.append((name, expect_rc, args))

    b = fp("b_eq.csv"); c = fp("c_eq.csv")
    write_fake(b, K, (152, 39), 64330656, 54.44, 202.3)
    write_fake(c, K, (152, 39), 64330656, 54.44, 202.3)
    case("01 同档同数 + ratio=1.0 ⇒ PASS", 0, dict(base=b, cand=c, kernel="fused_dl_rm_and_modulation",
                                                   max_inst_ratio=1.0, max_lsu=85))
    c2 = fp("c_better.csv"); write_fake(c2, K, (152, 39), 55e6, 60.0, 190.0)
    case("02 指令更少 ⇒ PASS", 0, dict(base=b, cand=c2, kernel="fused_dl_rm_and_modulation",
                                       max_inst_ratio=0.8706, max_lsu=85))
    c3 = fp("c_worse.csv"); write_fake(c3, K, (152, 39), 70e6, 60.0, 210.0)
    case("03 指令更多 ⇒ FAIL", 1, dict(base=b, cand=c3, kernel="fused_dl_rm_and_modulation",
                                       max_inst_ratio=0.8706, max_lsu=85))
    c4 = fp("c_lsu.csv"); write_fake(c4, K, (152, 39), 55e6, 85.0, 190.0)
    case("04 LSU 恰等于门 ⇒ FAIL（严格小于）", 1, dict(base=b, cand=c4, kernel="fused_dl_rm",
                                                      max_inst_ratio=0.9, max_lsu=85))
    c5 = fp("c_spill.csv"); write_fake(c5, K, (152, 39), 55e6, 60.0, 190.0, spill=37)
    case("05 要求零溢出但有溢出 ⇒ FAIL", 1, dict(base=b, cand=c5, kernel="fused_dl_rm",
                                                 max_inst_ratio=0.9, max_lsu=85, require_no_spill=True))
    c6 = fp("c_dur.csv"); write_fake(c6, K, (152, 39), 55e6, 60.0, 260.0)
    case("06 时长门不过 ⇒ FAIL", 1, dict(base=b, cand=c6, kernel="fused_dl_rm",
                                         max_inst_ratio=0.9, max_lsu=85, max_dur_ratio=0.95))
    g50 = fp("c_g50.csv"); write_fake(g50, K, (152, 50), 70885200, 63.0, 245.1)
    case("07 grid 不同 ⇒ rc=4（不许换算蒙混）", 4, dict(base=b, cand=g50, kernel="fused_dl_rm",
                                                        max_inst_ratio=1.0, max_lsu=85))
    case("08 显式 --per-cell ⇒ 可比并按每小区判", 0,
         dict(base=b, cand=g50, kernel="fused_dl_rm", max_inst_ratio=0.9, max_lsu=85, per_cell=True))
    nainst = fp("c_nainst.csv"); write_fake(nainst, K, (152, 39), 0, 60.0, 190.0)
    with io.open(nainst, encoding="utf-8") as f:
        txt = f.read()
    txt = txt.replace("0.000000", "", 1)
    with io.open(nainst, "w", encoding="utf-8") as f:
        f.write(txt)
    case("09 inst 为空(NA) ⇒ rc=3（NA 永不放行）", 3, dict(base=b, cand=nainst, kernel="fused_dl_rm",
                                                          max_inst_ratio=0.9, max_lsu=85))
    nounit = fp("b_nounit.csv"); write_fake(b, K, (152, 39), 64330656, 54.44, 202.3)
    write_fake(nounit, K, (152, 39), 64330656, 54.44, 202.3, units_row=False)
    case("10 没有单位行（别的 ncu 版本）⇒ 仍能读，PASS", 0,
         dict(base=nounit, cand=c2, kernel="fused_dl_rm", max_inst_ratio=0.9, max_lsu=85))
    units_data = fp("c_units_as_data.csv")
    with io.open(units_data, "w", encoding="utf-8") as f:
        f.write(",".join([M_KNAME, M_GRID, M_INST, M_LSU, M_DUR, "Stream"]) + "\n")
        f.write(",".join(['"%s"' % x for x in [K, "(152, 39, 1)", "1", "1", "1", ""]]) + "\n")
        f.write(",".join(['"%s"' % x for x in ["inst", "inst", "us", "%", "%", ""]]) + "\n")
        f.write(",".join(['"%s"' % x for x in [K, "(152, 39, 1)", "55000000", "60", "190", "78"]]) + "\n")
    case("11 单位行混在数据区 ⇒ 不得被当数据（读到的必须还是 5.5e7）", 0,
         dict(base=b, cand=units_data, kernel="fused_dl_rm", max_inst_ratio=0.9, max_lsu=85))
    empty = fp("c_empty.csv"); write_fake(empty, "totally_other_kernel", (152, 39), 1, 1, 1)
    case("12 找不到目标核 ⇒ rc=2", 2, dict(base=b, cand=empty, kernel="fused_dl_rm",
                                           max_inst_ratio=0.9, max_lsu=85))
    bfull = fp("b_two_names.csv")
    with io.open(bfull, "w", encoding="utf-8") as f:
        f.write(",".join([M_KNAME, M_GRID, M_INST, M_LSU, M_DUR]) + "\n")
        for kn, gi in ((K, 64330656), (K.replace("<0>", "<1>"), 11)):
            f.write(",".join(['"%s"' % x for x in [kn, "(152, 39, 1)", gi, "54", "202"]]) + "\n")
    case("13 过滤词同时命中两枚不同核 ⇒ rc=2（不许混着比）", 2,
         dict(base=bfull, cand=c2, kernel="fused_dl_rm", max_inst_ratio=0.9, max_lsu=85))
    case("14 目录入参：目录里没有 sol_raw.csv ⇒ rc=8（没料，不是用法错）", 8,
         dict(base=tmp, cand=c2, kernel="fused_dl_rm", max_inst_ratio=0.9, max_lsu=85))
    case("14b 档案路径根本不存在 ⇒ rc=8（没料）", 8,
         dict(base=fp("nope.csv"), cand=c2, kernel="fused_dl_rm", max_inst_ratio=0.9, max_lsu=85))

    # ---- 12-24 追加：S3 那种"判据只写在注释里"的四条，做成机器门后的自检 ----
    def write_ul(path, regs, spill, occ, dur, grid="(273, 1, 50)"):
        hdr = [M_KNAME, M_GRID, M_INST, M_LSU, M_DUR, M_REGS, M_SPILL, M_OCC_LIMIT_REG]
        rows = [hdr, ["", "", "inst", "%", "us", "thread/byte/block", "request", "block"],
                ['"%s"' % x for x in [K_UL_FAKE, grid, "121486400", "54.4",
                                      "%.3f" % dur, str(regs), str(spill), "%.6f" % occ]]]
        with io.open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(",".join(c for c in r) for r in rows) + "\n")

    ub = fp("ul_base.csv"); uc = fp("ul_cand.csv")
    write_ul(ub, 52, 0, 3.0, 298.336)          # E 臂实测形状（12-23 ncu_ul_1223）
    write_ul(uc, 48, 0, 4.0, 269.216)          # F3 实测形状（比 E 快 9.76%）
    ul = dict(kernel="eqMmseSoftDemap", inst_not_registered=True, max_lsu=85,
              max_regs=48, require_no_spill=True, min_occ_limit_blocks=4)
    write_ul(fp("ul_occ3.csv"), 52, 0, 3.0, 269.216)
    write_ul(fp("ul_regs49.csv"), 49, 0, 4.0, 269.216)
    write_ul(fp("ul_spill.csv"), 48, 12, 4.0, 269.216)
    write_ul(fp("ul_grid39.csv"), 48, 0, 4.0, 269.216, grid="(273, 1, 39)")
    case("15 S3 四门除时长外全达标（门放宽到 270）⇒ PASS", 0,
         dict(base=ub, cand=uc, max_dur_us=270.0, **ul))
    case("16 绝对时长门 268.5us：实测 269.2 ⇒ FAIL（差 0.7us 也不过）", 1,
         dict(base=ub, cand=uc, max_dur_us=268.5, **ul))
    case("17 占用率没提上去（cand=3 < 4）⇒ FAIL", 1,
         dict(base=ub, cand=fp("ul_occ3.csv"), max_dur_us=270.0, **ul))
    case("18 regs 49 > 48 ⇒ FAIL", 1,
         dict(base=ub, cand=fp("ul_regs49.csv"), max_dur_us=270.0, **ul))
    case("19 要求零溢出却有 12 次 ⇒ FAIL", 1,
         dict(base=ub, cand=fp("ul_spill.csv"), max_dur_us=270.0, **ul))
    case("20 grid 不同 + 绝对时长门 ⇒ rc=4（绝对数不许跨口径用）", 4,
         dict(base=fp("ul_grid39.csv"), cand=uc, max_dur_us=270.0, kernel="eqMmseSoftDemap", max_lsu=85))
    # 21/22：偶数枚必须取真中位（真实档案 = 12-24 那对 UL 档案，每侧 2 枚 launch）
    def write_ul_n(path, vals):
        hdr = [M_KNAME, M_GRID, M_INST, M_LSU, M_DUR, M_REGS, M_SPILL, M_OCC_LIMIT_REG]
        rows = [hdr, ["", "", "inst", "%", "us", "thread/byte/block", "request", "block"]]
        rows += [['"%s"' % x for x in [K_UL_FAKE, "(273, 1, 50)", "121486400", "54.4",
                                       "%.3f" % v, "48", "0", "4.000000"]] for v in vals]
        with io.open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(",".join(c for c in r) for r in rows) + "\n")
    write_ul_n(fp("med_even.csv"), [260.0, 300.0])       # 真中位 280；旧的 len//2 会取 300
    write_ul_n(fp("med_odd.csv"), [280.0, 280.0, 280.0])
    case("21 偶数枚取真中位：280 ≤ 门 290 ⇒ PASS（旧取法拿 300 会误判 FAIL）", 0,
         dict(base=fp("med_odd.csv"), cand=fp("med_even.csv"), max_dur_us=290.0,
              kernel="eqMmseSoftDemap", inst_not_registered=True, max_lsu=85))
    case("22 --min-launch 3 而档案只有 2 枚 ⇒ rc=5 不可判定", 5,
         dict(base=fp("med_odd.csv"), cand=fp("med_even.csv"), max_dur_us=290.0, min_launch=3,
              kernel="eqMmseSoftDemap", inst_not_registered=True, max_lsu=85))

    # ---- 12-25 追加：候选 12（每块 SEG 可配 ⇒ grid.x 天生变）这一类“声明改分块”的四例 ----
    # CRC 两枚核的真实形状：base=(79,50,1) block=(128,1,1) vs cand=(20,50,1) block=(512,1,1)
    def write_crc(path, grid, block, inst, lsu, dur):
        hdr = [M_KNAME, M_GRID, M_BLOCK, M_INST, M_LSU, M_DUR, M_REGS, M_SPILL]
        rows = [hdr, ["", "", "", "inst", "%", "us", "thread/byte/block", "request"],
                ['"%s"' % x for x in ["crcDownlinkPdschTransportBloc", grid, block,
                                      "%.6f" % inst, "%.6f" % lsu, "%.3f" % dur, "40", "0"]]]
        with io.open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(",".join(c for c in r) for r in rows) + "\n")
    K_CRC = "crcDownlinkPdschTransportBloc"
    cb = fp("crc_base.csv"); cc = fp("crc_cand.csv")
    write_crc(cb, "(79, 50, 1)", "(128, 1, 1)", 57568500, 51.4, 340.0)
    write_crc(cc, "(20, 50, 1)", "(512, 1, 1)", 33391800, 40.0, 250.0)   # 比 = 0.58（= 候选 12 s16 预测值）
    dcrc = dict(kernel=K_CRC, max_lsu=90, max_inst_ratio=0.85, max_dur_ratio=0.90,
                require_no_spill=True, cells_axis="y", decomp_changed=True)
    case("22b 声明改分块(小区数轴同) ⇒ 不比 rc=4，按绝对总量判且 0.58 过门", 0, dict(base=cb, cand=cc, **dcrc))
    write_crc(fp("crc_cand_bad.csv"), "(20, 49, 1)", "(512, 1, 1)", 33391800, 40.0, 250.0)
    case("22c 声明了改分块但小区数轴不等(50 vs 49) ⇒ 仍 rc=4（声明不是万能钥匙）", 4,
         dict(base=cb, cand=fp("crc_cand_bad.csv"), **dcrc))
    case("22d 声明改分块后绝对时长门可用：250 ≤ 260 ⇒ PASS（不比 rc=4）", 0,
         dict(base=cb, cand=cc, max_dur_us=260.0, **dcrc))
    dcn = dict(dcrc); dcn.pop("decomp_changed")
    case("22e 不声明改分块 ⇒ 老行为不变（grid 不同照样 rc=4）", 4, dict(base=cb, cand=cc, **dcn))
    case("22f 声明改分块 + --per-cell 同用 ⇒ rc=9（一轮只能一种口径）", 9,
         dict(base=cb, cand=cc, per_cell=True, **dcrc))

    bad = 0
    for name, want, a in cases:
        try:
            rc, lines, _ = run_gate(a)
        except GateFail as e:
            rc = e.rc
        ok = (rc == want)
        bad += 0 if ok else 1
        print("  %-2s %-58s 期望 rc=%d 实得 rc=%d" % ("OK" if ok else "BAD", name, want, rc))
    # ---- 用法门：run_gate 直接吃 dict，绕过了参数解析 ⇒ 这几例必须走 parse_args ----
    usage = [
        ("23 不认识的参数 ⇒ rc=9（门自己用错，不是候选退化）", 9,
         ["--base", b, "--cand", c, "--min-launchh", "5"]),
        ("24 只给 --base 不给 --cand ⇒ rc=9", 9, ["--base", b, "--kernel", "fused_dl_rm"]),
        ("25 认识 --min-launch（12-24 板上旧版把它当不认识的参数 ⇒ 误判候选）", 0,
         ["--base", b, "--cand", c, "--kernel", "fused_dl_rm_and_modulation",
          "--max-inst-ratio", "1.0", "--max-lsu", "85", "--min-launch", "1"]),
        ("26 --decomp-changed 不给 --cells-axis ⇒ rc=9（不许拿声明当万能钥匙）", 9,
         ["--base", b, "--cand", c, "--kernel", "fused_dl_rm", "--decomp-changed"]),
        ("27 --cells-axis 认死 x|y|z（写 q ⇒ rc=9，别静默默认 y）", 9,
         ["--base", b, "--cand", c, "--kernel", "fused_dl_rm", "--cells-axis", "q"]),
        ("28 认识 --cells-axis y --decomp-changed（不报“不认识的参数”）", 0,
         ["--base", b, "--cand", c, "--kernel", "fused_dl_rm_and_modulation", "--max-lsu", "85",
          "--cells-axis", "y", "--decomp-changed"]),
    ]
    for name, want, argv in usage:
        try:
            parse_args(argv)
            rc = 0
        except GateFail as e:
            rc = e.rc
        ok = (rc == want)
        bad += 0 if ok else 1
        print("  %-2s %-58s 期望 rc=%d 实得 rc=%d" % ("OK" if ok else "BAD", name, want, rc))
    total = len(cases) + len(usage)
    print("\n自检 %d 例：%d 过 / %d 败" % (total, total - bad, bad))
    return 0 if bad == 0 else 1


def parse_args(argv):
    a = {"max_inst_ratio": 0.8706, "max_lsu": 85.0, "kernel": "fused_dl_rm_and_modulation",
         "max_dur_ratio": None, "max_dur_us": None, "max_regs": None, "require_no_spill": False,
         "min_occ_limit_blocks": None, "inst_not_registered": False,
         "per_cell": False, "strict": False, "json": False,
         "cells_axis": None, "decomp_changed": False}
    i = 0
    while i < len(argv):
        t = argv[i]
        if t in ("--base", "--cand", "--kernel", "--max-inst-ratio", "--max-lsu",
                 "--max-dur-ratio", "--max-dur-us", "--max-regs", "--min-occ-limit-blocks",
                 "--min-launch"):
            k = t[2:].replace("-", "_")
            v = argv[i + 1]
            if k in ("max_regs", "min_occ_limit_blocks", "min_launch"):
                a[k] = int(v)
            elif k.startswith("max_"):
                a[k] = float(v)
            else:
                a[k] = v
            i += 2
            continue
        if t == "--inst-not-registered":
            a["inst_not_registered"] = True; i += 1; continue
        if t == "--require-no-spill":
            a["require_no_spill"] = True; i += 1; continue
        if t in ("--cells-axis",):
            k = t[2:].replace("-", "_")
            v = argv[i + 1].strip().lower()
            if v not in ("x", "y", "z"):
                raise GateFail(9, "--cells-axis 只能是 x|y|z，收到 %r" % argv[i + 1])
            a[k] = v
            i += 2
            continue
        if t == "--per-cell":
            a["per_cell"] = True; i += 1; continue
        if t == "--decomp-changed":
            a["decomp_changed"] = True; i += 1; continue
        if t == "--strict":
            a["strict"] = True; i += 1; continue
        if t == "--json":
            a["json"] = True; i += 1; continue
        raise GateFail(9, "不认识的参数：%s" % t)
    if "min_launch" not in a:
        a["min_launch"] = None
    if "base" not in a or "cand" not in a:
        raise GateFail(9, "必须同时给 --base 和 --cand")
    if a["decomp_changed"] and not a["cells_axis"]:
        raise GateFail(9, "--decomp-changed 必须同时给 --cells-axis <x|y|z>：不声明小区数在哪根轴，"
                          "门就无从验证“干的活相同”，那等于把口径门当装饰")
    if a["decomp_changed"] and a["per_cell"]:
        raise GateFail(9, "--decomp-changed 与 --per-cell 互斥：前者判“绝对数可比”，后者是“换算后再比”，"
                          "同一轮只能用一种口径")
    return a


def main():
    argv = sys.argv[1:]
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__)
        return 9
    try:
        if argv[0] == "--selftest":
            return selftest()
        args = parse_args(argv)
        rc, lines, obj = run_gate(args)
        for l in lines:
            print(l)
        if args["json"]:
            print("JSON " + json.dumps(obj, ensure_ascii=False, sort_keys=True))
        return rc
    except GateFail as e:
        print("GATE-BLOCKED(rc=%d): %s" % (e.rc, e.msg))
        return e.rc


if __name__ == "__main__":
    sys.exit(main())

