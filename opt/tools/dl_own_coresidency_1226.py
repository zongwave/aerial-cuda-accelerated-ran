#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""dl_own_coresidency_1226.py -- own_us 膨胀到底是"自己贵"还是"被同卡邻居挤"（离线，不碰板）

前一件 dl_slot_kernel_diff_1226.py 只回答了"哪个位次哪枚核变长"；但 nsys 里一枚核的
**duration 包含它被别的链的核分时抢 SM 的时间**，而这段时间**不会**在本链的 gap 里出现
（gap 只看本链没核的窗口）⇒ dl_gap_who 说"槽内空转只占 1.9%"不等于"没有争用"。
本件把 own 时间再切两半：
  A) 形态同一性：同名核的 gridX/Y/Z、blockX、registersPerThread、dynamicSharedMemory 是否**逐位次全同**
     ⇒ 全同 = 工作量同一份 ⇒ 变长只能是环境（争用/频率），不可能是"这根槽活更多"。
  B) 共驻比例：该核的 duration 里，有多少微秒是**被别链真核同时占着**的（区间交并）
     ⇒ 给出 Δduration 与 Δ共驻 是否同向、同量级。
读法：带 nsys 插桩的轮次 ⇒ 只用**同一条轨迹内的位次差**。
用法: dl_own_coresidency_1226.py <prof.sqlite> [--chan=DL] [--base=0,1] [--top=6]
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


def cls(n):
    for c, keys in (("UL", UL), ("DL", DL), ("PRACH", PR)):
        if any(k in n for k in keys):
            return c
    return None


def is_tool(n):
    return any(t in n for t in TOOL)


def short(n):
    return n.split("<")[0].split("::")[-1][:26]


def uni(iv):
    out = []
    for s, e in sorted(iv):
        if out and s <= out[-1][1]:
            out[-1][1] = max(out[-1][1], e)
        else:
            out.append([s, e])
    return out


def cov(win, iv):
    return sum(max(0, min(b, win[1]) - max(a, win[0])) for a, b in iv)


def med(xs):
    xs = sorted(xs)
    n = len(xs)
    if not n:
        return 0.0
    return xs[n // 2] if n % 2 else 0.5 * (xs[n // 2 - 1] + xs[n // 2])


def main():
    argv = sys.argv[1:]
    db = argv[0]
    chan = "DL"
    base = (0, 1)
    top = 6
    for a in argv[1:]:
        if a.startswith("--chan="):
            chan = a.split("=", 1)[1]
        if a.startswith("--base="):
            base = tuple(int(x) for x in a.split("=", 1)[1].split(","))
        if a.startswith("--top="):
            top = int(a.split("=", 1)[1])
    c = sqlite3.connect(db)
    rows = c.execute("select s.value,k.start,k.end,k.streamId,k.gridX,k.gridY,k.gridZ,k.blockX,"
                     "k.registersPerThread,k.dynamicSharedMemory,k.localMemoryTotal "
                     "from CUPTI_ACTIVITY_KIND_KERNEL k join StringIds s on s.id=k.demangledName "
                     "order by k.start").fetchall()
    ev = [r for r in rows if not is_tool(r[0])]
    mine = [r for r in ev if cls(r[0]) == chan]
    other = uni([(r[1], r[2]) for r in ev if cls(r[0]) != chan])
    other_ev = [r for r in ev if cls(r[0]) != chan]
    U = uni([(r[1], r[2]) for r in mine])
    frames, cur = [], [U[0]]
    for prev, seg in zip(U, U[1:]):
        if seg[0] - prev[1] > 1e9:
            frames.append(cur); cur = [seg]
        else:
            cur.append(seg)
    frames.append(cur)
    nsl = SPF[chan]

    def frame_segments(fev):
        fu = uni([(r[1], r[2]) for r in fev])
        g = sorted(((fu[i][0] - fu[i - 1][1], i) for i in range(1, len(fu))), reverse=True)
        cuts = set(i for _, i in g[:nsl - 1])
        segs, cc = [], [0]
        for i in range(1, len(fu)):
            if i in cuts:
                segs.append(cc); cc = [i]
            else:
                cc.append(i)
        segs.append(cc)
        return fu, segs

    dur = collections.defaultdict(lambda: collections.defaultdict(list))
    shp = collections.defaultdict(set)
    co = collections.defaultdict(lambda: collections.defaultdict(list))
    co_by = collections.defaultdict(lambda: collections.defaultdict(lambda: collections.Counter()))
    for fi, fr in enumerate(frames):
        fev = [r for r in mine if fr[0][0] <= r[1] <= fr[-1][1]]
        fu, segs = frame_segments(fev)
        for si, sg in enumerate(segs):
            t0, t1 = fu[sg[0]][0], fu[sg[-1]][1]
            for r in fev:
                if not (t0 <= r[1] <= t1):
                    continue
                k = short(r[0])
                d = (r[2] - r[1]) / 1e3
                dur[si][k].append(d)
                shp[(k, si)].add((r[4], r[5], r[6], r[7], r[8], r[9], r[10]))
                win = (r[1], r[2])
                c_ = cov(win, other)
                co[si][k].append(c_ / 1e3)
                for o in other_ev:
                    lo, hi = max(o[1], win[0]), min(o[2], win[1])
                    if hi > lo:
                        co_by[si][k][short(o[0])] += (hi - lo) / 1e6
    names = sorted({k for si in dur for k in dur[si]})
    poss = sorted(dur)
    print("档案=%s 通道=%s 帧=%d" % (db.rstrip("/").split("/")[-1], chan, len(frames)))
    print("\n== A) 形态同一性：该核各位次的 (grid,block,regs,smem,lmem) 取值集合大小（=1 => 同一份活）")
    for k in names:
        sizes = sorted({len(shp[(k, p)]) for p in poss if (k, p) in shp})
        one = sorted({tuple(sorted(shp[(k, p)]))[0] for p in poss if (k, p) in shp})
        same = "同一份活" if sizes == [1] else "位次间形态不同 %s" % sizes
        print("  %-27s %s  形态=%s" % (k, same, one[0] if sizes == [1] else "（见下）"))
    print("\n== B) duration / 共驻（每枚核：跨帧中位，us）")
    for k in names:
        print("  %s" % k)
        print("    %-14s" % "位次" + "".join(("j%d" % p).rjust(8) for p in poss))
        print("    %-14s" % "dur med" + "".join(("%8.1f" % med(dur[p][k])) for p in poss))
        print("    %-14s" % "共驻 med" + "".join(("%8.1f" % med(co[p][k])) for p in poss))
        b = med([med(dur[p][k]) for p in base])
        bc = med([med(co[p][k]) for p in base])
        print("    %-14s" % "Δdur vs基线" + "".join(("%+8.1f" % (med(dur[p][k]) - b)) for p in poss))
        print("    %-14s" % "Δ共驻" + "".join(("%+8.1f" % (med(co[p][k]) - bc)) for p in poss))
        for p in poss:
            if co_by[p][k]:
                print("      j%d 邻居 top%d: %s" % (p, top, "; ".join(
                    "%s %.1f" % (n, v) for n, v in co_by[p][k].most_common(top))))
    return 0


if __name__ == "__main__":
    sys.exit(main())
