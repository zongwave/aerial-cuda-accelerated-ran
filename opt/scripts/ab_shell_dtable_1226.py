#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ab_shell_dtable_1226.py —— 同窗一对一 A/B（自研壳 vs 仓库壳）四发的**离线**判决表。

判据 = 出数**之前**落盘的 `opt/notes/ab_shell_window_1226_prereg.md` **D1~D7**，本脚本只做它的机械翻译：
  D1 逐发硬条件：`score_run.guard_verdict` + 逐通道样本数 28/4/4/4 + 逐 slot max + 余量复算
     （打分本体仍由 `score_run.py --need 1` 出，两枚壳**分开凑组**；本脚本只复述身份，不另立一套打分）；
  D2 主判据（配对）：Δc = median(自研两发 c.max) − median(仓库两发 c.max)，正 = 仓库壳读得更快；
     容差 = 自研壳六轮自身散布宽度（PDSCH 3.1 / PUSCH1 21.0 / PUSCH2 16.9 / PRACH 15.4µs，
     出处 = §5.5.63 预登记 P2 那四条带，同一批档案）；
  D3 序与窗的控制：同壳两发之差 |own1−own2|、|repo1−repo2| 逐通道印出；某通道同壳差 ≥ 该通道跨壳配对差
     ⇒ 该通道**不得**计入「壳有效应」（窗内自然漂移已大于壳差）。故判决同时印「未过滤」与「D3 过滤后」两版；
  D4 作废条件：任一发 GPU_GUARD_FAIL / 缺 result.json / 守卫不自证 / 四发没落在同一个 3 小时窗内；
  D5 顺带必须印的：每发最差余量与 binding 通道、守卫 on_target/other、窗口内 load5 min/avg/max、
     窗口内 SM 频率均值与最低（从本棒自带那条流水现算，不抄 ab_env.txt 的自述）。

三条纪律：**0 板窗**（只读档案）；**不改判据的字**（宽度、阈值是预登记的抄件，抄件与原文不一致时以原文为准并修脚本）；
**结论上限 D6** —— 最多说「同窗之内两壳读数的差是 Δ」，不得据此宣布 K=50 可否交付（那是用户裁定）。

用法：
    python3 opt/scripts/ab_shell_dtable_1226.py --root <root>            # 四发放同一 root
    ... --clocks <root>/clocks/gpu4.csv                                  # 缺省自动找
    ... --own1 T --repo1 T --own2 T --repo2 T                            # 覆盖轮名（仅用于对既有档案冒烟）
退出码：0=四发齐且同窗成立（判决另说）；2=D4 命中或缺档 ⇒ 别引用这批数。
"""
from __future__ import annotations

import argparse
import datetime as dt
import io
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import score_run                    # noqa: E402  身份/守卫与交付判据逐字同源
import cross_shell_check as xsc     # noqa: E402  逐通道统计行三级来源（仓库壳不落 summary 统计行）

CH = ("PDSCH", "PUSCH1", "PUSCH2", "PRACH")
# 抄件：预登记 D2 容差 = 自研壳六轮（12-25 17:36~21:24，6/6 PASS）自身 max 散布宽度
WIDTH = {"PDSCH": 3.1, "PUSCH1": 21.0, "PUSCH2": 16.9, "PRACH": 15.4}
NEED_N = {"PDSCH": 28, "PUSCH1": 4, "PUSCH2": 4, "PRACH": 4}
WINDOW_H = 3.0              # D4：四发必须落在同一个 3 小时窗内
TS = "%Y-%m-%dT%H:%M:%SZ"
LOGTXT = None           # main() 填：本棒批日志（load5 兜底来源）


def hr(t):
    print("\n" + "=" * 78 + "\n" + t + "\n" + "=" * 78)


def parse_env(path):
    """轮目录 ab_env.txt（本棒自带）：窗口起止 + 该窗口采样统计 + 收尾 load5。缺档返回 {}。"""
    if not os.path.isfile(path):
        return {}
    txt = io.open(path, encoding="utf-8", errors="replace").read()
    out = {}
    m = re.search(r"start_utc=(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\s+end_utc=(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)", txt)
    if m:
        f = lambda s: dt.datetime.strptime(s, "%Y-%m-%d %H:%M:%S").replace(tzinfo=dt.timezone.utc)
        out["t0"], out["t1"] = f(m.group(1)), f(m.group(2))
    for k, pat in (("sm_avg", r"sm_avg=([0-9.]+)"), ("sm_min", r"sm_min=([0-9.]+)"),
                   ("sm_max", r"sm_max=([0-9.]+)"), ("util_avg", r"util_avg=([0-9.]+)"),
                   ("w_avg", r"W_avg=([0-9.]+)"), ("temp_avg", r"temp_avg=([0-9.]+)")):
        mm = re.search(pat, txt)
        if mm:
            out[k] = float(mm.group(1))
    mm = re.search(r"clock_stream_zero_util=([0-9]+)/([0-9]+)", txt)
    if mm:
        out["z0"] = (int(mm.group(1)), int(mm.group(2)))
    mm = re.search(r"load5_at_end=([0-9.]+)", txt)
    if mm:
        out["load5_end"] = float(mm.group(1))
    return out


def load_clocks(path):
    """gpu4.csv → [(dt, sm_MHz, power_W, temp_C, util_pct)]；列头 ts_utc,gpu,sm,mem,util,power,temp,…"""
    rows = []
    if not path or not os.path.isfile(path):
        return rows
    with io.open(path, encoding="utf-8", errors="replace") as f:
        for ln in f:
            p = ln.rstrip("\n").split(",")
            if len(p) < 7 or not p[0].startswith("20"):
                continue
            try:
                t = dt.datetime.strptime(p[0], TS).replace(tzinfo=dt.timezone.utc)
                rows.append((t, float(p[2]), float(p[5]), float(p[6]), float(p[4])))
            except Exception:                                       # noqa: BLE001
                continue
    return rows


def win_stats(rows, t0, t1):
    sel = [r for r in rows if t0 <= r[0] <= t1]
    if not sel:
        return None
    sm = [r[1] for r in sel]
    util = [r[4] for r in sel]
    return {"n": len(sel), "sm_avg": sum(sm) / len(sm), "sm_min": min(sm), "sm_max": max(sm),
            "util_avg": sum(util) / len(util), "zero_util": sum(1 for u in util if u == 0),
            "w_avg": sum(r[2] for r in sel) / len(sel),
            "temp_avg": sum(r[3] for r in sel) / len(sel)}


def load5_window(root, tag, logtxt=None, env=None):
    """窗口内 load5 min/avg/max：优先轮目录 loadprofile.txt / gpu_watch.txt 的逐点采样，缺则回退统计行三元组。"""
    d = os.path.join(root, tag)
    for name in ("loadprofile.txt", "gpu_watch.txt"):
        p = os.path.join(d, name)
        if not os.path.isfile(p):
            continue
        vals = [float(m.group(1)) for m in re.finditer(
            r"load5=([0-9.]+)", io.open(p, encoding="utf-8", errors="replace").read())]
        if vals:
            return (min(vals), sum(vals) / len(vals), max(vals), "%s n=%d" % (name, len(vals)))
    # 自研壳 run31.sh 每轮只留一个 load5 采样点（so_attr 末行 wall=… load5=…），没有逐点流水；
    # 本棒能拿到的只有 开门值（批日志 gate 行）+ 收尾值（ab_env.txt）⇒ 照实写"只有两点"，不编 min/avg/max。
    bits = []
    if logtxt:
        m = re.search(r"gate 开：load5=([0-9.]+)[^\n]*\n[^\n]*START " + re.escape(tag), logtxt)
        if m:
            bits.append("开门 %s" % m.group(1))
    if env and env.get("load5_end") is not None:
        bits.append("收尾 %.2f" % env["load5_end"])
    if bits:
        return (None, None, None, "窗口内未逐点采（只有 %s）" % " / ".join(bits))
    return (None, None, None, "未记")


def one(root, tag, rows):
    d = os.path.join(root, tag)
    rec = {"tag": tag, "dir": d, "fatal": []}
    if not os.path.isdir(d):
        rec["fatal"].append("轮目录不存在")
        return rec
    if not os.path.isfile(os.path.join(d, "result.json")):
        rec["fatal"].append("缺 result.json")
    txt, src = xsc.stats_line(d, root, tag)
    if txt is None:
        rec["fatal"].append("拿不到逐通道统计行（%s）" % (src or "?"))
        return rec
    rec["stats_src"] = src
    pr = xsc.parse_round(d, txt)
    if not pr:
        rec["fatal"].append("统计行解析不出逐通道")
        return rec
    rec["chans"] = pr["chans"]
    rec["margin"] = pr["margin"]
    budget = xsc.budget_from(d)
    rec["budget_src"] = "本档 constraints" if budget else "score_run.BUDGET 冻结表（本档无 constraints）"
    rm, per = xsc.recompute_margin(pr["chans"], budget or score_run.BUDGET)
    rec["margin_recalc"] = rm
    rec["binding"] = min(per, key=per.get)
    gok, gtxt = score_run.guard_verdict(d)
    rec["guard_ok"], rec["guard"] = gok, gtxt
    if "GPU_GUARD_FAIL" in txt:
        rec["fatal"].append("GPU_GUARD_FAIL")
    if not gok:
        rec["fatal"].append("守卫不自证：" + gtxt)
    rec["n_bad"] = sorted(c for c in NEED_N if c in pr["chans"] and pr["chans"][c]["n"] != NEED_N[c])
    rec["n_missing"] = sorted(set(NEED_N) - set(pr["chans"]))
    rec["env"] = parse_env(os.path.join(d, "ab_env.txt"))
    env = rec["env"]
    if "t0" in env and rows:
        ws = win_stats(rows, env["t0"], env["t1"])
        rec["clk"] = ws
        if ws is None:
            rec["clk"] = None
            rec["clk_note"] = "本棒流水未覆盖该发窗口（照实写，别糊）"
    rec["load5"] = load5_window(root, tag, LOGTXT, rec["env"])
    try:
        rec["ident"] = score_run.identity(d, tag)
    except Exception as e:                                          # noqa: BLE001
        rec["ident"] = {"err": e.__class__.__name__}
    return rec


def med2(a, b):
    return (a + b) / 2.0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True)
    ap.add_argument("--clocks")
    ap.add_argument("--own1", default="zK50f13s_ab1")
    ap.add_argument("--repo1", default="cloneRepo_abB1_r1")
    ap.add_argument("--own2", default="zK50f13s_ab2")
    ap.add_argument("--repo2", default="cloneRepo_abB2_r1")
    ap.add_argument("--log", help="本棒批日志 runs31/ab_shell_1226.log（自研壳轮 load5 只有两点，用它兜底）")
    a = ap.parse_args()

    cpath = a.clocks
    if not cpath:
        for c in (os.path.join(a.root, "clocks", "gpu4.csv"), os.path.join(a.root, "gpu4.csv")):
            if os.path.isfile(c):
                cpath = c
                break
    global LOGTXT
    if a.log and os.path.isfile(a.log):
        LOGTXT = io.open(a.log, encoding="utf-8", errors="replace").read()
        print("批日志：%s（%d 行）" % (a.log, LOGTXT.count(chr(10))))
    rows = load_clocks(cpath)
    print("时钟流水：%s（可解析 %d 行）" % (cpath or "未找到", len(rows)))

    tags = [("own1", a.own1), ("repo1", a.repo1), ("own2", a.own2), ("repo2", a.repo2)]
    R = {}
    hr("D1 · 逐发档案（两枚壳分开凑组，不混指纹）")
    for role, tag in tags:
        r = one(a.root, tag, rows)
        R[role] = r
        print("\n[%s] %s" % (role, tag))
        if r.get("fatal"):
            print("   x 致命：" + "；".join(r["fatal"]))
            continue
        ch = r["chans"]
        print("   通道 max/med：" + "  ".join(
            "%s n=%d med=%.1f max=%.1f" % (c, ch[c]["n"], ch[c]["med"], ch[c]["max"]) for c in CH if c in ch))
        print("   最差余量 壳自述=%s 复算=%+.1f（binding=%s，预算出处：%s）" % (
            r["margin"], r["margin_recalc"], r["binding"], r["budget_src"]))
        print("   守卫：%s（%s）｜统计行来源 %s" % ("OK" if r["guard_ok"] else "不自证", r["guard"], r["stats_src"]))
        if r["n_missing"]:
            print("   x 缺通道：%s" % ",".join(r["n_missing"]))
        if r["n_bad"]:
            print("   x 样本数!=28/4/4/4：%s" % ", ".join(
                "%s=%d(应%d)" % (c, ch[c]["n"], NEED_N[c]) for c in r["n_bad"]))
        ident = r.get("ident") or {}
        if isinstance(ident, dict):
            keys = ("so", "bench", "k", "K", "cfg", "gpu", "clock", "harness", "aff")
            shown = " ".join("%s=%s" % (k, ident.get(k)) for k in keys if k in ident)
            extra = 'so_key=%s cfgeff=%s conf=%s' % (ident.get("so_key"), ident.get("cfgeff"), ident.get("so_conflicts"))
            print("   身份：%s" % (shown or json_head(ident)))
            print("   身份补：%s" % extra)

    hr("D4 · 作废条件（含四发是否落在同一个 3 小时窗内）")
    d4 = []
    have = [r for r in R.values() if not r.get("fatal")]
    if len(have) < 4:
        d4.append("四发不齐（%d/4）⇒ 这一棒的目的没达成" % len(have))
    wins = [(r["tag"], r["env"].get("t0"), r["env"].get("t1")) for r in have]
    if wins and all(t0 and t1 for _t, t0, t1 in wins):
        span = (max(t1 for _t, _a, t1 in wins) - min(t0 for _t, t0, _a in wins)).total_seconds() / 3600.0
        print("   窗口跨度 %.2f h（上限 %gh）" % (span, WINDOW_H))
        for t, t0, t1 in wins:
            print("     %-24s %s -> %s" % (t, t0.strftime("%m-%d %H:%M:%S"), t1.strftime("%H:%M:%S")))
        if span > WINDOW_H:
            d4.append("四发跨了 %.2fh > %gh ⇒ D4 命中：这一棒的**目的未达成**，必须写未达成，"
                      "不许换成跨壳比较另立口径" % (span, WINDOW_H))
        else:
            print("   OK 同窗成立（%.2fh <= %gh）⇒ 同窗之内另一枚壳是唯一变量" % (span, WINDOW_H))
    else:
        d4.append("有轮缺 ab_env.txt 窗口 ⇒ 同窗无法证明 ⇒ 按 D4 视为未达成")
    for x in d4:
        print("   x " + x)
    if not d4:
        print("   OK D4 未命中（他人 bench 仍须人工核 runs31/ab_shell_1226.log 的 gate 行 + 守卫 other）")

    hr("D2/D3 · 主判据：配对差 Dc 与同壳漂移")
    if len(have) == 4:
        print("   %-8s %9s %9s %9s %9s | %8s %8s %8s" % (
            "通道", "own1max", "own2max", "repo1max", "repo2max", "Dc", "同壳own", "同壳repo"))
        vr = []
        for c in CH:
            try:
                o1 = R["own1"]["chans"][c]["max"]; o2 = R["own2"]["chans"][c]["max"]
                p1 = R["repo1"]["chans"][c]["max"]; p2 = R["repo2"]["chans"][c]["max"]
            except KeyError:
                print("   %-8s 有轮缺该通道 ⇒ 不计入" % c)
                continue
            d = med2(o1, o2) - med2(p1, p2)
            do, dp = abs(o1 - o2), abs(p1 - p2)
            same = max(do, dp)
            elig = same < abs(d)
            over = abs(d) >= WIDTH[c]
            vr.append({"ch": c, "d": d, "w": WIDTH[c], "over": over, "same": same, "elig": elig})
            print("   %-8s %9.1f %9.1f %9.1f %9.1f | %+8.1f %8.1f %8.1f  宽度%.1f %s%s" % (
                c, o1, o2, p1, p2, d, do, dp, WIDTH[c], "超宽" if over else "带宽内",
                "" if elig else "（同壳差>=壳差 ⇒ 不计入）"))
        if len(vr) < 4:
            d4.append("有通道四发不齐 ⇒ D2 不出判决")
            print("   x 通道不全 ⇒ 不出 D2 判决")
        else:
            signs = [v["d"] > 0 for v in vr]
            same_sign = len(set(signs)) == 1
            dirn = "仓库壳读得更快" if signs[0] else "自研壳读得更快"
            over_raw = [v["ch"] for v in vr if v["over"]]
            over_elig = [v["ch"] for v in vr if v["over"] and v["elig"]]
            print("\n   四条同号 = %s%s" % ("是（方向：%s）" % dirn if same_sign else "否（符号混合，逐条见上表）", ""))
            print("   超宽条数：未过滤 %d %s ｜ D3 过滤后 %d %s" % (
                len(over_raw), over_raw, len(over_elig), over_elig))
            if len(over_elig) >= 3 and same_sign:
                concl = "判「壳有效应」：同窗之内两壳读数确实差 D（D6 上限：只到此句）"
            elif all(abs(v["d"]) < v["w"] for v in vr):
                concl = ("判「同窗之内两壳是同一把尺」⇒ 既有三次跨壳出带归因于窗口/他因，"
                         "此后跨壳结论一律按壳无罪来读")
            else:
                concl = "判「未定」（逐条见上表：哪几条超宽、符号怎么分布；不加解释、不挑一句）"
            print("   D2 判决：" + concl)
            print("   D3 已逐通道印在上表末两列（同壳两发之差 >= 该通道跨壳配对差 ⇒ 不计入壳效应）")
    else:
        print("   x 四发不齐 ⇒ 不出 D2 判决（D4 已命中）")

    hr("D5 · 必须顺带印的（环境与时钟驻留）")
    print("   %-24s %-9s %-8s %-26s %s" % ("轮", "余量", "binding", "load5 min/avg/max", "SM 均值/最低（现算自流水）"))
    for role, tag in tags:
        r = R[role]
        if r.get("fatal"):
            print("   %-24s x %s" % (tag, "；".join(r["fatal"])))
            continue
        lo = r.get("load5") or (None, None, None, "未记")
        lotxt = ("%.1f/%.1f/%.1f %s" % lo) if lo[0] is not None else lo[3]
        c = r.get("clk")
        if c:
            clktxt = "%.0f/%.0fMHz n=%d util=%.0f%% zero=%d W=%.0f temp=%.1f" % (
                c["sm_avg"], c["sm_min"], c["n"], c["util_avg"], c["zero_util"], c["w_avg"], c["temp_avg"])
        else:
            e = r.get("env") or {}
            clktxt = "流水缺覆盖；ab_env 自述 sm_avg=%s sm_min=%s" % (e.get("sm_avg"), e.get("sm_min"))
        print("   %-24s %+9.1f %-8s %-26s %s" % (tag, r["margin_recalc"], r["binding"], lotxt, clktxt))
    print("   （D5 要求：壳差与频率驻留若同向，正文必须点名 —— 对照上表 SM 均值/最低与 Dc 方向）")

    hr("D6/D7 · 结论上限与补轮纪律（提醒，不代判）")
    print("   · 最多说到「同窗之内两壳读数的差是 D（方向…，通道…）」，用它换算既有跨壳结论怎么读；")
    print("     **不得**据此宣布 K=50 可交付/不可交付（用户裁定），也不得改预算/门槛/样本数定义。")
    print("   · D7：四发就是四发，出带就写出带；要加发只能另开一棒、另立预登记。")
    print("   · 判决不许反向修改 5.5.58/5.5.62/5.5.63 已印的数，只允许在各自条目下加按语。")
    rc = 2 if d4 else 0
    print("\nAB_DTABLE_RC=%d（0=四发齐且同窗成立，判决见 D2；2=D4 命中/缺档 ⇒ 别引用这批数）" % rc)
    return rc


def json_head(ident):
    """identity() 的字段名不确定时兜底打印，避免身份这一格空着。"""
    try:
        import json
        return json.dumps(ident, ensure_ascii=False, default=str)[:600]
    except Exception:                                               # noqa: BLE001
        return repr(ident)[:600]


if __name__ == "__main__":
    sys.exit(main())
