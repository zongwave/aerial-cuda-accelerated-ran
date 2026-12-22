#!/usr/bin/env python3
"""score_run.py —— 把 opt/scripts/run_cmcc_bench.sh 的产物判成一句 CMCC 结论。

一条命令跑完只给你 result.json，"到没达标"这件事必须由**冻结判据**算出来，不能靠人眼扫数字：

    PDSCH <=375us / PUSCH1 <=1250us / PUSCH2 <=1250us / PRACH <=1196us
    四通道**必须齐全**（缺一条就没有判定资格）；逐 slot 取 max；
    最差余量 = min(预算 - 各通道 max)，>= 15us 才算过。

用法：
    python3 opt/scripts/score_run.py runs/<tag> [runs/<tag2> ...]      # 目录或直接给 result.json
    python3 opt/scripts/score_run.py --need 6 runs/cap_k49_*           # 同臂连跑 N 轮的口径

三条容易把结论算反的坑（都是实测踩出来的，本脚本按此实现）：
  1) result.json 顶层可能有多个 `UC+YY` 键 ⇒ 样本要**合并所有键**，只看第一个会少一半样本；
  2) SDK 自己的 check_cell_capacity 把空样本通道用 `v>=0` 丢掉，于是它那句
     "100% on time for all channels" 只覆盖真测到的通道 ⇒ **少通道必须判废，不能判 PASS**；
  3) 预算要从 result.json 的 `constraints` 里**回验**：SDK 默认 PUSCH/PRACH 是 1500us，
     靠 yaml 的 latency_budget 才压到 1250/1196。万一某处漂移，宁可当场报"口径漂移"，
     也不要拿松口径宣布达标。

另：golden 模式（--enable_ref_check）的 buffer 里每个 slot 夹带秒级校验耗时，
     那种轮**只能证位级一致，不能证容量** ⇒ 本脚本把 >1e5us 的样本剔掉并在缺通道时判废。
退出码：0 = 每一轮都被判 PASS；1 = 有轮不达标/被判废；2 = 用法或档案错误。
"""
import argparse
import glob
import json
import os
import statistics as st
import sys

# CMCC 冻结判据（与 opt/configs/cmcc_tdd_k*.yaml 的 latency_budget 一致，不许改）
BUDGET = {"PDSCH": 375.0, "PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0}
# 4 帧 x pattern dddsuudddd（slots 40）的逐 slot 样本数，用来认"通道齐不齐"
EXPECT_N = {"PDSCH": 28, "PUSCH1": 4, "PUSCH2": 4, "PRACH": 4}


def load_run(path):
    """把一条参数展开成 (标签, result.json, 同目录)；不命中或没产物返回 None（每种原因只说一次）。"""
    hits = [path] if os.path.exists(path) else glob.glob(path)
    if not hits:
        print("SKIP %s 不存在（也没有匹配的通配）" % path)
        return None
    for p in hits:
        if os.path.isdir(p):
            rj = os.path.join(p, "result.json")
            if os.path.isfile(rj):
                return (os.path.basename(p.rstrip("/")), rj, p)
            print("SKIP %s 目录里没有 result.json（跑分没出产物 ⇒ 不能记账）" % p)
        elif os.path.isfile(p):
            d = os.path.dirname(os.path.abspath(p))
            return (os.path.basename(d) or p, p, d)
    return None


def score(tag, rj, rundir, min_margin):
    try:
        j = json.load(open(rj))
    except Exception as e:                                     # noqa: BLE001
        return tag, "NA", "result.json 解析失败：%s" % e
    keys = [k for k in j if k not in ("testConfig", "constraints") and isinstance(j[k], dict)]
    if not keys:
        return tag, "NA", "没有 sweep 结果键（bench 空跑也返回 rc=0 ⇒ 别按 PASS 记账）"

    merged, notes = {}, []
    for k in keys:
        for ch, val in j[k].items():
            if isinstance(val, list):
                merged.setdefault(ch, []).extend(x for x in val if isinstance(x, (int, float)))

    # ① 预算口径回验
    con = j.get("constraints") or {}
    drift = []
    for ch, bud in BUDGET.items():
        ck = ch if ch in con else ("PDSCH+DLBFW" if ch == "PDSCH" and "PDSCH+DLBFW" in con else None)
        if ck is None:
            drift.append("%s 无 constraints" % ch)
        elif abs(float(con[ck]) - bud) > 1e-6:
            drift.append("%s=%s≠%.0f" % (ch, con[ck], bud))
    if drift:
        notes.append("预算口径漂移 " + "; ".join(drift))

    # ② 四通道逐 slot
    per, missing, worst = [], [], None
    for ch, bud in BUDGET.items():
        raw = merged.get(ch) or []
        a = [x for x in raw if x <= 1e5]           # ③ ref_check 轮的秒级样本不进统计
        if len(a) != len(raw):
            notes.append("%s 丢弃 %d 个 >1e5us 样本（golden/--enable_ref_check 轮不能用于容量判定）"
                         % (ch, len(raw) - len(a)))
        if not a:
            per.append("%s=-" % ch)
            missing.append(ch)
            continue
        if len(a) != EXPECT_N[ch]:
            notes.append("%s 样本 n=%d≠%d（帧数/pattern 与交付档不一致？）" % (ch, len(a), EXPECT_N[ch]))
        mx, md = max(a), st.median(a)
        marg = bud - mx
        worst = marg if worst is None else min(worst, marg)
        per.append("%s n=%d med %.1f max %.1f 余量%+0.1f" % (ch, len(a), md, mx, marg))

    # ④ GPU 守卫：这轮的数必须真是目标卡跑出来的
    summ = os.path.join(rundir, "summary.txt")
    guard = ""
    if os.path.isfile(summ):
        t = open(summ, errors="replace").read()
        if "GPU_GUARD_FAIL" in t:
            notes.append("summary.txt 里有 GPU_GUARD_FAIL（有进程不在目标卡上）⇒ 本轮作废")
        for ln in t.splitlines():
            if ln.startswith(("gpu_guard", "clocks_sm", "rc=")):
                guard += ln + " / "

    disq = []
    if missing:
        disq.append("缺通道 " + "/".join(missing))
    if drift:
        disq.append("预算口径漂移")
    if any("GPU_GUARD_FAIL" in n for n in notes):
        disq.append("GPU 守卫作废")
    line = " | ".join(per)
    if notes:
        line += " | NOTE " + "; ".join(notes)
    if guard:
        line += " | " + guard.rstrip(" /")

    if disq:
        return tag, "NA", line + "  ⇒ 不计入交付（%s）" % "; ".join(disq)
    if worst is None:
        return tag, "NA", line + "  ⇒ 无有效样本，废轮"
    ok = worst >= min_margin
    verdict = "PASS" if ok else ("过线但余量不足" if worst >= 0 else "超预算")
    return tag, "PASS" if ok else "FAIL", line + "  ⇒ 最差余量 %+.1fµs %s" % (worst, verdict)


def main():
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("runs", nargs="+", help="run_cmcc_bench.sh 的 OUT 目录（默认 $PWD/runs/<tag>）或 result.json")
    ap.add_argument("--min-margin", type=float, default=15.0, help="最差余量门槛 us（交付判据 15）")
    ap.add_argument("--need", type=int, default=1, help="要凑够几轮 PASS 才算达标（连跑口径常用 6）")
    a = ap.parse_args()

    runs = [r for r in (load_run(p) for p in a.runs) if r]
    if not runs:
        print("没有可判定的档案", file=sys.stderr)
        return 2
    tally = {"PASS": 0, "FAIL": 0, "NA": 0}
    for tag, rj, rundir in runs:
        tag, status, detail = score(tag, rj, rundir, a.min_margin)
        tally[status] += 1
        print("%-24s %-4s %s" % (tag, status, detail))
    print("-- 判读：PASS=%d FAIL=%d 不计入(NA)=%d / 共 %d 份档案"
          % (tally["PASS"], tally["FAIL"], tally["NA"], len(runs)))
    print("   判据：四通道齐(28/4/4/4) + 逐 slot max + 最差余量 >= %.0fus；要凑 %d 轮才算达标"
          % (a.min_margin, a.need))
    if tally["FAIL"]:
        print("   有轮真超预算/余量不足 ⇒ 非 0 退出", file=sys.stderr)
        return 1
    if tally["PASS"] < a.need:
        print("   还差 %d 轮。注意：**一轮算一个臂**——同一批轮必须同一组 .so + 同一颗 bench + 同一份 yaml，"
              "混臂混配置凑轮数不算；NA 的轮（golden 轮/缺通道/守卫作废）不进分子也不进分母。"
              % (a.need - tally["PASS"]), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
