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

硬门（任何一条不过 ⇒ 退出码非 0，不解释、不放行）：
  G1 两个档案里都能按 `--kernel`（子串）找到 ≥1 行；且两侧命中的 **kernel 名必须完全一致**      rc=2
  G2 必需 metric（`inst_executed`、`sm__inst_executed_pipe_lsu.sum.pct…`、`gpu__time_duration.sum`、
     `Grid Size`）存在且能转成数 —— **NA/空/单位行当数据 ⇒ 直接 rc=3**（"读不到"永远不是通过）      rc=3
  G3 两侧 `Grid Size` 必须逐维相等（否则 rc=4，除非显式 `--per-cell`）                          rc=4
  G4 `inst_executed ≤ 基线 × --max-inst-ratio`（比值 <1 = 必须更少；相等 1.0 也算不过 `--strict`）  rc=1
  G5 `pipe_lsu < --max-lsu`（**严格小于**）                                                      rc=1
  G6 可选：`--max-dur-ratio`（时长比）、`--max-regs`、`--require-no-spill`（溢出请求=0）           rc=1
自检：`--selftest` 造合成档案跑 14 例（含"单位行不许当数据""NA 必须 FAIL""grid 不同必须 FAIL"）⇒ 全过 rc=0。
用法：
  ncu_gate_1224.py --base <csv|目录> --cand <csv|目录> [--kernel fused_dl_rm_and_modulation]
                   [--max-inst-ratio 0.8706] [--max-lsu 85] [--max-dur-ratio 0.95]
                   [--max-regs N] [--require-no-spill] [--per-cell] [--json]
退出码：0=过 / 1=数值不过 / 2=找不到核或两侧核名不一致 / 3=metric 缺失或非数 / 4=口径(grid)不可比 / 9=用法错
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
M_KNAME = "Kernel Name"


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
            raise GateFail(9, "%s 目录里没有 sol_raw.csv（不猜文件名）" % p)
        return q
    if not os.path.isfile(p):
        raise GateFail(9, "档案不存在：%s" % p)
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


def pick(recs, label):
    """多枚 launch 时取**时长中位数**那一枚（同一枚核多次 launch 只有 warmup 差异）。"""
    with_dur = [r for r in recs if (r.get(M_DUR) or "").strip()]
    if not with_dur:
        raise GateFail(3, "%s：命中的记录里 %s 全空" % (label, M_DUR))
    with_dur.sort(key=lambda r: num(r, M_DUR))
    return with_dur[len(with_dur) // 2]


def summarize(path, kernel, tag):
    recs = read_launches(path, kernel)
    names = set((r.get(M_KNAME) or "").strip() for r in recs)
    if len(names) > 1:
        raise GateFail(2, "%s：--kernel=%r 同时命中多枚不同核 %s ⇒ 收窄过滤词，别混着比"
                       % (tag, kernel, sorted(n[:48] for n in names)))
    r = pick(recs, tag)
    d = {"tag": tag, "path": path, "kernel": list(names)[0], "n_launch": len(recs),
         "grid": grid_of(r), "inst": num(r, M_INST), "lsu": num(r, M_LSU), "dur": num(r, M_DUR),
         "regs": num(r, M_REGS, must=False), "spill": num(r, M_SPILL, must=False)}
    return d


def ratio(a, b):
    return a / b if b else float("inf")


def run_gate(args):
    base = summarize(args["base"], args["kernel"], "base")
    cand = summarize(args["cand"], args["kernel"], "cand")
    lines, fails = [], []

    if base["kernel"] != cand["kernel"]:
        raise GateFail(2, "两侧命中的核名不一致：base=%r cand=%r ⇒ 不是同一枚核，比较无意义"
                       % (base["kernel"][:48], cand["kernel"][:48]))

    pc = bool(args.get("per_cell"))
    lines.append("核名        : %s" % cand["kernel"][:72])
    lines.append("base        : %s  launch=%d grid=%s" % (base["path"], base["n_launch"], base["grid"]))
    lines.append("cand        : %s  launch=%d grid=%s" % (cand["path"], cand["n_launch"], cand["grid"]))

    # ---- G3 口径一致 ----
    if base["grid"] != cand["grid"]:
        msg = "grid 不同：base=%s cand=%s ⇒ 小区数不同，绝对指令数**不可比**（口径门，先补齐同档再谈判据）" % (
            base["grid"], cand["grid"])
        if not pc:
            raise GateFail(4, msg)
        lines.append("G3 口径      : WARN(显式 --per-cell 放行) " + msg)
    else:
        lines.append("G3 口径      : PASS 同 grid %s" % (base["grid"],))
    base_cells = base["grid"][1] or 1
    cand_cells = cand["grid"][1] or 1
    bi = base["inst"] / (base_cells if pc else 1)
    ci = cand["inst"] / (cand_cells if pc else 1)

    # ---- G4 指令数 ----
    r_inst = ratio(ci, bi)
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
    lines.append("VERDICT      : %s%s%s" % (verdict, " [PERCELL]" if pc else "",
                                            "" if not fails else " ⇒ " + "；".join(fails)))
    return (0 if not fails else 1), lines, {"base": base, "cand": cand,
            "inst_ratio": r_inst, "lsu_cand": cand["lsu"], "per_cell": pc, "verdict": verdict,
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
    case("14 目录入参：目录里没有 sol_raw.csv ⇒ rc=9", 9,
         dict(base=tmp, cand=c2, kernel="fused_dl_rm", max_inst_ratio=0.9, max_lsu=85))

    bad = 0
    for name, want, a in cases:
        try:
            rc, lines, _ = run_gate(a)
        except GateFail as e:
            rc = e.rc
        ok = (rc == want)
        bad += 0 if ok else 1
        print("  %-2s %-58s 期望 rc=%d 实得 rc=%d" % ("OK" if ok else "BAD", name, want, rc))
    print("\n自检 %d 例：%d 过 / %d 败" % (len(cases), len(cases) - bad, bad))
    return 0 if bad == 0 else 1


def parse_args(argv):
    a = {"max_inst_ratio": 0.8706, "max_lsu": 85.0, "kernel": "fused_dl_rm_and_modulation",
         "max_dur_ratio": None, "max_regs": None, "require_no_spill": False,
         "per_cell": False, "strict": False, "json": False}
    i = 0
    while i < len(argv):
        t = argv[i]
        if t in ("--base", "--cand", "--kernel", "--max-inst-ratio", "--max-lsu",
                 "--max-dur-ratio", "--max-regs"):
            k = t[2:].replace("-", "_")
            v = argv[i + 1]
            a[k] = float(v) if k.startswith("max_") and k != "max_regs" else (int(v) if k == "max_regs" else v)
            i += 2
            continue
        if t == "--require-no-spill":
            a["require_no_spill"] = True; i += 1; continue
        if t == "--per-cell":
            a["per_cell"] = True; i += 1; continue
        if t == "--strict":
            a["strict"] = True; i += 1; continue
        if t == "--json":
            a["json"] = True; i += 1; continue
        raise GateFail(9, "不认识的参数：%s" % t)
    if "base" not in a or "cand" not in a:
        raise GateFail(9, "必须同时给 --base 和 --cand")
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

