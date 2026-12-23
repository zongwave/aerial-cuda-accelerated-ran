#!/usr/bin/env python3
"""nsys sqlite => **按帧内位次**摊 per-kernel 账：同一份 workload 的 7 根 DL 槽，差距长在哪一格。

为什么需要它（12-23 07:4x）：容量档案只有 28 个 per-slot 墙钟，而 `vectors-50.yaml` 里
7 根 DL 槽加载**同一个 h5** ⇒ 位次之间的 med 差 22.5us 只能是排程/争用/相位。这一支把轨迹
切成"帧 x 槽位"，对每个位次算：自己人干了多久(own)、被外来 kernel 压住多久(foreign/overlap)、
以及**每个 kernel 的排队延迟**（实际开跑 - 槽窗口起点）——后者才是争用的正身。

口径与坑：
  * 槽号 = floor((t - t0)/period)，period 默认 1ms（CMCC 槽宽）；t0 取**最早**的 pacing/anchor kernel。
    分段是否干净看打印的"每槽起点数的分布"和"帧内标签串"（应当长得像 UUDDDDDDDS 或 DDDSUUDDDD）。
  * 链归属按 kernel 名投票（pusch/prach/pdsch/ldlc...），**打印出来供人核对**，不猜。
  * 超过 --max-dur 的 kernel（默认 5ms）判成"非每槽工作"（例如跑分前的 convert_kernel 48ms）⇒ 剔除并计数。
  * 只做摊账，**不判分**：这里的墙钟带着 nsys 开销，绝不能与容量轮比。
用法：python3 kprof_pos_1223.py <prof.sqlite> [--period 1e6] [--worst 3] [--top 8] [--csv out.csv]
"""
import argparse, sqlite3, statistics as st, sys
from collections import defaultdict, Counter

DLKEY = ("pdsch", "pbch", "ssb", "crcdown", "crcdownlink", "crc_down", "downlink", "fused_dl", "dlratematching",
         "pdcch", "tx_beam", "ldpc_encode", "crc::crcdownlink")
ULKEY = ("pusch", "ldpc2", "ldpc_decode", "ul_", "uplink", "harq", "puschrx", "channel_eq", "ch_est",
         "noise_intf", "dft_sofdm", "eqmmse", "de_rate", "soft_demod", "llr")
PRKEY = ("prach",)
PACE = ("delay_kernel_us", "delay_ns_wait_until", "get_ptimer")


def union(iv):
    """区间并集长度（ns）。"""
    if not iv:
        return 0, []
    iv = sorted(iv)
    out, cs, ce = [], iv[0][0], iv[0][1]
    for s, e in iv[1:]:
        if s > ce:
            out.append((cs, ce)); cs, ce = s, e
        else:
            ce = max(ce, e)
    out.append((cs, ce))
    return sum(e - s for s, e in out), out


def inter(a, b):
    i = j = tot = 0
    while i < len(a) and j < len(b):
        s, e = max(a[i][0], b[j][0]), min(a[i][1], b[j][1])
        if e > s:
            tot += e - s
        if a[i][1] < b[j][1]:
            i += 1
        else:
            j += 1
    return tot


def chain_of(name):
    n = name.lower()
    if any(k in n for k in PACE):
        return "pacing"
    if any(k in n for k in PRKEY):
        return "prach"
    if any(k in n for k in ULKEY):
        return "ul"
    if any(k in n for k in DLKEY):
        return "dl"
    return "?"


def _noop():
    pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("db")
    ap.add_argument("--period", type=int, default=1_000_000, help="槽宽 ns（CMCC 1ms），仅 --seg time 时用")
    ap.add_argument("--seg", choices=("tick", "time"), default="tick",
                    help="tick=用 pacing kernel 当槽时钟（抗漂移，默认）；time=按绝对时间桶")
    ap.add_argument("--anchor", default="delay_ns_wait_until",
                    help="槽时钟 kernel 名正则（tick 模式）。候选见打印的 anchor 排名")
    ap.add_argument("--slots-per-frame", type=int, default=10)
    ap.add_argument("--max-slot", type=int, default=2_000_000,
                    help="槽内 DL 跨度超过它判为截断/预热槽，剔除并计数")
    ap.add_argument("--budget", type=float, default=0.0,
                    help="该链每槽预算 us（CMCC 配置里的数，别为了好看改它）；0=不打印余量列")
    ap.add_argument("--incl-pace", action="store_true",
                    help="把 pacing 自旋 kernel 也算进 foreign（默认不算：它在等，不占 SM）")
    ap.add_argument("--max-dur", type=int, default=5_000_000, help="超过则判为非每槽工作，剔除")
    ap.add_argument("--frames", type=int, default=0, help="只看前 N 帧（0=全部）")
    ap.add_argument("--top", type=int, default=8)
    ap.add_argument("--csv", default="")
    a = ap.parse_args()

    c = sqlite3.connect("file:%s?mode=ro" % a.db, uri=True)
    S = dict(c.execute("select id,value from StringIds"))
    tab = "CUPTI_ACTIVITY_KIND_CONCURRENT_KERNEL"
    if not any(r[0] == tab for r in c.execute("select name from sqlite_master where type='table'")):
        tab = "CUPTI_ACTIVITY_KIND_KERNEL"
    q = ("select start, end, streamId, coalesce(demangledName, shortName, -1), gridX, gridY, gridZ, "
         "greenContextId from %s order by start" % tab)
    K, skip = [], 0
    for s, e, strm, nid, gx, gy, gz, gctx in c.execute(q):
        nm = S.get(nid, "?")
        if e - s > a.max_dur:
            skip += 1
            continue
        K.append((s, e, strm, nm, (gx or 1) * (gy or 1) * (gz or 1), gctx or 0))
    if not K:
        sys.exit("no kernel rows in %s (%s)" % (a.db, tab))
    print("轨迹：%s  表=%s  kernel 记录=%d（剔除超长 %d 条）  跨度=%.1f ms"
          % (a.db, tab, len(K), skip, (max(k[1] for k in K) - K[0][0]) / 1e6))

    # --- 链归属：**逐 kernel 按名字判**（老轨迹里 pacing 和 DL 挤在同一条 stream 上，
    #     按 stream 投票会把 delay_ns_wait_until 的"等待时间"算成 DL 的忙，账就废了）---
    K2 = [(s, e, strm, nm, g, gc, chain_of(nm)) for (s, e, strm, nm, g, gc) in K]
    schain = {}
    for k in K2:
        schain.setdefault(k[2], Counter())[k[6]] += 1
    print("--- stream 上出现过哪些链（仅报表；真正判链按 kernel 名逐条）---")
    for s in sorted(schain):
        print("  stream %-5d %s" % (s, dict(schain[s])))
    unk = Counter(k[3][:56] for k in K2 if k[6] == "?")
    if unk:
        print("\n⚠ 名字没归类的 kernel（top，影响判链 ⇒ 需要就把关键字加进 DLKEY/ULKEY）：")
        for nm, n in unk.most_common(8):
            print("   %5d  %s" % (n, nm))
    K = K2

    # --- 槽时钟：pacing kernel 每槽一次 => 用它当刻度，抗 pacing 漂移（12-23 在 K=12 稳态轨迹上验出来的）---
    import re as _re
    pace_cands = defaultdict(list)
    for k in K:
        if chain_of(k[3]) == "pacing":
            pace_cands[k[3].split("(")[0]].append(k[0])
    if pace_cands:
        print("\n--- pacing 候选槽时钟（名字 => 次数；选『每槽一次』那个）---")
        for nm, ts in sorted(pace_cands.items(), key=lambda x: -len(x[1])):
            ts.sort()
            gaps = [ts[i + 1] - ts[i] for i in range(len(ts) - 1)]
            med = st.median(gaps) if gaps else 0
            print("  %-42s n=%-6d 间隔 med=%.3f ms  CV=%.2f" % (nm[:42], len(ts), med / 1e6,
                  (st.pstdev(gaps) / st.mean(gaps)) if len(gaps) > 1 and st.mean(gaps) else 0))
    rx = _re.compile(a.anchor)
    ticks = sorted(k[0] for k in K if rx.search(k[3]))
    if a.seg == "tick" and len(ticks) >= a.slots_per_frame:
        t0 = ticks[0]
        bounds = ticks + [ticks[-1] + a.period]
        slots = defaultdict(list)
        for k in K:
            i = max(j for j in range(len(bounds) - 1) if bounds[j] <= k[0]) if k[0] >= bounds[0] else -1
            if i >= 0:
                slots[i].append(k)
        print("\n--- 分段：tick 模式，槽时钟=/%s/ 共 %d 个刻度 ⇒ %d 槽（t0 取第 1 个刻度）---"
              % (a.anchor, len(ticks), len(slots)))
    else:
        if a.seg == "tick":
            print("\n⚠ tick 模式拿不到足够刻度（/%s/ 只有 %d 个）⇒ 退回 time 模式，位次可能被漂移糊掉" % (a.anchor, len(ticks)))
        t0 = min(k[0] for k in K)
        slots = defaultdict(list)
        for k in K:
            slots[(k[0] - t0) // a.period].append(k)
        print("\n--- 分段：time 模式，槽宽 %.3f ms ---" % (a.period / 1e6))
    perframe = a.slots_per_frame
    _b = locals().get("bounds")

    def w0_of(i):
        return _b[i] if (a.seg == "tick" and _b) else t0 + i * a.period

    labels, fill = {}, []
    for idx in sorted(slots):
        sec = Counter()
        for k in slots[idx]:
            if k[6] != "pacing":
                sec[k[6]] += (k[1] - k[0])
        labels[idx] = sec.most_common(1)[0][0] if sec else "pacing"
        fill.append(len(slots[idx]))
    idxs = sorted(slots)
    f0 = min(idxs) // perframe
    seq = "".join({"dl": "D", "ul": "U", "prach": "P", "pacing": ".", "?": "?"}[labels[i]] for i in idxs)
    print("  槽数=%d  每槽记录数 min/med/max = %d/%d/%d" % (len(idxs), min(fill), int(st.median(fill)), max(fill)))
    print("  槽标签串：%s" % seq)
    print("  （期望每帧形如 UUDDDDDDDS 或 DDDSUUDDDD；P=PRACH 槽 . = 只有 pacing ? = 名字没归类）")
    nf = a.frames or (max(idxs) // perframe - f0 + 1)
    print("  取前 %d 帧\n" % nf)

    # --- 按位次摊账（只看 DL 槽）---
    rows = defaultdict(list)
    dropped = []
    for idx in idxs:
        f = idx // perframe - f0
        if f < 0 or f >= nf:
            continue
        if labels[idx] != "dl":
            continue
        pos = idx % perframe
        w0 = w0_of(idx)
        own = [(k[0], k[1]) for k in slots[idx] if k[6] == "dl"]
        fr = [(k[0], k[1]) for k in slots[idx]
              if k[6] != "dl" and (a.incl_pace or k[6] != "pacing")]
        ob, oui = union(own)
        fb, fui = union(fr)
        ov = inter(oui, fui)
        wall = max(k[1] for k in own) - min(k[0] for k in own)  # 真跨度=最晚结束-最早开始（别再写成解包，踩过坑）
        late = (min(s for s, _ in own) - w0) / 1e3
        if wall > a.max_slot:
            dropped.append((idx, wall / 1e3))
            continue
        rows[pos].append(dict(idx=idx, frame=f, wall=wall, own=ob, fr=fb, ov=ov, late=late,
                              over=sum(max(0, e - (w0 + a.period)) for _, e in own) / 1e3))
    if dropped:
        print("  剔除 %d 个槽（DL 跨度 > %.1f ms：截断槽/预热/尾巴，不参与位次统计）：%s"
              % (len(dropped), a.max_slot / 1e6, ", ".join("#%d(%.1fms)" % d for d in dropped[:6])))
    if not rows:
        sys.exit("没切出任何 DL 槽 ⇒ 分段或命名归类不对，别信这张表")

    print("--- 每个 DL 位次的账（us；own=自己人忙，foreign=外来忙，ov=被压住，late=首 kernel 迟到）---")
    print("%-6s %5s %8s %8s %8s %8s %8s %8s %8s" % ("位次", "n", "wall", "own", "foreign", "ov", "late", "余量", "跨槽溢出"))
    print("       （wall-own = 槽内空转/排队；ov = 被外来链压住的时间；late = 首个 DL kernel 相对槽起点迟到）")
    base = {}
    for pos in sorted(rows):
        R = rows[pos]
        med = lambda k: st.median([r[k] for r in R]) / 1e3
        base[pos] = med("wall")
        print("%-6d %5d %8.1f %8.1f %8.1f %8.1f %8.1f %8s %8.1f"
              % (pos, len(R), med("wall"), med("own"), med("fr"), med("ov"), med("late"),
                 ("%+.1f" % (a.budget - med("wall"))) if a.budget else "-", med("over")))
    worst = max(base, key=lambda p: base[p]); best = min(base, key=lambda p: base[p])
    print("\n  最贵位次 = %d（med wall %.1f）  最便宜 = %d（%.1f）  ⇒ 可争取的排程差 %.1f us"
          % (worst, base[worst], best, base[best], base[worst] - base[best]))

    # --- per-kernel：位次 vs 最便宜位次的差 + 排队延迟 ---
    per = defaultdict(lambda: defaultdict(list))
    for pos in rows:
        for r in rows[pos]:
            idx = r["idx"]
            for k in slots[idx]:
                if k[6] != "dl":
                    continue
                key = k[3][:60]
                per[key][pos].append((k[0], k[1], k[0] - w0_of(idx)))
    print("\n--- DL kernel 中『最贵位次比最便宜位次慢得多』的排名（med 时长 us；n=每位次样本数）---")
    print("    ratio 一列是**判 DVFS 的钥匙**：若所有 kernel 的 ratio 都挤在同一个数附近（比如齐刷刷 1.05）")
    print("    ⇒ 是**帧内功率下沉掉频**（每个 kernel 按比例变慢，刀不在排程）；若只有个别 kernel ratio 高、")
    print("    其余 ~1.00 ⇒ 是**那个 kernel 被抢占/争 SM**（刀在排程或该 kernel 本身）。")
    d = []
    for key, m in per.items():
        if len(m) < 2 or worst not in m or best not in m:
            continue
        aw = st.median([x[1] - x[0] for x in m[worst]]) / 1e3
        ab = st.median([x[1] - x[0] for x in m[best]]) / 1e3
        d.append((aw - ab, aw, ab, key, len(m[worst]), len(m[best])))
    d.sort(reverse=True)
    print("%8s %8s %8s %6s %6s %6s  %s" % ("差值", "最贵位次", "最便宜", "ratio", "n_w", "n_b", "kernel"))
    for dd, aw, ab, key, nw, nb in d[:a.top]:
        print("%8.1f %8.1f %8.1f %6.3f %6d %6d  %s" % (dd, aw, ab, (aw / ab) if ab else 0, nw, nb, key))
    biggest = max([abs(dd) for dd, aw, ab, key, nw, nb in d[:a.top]] or [0])
    if biggest < 5.0:
        print("  ⇒ 位次差最大只有 %.1fus（<5us，在噪声内）⇒ **别解读 ratio**，这张表此刻没有信号" % biggest)
    rat = [aw / ab for dd, aw, ab, key, nw, nb in d[:a.top] if ab > 3.0]
    if len(rat) >= 3 and biggest >= 5.0:
        print("  ⇒ 前 %d 名 ratio：min %.3f / med %.3f / max %.3f（**离散度小=掉频，个别突出=抢占**）"
              % (len(rat), min(rat), st.median(rat), max(rat)))

    print("\n--- 谁压住了最贵位次：与外来链的重叠（us，med）---")
    fr_overlap = defaultdict(lambda: defaultdict(float))
    for r in rows[worst]:
        idx = r["idx"]
        w0, w1 = t0 + idx * a.period, t0 + (idx + 1) * a.period
        own = sorted([(k[0], k[1]) for k in slots[idx] if k[6] == "dl"])
        _, oui = union(own)
        for k in slots[idx]:
            if k[6] in ("dl", "pacing"):
                continue
            ov = inter(oui, [(k[0], k[1])])
            if ov:
                fr_overlap[k[6]][k[3][:58]] += ov / 1e3
    for ch in sorted(fr_overlap, key=lambda c: -sum(fr_overlap[c].values())):
        tot = sum(fr_overlap[ch].values())
        print("  链 %s 合计重叠 %.1f us" % (ch, tot))
        for nm, v in sorted(fr_overlap[ch].items(), key=lambda x: -x[1])[:5]:
            print("      %8.1f us  %s" % (v, nm))
    if a.csv:
        import csv
        with open(a.csv, "w", newline="") as fh:
            w = csv.writer(fh)
            w.writerow(["slot", "frame", "pos", "wall_us", "own_us", "foreign_us", "overlap_us", "late_us", "overflow_us"])
            for pos in sorted(rows):
                for r in rows[pos]:
                    w.writerow([r["idx"], r["frame"], pos, "%.1f" % (r["wall"] / 1e3), "%.1f" % (r["own"] / 1e3),
                                "%.1f" % (r["fr"] / 1e3), "%.1f" % (r["ov"] / 1e3), "%.1f" % r["late"], "%.1f" % r["over"]])
        print("\nCSV ->", a.csv)


main()
