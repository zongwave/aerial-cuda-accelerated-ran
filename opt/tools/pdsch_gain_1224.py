#!/usr/bin/env python3
"""pdsch_gain_1224.py —— 容量轮"下行尾部到底买回了几微秒"的算术（0 板窗，只读档案）。

为什么单独写这一枚（而不是直接看 score_run 的 PASS）：
  `score_run.py` 只回答**过没过 15µs 门**；它不会因为"比基线只快了 2µs"而说不值得换臂。
  12-24 用户在 D#6 归因上给的性能目标是"PDSCH 尾部从 ~358µs 压到 338µs 以下、每个 slot
  至少买回 20µs 结构性余量"；而 F13 在 K=50 boost 的实测**上界**已经是 347.1~349.2µs
  （runs31/zE50f13_b{1..6}，`score_run --need 6` rc=0）。⇒ 目标换算到今天的起点上 =
  **比 F13 的 max 中位再低 ≥10µs**。这一枚就把这句人话变成可复算的数。

预登记判据（**2026-12-24 18:5x UTC 写死，早于任何 C6 容量数存在**；出数后不许改字）：
  K3 收益门（承重墙）：Δ = median(PDSCH max | F13 六轮) − median(PDSCH max | C6 六轮)
       Δ ≥ 10.0µs  ⇒ 达标（值得占用换臂 + 重跑交付证据的板时）
       0 < Δ < 10.0 ⇒ 改善不足 ⇒ **不换臂**（<10µs 抵不上重新建立交付证据的成本）
       Δ ≤ 0        ⇒ 判死
  K4 漂移界（先于 K3 生效）：末轮 F13 对照（同一窗口尾端重跑的 F13）的 PDSCH max
       与归档 F13 六轮 max 中位之差 |Δc| ≤ 3.0µs；超 ⇒ **只报不判**（环境漂了，Δ 不可信）
  样本：每侧 ≥6 轮（不足 ⇒ rc=4，**不可判定**，不是过）；缺轮/缺通道 ⇒ 不许拿中位蒙。
12-24 19:4x **事前预测**（写在任何 C6 容量数存在之前，不是事后解释）：
  归因门实测候选 6 在这颗核上时长比 **0.9581**（245.280→235.008µs，lgc1980，两臂六枚不重叠）。
  换到本工具的 **boost** 口径（实测 SM 2475~2520MHz）按同一指令数缩放 ⇒ **预期 Δ≈8µs**，
  即本工具**很可能返回 rc=1（改善不足）**。那不是"候选变慢"，而是 K3 锚在"≤338µs"这个绝对目标上。
  ⇒ 遇到 rc=1 的正确读法：**K3 与交付门是两件事**，交付判定仍以
     `check_golden_run.py` rc=0 + `score_run.py --need 6` rc=0 为准；两个结论必须一起报，不许择优。
口径纪律：
  · **只读 score_run.py 的打印**，不在这儿另立评分器（判定权仍在 score_run 一处）；
    med/max 的取数（逐 slot max、28 样本、四通道）全部由 score_run 负责。
  · 中位不平均：DVFS 抖动下中位比均值稳（§5.5.16）。
  · 归档 F13 六轮的指纹（so=81814e3a+fb83ddf9 / bench=82f41c66 / cfg eff:d50a4ff0）与 C6
    必然不同 ⇒ 本工具**只比时序数，不比指纹**；"是不是同一臂"由 score_run 的分组负责。
用法：
  pdsch_gain_1224.py --c6 DIR [DIR...] --f13 DIR [DIR...] [--ctrl DIR ...]
                     [--score-run PATH] [--from-log LABEL=PATH ...]   # 后者给自检用
退出码：0=K3 达标且 K4 有界 / 1=改善不足 / 2=判死 / 3=漂移无界(只报不判) / 4=用法或样本不足
"""
import os
import re
import statistics
import subprocess
import sys

LINE = re.compile(r"^(\S+)\s+(PASS|FAIL|NA)\s+PDSCH n=(\d+)\s+med ([\d.]+) max ([\d.]+)")
GAIN_FLOOR = 10.0      # K3：预登记的最低收益（µs）
DRIFT_BOUND = 3.0      # K4：预登记的漂移界（µs）
NEED = 6


def default_score_run():
    """找 score_run.py。三种布局都认（12-25 踩过第二种）：
      1) 仓库布局：opt/tools/ 与 opt/scripts/ 平级 ⇒ ../scripts/score_run.py；
      2) **板端平铺**：`.31:~/wzong/workspace/airan/tools/` 把工具与评分器放在**同一目录**；
      3) 环境变量 `SCORE_RUN` 显式指定（跑分棒想钉哪枚评分器时用）。
    找不到 ⇒ 返回 None。**调用方必须把 None 当"用法错"（rc=4）处理**：
    上一版把 None 直接喂给 `os.path.exists()` ⇒ TypeError 崩在 score() 里，棒日志只剩一句
    traceback，`rc=1` 看起来像"K3 判了改善不足"，其实是**工装没找到尺子**。
    "工具崩了"与"候选没过门"必须是两个不同的退出码。"""
    here = os.path.dirname(os.path.abspath(__file__))
    cands = []
    env = os.environ.get("SCORE_RUN")
    if env:
        cands.append(env)
    cands += [os.path.join(here, "score_run.py"),                      # 板端平铺
              os.path.join(here, "..", "scripts", "score_run.py")]     # 仓库布局
    for cand in cands:
        if cand and os.path.exists(cand):
            return os.path.abspath(cand)
    return None


def parse_log(text):
    """→ [(tag, verdict, n, med, max)]；同一 tag 只留最后一次出现。"""
    got = {}
    for ln in text.splitlines():
        m = LINE.match(ln.strip())
        if m:
            got[m.group(1)] = (m.group(1), m.group(2), int(m.group(3)),
                               float(m.group(4)), float(m.group(5)))
    return list(got.values())


def score(score_run, dirs):
    if not score_run or not os.path.exists(score_run):
        print("指定的 score_run 不存在：%r（rc=4=用法错，不是 K3 判定）" % (score_run,), file=sys.stderr)
        return "", 4
    r = subprocess.run([sys.executable, score_run] + list(dirs),
                       capture_output=True, text=True)
    if r.returncode not in (0, 1, 5) and not r.stdout:
        sys.exit("score_run.py 跑不动：%s" % (r.stderr[:300] or r.stdout[:300]))
    return r.stdout, r.returncode


def med(vals):
    return statistics.median(vals) if vals else None


def main():
    argv = sys.argv[1:]
    if not argv or "-h" in argv or "--help" in argv:
        print(__doc__)
        return 4
    groups, opts = {}, {}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--c6", "--f13", "--ctrl"):
            name = {"--c6": "C6", "--f13": "F13", "--ctrl": "CTRL"}[a]
            groups[name] = []
            i += 1
            while i < len(argv) and not argv[i].startswith("--"):
                groups[name].append(argv[i])
                i += 1
            continue
        if a in ("--score-run", "--gain-floor", "--drift-bound"):
            opts[a[2:]] = argv[i + 1]
            i += 2
            continue
        if a == "--from-log":
            i += 1
            opts.setdefault("from_log", [])
            while i < len(argv) and not argv[i].startswith("--"):
                opts["from_log"].append(argv[i])
                i += 1
            continue
        print("不认的参数：%s" % a, file=sys.stderr)
        return 4

    if "C6" not in groups or "F13" not in groups:
        print("至少要有 --c6 与 --f13 两组（K3 是两组 max 中位之差）", file=sys.stderr)
        return 4
    gain_floor = float(opts.get("gain-floor", GAIN_FLOOR))
    drift_bound = float(opts.get("drift-bound", DRIFT_BOUND))
    if "gain-floor" in opts or "drift-bound" in opts:
        print("⚠ 门槛被命令行改过（预登记 %s/%s ⇒ 实跑 %s/%s）⇒ 结论里必须写明挪了什么"
              % (GAIN_FLOOR, DRIFT_BOUND, gain_floor, drift_bound))

    texts = {}
    for spec in opts.get("from_log", []):
        lab, _, path = spec.partition("=")
        with open(path) as f:
            texts[lab] = f.read()

    score_run = opts.get("score-run") or default_score_run()
    if not score_run or not os.path.exists(score_run):
        print("找不到 score_run.py（命令行给了 %s）：仓库布局 opt/scripts/、板端平铺 tools/ 同目录、"
              "环境变量 SCORE_RUN 三种都没命中 ⇒ 判定不许在本工具里复制，"
              "按**用法错**退出（rc=4，这不是 K3 判定，别记成'改善不足'）" % (score_run,), file=sys.stderr)
        return 4
    data, missing = {}, []
    for name, dirs in groups.items():
        if not dirs:
            continue
        if name in texts:
            text = texts[name]
        else:
            text, _rc = score(score_run, dirs)
        rows = parse_log(text)
        data[name] = rows
        if len(rows) != len(dirs):
            missing.append("%s：给了 %d 份档案，只读出 %d 行 PDSCH" % (name, len(dirs), len(rows)))

    print("PDSCH 尾部收益读数（逐 slot max 的中位；判定权在 score_run.py，这里只做算术）")
    print("%-6s %-4s %10s %10s %10s" % ("组", "n", "med 中位", "max 中位", "max 极差"))
    for name in ("C6", "F13", "CTRL"):
        rows = data.get(name) or []
        if not rows:
            print("%-6s %-4d %10s %10s %10s" % (name, 0, "-", "-", "-"))
            continue
        meds = [r[3] for r in rows]
        maxs = [r[4] for r in rows]
        rng = "%.1f" % (max(maxs) - min(maxs)) if len(maxs) > 1 else "-"
        print("%-6s %-4d %10.1f %10.1f %10s" % (name, len(rows), med(meds), med(maxs), rng))
        bad = [r[0] for r in rows if r[1] != "PASS"]
        if bad:
            print("       非 PASS 轮：%s（记账但不当基线用）" % " ".join(bad))

    if missing:
        for m in missing:
            print("样本不齐：%s ⇒ **不可判定**（不许拿中位蒙）" % m, file=sys.stderr)
        return 4
    pass_only = {}
    for name in ("C6", "F13", "CTRL"):
        rows = [r for r in (data.get(name) or []) if r[1] == "PASS"]
        if rows:
            pass_only[name] = [r[4] for r in rows]
    for name, need in (("C6", NEED), ("F13", NEED)):
        if len(pass_only.get(name, [])) < need:
            print("样本不足：%s 只有 %d 轮 PASS（预登记要 %d）⇒ rc=4 不可判定"
                  % (name, len(pass_only.get(name, [])), need), file=sys.stderr)
            return 4

    d_gain = med(pass_only["F13"]) - med(pass_only["C6"])
    print("\nK3 收益门：Δ = max中位(F13) − max中位(C6) = %.1f − %.1f = **%+.1fµs**"
          "（门槛 ≥%.1fµs）" % (med(pass_only["F13"]), med(pass_only["C6"]), d_gain, gain_floor))

    rc = None
    if "CTRL" in pass_only:
        d_drift = med(pass_only["CTRL"]) - med(pass_only["F13"])
        print("K4 漂移界：末轮 F13 对照 max 中位 %.1f vs 归档 %.1f ⇒ |Δc|=%.1fµs（界 %.1fµs）"
              % (med(pass_only["CTRL"]), med(pass_only["F13"]), abs(d_drift), drift_bound))
        if abs(d_drift) > drift_bound:
            print("⇒ **只报不判**：环境漂移比候选效应还大，这批数不能用来换臂（重跑对照再算）")
            rc = 3
    else:
        print("K4 漂移界：没给 --ctrl ⇒ 无法排除环境漂移；本结论只能算**参考**")

    if rc is None:
        if d_gain >= gain_floor:
            print("⇒ K3 **达标**：可谈换臂（但仍要位级 golden + score_run --need 6 都过）")
            rc = 0
        elif d_gain > 0:
            print("⇒ K3 **改善不足**：不换臂（省下的是 <%.0fµs，抵不上重建交付证据的板时）" % gain_floor)
            rc = 1
        else:
            print("⇒ K3 **判死**：候选不比 F13 快，不必再谈容量升档")
            rc = 2
    print("\n注：本工具**不替代** score_run/check_golden_run；rc=0 只代表"
          "\"下行尾部收益达到预登记门槛\"，交付判定仍以脚本门为准。")
    return rc


if __name__ == "__main__":
    sys.exit(main())
