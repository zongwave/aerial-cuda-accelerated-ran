#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""dl_slot_kernel_diff_1226.py -- slot 内 own_us 的**逐核分解**与位次对照（离线，不碰板）

为什么要这件：dl_gap_who_1224.py 已经把"间隙"拆成 争用/工装/真空闲，并给出结论
"槽内空转只占 1.9%"，于是剩下的问题变成 **j2/j4 的 own 比 j0/j1 贵 ~14-16us，贵在哪枚核上**。
本件只做一件事：按 dl_gap_who 同一套切段口径（帧内取 span，最大的 nsl-1 个空隙作切点）把每根
DL 槽切开，然后对**每个位次**统计该槽内 DL 链各枚核的时长（区间并集，串行则等于求和），
再和基线位次（缺省 j0,j1）逐核相减。

读法与限制（必须带着说）：
  * 带 nsys 插桩的轮次 => **绝对值不与他轮混算**，只用**同一条轨迹内的位次差**（相对量）。
  * 同位次跨帧取**中位**；核名用 dl_gap_who 的 short()（去模板参数，前 28 字符）。
  * 时长是**区间并集**：同名多实例并发只计一次；跨核重叠也只计一次（每核单独统计时）。
用法: dl_slot_kernel_diff_1226.py <prof.sqlite> [--chan=DL] [--base=0,1] [--tgt=2,4] [--unit=us]
"""
import collections
import sqlite3
import sys

UL = ("eqMmseSoftDemap", "ldpc2_", "windowedChEst", "noiseIntfEst", "chEstFilter", "eqMmseCoefComp",
      "rsrpMeas", "rssiMeas", "crcUplink", "de_rate_matching", "puschRx")
DL = ("fused_dl_rm", "fused_post_rm", "crcDownlink", "ldpc_encode", "fused_dmrs", "restructure_rate")
PR = ("prach_",)
TOOL = ("delay_", "convert_kernel", "get_sm_id", "get_ptimer", "graphs_empty", "memcpyRssi", "memsetRssi")
SPF = {"UL": 2, "DL": 7, "PRACH": 1}
DL_ORDER = (0, 1, 2, 6, 7, 8, 9)


def _tag(db):
    parts = [x for x in db.rstrip("/").split("/") if x]
    return parts[-2] if len(parts) >= 2 else (parts[-1] if parts else db)


def cls(n):
    for c, keys in (("UL", UL), ("DL", DL), ("PRACH", PR)):
        if any(k in n for k in keys):
            return c
    return None


def is_tool(n):
    return any(t in n for t in TOOL)


def short(n):
    return n.split("<")[0].split("::")[-1][:28]


def uni(evs):
    out = []
    for _, s, e, _ in sorted(evs, key=lambda x: x[1]):
        if out and s <= out[-1][1]:
            out[-1][1] = max(out[-1][1], e)
        else:
            out.append([s, e])
    return out


def med(xs):
    xs = sorted(xs)
    n = len(xs)
    if not n:
        return 0.0
    return xs[n // 2] if n % 2 else 0.5 * (xs[n // 2 - 1] + xs[n // 2])


def segments(fu, nsl):
    """帧内按最大的 nsl-1 个空隙切段（与 dl_gap_who 同口径）"""
    g = sorted(((fu[i][0] - fu[i - 1][1], i) for i in range(1, len(fu))), reverse=True)
    cuts = set(i for _, i in g[:nsl - 1])
    segs, cc = [], [0]
    for i in range(1, len(fu)):
        if i in cuts:
            segs.append(cc)
            cc = [i]
        else:
            cc.append(i)
    segs.append(cc)
    return segs


def main():
    argv = sys.argv[1:]
    db = argv[0]
    chan = "DL"
    base = (0, 1)
    tgt = None
    for a in argv[1:]:
        if a.startswith("--chan="):
            chan = a.split("=", 1)[1]
        if a.startswith("--base="):
            base = tuple(int(x) for x in a.split("=", 1)[1].split(","))
        if a.startswith("--tgt="):
            tgt = [int(x) for x in a.split("=", 1)[1].split(",")]
    c = sqlite3.connect(db)
    rows = c.execute("select s.value, k.start, k.end, k.streamId from CUPTI_ACTIVITY_KIND_KERNEL k "
                     "join StringIds s on s.id=k.demangledName order by k.start").fetchall()
    ev = [(n, s, e, st_) for n, s, e, st_ in rows if not is_tool(n)]
    mine = [x for x in ev if cls(x[0]) == chan]
    if not mine:
        print("no kernel events for %s" % chan)
        return 2
    U = uni(mine)
    frames, cur = [], [U[0]]
    for prev, seg in zip(U, U[1:]):
        if seg[0] - prev[1] > 1e9:
            frames.append(cur)
            cur = [seg]
        else:
            cur.append(seg)
    frames.append(cur)
    nsl = SPF[chan]
    # per (frame, seg) -> per kernel-name -> union duration
    acc = collections.defaultdict(lambda: collections.defaultdict(list))
    ownacc = collections.defaultdict(list)
    spanacc = collections.defaultdict(list)
    cntacc = collections.defaultdict(lambda: collections.defaultdict(list))
    for fi, fr in enumerate(frames):
        fev = [x for x in mine if fr[0][0] <= x[1] <= fr[-1][1]]
        fu = uni(fev)
        for si, sg in enumerate(segments(fu, nsl)):
            t0, t1 = fu[sg[0]][0], fu[sg[-1]][1]
            gev = [x for x in fev if t0 <= x[1] <= t1]
            cov = sum(e - s for s, e in uni(gev))
            ownacc[si].append(cov / 1e3)
            spanacc[si].append((t1 - t0) / 1e3)
            byname = collections.defaultdict(list)
            for n, s, e, st_ in gev:
                byname[short(n)].append((n, s, e, st_))
            for k, v in byname.items():
                acc[si][k].append(sum(e - s for _, s, e, _ in v) / 1e3)
                cntacc[si][k].append(len(v))
    names = sorted({k for si in acc for k in acc[si]})
    poss = sorted(acc)
    if tgt is None:
        tgt = [p for p in poss if p not in base]
    print("档案=%s 通道=%s 帧=%d 切段=%d 基线位次=%s" % (_tag(db), chan, len(frames), nsl, base))
    hdr = "核名".ljust(30) + "".join(("j%d" % p).rjust(9) for p in poss) + "  Δvs基线"
    print(hdr)
    base_med = {}
    for k in names:
        vals = {p: (med(acc[p][k]) if p in acc and k in acc[p] else 0.0) for p in poss}
        base_med[k] = med([acc[p][k][0] for p in base if p in acc and k in acc[p]]) if any(
            p in acc and k in acc[p] for p in base) else 0.0
    lines = []
    for k in names:
        vals = {p: (med(acc[p][k]) if p in acc and k in acc[p] else 0.0) for p in poss}
        # delta vs baseline median: per-kernel median across base positions
        bmed = med([vals[p] for p in base if p in vals])
        dmax = max((vals[p] - bmed) for p in tgt) if tgt else 0.0
        lines.append((dmax, k, vals, bmed, med(cntacc[poss[0]][k]) if poss else 0))
    lines.sort(reverse=True)
    for dmax, k, vals, bmed, cn in lines:
        print(k.ljust(30) + "".join(("%9.1f" % vals[p]) for p in poss) +
              "  %+7.1f  n=%.0f" % (dmax, cn))
    print("")
    print("own med".ljust(30) + "".join(("%9.1f" % med(ownacc[p])) for p in poss))
    print("span med".ljust(30) + "".join(("%9.1f" % med(spanacc[p])) for p in poss))
    print("真实槽号".ljust(28) + "".join((str(DL_ORDER[p] if p < len(DL_ORDER) else -1)).rjust(9)
                                     for p in poss) + "   (仅 DL)")
    print("")
    print("合计行核对：各位次逐核求和 vs own med（差值大 => 该槽内有并发或本表 short() 合并了不同核）")
    for p in poss:
        ssum = sum(med(acc[p][k]) for k in names if p in acc and k in acc[p])
        print("  j%d 求和 %8.1f  own %8.1f  差 %+6.1f" % (p, ssum, med(ownacc[p]), ssum - med(ownacc[p])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
