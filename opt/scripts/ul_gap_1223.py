#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ul_gap_1223.py —— 把一条链拆成**逐 slot 的 span = busy(并集) + 间隙**，回答"差口该找谁要"。

判分看的是 slot 的 span（该 slot 内首核起→末核止）。
  span = busy_union（同 slot 内多 stream 真并发 ⇒ 必须取区间并集）+ 间隙
  * busy_sum（各核耗时算术和）**会重复计数并发**，只能用来和老口径对账，不能当占用率用。
  * 间隙大 ⇒ 排布/依赖/供数；间隙≈0 ⇒ 差口就是真活，只能回 kernel 抠指令。

切分口径（与 bench 实测一致，不是猜的）：
  1) 先按"大缺口"切**帧**：本 bench 每帧之间隔 ~7 分钟（CPU 侧造数据），阈值取 1s，绝不误切；
  2) 帧内按最大的 (每帧 slot 数 - 1) 个缺口切 slot：UL=2（PUSCH1/PUSCH2）、DL=7、PRACH=1。
工装核（delay_*/convert_kernel/get_*/graphs_empty/*Rssi）一律剔除。

用法: ul_gap_1223.py <prof.sqlite> [UL|DL|PRACH] [--K=39] [--target=50] [--phase-gap-s=1]
"""
import sys, sqlite3, collections, statistics as st

UL = ("eqMmseSoftDemap", "ldpc2_", "windowedChEst", "noiseIntfEst", "chEstFilter", "eqMmseCoefComp",
      "rsrpMeas", "rssiMeas", "crcUplink", "de_rate_matching", "puschRx")
DL = ("fused_dl_rm", "fused_post_rm", "crcDownlink", "ldpc_encode", "fused_dmrs", "restructure_rate")
PR = ("prach_",)
SKIP = ("delay_", "convert_kernel", "get_sm_id", "get_ptimer", "graphs_empty", "memcpyRssi", "memsetRssi")
SPF = {"UL": 2, "DL": 7, "PRACH": 1}          # 每帧 slot 数（tdd dddsuudddd：7 DL + 1 S + 2 UL；PRACH 每帧 1）


def classify(n):
    if any(s in n for s in SKIP):
        return None
    if any(u in n for u in UL):
        return "UL"
    if any(d in n for d in DL):
        return "DL"
    if any(p in n for p in PR):
        return "PRACH"
    return "OTHER"


def short(n):
    return n.split("<")[0].split("::")[-1][:26]


def main():
    argv = sys.argv[1:]
    db = argv[0]
    chan = next((a for a in argv[1:] if a in ("UL", "DL", "PRACH")), "UL")
    def flag(name, cast):
        for a in argv[1:]:
            if a.startswith(name + "="):
                return cast(a.split("=", 1)[1])
        return None
    K, tgt, pgap = flag("--K", int), flag("--target", int) or 50, flag("--phase-gap-s", float) or 1.0
    c = sqlite3.connect(db)
    rows = c.execute("select s.value, k.start, k.end, k.streamId from CUPTI_ACTIVITY_KIND_KERNEL k "
                     "join StringIds s on s.id=k.demangledName order by k.start").fetchall()
    ev = [(n, s, e, st_) for n, s, e, st_ in rows if classify(n) == chan]
    if not ev:
        print("该通道没有 kernel 事件：%s" % chan)
        return 2
    streams = sorted(set(x[3] for x in ev))
    # 并集（全通道，用于并发膨胀比）
    def uni(evs):
        out = []
        for _, s, e, _ in sorted(evs, key=lambda x: x[1]):
            if out and s <= out[-1][1]:
                out[-1][1] = max(out[-1][1], e)
            else:
                out.append([s, e])
        return out
    U = uni(ev)
    ubus = sum(e - s for s, e in U)
    print("档案=%s 通道=%s 事件=%d stream=%d  并集busy=%.2fms  算术和=%.2fms  ⇒ 并发膨胀 %.2fx（算术和**不能**当占用率）" % (
        db.split("/")[-2], chan, len(ev), len(streams), ubus / 1e6, sum(x[2] - x[1] for x in ev) / 1e6, sum(x[2] - x[1] for x in ev) / ubus))
    # 1) 切帧
    frames, cur = [], [U[0]]
    for prev, seg in zip(U, U[1:]):
        if seg[0] - prev[1] > pgap * 1e9:
            frames.append(cur); cur = [seg]
        else:
            cur.append(seg)
    frames.append(cur)
    print("   切出 %d 帧（相位缺口阈值 %.1fs）；帧间缺口=%s" % (
        len(frames), pgap, " ".join("%.1fs" % ((frames[i][0][0] - frames[i - 1][-1][1]) / 1e9)
                                   for i in range(1, len(frames)))))
    # 2) 帧内切 slot
    nsl = SPF[chan]
    print("\n帧.slot  事件  span_us  busyU_us  busyS_us  间隙_us  占用%   最大单缺口_us@相位  落点(前核→后核)")
    recs = []
    for fi, fr in enumerate(frames):
        fev = [x for x in ev if fr[0][0] <= x[1] <= fr[-1][1]]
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
            t0 = fu[sg[0]][0]
            t1 = fu[sg[-1]][1]
            gev = [x for x in fev if t0 <= x[1] <= t1]
            gu = uni(gev)
            span = (t1 - t0) / 1e3
            bu = sum(e - s for s, e in gu) / 1e3
            bs = sum(x[2] - x[1] for x in gev) / 1e3
            idle = span - bu
            inner = sorted(((gu[i][0] - gu[i - 1][1], i) for i in range(1, len(gu))), reverse=True)
            if inner:
                big, bi = inner[0]
                prv = [x for x in gev if x[2] <= gu[bi - 1][1]]
                nxt = [x for x in gev if x[1] >= gu[bi][0]]
                ph = (gu[bi][0] - t0) / (t1 - t0) if t1 > t0 else 0
                note = "%s→%s @%.0f%%" % (short(prv[-1][0]) if prv else "?", short(nxt[0][0]) if nxt else "?", 100 * ph)
                bigus = big / 1e3
            else:
                bigus, note = 0.0, "-"
            recs.append(dict(f=fi, s=si, n=len(gev), span=span, bu=bu, bs=bs, idle=idle, big=bigus, note=note))
            print("%d.%d    %4d  %8.1f  %8.1f  %8.1f  %7.1f  %5.1f%%  %9.1f  %s" % (
                fi, si, len(gev), span, bu, bs, idle, 100 * bu / span, bigus, note))
    steady = [r for r in recs if r["f"] > 0] or recs
    med = lambda key, rs: st.median([r[key] for r in rs])
    print("\n== 汇总（µs/slot）==")
    print("  全部 %2d slot: span med=%7.1f max=%7.1f  busyU med=%7.1f  busyS med=%7.1f  间隙 med=%6.1f  占用 med=%.1f%%"
          % (len(recs), med("span", recs), max(r["span"] for r in recs), med("bu", recs), med("bs", recs),
             med("idle", recs), 100 * med("bu", recs) / med("span", recs)))
    print("  稳态 %2d slot: span med=%7.1f max=%7.1f  busyU med=%7.1f  busyS med=%7.1f  间隙 med=%6.1f  占用 med=%.1f%%"
          % (len(steady), med("span", steady), max(r["span"] for r in steady), med("bu", steady),
             med("bs", steady), med("idle", steady), 100 * med("bu", steady) / med("span", steady)))
    print("  帧0 vs 稳态 span：%+.1fus（>0 = 首帧台阶）" % (med("span", [r for r in recs if r["f"] == 0] or recs) - med("span", steady)))
    if K:
        b = med("bu", steady)
        idle = med("idle", steady)
        proj = b * tgt / K + idle
        print("  ⇒ 外推 K=%d：busyU≈%.1f + 间隙 %.1f ⇒ span≈%.1f（busyU 按 1/K 线性；间隙取稳态中位）" % (tgt, b * tgt / K, idle, proj))
        print("  ⚠ 若实测 span 明显高于此值 ⇒ 超线性部分来自争用/占用率，而不是间隙" )
    per = collections.defaultdict(lambda: [0, 0])
    for n, s_, e_, _ in ev:
        k = per[short(n)]
        k[0] += 1
        k[1] += e_ - s_
    nsl_tot = len(recs)
    print("\n逐 kernel（算术和/slot，n=总发射数；⚠含并发重复计数）：")
    for n, (cnt, dur) in sorted(per.items(), key=lambda x: -x[1][1]):
        print("  %-28s %8.1f  (n%d)" % (n, dur / 1e3 / nsl_tot, cnt))
    return 0


sys.exit(main())
