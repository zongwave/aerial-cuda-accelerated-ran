#!/usr/bin/env python3
"""clock_audit_1223.py —— 把 score_run.py 的**时钟自述**与 clocklog 的**实测时钟**对齐核账。

为什么需要（12-23 复审口径）：`score_run.py` 的 `clock=lgc1980` 来自档案里的
`CLOCK_LOCK_NOTE.txt`（壳写的"我锁到 1980"）或 run.log 的 `[gpu-config] apply=…`——那是
**自述**。而"同一指纹凑 N 轮"这条硬门的实质是**同一物理条件凑 N 轮**；自述一致而实测不一致
（锁频中途被还原 / 被别的链 `-rgc` 抢走 / DVFS 降频）时，评分器会照样把它们并成一组。
本脚本用 runs31/clocks/gpu4.csv（15s 一采，tools/clocklog31.sh）把每一枚的窗口捞出来量一遍：
  · 自述 lgcN ⇒ 实测均值必须贴在 N（容差 --tol，默认 1%），否则 **MISMATCH**
  · 自述 boost ⇒ 实测均值显著低于 max.sm ⇒ **MISMATCH**（说明那轮其实被降频/被锁了）
  · 窗口没被流水覆盖 ⇒ **NOCOVER**（不许主张，也单独列出）
输出只读，不改任何档案；`--json` 出机读结果，便于塞进交付附录。

    python3 opt/scripts/clock_audit_1223.py runs31/zE50lk_r3 runs31/zE_r10 ...
    python3 opt/scripts/clock_audit_1223.py --all runs31            # 扫整个目录
退出码：0 全对得上；1 有 MISMATCH/NOCOVER/不可主张；2 参数或流水缺失。
"""
import argparse, csv, importlib.util, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location(
    "clock_window_1223", os.path.join(HERE, "clock_window_1223.py"))
cw = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(cw)

CLAIM_RE = re.compile(r"freq_source=.*?(\d{3,4})\s*MHz", re.S)


def claim(d):
    """档案**自己声称**跑在什么口径：('lgc1980'|'boost'|'未记', 依据)。与 score_run 同口径。"""
    note = os.path.join(d, "CLOCK_LOCK_NOTE.txt")
    if os.path.isfile(note):
        # 与 score_run.clock_identity 同口径：note 里没写频率 ⇒ "锁过但不知锁到几" = lgc?
        m = CLAIM_RE.search(open(note, errors="replace").read())
        return ("lgc%s" % m.group(1) if m else "lgc?"), "CLOCK_LOCK_NOTE.txt"
    txt = ""
    for n in ("run.log", "shell.out", "summary.txt"):
        p = os.path.join(d, n)
        if os.path.isfile(p):
            txt += open(p, errors="replace").read()
    m = re.search(r"\[gpu-config\].*?apply=(\w+).*?(\d{3,4})\s*MHz", txt, re.S)
    if m:
        return (("lgc%s" % m.group(2)) if m.group(1).lower() in ("true", "1", "yes")
                else "boost"), "run.log:gpu-config"
    if re.search(r"-lgc .*failed", txt):
        return "boost", "run.log:lgc_failed"
    return "未记", None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("runs", nargs="*")
    ap.add_argument("--all", metavar="DIR", help="扫描该目录下所有子目录")
    ap.add_argument("--csv", default=os.path.expanduser(
        "~/wzong/workspace/airan/runs31/clocks/gpu4.csv"))
    ap.add_argument("--tol", type=float, default=1.0, help="锁频口径允许的均值偏离（%%）")
    ap.add_argument("--boost-floor", type=float, default=97.0,
                    help="boost 口径要求的 max.sm 占比（%%），低于它算被降频")
    ap.add_argument("--require-cover", action="store_true",
                    help="窗口没被流水覆盖也计为失败（默认不计：时钟流水是 12-23 才起的，"
                         "更早的档案没有实测列属于缺仪器，不是档案造假）")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()
    dirs = list(a.runs)
    if a.all:
        dirs += sorted(os.path.join(a.all, n) for n in os.listdir(a.all)
                       if os.path.isdir(os.path.join(a.all, n)) and not n.startswith("clocks"))
    dirs = [d.rstrip("/") for d in dirs]
    if not dirs:
        print("没给档案目录（位置参数或 --all）", file=sys.stderr); return 2
    if not os.path.isfile(a.csv):
        print("没有时钟流水 %s ⇒ 先起 tools/clocklog31.sh" % a.csv, file=sys.stderr); return 2
    rows = []
    for r in csv.DictReader(open(a.csv, errors="replace")):
        try:
            rows.append((cw.parse_iso(r["ts_utc"]), int(r["sm_clock_MHz"])))
        except Exception:
            pass
    peak = max(c for _, c in rows) if rows else 0
    out, bad = [], 0
    for d in dirs:
        tag = os.path.basename(d)
        cl, src = claim(d)
        st, en, how = cw.window(d, None, None)
        rec = {"tag": tag, "claim": cl, "claim_src": src, "window_src": how}
        if not st:
            rec.update(status="NOCOVER", why="取不到窗口")
        else:
            win = [c for t, c in rows if st <= t <= en]
            rec.update(win_start=st.strftime("%H:%M:%S"), win_end=en.strftime("%H:%M:%S"),
                       n=len(win))
            if len(win) < 3:
                rec.update(status="NOCOVER", why="窗口覆盖 <3 采样")
            else:
                avg = sum(win) / len(win)
                rec.update(cmin=min(win), cavg=round(avg, 1), cmax=max(win))
                m = re.fullmatch(r"lgc(\d+)", cl)
                if m:
                    tgt = int(m.group(1))
                    off = abs(avg - tgt) / tgt * 100.0
                    rec["target"] = tgt
                    rec["status"] = "OK" if off <= a.tol else "MISMATCH"
                    if rec["status"] != "OK":
                        rec["why"] = "自述锁 %dMHz，实测均值 %.1f（偏 %.1f%%）" % (tgt, avg, off)
                elif cl == "boost":
                    rec["status"] = "OK" if avg >= peak * a.boost_floor / 100.0 else "MISMATCH"
                    if rec["status"] != "OK":
                        rec["why"] = ("自述 boost，实测均值 %.1f 只有峰值 %d 的 %.1f%%"
                                      % (avg, peak, avg / peak * 100.0))
                else:
                    rec["status"] = "UNKNOWN"
                    rec["why"] = "档案没自述口径 ⇒ 只能报实测值，不参与同臂主张"
        if rec["status"] == "MISMATCH" or (rec["status"] == "NOCOVER" and a.require_cover):
            bad += 1
        out.append(rec)
    if a.json:
        print(json.dumps(out, ensure_ascii=False, indent=1)); return 1 if bad else 0
    print("%-24s %-9s %-6s %-22s %s" % ("档案", "自述", "实测均值", "窗口(UTC)", "判定"))
    for r in out:
        print("%-24s %-9s %-6s %-22s %s" % (
            r["tag"], r["claim"], r.get("cavg", "-"),
            "%s~%s/%s" % (r.get("win_start", "-"), r.get("win_end", "-"), r.get("window_src", "-"))[:22],
            r["status"] + ((" — " + r["why"]) if r.get("why") else "")))
    n_ok = sum(1 for r in out if r["status"] == "OK")
    n_uk = sum(1 for r in out if r["status"] == "UNKNOWN")
    n_nc = sum(1 for r in out if r["status"] == "NOCOVER")
    print("-- 核账：OK=%d MISMATCH=%d NOCOVER=%d%s UNKNOWN=%d / 共 %d"
          "（流水峰值 %dMHz，锁频容差 %.1f%%，boost 底线 %.0f%%）"
          % (n_ok, bad - n_nc if a.require_cover else sum(
              1 for r in out if r["status"] == "MISMATCH"), n_nc,
             "（已按 --require-cover 计失败）" if a.require_cover else "（不计失败：流水未覆盖的老档案）",
             n_uk, len(out), peak, a.tol, a.boost_floor))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
