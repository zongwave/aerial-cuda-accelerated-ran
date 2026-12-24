#!/usr/bin/env python3
"""occ_stall_readout_1224.py —— 从 ncu 的 sol_raw.csv 里读**信息性**指标并排打印（0 板窗）。

为什么单独写这一枚：`ncu_gate_1224.py` 只判 H1~H6（指令比/时长比/LSU/溢出/launch 数），
而用户 12-24 明确点名"候选 4 把扰码并行度收到 32 线程 ⇒ 必须看**实际占用率和尾部效应**，
不能只看省了几次模乘"。占用率与 stall 组成**不参与判定**，但必须落档成可引用的表，
否则下一次讨论又会退化成"感觉会掉占用率"。

口径：
  · 每枚 launch 一行，另给中位/最大值；**不跨 launch 平均后再比**（时长受 DVFS 抖动，取中位）。
  · stall 列用 `smsp__average_warps_issue_stalled_*_per_issue_active.ratio`
    = 每次 issue 平均有多少 warp 停在这一原因上（WarpStateStats 的表 B 口径），只列 top-6。
  · occupancy 用 `sm__warps_active.avg.pct_of_peak_sustained_active`（Achieved Occupancy）。
用法：occ_stall_readout_1224.py <标签>=<sol_raw.csv 路径> [<标签2>=<路径2> ...]
退出码：0=都读出来了；7=任一文件缺列/没有数据行（**不是判定**，只是"这份档案不够读"）。
"""
import csv
import os
import sys

COLS = [
    ("grid",        "Grid Size"),
    ("block",       "Block Size"),
    ("regs",        "launch__registers_per_thread"),
    ("occ_lim_reg", "launch__occupancy_limit_registers"),
    ("occ_lim_sm",  "launch__occupancy_limit_blocks"),
    ("occ_lim_shm", "launch__occupancy_limit_shared_mem"),
    ("occ",         "sm__warps_active.avg.pct_of_peak_sustained_active"),
    ("issue",       "sm__issue_active.avg.pct_of_peak_sustained_elapsed"),
    ("lsu",         "sm__inst_executed_pipe_lsu.avg.pct_of_peak_sustained_elapsed"),
    ("dur_us",      "gpu__time_duration.sum"),
    ("inst",        "inst_executed"),
    ("spill_local", "sass__inst_executed_register_spilling_mem_local"),
    ("spill_req",   "derived__local_spilling_requests"),
]
STALL_PREFIX = "smsp__average_warps_issue_stalled_"
STALL_SUFFIX = "_per_issue_active.ratio"


def load(path):
    with open(path, newline="") as f:
        rows = [r for r in csv.reader(f) if r]
    if not rows:
        return None, None, "空文件"
    hdr = rows[0]
    idx = {}
    for i, name in enumerate(hdr):
        idx.setdefault(name, i)
    units = rows[1] if len(rows) > 1 else []
    data = [r for r in rows[2:] if len(r) == len(hdr) and r[idx["ID"]].strip()]
    return hdr, (idx, units, data), None


def num(row, idx, col):
    if col not in idx:
        return None
    v = row[idx[col]].strip().replace(",", "")
    if v == "":
        return None
    try:
        return float(v)
    except ValueError:
        return None


def med(vals):
    vals = sorted(v for v in vals if v is not None)
    if not vals:
        return None
    n = len(vals)
    return vals[n // 2] if n % 2 else 0.5 * (vals[n // 2 - 1] + vals[n // 2])


def main():
    arms = []
    rc = 0
    for spec in sys.argv[1:]:
        if "=" not in spec:
            print("参数要写成 标签=路径：%s" % spec)
            return 9
        label, path = spec.split("=", 1)
        if not os.path.exists(path):
            print("[%-12s] 档案不存在：%s" % (label, path))
            rc = 7
            continue
        hdr, got, err = load(path)
        if err:
            print("[%-12s] %s" % (label, err))
            rc = 7
            continue
        idx, units, data = got
        if not data:
            print("[%-12s] 没有数据行（只有表头）⇒ %s" % (label, path))
            rc = 7
            continue
        arms.append((label, idx, data))

    if not arms:
        return rc or 7

    w = 13
    print("%-14s %s" % ("指标", " ".join("%*s" % (w, a[0]) for a in arms)))
    for key, col in COLS:
        cells = []
        for _, idx, data in arms:
            if key in ("grid", "block"):
                if col not in idx:
                    cells.append("%*s" % (w, "缺列"))
                    continue
                first = data[0][idx[col]]
                same = all(r[idx[col]] == first for r in data)
                cells.append("%*s" % (w, first + ("" if same else "  !异")))
                continue
            vals = [num(r, idx, col) for r in data]
            m = med(vals)
            mx = max((v for v in vals if v is not None), default=None)
            if m is None:
                cells.append("%*s" % (w, "缺列"))
            elif key in ("regs", "occ_lim_reg", "occ_lim_sm", "occ_lim_shm"):
                cells.append("%*.0f" % (w, m))
            elif key == "dur_us":
                cells.append(("%.1f/%.1f" % (m, mx or 0)).rjust(w))
            elif key == "inst":
                cells.append(("%.3fM" % (m / 1e6)).rjust(w))
            elif key in ("spill_local", "spill_req"):
                cells.append("%*.0f" % (w, m))
            else:
                cells.append("%*.2f" % (w, m))
        note = "（中位/最大，µs）" if key == "dur_us" else ""
        print("%-14s %s %s" % (key, " ".join(cells), note))

    # stall 组成：每臂各取自己的 top-6（同一指标集合里排序）
    stall_cols = [c for c in arms[0][1] if c.startswith(STALL_PREFIX) and c.endswith(STALL_SUFFIX)]
    stall_cols = [c for c in stall_cols if c not in ("",)]
    rowsS = []
    for c in stall_cols:
        name = c[len(STALL_PREFIX):-len(STALL_SUFFIX)]
        per_arm = []
        for _, idx, data in arms:
            per_arm.append(med([num(r, idx, c) for r in data]))
        if any(v is not None for v in per_arm):
            rowsS.append((per_arm[0] if per_arm[0] is not None else -1, name, per_arm))
    rowsS.sort(key=lambda t: -t[0])
    print("\n-- stall 组成（每次 issue 的等待 warp 数，中位；**信息性，不参与判定**）--")
    print("%-24s %s" % ("原因", " ".join("%*s" % (w, a[0]) for a in arms)))
    for _, name, per_arm in rowsS[:6]:
        cells = " ".join("%*.3f" % (w, v) if v is not None else "%*s" % (w, "缺列") for v in per_arm)
        print("%-24s %s" % (name, cells))
    ns = "/".join(str(len(a[2])) for a in arms)
    print("\n注：每臂 launch 数 n=%s；本表**信息性**，判定只看 ncu_gate_1224.py 的 GATE_VERDICT rc。" % ns)
    return rc


if __name__ == "__main__":
    sys.exit(main())
