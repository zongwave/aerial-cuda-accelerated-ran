#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""round_drift_1226.py —— 读数随"第几轮"漂不漂？**只在同一扇窗内**回答这个问题（离线，0 板窗）。

要回答的问题（都只花 0 板窗，都只用已落盘档案）：
  Q1 一扇窗里连着跑六轮，binding 通道（现在都是下行 PDSCH）的逐轮 max 有没有**单调漂**？
     若漂，"六轮全过"里最坏那轮就有系统性成分，尾轮该单独看；若不漂，散布就是散布。
  Q2 漂的是不是**当下不 binding 的通道**（上行 PUSCH1/PRACH 现在余量很大）？
     是 ⇒ 今天不影响判定，但 §5.5.59 那条"再 +1 档先耗尽的是 PUSCH1"意味着 K 再往上要重新看这笔账。
  Q3 "机器越跑越慢"（发热掉频）有没有档案证据？—— 用 gpu4.csv 的 SM 频率与温度对每轮窗口求均值。

与既有工具的分工（别混，也别拿来判生死）：
  * `opt/scripts/score_run.py`      = **判据**（逐 slot max + 15µs + 样本 28/4/4/4 + 守卫 + 同指纹 + 时钟实测）。
  * `opt/tools/pdsch_pos_1225.py`   = 逐**槽位置**分解 + 随 **K** 的两点斜率（跨 K，不跨轮）。
  * 本脚本 = 随**轮序**的漂移，且只在**同一扇窗**内算斜率。**不设门槛、不判任何人生死、不进验收链。**

三条口径写死在这里：
  1) 时间只用档案 mtime（取档必须 `scp -p`）：起跑 = 轮内最早那份文件（run31.sh 先写 `cfg_provenance.txt`），
     收摊 = `summary.txt` 的 mtime。**不按文件名里的 rN 排序** —— 跳号/补跑会让 rN 顺序 ≠ 时间顺序。
  2) **窗**：相邻两轮之间的空闲 > GAP_MIN（缺省 90 min）算换窗，**跨窗的轮绝不合起来算斜率**。
     这条不是形式：12-26 就是靠它发现 C69@K=51 的 r1/r2（12-25 上午）与 r3（12-26 凌晨）相隔 17.6 小时，
     把 r1→r3 那三点当"同一窗里每轮涨 2.1µs"是错的（见 `opt/notes/round_drift_1226.md` §4）。
  3) 位级轮（`run.log` 里有 `--enable_ref_check`）不进池子。

余量一律由 `result.json` + 预算表现算；自研壳 `summary.txt` 里那行只用来**对账**（不合就打印 !!）。
槽位口径抄 `opt/tools/pdsch_pos_1225.py`：PDSCH 28 样本 = 4 帧 x 7 根 DL 槽，pattern dddsuudddd
⇒ 样本 k 的槽号 = DL_POS[k % 7]、帧号 = k // 7；上行三通道 4 样本 = 4 帧 x 同一个 slot4。

⚠ 读数禁忌：
  1) **小样本**。六轮 ⇒ df=4，双侧 5% 临界 t=2.78，功效很低："看不出演化"≠"证明不漂"，只能说这份档案里挑不出漂移。
  2) 同机不锁频，一轮内 SM 跨度可到 ~900MHz ⇒ 本脚本看的是**轮级 max 的趋势**，不是单样本差。
  3) 跨窗只比水平不比斜率（跨窗差被窗口争用主导，§5.5.57 已把跨窗斜率判成不作依据）。

用法：
    python3 opt/tools/round_drift_1226.py <批次目录> [<批次目录> ...]
    GAP_MIN=90 NEED=3 python3 opt/tools/round_drift_1226.py ...      # 换门口径
    python3 opt/tools/round_drift_1226.py --selftest                 # 合成档案自检（不碰 GPU、不碰真档案）
批次目录 = 里面每轮一个子目录（含 summary.txt + result.json），时钟流水 gpu4.csv 放同层或上一层。
"""
import csv
import datetime as dt
import glob
import json
import os
import re
import sys

BUDGET = {"PDSCH": 375.0, "PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0}
DL_POS = [0, 1, 2, 6, 7, 8, 9]            # pattern dddsuudddd 里的 DL 槽位
GAP_MIN = float(os.environ.get("GAP_MIN", "90"))
NEED = int(os.environ.get("NEED", "3"))
T_CRIT = {1: 12.706, 2: 4.303, 3: 3.182, 4: 2.776, 5: 2.571, 6: 2.447, 7: 2.365, 8: 2.306}


def ols(xs, ys):
    """最小二乘直线：返回 (斜率 每单位 x, t 值, n)。n<3 或 x 不変 ⇒ 两个 nan。"""
    n = len(xs)
    if n < 3:
        return float("nan"), float("nan"), n
    mx = sum(xs)/n; my = sum(ys)/n
    sxx = sum((x-mx)**2 for x in xs)
    if sxx == 0:
        return float("nan"), float("nan"), n
    b = sum((xs[i]-mx)*(ys[i]-my) for i in range(n))/sxx
    res = [ys[i] - (my + b*(xs[i]-mx)) for i in range(n)]
    ss = sum(r*r for r in res)
    if ss <= 1e-12:
        # 残差为 0：直线把样本点全穿过 ⇒ t 发散（判"漂"），斜率恰为 0 才是"完全平"
        return b, (0.0 if abs(b) <= 1e-12 else (float("inf") if b > 0 else float("-inf"))), n
    se = (ss/(n-2)/sxx) ** 0.5
    return b, b/se, n


def verdict(t, n):
    if t != t:
        return "样本不足"
    tc = T_CRIT.get(n-2, 2.0)
    return "|t|=%.2f %s df=%d 临界 %.2f ⇒ %s" % (
        abs(t), "≥" if abs(t) >= tc else "<", n-2, tc, "**漂**" if abs(t) >= tc else "看不出演化")


def _read(p):
    return open(p, encoding="utf-8", errors="ignore").read() if os.path.isfile(p) else ""


def arm_of(d):
    for f in ("so_attr", "repo_provenance.txt", "summary.txt"):
        t = _read(os.path.join(d, f))
        m = re.search(r"libcuphy_ldpc\.so[ =]+([0-9a-f]{8})", t) or re.search(r"ldpc=([0-9a-f]{8})", t)
        if m:
            return m.group(1)
    return "?"


def shell_of(d):
    t = _read(os.path.join(d, "harness_provenance.txt"))
    if "harness_md5=" in t:
        return "自研壳"
    t = _read(os.path.join(d, "repo_provenance.txt"))
    if "repo_head=" in t or "repo_shell=" in t:
        return "repo壳"
    return "壳未记"


def k_of(d, js):
    for f in ("summary.txt", "repo_provenance.txt"):
        m = re.search(r"\bK[ =](\d+)", _read(os.path.join(d, f)))
        if m:
            return m.group(1)
    keys = [x for x in js if "+" in x]
    return keys[0].split("+")[0] if keys else "?"


def clock_in(cpath, t0, t1):
    out = {k: float("nan") for k in ("sm", "temp", "temp_max", "util")}
    if not cpath:
        return out
    sm, tp, ut = [], [], []
    with open(cpath, newline="") as fh:
        for row in csv.DictReader(fh):
            try:
                z = dt.datetime.strptime(row["ts_utc"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=dt.timezone.utc).timestamp()
            except (ValueError, KeyError):
                continue
            if not (t0-30 <= z <= t1+30):
                continue
            try:
                sm.append(float(row["sm_clock_MHz"])); tp.append(float(row["temp_C"])); ut.append(float(row["util_pct"]))
            except (KeyError, ValueError):
                pass
    if sm:
        out.update(sm=sum(sm)/len(sm), temp=sum(tp)/len(tp), temp_max=max(tp), util=sum(ut)/len(ut))
    return out


def collect(roots):
    """把批次目录收成一轮一条的表。跨窗判定与斜率留给 report()（这里只保证收得干净）。"""
    rows = []
    for root in roots:
        cp = os.path.join(root, "gpu4.csv")
        if not os.path.isfile(cp):
            cp = os.path.join(os.path.dirname(root.rstrip("/")), "gpu4.csv")
        cp = cp if os.path.isfile(cp) else None
        for d in sorted(glob.glob(os.path.join(root, "*"))):
            sp, rj = os.path.join(d, "summary.txt"), os.path.join(d, "result.json")
            if not (os.path.isfile(sp) and os.path.isfile(rj)):
                continue
            if "--enable_ref_check" in _read(os.path.join(d, "run.log")):
                continue                                   # 位级轮不进池子
            try:
                js = json.load(open(rj))
            except Exception:
                continue
            ch = {}
            for k in [x for x in js if "+" in x]:
                for c, v in js[k].items():
                    if c in BUDGET and isinstance(v, list):
                        ch.setdefault(c, []).extend([float(x) for x in v if float(x) < 1e5])
            if "PDSCH" not in ch:
                continue
            worst, wch, wpos = 1e9, "?", None
            for c, v in ch.items():
                m = BUDGET[c] - max(v)
                if m < worst:
                    i = max(range(len(v)), key=lambda j: v[j])
                    worst, wch = m, c
                    wpos = "槽%d帧%d" % (DL_POS[i % 7], i//7) if c == "PDSCH" else "槽4帧%d" % i
            ms = re.search(r"最差余量 \+([\d.]+)µs", _read(sp))
            vd = re.search(r"(PASS|FAIL)", _read(sp))
            files = [f for f in glob.glob(os.path.join(d, "*")) if os.path.isfile(f)]
            t0 = min(os.stat(f).st_mtime for f in files); t1 = os.stat(sp).st_mtime
            rows.append({"tag": os.path.basename(d), "arm": arm_of(d), "K": k_of(d, js), "shell": shell_of(d),
                         "t0": t0, "t1": t1, "ch": ch, "worst": worst, "wch": wch, "wpos": wpos,
                         "sheet": float(ms.group(1)) if ms else None, "verd": vd.group(1) if vd else "?",
                         "clk": clock_in(cp, t0, t1)})
    rows.sort(key=lambda r: (r["arm"], r["K"], r["shell"], r["t0"]))
    return rows


def assign_windows(rows):
    """按**时间**给每轮贴窗号：与上一轮收摊之间的空闲 > GAP_MIN ⇒ 另起一窗。跨窗不合算斜率。"""
    groups = {}
    for i, r in enumerate(rows):
        groups.setdefault((r["arm"], r["K"], r["shell"]), []).append(i)
    for idxs in groups.values():
        prev_end, w = None, 0
        for i in idxs:                       # rows 已按 (臂,K,壳,t0) 排过序
            if prev_end is not None and (rows[i]["t0"]-prev_end) > GAP_MIN*60:
                w += 1
            rows[i]["win"] = w
            prev_end = rows[i]["t1"]
    return rows


def report(rows, out=sys.stdout):
    w = out.write
    for r in rows:
        if r["sheet"] is not None and abs(r["sheet"] - r["worst"]) > 0.05:
            w("!! 对账不合：%s 现算 %+.1f vs summary.txt %+.1f（口径不合就改脚本，别改档案）\n" % (r["tag"], r["worst"], r["sheet"]))
    groups = {}
    for r in rows:
        groups.setdefault((r["arm"], r["K"], r["shell"]), []).append(r)
    w("口径：窗 = 相邻两轮空闲 ≤ %.0f min；一窗内 ≥%d 轮才给斜率；位级轮已剔除；时间取档案 mtime；余量现算\n" % (GAP_MIN, NEED))
    for key in sorted(groups):
        rs = groups[key]
        win = [r["win"] for r in rs]
        w("\n#### 臂 ldpc=%s  K=%s  %s  共 %d 轮 / %d 扇窗（首末相隔 %.1f 小时）\n" % (
            key[0], key[1], key[2], len(rs), max(win), (rs[-1]["t0"]-rs[0]["t0"])/3600.0))
        for r in rs:
            w("  [窗%d] %-24s 起跑 %s %.0fmin  最差余量 %+6.1f %s  binding=%s@%s  PDSCHmax %.1f  SM %.0fMHz 温度 %.1f/峰%.0f\n" % (
                r["win"], r["tag"], dt.datetime.fromtimestamp(r["t0"], dt.timezone.utc).strftime("%m-%d %H:%M"),
                (r["t1"]-r["t0"])/60.0, r["worst"], r["verd"], r["wch"], r["wpos"], max(r["ch"]["PDSCH"]),
                r["clk"]["sm"], r["clk"]["temp"], r["clk"]["temp_max"]))
        chs = [c for c in ("PDSCH", "PUSCH1", "PUSCH2", "PRACH") if c in rs[0]["ch"]]
        for x in sorted(set(win)):
            sub = [r for r in rs if r["win"] == x]
            if len(sub) < NEED:
                w("  （窗%d 只有 %d 轮 ⇒ 不给斜率；跨窗不合算）\n" % (x, len(sub)))
                continue
            xs = [(r["t0"]-sub[0]["t0"])/60.0 for r in sub]
            step = xs[1]-xs[0]
            w("  -- 窗%d（%d 轮 / %.0f min，平均轮间隔 %.0f min）：\n" % (x, len(sub), (sub[-1]["t0"]-sub[0]["t0"])/60.0, step))
            for c in chs:
                vals = [max(r["ch"][c]) for r in sub]
                bf = ols(xs, [r["ch"][c][0] for r in sub])[0]
                br = ols(xs, [sum(r["ch"][c][1:])/len(r["ch"][c][1:]) for r in sub])[0]
                b, t, n = ols(xs, vals)
                w("     %-7s 逐轮max %+6.2f µs/轮（%+.1f µs/h）首末 %+.1f 散布 %.1f %s | 第1样本 %+6.2f µs/轮 | 其余均值 %+6.2f µs/轮\n" % (
                    c, b*step, b*60, vals[-1]-vals[0], max(vals)-min(vals), verdict(t, n), bf*step, br*step))
            b, t, n = ols(xs, [r["worst"] for r in sub])
            w("     最差余量   %+6.2f µs/轮（%+.1f µs/h）首末 %+.1f %s\n" % (b*step, b*60, sub[-1]["worst"]-sub[0]["worst"], verdict(t, n)))
            if not any(r["clk"]["temp"] != r["clk"]["temp"] for r in sub):
                b2, t2, n2 = ols(xs, [r["clk"]["temp"] for r in sub])
                w("     GPU 温度  %+6.2f °C/轮（峰 %.0f℃）%s ⇒ 发热掉频这条%s\n" % (
                    b2*step, max(r["clk"]["temp_max"] for r in sub), verdict(t2, n2),
                    "要重看" if abs(b2*step) >= T_CRIT.get(n2-2, 2) else "在本窗内没有依据"))


def selftest():
    """合成档案自检：窗切分 / 斜率与 t / 位级轮剔除 / 现算余量对账 / 跨窗不合算。不是 GPU 实测。"""
    import shutil, tempfile
    tmp = tempfile.mkdtemp(prefix="drift_selftest_")
    ok = []
    base = dt.datetime(2026, 12, 26, 0, 0, tzinfo=dt.timezone.utc).timestamp()
    GAP = 39*60

    def mk(tag, start_min, dur_min, pdsch, pusch1, margin, golden=False, ldpc="abcd1234"):
        d = os.path.join(tmp, tag); os.makedirs(d)
        key = "50+00"
        js = {key: {"PDSCH": pdsch, "PUSCH1": pusch1, "PUSCH2": [1000.0]*4, "PRACH": [300.0]*4}}
        json.dump(js, open(os.path.join(d, "result.json"), "w"))
        open(os.path.join(d, "summary.txt"), "w").write(
            "%s | ldpc=%s | keys=50+00 | PDSCH n=%d med 0/max 0 || 最差余量 +%.1fµs %s\n" % (
                tag, ldpc, len(pdsch), margin, "PASS" if margin >= 15 else "FAIL"))
        open(os.path.join(d, "run.log"), "w").write(
            ("--enable_ref_check " if golden else "") + "rc=0 mode=cap K=50\n")
        open(os.path.join(d, "harness_provenance.txt"), "w").write("harness_md5=deadbeef x\n")
        open(os.path.join(d, "so_attr"), "w").write("libcuphy_ldpc.so=%s\n" % ldpc)
        st = base + start_min*60; en = st + dur_min*60
        os.utime(os.path.join(d, "summary.txt"), (en, en))
        for f in ("result.json", "run.log", "so_attr", "harness_provenance.txt"):
            os.utime(os.path.join(d, f), (st, st))

    # 六轮同窗：PDSCH max 每轮 +5µs（该被判成漂），PUSCH1 平（该判成不漂）
    for i in range(6):
        mk("z_t_r%d" % (i+1), i*GAP/60.0, 30, [300.0]*27 + [320.0 + 5.0*i], [1100.0]*4, 55.0 - 5.0*i)
    # 第七轮隔 6 小时 ⇒ 必须另起一窗，且不许把前六轮的斜率算上它
    mk("z_t_r7", 6*GAP/60.0 + 360, 30, [300.0]*28, [1100.0]*4, 75.0)
    mk("z_t_golden", 6*GAP/60.0 + 500, 30, [300.0]*28, [1100.0]*4, 99.0, golden=True)
    rows = assign_windows(collect([tmp]))
    ok.append(("位级轮被剔除", len(rows) == 7))
    ok.append(("六轮 + 隔 6 小时那轮 ⇒ 切成两扇窗", len({r["win"] for r in rows}) == 2))
    wins = {}
    for r in rows:
        wins.setdefault(r["win"], []).append(r)
    ok.append(("第一窗 6 轮", len(wins[min(wins)]) == 6))
    b, t, n = ols(list(range(6)), [320.0 + 5.0*i for i in range(6)])
    ok.append(("斜率算得对（+5.00/轮）", abs(b-5.0) < 1e-6))
    ok.append(("完美直线 t 发散（判漂）", t == float("inf")))
    b2, t2, n2 = ols([0.0, 1.0], [1.0, 2.0])
    ok.append(("n=2 不给斜率", b2 != b2))
    # 现算余量与 summary 那行对账：故意写歪一行 ⇒ 必须报 !!
    import io
    bad = [dict(rows[0], sheet=rows[0]["worst"] + 3.0)]
    buf = io.StringIO(); report(bad, out=buf)
    ok.append(("summary 与现算不合会报 !!", "!!" in buf.getvalue()))
    buf2 = io.StringIO(); report([dict(rows[0])], out=buf2)
    ok.append(("对账合一时不报 !!", "!!" not in buf2.getvalue()))
    print("\n".join("%-28s %s" % (nm, "OK" if c else "**FAIL**") for nm, c in ok))
    print("自检目录（留着给人看，不自动删）：%s" % tmp)
    return 0 if all(c for _, c in ok) else 1


if __name__ == "__main__":
    if "--selftest" in sys.argv:
        sys.exit(selftest())
    args = [a for a in sys.argv[1:] if os.path.isdir(a)]
    if not args:
        sys.exit(__doc__)
    rs = assign_windows(collect(args))
    if not rs:
        sys.exit("没读到任何轮：给的是批次目录吗（里面每轮一个子目录，含 summary.txt + result.json）")
    report(rs)
