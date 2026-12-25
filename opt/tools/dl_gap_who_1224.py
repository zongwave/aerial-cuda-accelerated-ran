#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""dl_gap_who_1224.py —— 把某条链 slot 内的"间隙"再拆一层：**这段空隙到底是谁占着 GPU**。

ul_gap_1223.py 只算本链的 busyU，于是"间隙"= 本链没活干。但间隙有两种完全不同的病：
  (a) **争用**：GPU 别在跑上行/PRACH/别的真核 ⇒ 本链被挤，改排程/配额才有救；
  (b) **真空闲**：整卡没人跑 ⇒ 是依赖/供数/launch 尾巴，只能回到本链 kernel 或流水线。
所以这里对每个间隙窗口再查一遍**全部 kernel**（含未分类核），给三档归属：
  争用_us = 间隙里被"别链真核"覆盖的时长（区间并集）
  工装_us = 被工装核（delay_*/convert_*/get_*/graphs_empty/*Rssi）覆盖的时长（**不算占卡**，单独列）
  空闲_us = 间隙 − 争用 − 工装
用法: dl_gap_who_1224.py <prof.sqlite> [DL|UL|PRACH] [--only=3] [--top=8] [--csv=out.csv]
     --csv 出**逐帧逐槽**一行（span/own/gap/争用/工装/真空闲），给 opt/tools/s6_d1d2_1225.py
     按预登记判据 D1/D2 折成判决用（判据在 notes/slot6_handover_prereg_1225.md，先于数据落盘）。
"""
import sys, sqlite3, collections

UL = ("eqMmseSoftDemap", "ldpc2_", "windowedChEst", "noiseIntfEst", "chEstFilter", "eqMmseCoefComp",
      "rsrpMeas", "rssiMeas", "crcUplink", "de_rate_matching", "puschRx")
DL = ("fused_dl_rm", "fused_post_rm", "crcDownlink", "ldpc_encode", "fused_dmrs", "restructure_rate")
PR = ("prach_",)
TOOL = ("delay_", "convert_kernel", "get_sm_id", "get_ptimer", "graphs_empty", "memcpyRssi", "memsetRssi")
SPF = {"UL": 2, "DL": 7, "PRACH": 1}
# DL 那 7 根槽在 10 槽 pattern（dddsuudddd）里的槽号，按时间顺序；seg 索引 -> 真实槽号靠这张表
DL_ORDER = (0, 1, 2, 6, 7, 8, 9)


def _tag(db):
    """打印用的轮次名 = 上一级目录名；路径不带 / 时退回文件名（别在这上面崩一次诊断轮）。"""
    parts = [x for x in db.rstrip("/").split("/") if x]
    if len(parts) >= 2:
        return parts[-2]
    return parts[-1] if parts else db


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


def cover(win, iv):
    """窗口 win=(s,e) 被区间集 iv 覆盖的时长"""
    t = 0
    for a, b in iv:
        lo, hi = max(a, win[0]), min(b, win[1])
        if hi > lo:
            t += hi - lo
    return t


def main():
    argv = sys.argv[1:]
    db = argv[0]
    chan = next((a for a in argv[1:] if a in ("UL", "DL", "PRACH")), "DL")
    only = None
    top = 8
    csvout = ""
    for a in argv[1:]:
        if a.startswith("--csv="):
            csvout = a.split("=", 1)[1]
    for a in argv[1:]:
        if a.startswith("--only="):
            only = set(int(x) for x in a.split("=", 1)[1].split(","))
        if a.startswith("--top="):
            top = int(a.split("=", 1)[1])
    c = sqlite3.connect(db)
    rows = c.execute("select s.value, k.start, k.end, k.streamId from CUPTI_ACTIVITY_KIND_KERNEL k "
                     "join StringIds s on s.id=k.demangledName order by k.start").fetchall()
    ev = [(n, s, e, st_) for n, s, e, st_ in rows if not is_tool(n)]
    tool = [(n, s, e, st_) for n, s, e, st_ in rows if is_tool(n)]
    mine = [x for x in ev if cls(x[0]) == chan]
    if not mine:
        print("该通道没有 kernel 事件：%s" % chan)
        return 2
    U = uni(mine)
    frames, cur = [], [U[0]]
    for prev, seg in zip(U, U[1:]):
        if seg[0] - prev[1] > 1e9:
            frames.append(cur); cur = [seg]
        else:
            cur.append(seg)
    frames.append(cur)
    nsl = SPF[chan]
    other_all = uni([x for x in ev if cls(x[0]) != chan])
    tool_u = uni(tool)
    print("档案=%s 通道=%s 帧=%d  别链真核=%d 枚 / 工装核=%d 枚" % (
        _tag(db), chan, len(frames), len(ev) - len(mine), len(tool)))
    print("\n帧.槽  间隙总_us  争用_us  工装_us  真空闲_us  空闲占间隙%   最大单缺口_us  落点")
    agg = collections.defaultdict(float)
    csvrows = []
    for fi, fr in enumerate(frames):
        fev = [x for x in mine if fr[0][0] <= x[1] <= fr[-1][1]]
        fu = uni(fev)
        g = sorted(((fu[i][0] - fu[i - 1][1], i) for i in range(1, len(fu))), reverse=True)
        cuts = set(i for _, i in g[:nsl - 1])
        segs, cc = [], [0]
        for i in range(1, len(fu)):
            if i in cuts:
                segs.append(cc); cc = [i]
            else:
                cc.append(i)
        segs.append(cc)
        for si, sg in enumerate(segs):
            if only is not None and si not in only:
                continue
            t0, t1 = fu[sg[0]][0], fu[sg[-1]][1]
            gu = uni([x for x in fev if t0 <= x[1] <= t1])
            gaps = [(gu[i - 1][1], gu[i][0], gu[i][0] - gu[i - 1][1]) for i in range(1, len(gu))]
            tot = sum(x[2] for x in gaps)
            if tot <= 0:
                continue
            con = sum(cover((a, b), other_all) for a, b, _ in gaps)
            tls = sum(cover((a, b), tool_u) for a, b, _ in gaps)
            idle = max(0.0, tot - con - tls)
            agg["gap"] += tot; agg["con"] += con; agg["tls"] += tls; agg["idle"] += idle
            csvrows.append(dict(frame=fi, seg=si, span=(t1 - t0) / 1e3, own=(t1 - t0 - tot) / 1e3,
                                gap=tot / 1e3, cont=con / 1e3, tool=tls / 1e3, idle=idle / 1e3,
                                big=max(x[2] for x in gaps) / 1e3, ngap=len(gaps)))
            big = max(gaps, key=lambda x: x[2])
            prv = [x for x in fev if x[2] <= big[0]]
            nxt = [x for x in fev if x[1] >= big[1]]
            note = "%s→%s" % (short(prv[-1][0]) if prv else "?", short(nxt[0][0]) if nxt else "?")
            print("%d.%-3d %10.1f %9.1f %8.1f %10.1f %9.0f%% %12.1f  %s" % (
                fi, si, tot / 1e3, con / 1e3, tls / 1e3, idle / 1e3,
                100.0 * idle / tot, big[2] / 1e3, note))
    n = len(frames) if only is None else len(frames)
    if csvout:
        import csv as _csv
        with open(csvout, "w", newline="") as fh:
            w = _csv.writer(fh)
            w.writerow(["frame", "seg", "slot", "span_us", "own_us", "gap_us", "contend_us",
                        "tool_us", "idle_us", "big_gap_us", "n_gap"])
            for r in csvrows:
                slot = DL_ORDER[r["seg"]] if r["seg"] < len(DL_ORDER) else -1
                w.writerow([r["frame"], r["seg"], slot, "%.1f" % r["span"], "%.1f" % r["own"],
                            "%.1f" % r["gap"], "%.1f" % r["cont"], "%.1f" % r["tool"],
                            "%.1f" % r["idle"], "%.1f" % r["big"], r["ngap"]])
        print("\nCSV -> %s（%d 行；seg=帧内该链第几根槽，DL 固定 7 根，slot 列已按 dddsuudddd 翻成真实槽号）"
              % (csvout, len(csvrows)))
    if agg["gap"]:
        print("\n== 合计（%s 槽，n=%d 帧）: 间隙 %.1fµs/槽 = 争用 %.1f + 工装 %.1f + **真空闲 %.1f** ⇒ %s" % (
            ("全部" if only is None else ",".join(str(x) for x in sorted(only))), n,
            agg["gap"] / 1e3 / n, agg["con"] / 1e3 / n, agg["tls"] / 1e3 / n, agg["idle"] / 1e3 / n,
            "争用为主（排程/配额）" if agg["con"] > agg["idle"] else "**真空闲为主（依赖/供数/launch 尾巴）**"))
    if only is not None:
        print("\n== 最大缺口窗口里 GPU 上到底在跑什么（top %d，按时长）==" % top)
        cnt = collections.Counter(); dur = collections.Counter()
        for fi, fr in enumerate(frames):
            fev = [x for x in mine if fr[0][0] <= x[1] <= fr[-1][1]]
            fu = uni(fev)
            g = sorted(((fu[i][0] - fu[i - 1][1], i) for i in range(1, len(fu))), reverse=True)
            cuts = set(i for _, i in g[:nsl - 1])
            segs, cc = [], [0]
            for i in range(1, len(fu)):
                if i in cuts:
                    segs.append(cc); cc = [i]
                else:
                    cc.append(i)
            segs.append(cc)
            for si, sg in enumerate(segs):
                if si not in only:
                    continue
                t0, t1 = fu[sg[0]][0], fu[sg[-1]][1]
                gu = uni([x for x in fev if t0 <= x[1] <= t1])
                gaps = [(gu[i - 1][1], gu[i][0], gu[i][0] - gu[i - 1][1]) for i in range(1, len(gu))]
                if not gaps:
                    continue
                a, b, _ = max(gaps, key=lambda x: x[2])
                for n, s, e, st_ in ev:
                    if cls(n) == chan:
                        continue
                    lo, hi = max(s, a), min(e, b)
                    if hi > lo:
                        cnt[short(n)] += 1; dur[short(n)] += (hi - lo) / 1e3
        for k, v in dur.most_common(top):
            print("  %-28s 覆盖 %6.1f µs/槽  (n=%d)" % (k, v / max(1, len(frames)), cnt[k]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
