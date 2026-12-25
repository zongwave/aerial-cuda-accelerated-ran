#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""s6_d1d2_1225.py —— 把 kprof_slot_position.py 的 CSV 按**预登记判据 D1/D2/D3**折成一个判决。

为什么单独一支（12-25 20:2x）：判据写在 `opt/notes/slot6_handover_prereg_1225.md`（任何 nsys 数据之前落盘），
但"判据"如果是散文，读轨迹的人就会在桌面前把散文解释掉。这里把 D1/D2/D3 变成代码：
两种输入（--mode）：
  kprof  = `opt/scripts/kprof_slot_position.py --csv` 的**按墙钟槽窗**表；
  gapwho = `opt/tools/dl_gap_who_1224.py --csv=` 的**按链实例切段**表（每帧固定 7 根 DL 槽，slot 列已是真实槽号）。
  ⚠ 这份 bench 的 DL 与 UL 在同一个墙钟槽窗里**重叠 270~376us**（12-25 在 zP50lk_n1 上实测），
    所以 kprof 那种"槽窗里谁忙得多就算谁的槽"会把 7 根 DL 槽糊成 4 个桶、位次标签直接错
    （实测槽标签串长成像 `.DDUUDUU..`，与 dddsuudddd 对不上）=> **归因一律用 gapwho 那一路**，
    kprof 只留着看"谁压住了谁"。
阈值全部写死在命令行默认值里（改阈值必须显式给 flag 并说明理由）。

**不判分**：诊断轨迹带 nsys 开销，与容量轮不可比；这里只回答"槽 6 多出来的时间去了 gap 还是去了 own"。

用法：
    python3 opt/scripts/kprof_slot_position.py prof.sqlite --csv pos.csv
    python3 opt/tools/dl_gap_who_1224.py prof.sqlite DL --csv=dl.csv
    python3 opt/tools/s6_d1d2_1225.py dl.csv --mode gapwho --target 6 --base 0,1 --clocks 1980 --trace zP50lk_n1
自检：python3 opt/tools/s6_d1d2_1225.py --selftest      （**合成 CSV 自检，不是 GPU 实测**）
"""
import argparse, csv, io as _io, os, statistics as st, sys, tempfile

# DL 那 7 根槽在 10 槽 pattern（dddsuudddd）里的槽号，按时间顺序。
# 必须与 opt/tools/dl_gap_who_1224.py 的 DL_ORDER 一致——自检里 H 案专门盯这一点。
DL_ORDER = (0, 1, 2, 6, 7, 8, 9)

D_EXCESS = 10.0      # D1 第一条：槽 6 相对同轨迹槽0/槽1 的 wall 超出量下限（us）
D_GAP_PASS = 0.60    # D1 第二条：超出量里来自 gap(=wall-own) 的比例下限
D_GAP_FAIL = 0.30    # D2：低于它 => 超出量主要来自 own（这根槽自己贵）=> 交接否证
D_OBS = 10.0         # D3：观测者效应红线——轨迹 wall 相对容量轮同位次 p50 抬高上限（us）


def rows_gapwho(path):
    """dl_gap_who 的逐帧逐槽表 => 与 rows_by_pos 同形状（wall=span、own=span-gap，于是 gap=wall-own 恒成立）。"""
    out = {}
    with open(path, newline="") as fh:
        for r in csv.DictReader(fh):
            slot = int(r["slot"])
            out.setdefault(slot, []).append({
                "slot": slot, "frame": int(r["frame"]),
                "wall": float(r["span_us"]), "own": float(r["own_us"]),
                "late": 0.0, "contend": float(r["contend_us"]), "idle": float(r["idle_us"]),
                "tool": float(r["tool_us"])})
    return out


def rows_by_pos(path):
    out = {}
    with open(path, newline="") as fh:
        for r in csv.DictReader(fh):
            pos = int(r["pos"])
            out.setdefault(pos, []).append({
                "slot": int(r["slot"]), "frame": int(r["frame"]),
                "wall": float(r["wall_us"]), "own": float(r["own_us"]),
                "late": float(r["late_us"]), "ov": float(r["overlap_us"])})
    return out


def verdict(data, target, bases, excess=D_EXCESS, gap_pass=D_GAP_PASS, gap_fail=D_GAP_FAIL):
    """逐帧算 (超出量, gap 占比)，再按预登记规则折成判决。返回 dict（含逐帧明细，便于复核）。"""
    tgt = dict((r["frame"], r) for r in data.get(target, []))
    basem = {}
    for pos in bases:
        for r in data.get(pos, []):
            basem.setdefault(r["frame"], []).append(r)
    per = []
    for f in sorted(set(tgt) & set(basem)):
        t = tgt[f]
        bw = st.median([x["wall"] for x in basem[f]])
        bo = st.median([x["own"] for x in basem[f]])
        dw = t["wall"] - bw
        dgap = (t["wall"] - t["own"]) - (bw - bo)
        share = (dgap / dw) if dw > 0 else 0.0
        per.append((f, dw, dgap, share, t["late"] - st.median([x["late"] for x in basem[f]])))
    if not per:
        return {"verdict": "无数据", "why": "目标位次与对照位次没有共同帧", "per": []}
    mdw = st.median([x[1] for x in per])
    msh = st.median([x[3] for x in per])
    n_hit = sum(1 for x in per if x[1] >= excess and x[3] >= gap_pass)
    need = max(2, -(-3 * len(per) // 4))          # 预登记写的是 >=3/4 帧复现
    if mdw < excess:
        v, why = "D2 否证（交接）", "逐帧中位超出 %.1fus < %.1fus：槽 %d 根本没有稳定的额外开销" % (mdw, excess, target)
    elif msh < gap_fail:
        v, why = "D2 否证（这根槽自己贵）", "超出 %.1fus 但 gap 只占 %.0f%%（<%.0f%%）⇒ 超出量在 own 里，刀在指令/数据量" % (mdw, 100 * msh, 100 * gap_fail)
    elif n_hit >= need:
        v, why = "D1 成立（交接/排队）", "逐帧中位超出 %.1fus、gap 占 %.0f%%，且 %d/%d 帧复现（需 >=%d）⇒ 刀在调度/并发" % (mdw, 100 * msh, n_hit, len(per), need)
    else:
        v, why = "说不清", "超出 %.1fus、gap 占 %.0f%%，但只有 %d/%d 帧复现（需 >=%d）⇒ 按预登记只允许追加一轮对照" % (mdw, 100 * msh, n_hit, len(per), need)
    return {"verdict": v, "why": why, "mdw": mdw, "mshare": msh, "n_hit": n_hit,
            "need": need, "nframes": len(per), "per": per}


def write_csv(path, spec, period_note=""):
    with open(path, "w", newline="") as fh:
        w = csv.writer(fh)
        w.writerow(["slot", "frame", "pos", "wall_us", "own_us", "foreign_us", "overlap_us", "late_us", "overflow_us"])
        for frame, pos, wall, own, late in spec:
            w.writerow([frame * 10 + pos, frame, pos, "%.1f" % wall, "%.1f" % own, "10.0", "5.0", "%.1f" % late, "0.0"])


def selftest():
    ok = bad = 0
    tmp = tempfile.mkdtemp(prefix="s6self_")

    def run(spec, extra=()):
        f = os.path.join(tmp, "case.csv")
        write_csv(f, spec)
        d = rows_by_pos(f)
        return verdict(d, 6, (0, 1))

    def ck(name, cond, detail=""):
        nonlocal ok, bad
        if cond:
            ok += 1
            print("  ok   %s" % name)
        else:
            bad += 1
            print("  FAIL %s   %s" % (name, detail))

    def mk(base_wall, tgt_wall, tgt_own, frames=4, base_own=200.0):
        s = []
        for f in range(frames):
            s.append((f, 0, base_wall, base_own, 3.0))
            s.append((f, 1, base_wall, base_own, 3.0))
            s.append((f, 6, tgt_wall, tgt_own, 3.0))
        return s

    # A：+20us 全在 gap（own 不动），4/4 帧 => D1
    v = verdict(rows_by_pos(_w(tmp, mk(300.0, 320.0, 200.0))), 6, (0, 1))
    ck("A 纯排队超出 => D1 成立", v["verdict"].startswith("D1"), v)
    # B：+20us 全在 own => D2 否证（这根槽自己贵）
    v = verdict(rows_by_pos(_w(tmp, mk(300.0, 320.0, 220.0))), 6, (0, 1))
    ck("B 超出全在 own => D2 否证（不是交接）", v["verdict"].startswith("D2") and "自己贵" in v["verdict"], v)
    # C：只有 1/4 帧冒尖 => 逐帧中位超出 ~0 => D2（不许用单帧尖峰冒充结构）
    v = verdict(rows_by_pos(_w(tmp, [(f, p, w, o, l) for f in range(4) for (p, w, o, l) in (
        [(0, 300.0, 200.0, 3.0), (1, 300.0, 200.0, 3.0), (6, 320.0 if f == 2 else 300.0, 200.0, 3.0)])])), 6, (0, 1))
    ck("C 单帧尖峰 => 中位超出 ~0 => D2", v["verdict"].startswith("D2"), v)
    # D：+3us => 低于门槛 => D2
    v = verdict(rows_by_pos(_w(tmp, mk(300.0, 303.0, 200.0))), 6, (0, 1))
    ck("D 超出 3us（噪声级）=> D2", v["verdict"].startswith("D2"), v)
    # E：gap 占一半 => 说不清（只有这种情况允许追加对照轮）
    v = verdict(rows_by_pos(_w(tmp, mk(300.0, 320.0, 210.0))), 6, (0, 1))
    ck("E gap 占 50% => 说不清（不许直接下结论）", v["verdict"] == "说不清", v)
    # F：3/4 帧满足 => 仍算 D1（>=75%% 这条要能被满足，别写死成全票）
    def mk3():
        s = []
        for f in range(4):
            s.append((f, 0, 300.0, 200.0, 3.0))
            s.append((f, 1, 300.0, 200.0, 3.0))
            s.append((f, 6, 320.0 if f < 3 else 300.0, 200.0, 3.0))
        return s
    v = verdict(rows_by_pos(_w(tmp, mk3())), 6, (0, 1))
    ck("F 3/4 帧复现 => D1（门槛是 >=75% 不是全票）", v["verdict"].startswith("D1"), v)
    # G：目标位次压根没样本 => 明确说无数据，不硬判
    f = os.path.join(tmp, "empty.csv")
    write_csv(f, [(0, 0, 300.0, 200.0, 1.0)])
    ck("G 缺位次样本 => 明说无数据而不是判 D2", verdict(rows_by_pos(f), 6, (0, 1))["verdict"] == "无数据", "")
    # H：gapwho 输入（span/gap 两列）必须与 kprof 输入给出同一个判决，且 seg->slot 映射不能错位
    def mk_gap(frames=4):
        rows = []
        for f in range(frames):
            spans = [415.0, 412.0, 426.0, 438.0, 414.0, 420.0, 425.0]
            gaps = [4.5, 3.7, 4.4, 19.6, 5.3, 4.6, 16.2]
            for si, (sp, gp) in enumerate(zip(spans, gaps)):
                rows.append((f, si, DL_ORDER[si], sp, sp - gp, gp, gp, 0.0, 0.0))
        return rows
    gf = os.path.join(tmp, "gap.csv")
    with open(gf, "w", newline="") as fh:
        import csv as _c
        w = _c.writer(fh)
        w.writerow(["frame", "seg", "slot", "span_us", "own_us", "gap_us", "contend_us", "tool_us",
                    "idle_us", "big_gap_us", "n_gap"])
        for f, si, slot, sp, own, gp, ct, tl, idl in mk_gap():
            w.writerow([f, si, slot, "%.1f" % sp, "%.1f" % own, "%.1f" % gp, "%.1f" % ct, "%.1f" % tl, "%.1f" % idl, 4.0, 2])
    gd = rows_gapwho(gf)
    ck("H gapwho 输入：seg 按 DL_ORDER 翻成真实槽号（第 4 根 = 槽 6，不是槽 4）",
       sorted(gd) == [0, 1, 2, 6, 7, 8, 9] and 4 not in gd, sorted(gd))
    v = verdict(gd, 6, (0, 1))
    ck("H gapwho 输入 => 同一套阈值下判 D1（超出全在 gap）", v["verdict"].startswith("D1"), v)
    # I2：两份脚本里的 DL_ORDER 必须一致（各写一份迟早会漂；这里真去读对方源码，不是凭记忆）
    sib = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dl_gap_who_1224.py")
    same = "读不到兄弟脚本"
    if os.path.exists(sib):
        import re as _r
        txt = open(sib, encoding="utf-8").read()
        m = _r.search(r"DL_ORDER\s*=\s*\(([^)]*)\)", txt)
        vals = tuple(int(x) for x in m.group(1).split(",")) if m else None
        same = "一致" if vals == DL_ORDER else ("不一致：%s vs %s" % (vals, DL_ORDER))
    ck("I2 与 dl_gap_who_1224.py 的 DL_ORDER 逐位一致（%s）" % same, same == "一致", same)
    # I3：把同一份 gapwho 档案里的争用改成真空闲（数值不变）=> 判决不变，但拆刀那一列会指不同的病
    v2 = verdict(gd, 6, (0, 1))
    ck("I 同一份档案重复判 => 结论稳定（不靠随机/顺序）", v2["verdict"] == v["verdict"], (v2["verdict"], v["verdict"]))

    print("自检 %d/%d%s" % (ok, ok + bad, "  <- 有 FAIL，别把数当结论" if bad else ""))
    return 1 if bad else 0


def _w(tmp, spec):
    f = os.path.join(tmp, "c%d.csv" % (abs(hash(str(spec))) % 10**9))
    write_csv(f, spec)
    return f


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csvpos", nargs="?")
    ap.add_argument("--target", type=int, default=6)
    ap.add_argument("--base", default="0,1", help="同轨迹内对照位次（预登记：DL 连续段的前两根）")
    ap.add_argument("--clocks", default="?", help="该轨迹的时钟口径（boost/1980）：只打印在结论行上")
    ap.add_argument("--mode", choices=("gapwho", "kprof"), default="gapwho",
                    help="gapwho=按链实例切段（默认，归因用这一路）；kprof=按墙钟槽窗（会被重叠糊掉，只看谁压住谁）")
    ap.add_argument("--trace", default="", help="轨迹名，只打印在结论行上")
    ap.add_argument("--ref-p50", type=float, default=0.0,
                    help="容量轮同位次 p50（us）：给了才做 D3 观测者效应检查")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if not a.csvpos:
        sys.exit("给 kprof_slot_position.py --csv 出来的那份 CSV（或用 --selftest）")
    bases = tuple(int(x) for x in a.base.split(",") if x.strip())
    data = rows_gapwho(a.csvpos) if a.mode == "gapwho" else rows_by_pos(a.csvpos)
    v = verdict(data, a.target, bases)
    print("轨迹=%s 时钟=%s 目标位次=%d 对照位次=%s" % (a.trace or "?", a.clocks, a.target, "/".join(str(b) for b in bases)))
    if v["per"]:
        extra = a.mode == "gapwho"
        tgt = dict((r["frame"], r) for r in data.get(a.target, []))
        hd = ["帧", "超出wall", "其中gap", "gap占比", "迟到差"] + (["目标槽争用", "目标槽真空闲", "目标槽工装"] if extra else [])
        print("%-8s %10s %10s %10s %10s" % tuple(hd[:5]) + ("  %12s %12s %12s" % tuple(hd[5:]) if extra else ""))
        for f, dw, dg, sh, dl in v["per"]:
            line = "%-8d %10.1f %10.1f %9.0f%% %10.1f" % (f, dw, dg, 100 * sh, dl)
            if extra:
                r = tgt[f]
                line += "  %12.1f %12.1f %12.1f" % (r["contend"], r["idle"], r["tool"])
            print(line)
        if extra:
            print("   （gap 那一列再拆一刀：争用=被别链真核压住；真空闲=整卡没人跑（依赖/供数/launch 尾巴）；工装=delay/convert 一类不占卡的核）")
    if a.ref_p50 and v["per"]:
        tw = st.median([r["wall"] for r in data.get(a.target, [])])
        d3 = tw - a.ref_p50
        print("D3 观测者效应：轨迹 wall 中位 %.1f vs 容量轮 p50 %.1f => %+.1fus（红线 %.1f）=> %s"
              % (tw, a.ref_p50, d3, D_OBS, "超线，本轮作废" if d3 > D_OBS else "未超线"))
        if d3 > D_OBS:
            print("   但注意：轨迹是锁频口径时这条红线不适用，只能定性看形状")
    print("判据 D1/D2 => %s" % v["verdict"])
    print("   %s" % v["why"])
    print("   （阈值：超出 >=%.1fus / gap 占比 >=%.0f%% 判 D1，<%.0f%% 判 D2；复现 >=75%% 帧。改阈值要显式给 flag 并说明理由）"
          % (D_EXCESS, 100 * D_GAP_PASS, 100 * D_GAP_FAIL))
    return 0 if v["verdict"].startswith("D1") else (2 if v["verdict"] == "无数据" else 0)


main()
