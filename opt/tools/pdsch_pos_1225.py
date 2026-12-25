#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""pdsch_pos_1225.py —— 逐槽**位置**分解 + 随 K 的**斜率**外推（帧级，不是 kernel 级）。

要回答两个问题（都只花 0 板窗，都只用已落盘档案）：
  Q1 叠臂买回的那点时间是**整条曲线下移**还是**只削了两三根贴预算的槽**？
     整条下移 ⇒ 结构性收益，同一把刀还能往下砍；只削尖峰 ⇒ 是贴线槽的运气，别再磨核。
  Q2 每加一个小区，四条链各自涨多少 µs？哪一条先撞 15µs 门槛？
     （直觉"下行余量还很多"要靠数学校验：**先撞线的未必是当下最紧的那条**。）

与既有工具的分工（别混，也别拿来判生死）：
  * `scripts/score_run.py` = **判据**（逐 slot max + 15µs 余量 + 样本 28/4/4/4 + 守卫 + 同指纹）。
  * `scripts/dl_p3_census_1224.py` = **kernel 级**普查（谁贵、贵在哪）。
  * `tools/first_sample_probe_1225.py` = 帧 0 台阶 / 首采样读法（§5.5.34 那笔账）。
  * 本脚本 = **帧级逐槽位置**分解 + **跨 K 斜率外推**。**不设门槛、不判任何人生死**。

样本 → 位置的映射（口径抄自 `score_run.py` 的合并逻辑，462~479 行）：
  result.json 顶层键是 sweep 轮（如 `50+00`），每个键下 channel → list；
  **必须把所有 sweep 键按顺序接起来**才是时间序；>1e5us 的是 ref_check 轮的秒级值，丢弃。
  PDSCH 28 = 4 帧 x 7 根 DL 槽；pattern `dddsuudddd` 的 DL 槽位 = [0,1,2,6,7,8,9]
  （3=special、4/5=上行 ⇒ 不出 PDSCH 样本）⇒ 样本 k 的槽位 = DL_POS[k % 7]，帧号 = k // 7。
  UL 三通道各 4 样本 = 4 帧 x 同一个上行位置（slot 4）⇒ 帧号 = k。

⚠ 读数禁忌（写在这里，别让输出被当成结论）：
  1) 一帧每位置只有 1 个样本 ⇒ 单轮逐位置数噪声很大（同机不锁频，一轮内 SM 跨度可达 ~900MHz）。
     位置差看**跨轮池化**，别看单轮。
  2) 跨臂只比"同一位置的相对偏差"，绝对 µs 含功率下沉与窗口争用。
  3) Q2 的斜率是**同一臂两个 K 点**的两点差（档案里只有 K=50/51），两点直线**外推**出来的
     "上限"是**探针靶心**，不是实测；上表要拿板上 K=52/53 轮去证伪。max 基斜率受单轮离群影响
     （PUSCH2 两基差 77.7 vs mean 基 49.6）⇒ **两种斜率都印**，别只报对自己有利的那一条。
"""
import argparse
import io
import json
import os
import re
import statistics as st
import sys

BUDGET = {"PDSCH": 375.0, "PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0}
EXPECT_N = {"PDSCH": 28, "PUSCH1": 4, "PUSCH2": 4, "PRACH": 4}
DL_POS = [0, 1, 2, 6, 7, 8, 9]          # pattern dddsuudddd 里出 PDSCH 样本的槽位
UL_POS = 4                               # 上行样本都落在 slot 4
FLOOR = 15.0                             # CMCC 判分用的最差余量门槛（µs）


def slots(ch, k):
    """样本序号 -> (帧号, pattern 槽位)"""
    if ch == "PDSCH":
        return k // 7, DL_POS[k % 7]
    return k, UL_POS


def rounds_of(spec):
    """spec 可以是逗号分隔的轮目录，也可以是一个批次目录（其下每个子目录是一轮）。"""
    out = []
    for part in spec.split(","):
        part = part.strip().rstrip("/")
        if not part:
            continue
        if os.path.isfile(os.path.join(part, "result.json")):
            out.append(part)
            continue
        kids = sorted(d for d in os.listdir(part)
                      if os.path.isfile(os.path.join(part, d, "result.json")))
        if not kids:
            print("  ! %s 下面没有 result.json（跳过，不猜）" % part, file=sys.stderr)
        out += [os.path.join(part, k) for k in kids]
    return out


def collect(rdir, ch):
    """一档案 -> 该 channel 的时间序样本（合并所有 sweep 键；口径同 score_run.py）"""
    try:
        j = json.load(open(os.path.join(rdir, "result.json")))
    except Exception as e:                                       # noqa: BLE001
        print("  ! %s result.json 读不了：%s" % (os.path.basename(rdir), e), file=sys.stderr)
        return None
    keys = [k for k in j if k not in ("testConfig", "constraints") and isinstance(j[k], dict)]
    merged = []
    for k in keys:
        v = j[k].get(ch)
        if isinstance(v, list):
            merged += [x for x in v if isinstance(x, (int, float))]
    a = [x for x in merged if x <= 1e5]
    if len(a) != EXPECT_N[ch]:
        print("  ! %s %s 样本 n=%d != %d ⇒ 该轮不进分解（口径问题不是性能问题）"
              % (os.path.basename(rdir), ch, len(a), EXPECT_N[ch]), file=sys.stderr)
        return None
    return a


def gather(ch, path):
    """一个臂（一或多轮）-> {"per_pos": {槽位: [样本...]}, "rounds": [每轮摘要]}"""
    per_pos, per_round = {}, []
    for rdir in rounds_of(path):
        a = collect(rdir, ch)
        if a is None:
            continue
        row = {"tag": os.path.basename(rdir), "pos": {}, "worst": max(a)}
        for i, v in enumerate(a):
            _, p = slots(ch, i)
            per_pos.setdefault(p, []).append(v)
            # 轮内该位置取**跨帧 max**：写回单值 = 只看见最后一帧，
            # "本轮最差落在哪根槽"会跟着错（§5.5.34 的 4x槽2/2x槽7 复现不了）。
            row["pos"][p] = v if p not in row["pos"] else max(row["pos"][p], v)
        per_round.append(row)
    return {"per_pos": per_pos, "rounds": per_round}


# ---- --dist：每位置的分布形状（分 平移型 与 拖尾型）----
# 老输出只有 均值+max，于是「这根槽比平均贵 5%」有两种完全不同的解释，屏幕上分不出来：
#   * 平移型（shift 大而 spread 不突出）= 整条分布搬走了 => 结构性多干活，只能减指令/减数据量；
#   * 拖尾型（p50 差不多但 max-p50 明显大）= 均值没动、坏样本把 max 顶上去 => 争用/交接，刀法在调度与并发。
# 这里不设判据不判生死（门槛归 score_run.py），只把形状摆出来。
def dist_rows(vals, budget, floor, base=None):
    v = sorted(vals)
    med = st.median(v) if base is None else base   # base = 本臂**全体**样本的 p50（跨位置比才叫平移）
    def q(pct):
        k = (len(v) - 1) * pct
        lo = int(k)
        hi = min(lo + 1, len(v) - 1)
        return v[lo] + (v[hi] - v[lo]) * (k - lo)
    return {"n": len(v), "p50": q(0.5), "p90": q(0.9), "max": v[-1], "std": st.pstdev(v),
            "spread": v[-1] - q(0.5), "over": sum(1 for x in v if x > budget - floor),
            "shift": q(0.5) - med}

def family_k(label):
    """标签里抠出 (臂家族, K)：`F13K51` -> ("F13", 51)。没有数字就当家族名、K=None。"""
    m = re.search(r"[Kk](\d{2,3})", label)
    if not m:
        return label, None
    # 分隔符不算家族名的一部分：`F13@K50` / `F13_K50` / `F13-K50` 与 `F13K50` 必须是**同一族**。
    # 早先直接 label[:m.start()] ⇒ 家族成了 "F13@"，`--slope F13` 于是报"同族只有 K=无"，
    # 明明手里有 K50/K51 两臂却算不出斜率（不猜是对的，但因为一个 @ 而拒算是自伤）。
    return (label[:m.start()].rstrip("@_-/.+") or label), int(m.group(1))


def selftest():
    """合成档案自检（**不是 GPU 实测**）：位置映射 / 轮内跨帧 max / 样本数硬门 / >1e5 过滤 / 斜率外推。
    造档落在 optwork 下（唯一目录名，不删，便于复查）。"""
    import contextlib
    import datetime
    base = os.path.join(os.path.expanduser("~"), "wzong", "workspace", "airan", "optwork",
                        "selftest_posp_" + datetime.datetime.now(datetime.timezone.utc).strftime("%m%d_%H%M%S"))
    def mk(tag, sets):
        d = os.path.join(base, tag)
        os.makedirs(d)
        json.dump({"testConfig": {"x": 1}, "50+00": sets},
                  open(os.path.join(d, "result.json"), "w"))
        return d
    ok = bad = 0
    def ck(name, cond, got=""):
        nonlocal ok, bad
        if cond:
            ok += 1
            print("  ok   %s" % name)
        else:
            bad += 1
            print("  FAIL %s  got=%r" % (name, got))

    def curve(mult=1):
        return {"PDSCH": [(100 + 10 * (k % 7)) * mult for k in range(28)],
                "PUSCH1": [(200 + 5 * k) * mult for k in range(4)],
                "PUSCH2": [(300 + 5 * k) * mult for k in range(4)],
                "PRACH": [(40 + k) * mult for k in range(4)]}
    mk("F13K50_r1", curve(1))
    mk("F13K51_r1", curve(2))
    short = curve(1)
    short["PDSCH"] = short["PDSCH"][:27]                 # 少一个样本 => 该轮必须整个被剔
    mk("BADK50_r1", short)
    filt = curve(1)
    filt["PDSCH"] = filt["PDSCH"] + [6.7e7]              # ref_check 级秒样本 => 丢弃但轮仍可用
    mk("FILTK50_r1", filt)
    reg = {"PDSCH": [200.0] * 28, "PUSCH1": [1.0] * 4, "PUSCH2": [1.0] * 4, "PRACH": [1.0] * 4}
    reg["PDSCH"][2] = 999.0                              # 帧0 的槽2 是本轮真最差
    mk("REGK50_r1", reg)

    got = gather("PDSCH", os.path.join(base, "F13K50_r1"))
    means = [round(st.mean(got["per_pos"][p]), 1) for p in DL_POS]
    ck("位置映射：槽0,1,2,6,7,8,9 的均值 = 100..160", means == [100, 110, 120, 130, 140, 150, 160], means)
    ck("轮内跨帧 max：尖峰在帧0 槽2 => 本轮最差必须是槽2（不是最后一帧的槽9）",
       max(gather("PDSCH", os.path.join(base, "REGK50_r1"))["rounds"][0]["pos"],
           key=lambda k: gather("PDSCH", os.path.join(base, "REGK50_r1"))["rounds"][0]["pos"][k]) == 2)
    ck("样本数硬门：27/28 的那轮不进分解",
       gather("PDSCH", os.path.join(base, "BADK50_r1"))["rounds"] == [])
    f = gather("PDSCH", os.path.join(base, "FILTK50_r1"))
    ck(">1e5 样本被丢弃但轮仍可用（max 仍是 160 不是 6.7e7）",
       len(f["rounds"]) == 1 and max(max(l) for l in f["per_pos"].values()) == 160.0,
       max(max(l) for l in f["per_pos"].values()))

    argv = ["pdsch_pos", "--ch", "ALL", "--slope", "F13", "--extrap", "F13K51",
            "--arm", "F13K50=" + os.path.join(base, "F13K50_r1"),
            "--arm", "F13K51=" + os.path.join(base, "F13K51_r1")]
    buf, ebuf = io.StringIO(), io.StringIO()
    argv_save = sys.argv
    try:
        sys.argv = argv
        with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(ebuf):
            rc = main()
    finally:
        sys.argv = argv_save
    out = buf.getvalue()
    ck("斜率表：PDSCH max 基斜率 +160.0（K50->K51 池化 max 160->320）", "+160.0" in out, rc)
    ck("外推表：PUSCH2 还能加 +1→K52（max 基与 mean 基同判）",
       out.count("+1→K52") >= 2)
    ck("外推总结行点名先撞线通道", "先撞线的是 PDSCH" in out or "先撞线：PDSCH" in out)
    # 家族名里的分隔符：`F13@K50` 早先被切成家族 "F13@" ⇒ --slope F13 明明手上有 K50/K51 两点
    # 却报"同族只有 K=无"。不猜是对的，但因为一个 @ 而拒算是自伤。
    ck("family_k 认分隔符：F13@K50 / F13_K51 / F13-K52 / F13K50 同属 F13",
       family_k("F13@K50") == ("F13", 50) and family_k("F13_K51") == ("F13", 51)
       and family_k("F13-K52") == ("F13", 52) and family_k("F13K50") == ("F13", 50),
       (family_k("F13@K50"), family_k("F13_K51")))
    ck("family_k 不把 C69onf13 这种带尾巴的名字切错",
       family_k("C69onf13@K50") == ("C69onf13", 50), family_k("C69onf13@K50"))
    argv2 = ["pdsch_pos", "--ch", "ALL", "--slope", "F13",
             "--arm", "F13@K50=" + os.path.join(base, "F13K50_r1"),
             "--arm", "F13@K51=" + os.path.join(base, "F13K51_r1")]
    buf2, ebuf2 = io.StringIO(), io.StringIO()
    argv_save = sys.argv
    try:
        sys.argv = argv2
        with contextlib.redirect_stdout(buf2), contextlib.redirect_stderr(ebuf2):
            main()
    finally:
        sys.argv = argv_save
    out2 = buf2.getvalue()
    ck("--slope F13 对带 @ 的标签也算得出斜率（曾因分隔符退化成「同族只有 K=无」）",
       "+160.0" in out2 and "同族只有" not in out2, out2.strip().splitlines()[:1])
    # 上行链只有一个位置桶 ⇒ 必须自己声明"这不是逐槽分解"，否则 +0.0% 会被读成"上行没有位置效应"
    argv3 = ["pdsch_pos", "--ch", "PUSCH1", "--arm", "F13@K50=" + os.path.join(base, "F13K50_r1")]
    buf3, ebuf3 = io.StringIO(), io.StringIO()
    argv_save = sys.argv
    try:
        sys.argv = argv3
        with contextlib.redirect_stdout(buf3), contextlib.redirect_stderr(ebuf3):
            main()
    finally:
        sys.argv = argv_save
    out3 = buf3.getvalue()
    ck("单桶链（上行）自己声明「这一列不是逐槽分解」",
       "不是逐槽分解" in out3 and "UL_POS" in out3, out3.strip().splitlines()[-1:])
    # ---- --dist：形状判读必须能分"整条平移"与"单帧尖峰"（可证伪：判据写死在合成样本上）----
    tail = {"PDSCH": [200.0] * 28, "PUSCH1": [1.0] * 4, "PUSCH2": [1.0] * 4, "PRACH": [1.0] * 4}
    for k in range(28):
        if k % 7 == 2:
            tail["PDSCH"][k] = 240.0          # 槽2 整体 +40（平移型：p50 动，散布不动）
    tail["PDSCH"][3] = 300.0                  # 只有帧0 的槽6 冒出尖峰（拖尾型：p50 不动，max 被顶）
    mk("DISTK50_r1", tail)
    flat = {"PDSCH": [200.0] * 28, "PUSCH1": [1.0] * 4, "PUSCH2": [1.0] * 4, "PRACH": [1.0] * 4}
    for k in range(28):
        if k % 7 == 2:
            flat["PDSCH"][k] = 240.0          # 纯平移、零散布 => 不许硬凑出一个"拖尾候选"
    mk("FLATK50_r1", flat)

    def run_dist(arm_dir):
        bufx, ebufx = io.StringIO(), io.StringIO()
        save = sys.argv
        try:
            sys.argv = ["pdsch_pos", "--ch", "PDSCH", "--dist",
                        "--arm", "T=" + arm_dir]
            with contextlib.redirect_stdout(bufx), contextlib.redirect_stderr(ebufx):
                main()
        finally:
            sys.argv = save
        return bufx.getvalue()

    out4 = run_dist(os.path.join(base, "DISTK50_r1"))
    ck("--dist 分得开平移与拖尾：整条搬走的槽2 被点名为偏离最大，单帧尖峰的槽6 判成拖尾候选",
       "两端偏离最大 = 槽2" in out4 and "spread 最大 = 槽6" in out4 and "拖尾候选" in out4,
       [l for l in out4.splitlines() if "判读" in l][-1:])
    out5 = run_dist(os.path.join(base, "FLATK50_r1"))
    ck("--dist 不硬凑：各位置散布全 0 时明说「没有拖尾型位置」",
       "没有拖尾型位置" in out5 and "拖尾候选" not in out5,
       [l for l in out5.splitlines() if "判读" in l][-1:])

    print("  -> 合成档案留在 %s" % base)
    print("自检 %d/%d%s" % (ok, ok + bad, "  ← 有 FAIL，别把数当结论" if bad else ""))
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--arm", action="append", default=[],
                    help="标签=批次目录或轮目录(逗号分隔)，可重复；标签里带 K<数字> 才能参与 --slope")
    ap.add_argument("--ch", default="PDSCH", help="通道（逗号分隔或 ALL），默认 PDSCH")
    ap.add_argument("--selftest", action="store_true",
                    help="合成档案自检（**不是 GPU 实测**）")
    ap.add_argument("--slope", default=None,
                    help="臂家族名（如 F13）：用同族不同 K 的两臂算每通道斜率并外推撞线小区数")
    ap.add_argument("--floor", type=float, default=FLOOR, help="余量门槛，默认 %.0fus" % FLOOR)
    ap.add_argument("--extrap", action="append", default=[], metavar="LABEL",
                    help="用 --slope 那一族的斜率，把水位取自 LABEL 这一臂，算它还能加几个小区"
                         "（**跨臂借斜率**，误差未定标，只当探针靶心）")
    ap.add_argument("--dist", action="store_true",
                    help="每位置再印分布形状（p50/p90/max/std/max-p50/超门槛样本数），用来分**平移型**（结构性多干活）与**拖尾型**（争用/交接顶坏 max）")
    args = ap.parse_args()
    if args.selftest:
        return selftest()
    if not args.arm:
        ap.error("至少一条 --arm 标签=目录")
    chs = list(BUDGET) if args.ch.upper() == "ALL" else [c.strip() for c in args.ch.split(",")]
    for c in chs:
        if c not in BUDGET:
            ap.error("未知通道 %s（认：%s）" % (c, "/".join(BUDGET)))

    labels = [s.split("=", 1)[0] for s in args.arm if "=" in s]
    for s in args.arm:
        if "=" not in s:
            ap.error("--arm 要写成 标签=目录，收到 %r" % s)

    data = {}                                       # ch -> label -> {per_pos, rounds}
    for ch in chs:
        data[ch] = {}
        for spec in args.arm:
            label, path = spec.split("=", 1)
            got = gather(ch, path)
            if not got["rounds"]:
                print("== %s/%s：没有可用轮 ⇒ 不出数" % (label, ch), file=sys.stderr)
                continue
            data[ch][label] = got

    if not any(data[ch] for ch in chs):
        print("没有可用档案", file=sys.stderr)
        return 9

    for ch in chs:
        arms = data[ch]
        if not arms:
            continue
        bud = BUDGET[ch]
        pos_list = sorted(next(iter(arms.values()))["per_pos"])
        print("\n# %s（预算 %.0fus，门槛 -%.0fus ⇒ 逐槽 max 必须 <= %.1f）"
              % (ch, bud, args.floor, bud - args.floor))
        print("%-10s" % "臂" + "".join("%11s" % ("槽%d" % p) for p in pos_list)
              + "%11s%11s" % ("全样本mean", "全样本max"))
        for label, d in arms.items():
            mean = {p: st.mean(d["per_pos"][p]) for p in pos_list}
            gm = st.mean([v for l in d["per_pos"].values() for v in l])
            mx = max(max(l) for l in d["per_pos"].values())
            print("%-10s" % label[:10] + "".join("%11.1f" % mean[p] for p in pos_list)
                  + "%11.1f%11.1f" % (gm, mx))
        print("-- 相对本臂均值的偏差（%%，正=这根槽比平均贵）--")
        for label, d in arms.items():
            gm = st.mean([v for l in d["per_pos"].values() for v in l])
            print("%-10s" % label[:10] + "".join(
                "%+10.1f%%" % (100.0 * (st.mean(d["per_pos"][p]) / gm - 1.0)) for p in pos_list)
                + "%22s" % "-")
        if len(pos_list) == 1:
            print("   （本链只有 1 个位置桶：slots() 对所有非 PDSCH 通道固定记 UL_POS=%d ⇒ "
                  "这一列**不是逐槽分解**，那个 +0.0%% 也不等于「上行没有位置效应」；"
                  "要看上行逐槽差异，得先在跑分壳里把槽号落进档案）" % UL_POS)
        if len(pos_list) > 1:
            print("-- 逐位置 max（跨轮跨帧取最差）--")
            for label, d in arms.items():
                print("%-10s" % label[:10] + "".join("%11.1f" % max(d["per_pos"][p])
                                                     for p in pos_list)
                      + "%22s" % "-")
            print("-- 逐轮最差槽（尖峰是否固定长在同一位置）--")
            for label, d in arms.items():
                seq = []
                for r in d["rounds"]:
                    p = max(r["pos"], key=lambda k: r["pos"][k])
                    seq.append("%s:槽%d=%.1f" % (r["tag"][-8:], p, r["pos"][p]))
                print("%-10s %s" % (label[:10], "  ".join(seq)))

        if args.dist:
            print("-- 分布形状（--dist）：shift = 该位置 p50 - 本臂全体 p50；spread = max - p50；超门槛 = 样本 > %.1fus 的个数；shift 那一行里**最正**的槽才是结构最贵，最负的是最便宜 --" % (bud - args.floor))
            for label, d in arms.items():
                allv = [x for l in d["per_pos"].values() for x in l]
                base = dist_rows(allv, bud, args.floor)["p50"]
                rows = {p: dist_rows(d["per_pos"][p], bud, args.floor, base) for p in pos_list}
                print("%-12s" % label[:12] + "".join("%11s" % ("槽%d" % p) for p in pos_list))
                for key, fmt in (("n", "%11d"), ("p50", "%11.1f"), ("p90", "%11.1f"),
                                 ("max", "%11.1f"), ("std", "%11.1f"), ("spread", "%11.1f"),
                                 ("shift", "%+11.1f"), ("over", "%11d")):
                    print(("%-12s" % key) + "".join(fmt % rows[p][key] for p in pos_list))
                spreads = {p: rows[p]["spread"] for p in pos_list}
                pmax = max(spreads, key=lambda k: spreads[k])
                pshift = max(pos_list, key=lambda k: abs(rows[k]["shift"]))
                others = sorted(spreads[p] for p in pos_list if p != pmax)
                omed = st.median(others) if others else 0.0
                if len(pos_list) < 3:
                    print("   判读：%s 只有 %d 个位置桶（上行链固定记 slot%d）=> spread/over 仍可读（max 是不是被坏样本顶上去的），但**不判位置形状**" % (label, len(pos_list), UL_POS))
                elif spreads[pmax] <= 0:
                    print("   判读：%s 两端偏离最大 = 槽%d（shift %+.1f）；各位置 spread 全 0 => **没有拖尾型位置**（max 就是 p50 那条线上来的）" % (label, pshift, rows[pshift]["shift"]))
                else:
                    ratio = spreads[pmax] / omed if omed > 0 else 9999.0
                    kind = ("**拖尾候选**" if ratio >= 2.0 else ("边界" if ratio >= 1.5 else "不算拖尾（散布同量级）"))
                    print("   判读：%s 两端偏离最大 = 槽%d（shift %+.1f）；spread 最大 = 槽%d（%.1fus，其余位置中位 %.1f ⇒ %.2f 倍）=> %s" % (label, pshift, rows[pshift]["shift"], pmax, spreads[pmax], omed, ratio, kind))
    # ---- Q2：同族两 K 点的每通道斜率 + 撞线外推 ----
    if args.slope:
        fam = args.slope
        pts = {}                                    # K -> label
        for label in labels:
            f, k = family_k(label)
            if f == fam and k is not None:
                pts[k] = label
        ks = sorted(pts)
        if len(ks) < 2:
            print("\n!! --slope %s：同族只有 K=%s，两点斜率算不出来（不猜）"
                  % (fam, ks or "无"), file=sys.stderr)
        else:
            k1, k2 = ks[-2], ks[-1]
            print("\n# 随 K 的斜率（同臂 %s：K=%d [%s] -> K=%d [%s]，池化 max 与 mean 各一条基）"
                  % (fam, k1, pts[k1], k2, pts[k2]))
            print("%-8s%10s%10s%10s%10s%11s%11s%10s"
                  % ("通道", "max@低K", "max@高K", "斜率max", "斜率mean", "高K余量",
                     "还能加(max基)", "还能加(mean基)"))
            worst = []
            for ch in chs:
                lo, hi = data[ch].get(pts[k1]), data[ch].get(pts[k2])
                if not lo or not hi:
                    print("%-8s 低K或高K缺该通道档案 ⇒ 不算" % ch)
                    continue
                mx1 = max(max(l) for l in lo["per_pos"].values())
                mx2 = max(max(l) for l in hi["per_pos"].values())
                mn1 = st.mean([v for l in lo["per_pos"].values() for v in l])
                mn2 = st.mean([v for l in hi["per_pos"].values() for v in l])
                sl_max = (mx2 - mx1) / float(k2 - k1)
                sl_mean = (mn2 - mn1) / float(k2 - k1)
                margin = BUDGET[ch] - mx2
                more = lambda s: ("inf" if s <= 0 else max(0, int((margin - args.floor) // s)))
                a_max, a_mean = more(sl_max), more(sl_mean)
                print("%-8s%10.1f%10.1f%+10.1f%+10.1f%11.1f%11s%10s"
                      % (ch, mx1, mx2, sl_max, sl_mean, margin,
                         "+%d→K%d" % (a_max, k2 + a_max), "+%d→K%d" % (a_mean, k2 + a_mean)))
                worst.append((min(a_max, a_mean), ch))
            if worst:
                n, ch = min(worst)
                print("⇒ 外推先撞线：%s（K≈%d）。这是**探针靶心**，不是实测；上板前别当结论用。"
                      % (ch, k2 + n))

    for tgt in args.extrap:
        if tgt not in labels:
            print("\n!! --extrap %s 不在 --arm 标签里 ⇒ 跳过（不猜）" % tgt, file=sys.stderr)
            continue
        fam, kt = family_k(tgt)
        if kt is None:
            print("\n!! --extrap %s 的标签里没有 K<数字> ⇒ 跳过" % tgt, file=sys.stderr)
            continue
        # 斜率族：显式 --slope 优先；没给就用本臂自己的家族（同族两点才叫"自家斜率"）
        src = args.slope or fam
        pts = {}
        for label in labels:
            f, k = family_k(label)
            if f == src and k is not None:
                pts[k] = label
        ks = sorted(pts)
        if len(ks) < 2:
            print("\n!! --extrap %s：斜率族 %s 只有 K=%s，两点斜率算不出来 ⇒ 不外推"
                  % (tgt, src, ks or "无"), file=sys.stderr)
            continue
        if tgt not in data[chs[0]]:
            print("\n!! --extrap %s：该臂没有可用轮 ⇒ 不外推" % tgt, file=sys.stderr)
            continue
        k1, k2 = ks[-2], ks[-1]
        print("\n# 外推：水位取自 %s（K=%d），斜率**借自** %s（K=%d→%d）"
              % (tgt, kt, src, k1, k2))
        print("%-8s%11s%11s%11s%13s%13s" % ("通道", "本臂max", "余量", "斜率max",
                                            "还能加(max基)", "还能加(mean基)"))
        worst = []
        for ch in chs:
            lo, hi = data[ch].get(pts[k1]), data[ch].get(pts[k2])
            here = data[ch].get(tgt)
            if not lo or not hi or not here:
                print("%-8s 档案不齐 ⇒ 不算" % ch)
                continue
            sl_max = ((max(max(l) for l in hi["per_pos"].values())
                       - max(max(l) for l in lo["per_pos"].values())) / float(k2 - k1))
            mn = lambda d: st.mean([v for l in d["per_pos"].values() for v in l])
            sl_mean = (mn(hi) - mn(lo)) / float(k2 - k1)
            mx = max(max(l) for l in here["per_pos"].values())
            margin = BUDGET[ch] - mx
            more = lambda s: ("inf" if s <= 0 else max(0, int((margin - args.floor) // s)))
            a_max, a_mean = more(sl_max), more(sl_mean)
            print("%-8s%11.1f%11.1f%+11.1f%13s%13s"
                  % (ch, mx, margin, sl_max,
                     "+%d→K%d" % (a_max, kt + a_max), "+%d→K%d" % (a_mean, kt + a_mean)))
            worst.append((min(a_max, a_mean), ch))
        if worst:
            n, ch = min(worst)
            print("⇒ 该臂外推上限 K≈%d，先撞线的是 %s。**跨臂借来的斜率**+两点直线 ⇒ 只用于挑探针，"
                  "不作结论；上板证伪。" % (kt + n, ch))

    print("\n读法：位置是 10 槽 pattern 里的槽号；PDSCH 只在 %s 出样本。"
          "本脚本不设门槛、不判任何人生死。" % DL_POS)
    return 0


if __name__ == "__main__":
    sys.exit(main())
