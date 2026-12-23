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

# **口径解析不在这里写第二份**（12-23 实测到的真事故）：本文件原来自带一个 claim()，
# 里面那条 `re.search(r"-lgc .*failed", txt)` 要求 `-lgc` 后面紧跟空格，而 bench 日志的真实形状是
# `['-i', '4', '-lgc', '1980'] failed; continuing with GPU in its current state`（`-lgc` 后面是引号）
# ⇒ 它把 `zE_r1..r9` 那批 boost 轮全读成**未记**，而 `score_run.clock_identity` 读成 **boost**——
# 同一枚档案、两个官方工具、两种口径。修法不是把这条正则改对，而是**删掉这份副本**：
# 口径只认 `score_run.clock_identity()` 一处（判据本身仍只在 `clock_window.verdict()` 一处）。
try:
    import score_run as _S          # 同目录；score_run 只在 main() 里解析参数，import 无副作用
    _CLOCK_IDENTITY = _S.clock_identity
except Exception as _e:             # noqa: BLE001
    print("读不到 score_run.py（%s）⇒ 无法解析频率口径" % _e, file=sys.stderr)
    raise SystemExit(2)


def claim(d):
    """档案**自己声称**跑在什么口径。转调 `score_run.clock_identity`，不再自带解析。"""
    return _CLOCK_IDENTITY(d)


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
    rows = cw.rows_from_csv(a.csv)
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
            mm = cw.measure(rows, st, en)
            rec.update(win_start=st.strftime("%H:%M:%S"), win_end=en.strftime("%H:%M:%S"))
            if mm is None:
                rec.update(status="NOCOVER", why="窗口覆盖 <3 采样")
            else:
                avg, cmin, cmax, n = mm
                rec.update(cmin=cmin, cavg=round(avg, 1), cmax=cmax, n=n)
                stt, why = cw.verdict(cl, avg, peak, a.tol, a.boost_floor, cmin=cmin, cmax=cmax)
                rec["status"] = stt
                if why:
                    rec["why"] = why
                if re.fullmatch(r"lgc(\d+)", cl or ""):
                    rec["target"] = int(re.fullmatch(r"lgc(\d+)", cl).group(1))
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
