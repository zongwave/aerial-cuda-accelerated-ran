#!/usr/bin/env python3
"""批次 `c69k49_1228` 的**判读表执行器**（离线，0 板窗，只读 `result.json`）。

为什么要有这个件：预登记 `opt/notes/c69k49_prereg_1228.md` §4 把判读表钉在出数之前，
但"钉住一张表"和"照着表读数"是两件事 —— 后者仍然要有人手算中位、手算 Δ、手挑尖刺格、手比在册基线。
12-27 那次教训（§5.5.87 / §5.5.88）就是"出数当晚第一次跑"的工装当场卡住，只剩干等或当场放宽门槛两条路。
本工具把 §4 的五行变成**可执行**的：**判据一条都不新造**，全部继承在册工装并把 §4 的措辞原样打出来 ——
  池定义   = `k50_tail_rate_1226.load_rounds()`（28 样本门 / 臂只认 `so_attr` / 与 `summary.txt` 半格对账）
  格向量   = `f13_k50_cell_ceiling_1227.load_vectors()`（同一次读取的 max 自证，防池与向量错位）
  尖刺     = `k50_arm_tail_fisher_1227.spike_stats()`（阈值 20µs，同 §5.5.77 定义）
  区间     = `k50_tail_rate_1226.clopper_pearson()`（双侧 α=0.05）
它写在这批**一轮都还没落地**的时候（12-28 00:2x UTC，板上还在等窗）⇒ 事后没人能说法是照着数写的。

边界（固定）：判定权在 `opt/scripts/score_run.py` + `airan/evidence/` 档案原件那一侧。
本表**不判分、不换臂、不升档**，只把"落在哪一档、那一档只允许怎么写"打成字。
"""
import argparse
import hashlib
import os
import re
import statistics as st
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from f13_k50_cell_ceiling_1227 import label, load_vectors   # noqa: E402
from k50_arm_tail_fisher_1227 import spike_stats            # noqa: E402
from k50_tail_rate_1226 import clopper_pearson              # noqa: E402

# ── 口径常量（全部来自预登记 §2/§4 与 CMCC 冻结判据，**不接受命令行放宽**）────────────
K = "49"
BUDGET = 375.0          # score_run.BUDGET["PDSCH"]（CMCC 冻结件，与 K 无关）
MARGIN = 15.0           # 判分余量门：越线 ⇔ 余量 < 15 ⇔ max > 360µs
DELTA_THR = 5.0         # §4 同窗位置差阈值（读数 1µs 量化、C69 轮间 sd 1.13µs 已在测量地板附近）
SPIKE_THR = 20.0        # §5.5.77 尖刺定义
SPIKE_POWER = 0.359     # §4 印过的功效：6 轮按 F13 尖刺率 2/28=7.1% 算出的检出功效
NEED = 6                # C69 主角轮数（§3 跑满不收摊）
WANT_LDPC = {"C69": "7206838a", "F13": "fb83ddf9"}   # 在册臂指纹（so_attr 里 libcuphy_ldpc.so 那枚）
BASE_ZK49 = {"zK49f13_r1": 338.9, "zK49f13_r2": 340.0}   # §4 印过的在册 F13 基线轮 max


def ldpc_md5(root, tag):
    """自己再读一遍 so_attr 里的 libcuphy_ldpc.so 指纹，**不依赖臂表的映射结果**。
    臂表（LDPC2ARM）漂了、或有人往表里加新 md5 时，这一层还兜得住"进池的不是那枚 .so"。"""
    m = re.search(r"([0-9a-f]{8})\s+\S*libcuphy_ldpc\.so",
                  open(os.path.join(os.path.expanduser(root), tag, "so_attr"),
                       errors="replace").read())
    return m.group(1) if m else None


def six_pass_bounds(p_hat, lo, hi, need):
    """P(同一指纹连续 need 轮全过) = (1−p)^need 的点估与上下界。

    ⚠ 12-28 抓到的一处自伤（§5.5.94）：把 CP 区间端点按大小顺序代进来是**错的方向**。
    (1−p)^need 在 p 上单调**递减** ⇒ 越线率的**上界** hi 给出的才是通过率的**下界**。
    旧写法是 `p_all = [(1-q)^need for q in (p_hat, lo, hi)]` 再按位打成"点估/下界/上界"，
    于是 6/6 全过那一格屏幕会印 **"下界 100.0%"** —— 正是预登记 §4 明令不许说的话，
    而真下界 2.5% 被标成了"上界"。当时自检只断言话术里的 45.9%/2.5%，没指着这行数字断 ⇒ 漏过。
    这里改成返回具名字段 + min/max 兜底：**位置错也没法把上下界写反**。
    """
    cand = [(1.0 - q) ** need for q in (p_hat, lo, hi)]
    return {"point": (1.0 - p_hat) ** need, "low": min(cand), "high": max(cand)}


def merge(roots, arm, prefixes):
    """跨根取该臂的轮：**轮名说它是哪臂 + so_attr 说它是哪臂，两样都得对得上**。

    这里故意**不**让臂过滤只靠 `so_attr`→`LDPC2ARM` 的映射：表里认不出的 md5 会被
    `load_rounds()` 当成"臂名 = 那串 md5"，于是诱饵臂的轮会**安静地从池里消失**（分母变小，屏幕上什么都不错）。
    本批轮名前缀是预登记 §3 定死的 ⇒ 先按轮名点名，再逐轮验 ldpc 指纹，对不上直接拒绝出表。
    **同名 tag 只允许有一份内容**（同名不同内容 ⇒ 分母不确定 ⇒ 拒绝）。
    """
    by, src = {}, {}
    for root in roots:
        for r in load_vectors(os.path.expanduser(root), K, BUDGET, MARGIN, ["zG"], "all", "all"):
            if not any(r["tag"].startswith(x) for x in prefixes):
                continue
            got = ldpc_md5(root, r["tag"])
            if got != WANT_LDPC[arm]:
                raise SystemExit("%s: 按轮名它属于臂 %s，其在册 ldpc 指纹应是 %s，实际 so_attr 是 %s"
                                 " ⇒ 进池的不是那枚 .so（注意 libs_arm/_probe_broken_1226 那枚同 md5 诱饵），拒绝出表"
                                 % (r["tag"], arm, WANT_LDPC[arm], got))
            p = os.path.join(os.path.expanduser(root), r["tag"], "result.json")
            dg = hashlib.md5(open(p, "rb").read()).hexdigest()
            if r["tag"] in by and by[r["tag"]]["_md5"] != dg:
                raise SystemExit("同名轮 %s 在两个根里内容不同：%s(%s) vs %s(%s)"
                                 " ⇒ 分母不确定，拒绝出表（先定正本再跑）"
                                 % (r["tag"], src[r["tag"]], by[r["tag"]]["_md5"][:8], root, dg[:8]))
            r["_md5"], r["_root"] = dg, root
            by[r["tag"]] = r
            src[r["tag"]] = root
    return [by[t] for t in sorted(by)]


def row(txt):
    print("\n" + "=" * 88 + "\n" + txt + "\n" + "=" * 88)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", action="append", required=True,
                    help="本批 8 轮所在目录（可给多个；只认 so_attr 认得出的臂）")
    ap.add_argument("--baseline-root", default=os.path.expanduser(
        "~/wzong/workspace/silicraft/airan/evidence/patches1226/k49repro_1226"),
        help="在册 K=49 交付档基线（zK49f13_r1/r2）所在目录，用来做 §4 第 4 行")
    a = ap.parse_args()

    c69 = merge(a.root, "C69", ["zF49c69_"])
    f13 = merge(a.root, "F13", ["zF49f13_"])
    base = {r["tag"]: r for r in merge([a.baseline_root], "F13", ["zK49f13_"]) if r["tag"] in BASE_ZK49}

    print("=" * 88)
    print("批次 c69k49_1228 判读表执行器｜池 = K=49｜预算 %g − 门槛 %g ⇒ 越线线 %gµs" % (BUDGET, MARGIN, BUDGET - MARGIN))
    print("roots:", "  ".join(a.root))
    print("基线根:", a.baseline_root)
    print("臂只认 so_attr 的 libcuphy_ldpc.so：%s（其余一律不进池）" % WANT_LDPC)
    print("进池只认轮名前缀：C69 = zF49c69_*｜F13 对照 = zF49f13_*｜在册基线 = zK49f13_*（只作对照，不作本批轮）；"
          "zG*（golden / ref_check）一律不进分母")

    if not c69:
        raise SystemExit("C69 池为空 ⇒ 本批还没落地或 so_attr 认不出臂（不是判 FAIL，是还没数）")

    row("【逐轮读数】")
    for arm, pool in (("C69", c69), ("F13 对照", f13)):
        for r in pool:
            print("   %-16s max %6.1f  余量 %+7.1f  med %6.1f  壳 %s  %s"
                  % (r["tag"], r["max"], r["margin"], r["med"], r["shell"], r["_root"]))
        if not pool:
            print("   %s：0 轮" % arm)

    # ── §4 第 1 / 2 行：C69 六轮的 PASS / FAIL ─────────────────────────────────
    row("【§4 第 1~2 行：C69@K49 六轮（判定权在板上 score_run.py --need 6，这里只报余量形状）】")
    n = len(c69)
    thin = [r for r in c69 if r["margin"] < MARGIN]
    x = len(thin)
    lo, hi = clopper_pearson(x, n)
    p_hat = x / float(n)
    p6 = six_pass_bounds(p_hat, lo, hi, NEED)
    print("   读到的 C69 轮 n=%d；余量不足 %gµs 的轮数 x=%d%s"
          % (n, MARGIN, x, ("（" + " ".join(r["tag"] for r in thin) + "）") if thin else ""))
    print("   Clopper–Pearson 双侧 95%%：p̂ %.1f%% 区间 [%s, %s]"
          % (100 * p_hat, "%.1f%%" % (100 * lo), "%.1f%%" % (100 * hi)))
    print("   P(同指纹 %d 连过)：点估 %.1f%%，下界 **%.1f%%**，上界 %.1f%%"
          % (NEED, 100 * p6["point"], 100 * p6["low"], 100 * p6["high"]))
    if n == NEED and x == 0:
        # ⚠ 这句**没有** % 实参 ⇒ 百分号写单个（写 %% 会原样印进 readout_verdict.txt，12-28 就是这么翻车的）
        print("   ⇒ 落 §4 第 1 行，只能这么写：记「交付档 K=49 在候选臂 C69 上有当代实测 6/6」，"
              "**并同段带上 §5 的通过率上限**：n=6 且 0 越线只能把越线率压到 CP 95% 上界 **45.9%**，"
              "P(同指纹 6 连过) 下界只有 **2.5%** ⇒ 这批**买不到通过率**，买的是「这一格不再是空的」。")
    elif x >= 1:
        print("   ⇒ 落 §4 第 2 行，只能这么写：记「候选臂在交付档上出现了交付臂没有的失败」，"
              "**不许**先归因于窗噪：除非同窗 F13 对照也 FAIL（那属于整窗事件，按 §6 作废判据处理）。")
    else:
        print("   ⇒ 行数未定（n=%d 既不是 6 也没有 FAIL）：先查是不是半截池，**不许**凑数改判据。" % n)
    print("   ⚠ 本行报的是「余量形状」；PASS/FAIL 的判定权在 `score_run.py` 的 rc 与 PASS/FAIL 行（见本批 `readout_verdict.txt`）。")

    # ── §4 第 3 行：同窗位置差 Δ ──────────────────────────────────────────────
    row("【§4 第 3 行：同窗位置差 Δ = median(C69 6 轮) − median(F13 2 发)】")
    if len(f13) < 2 or n < 1:
        print("   未定：F13 对照读到 %d 发（要 2 发）/ C69 %d 轮 ⇒ 缺样就写「未定」，**不许**改用跨窗基线代凑。"
              % (len(f13), n))
    else:
        mc = st.median([r["max"] for r in c69])
        mf = st.median([r["max"] for r in f13])
        d = mc - mf
        print("   median(C69 %d 轮) = %.1fµs；median(F13 %d 发) = %.1fµs ⇒ **Δ = %+.1fµs**（阈值 ±%gµs）"
              % (n, mc, len(f13), mf, d, DELTA_THR))
        if d <= -DELTA_THR:
            print("   ⇒ Δ ≤ −5µs：位置差在 K=49 **复现**（与 K=50 的 −14.4µs 同向）"
                  " ⇒ 换臂的「位置」证据从单点变成两点。")
        elif abs(d) < DELTA_THR:
            print("   ⇒ |Δ| < 5µs：位置差**不在** K=49 复现 ⇒ 换臂只剩 K=50 单点证据，"
                  "台账里那句「整条下移」要降级为「K=50 一处观测」。")
        else:
            print("   ⇒ Δ > +5µs：反向 ⇒ 判「候选臂在低 K 更差」，换臂理由**直接顶回**。")

    # ── §4 第 4 行：F13 两发自身 vs 在册基线 ───────────────────────────────────
    row("【§4 第 4 行：F13 两发自身 vs 在册 zK49f13_r1/r2（%.1f / %.1f）】"
        % (BASE_ZK49["zK49f13_r1"], BASE_ZK49["zK49f13_r2"]))
    drift = []
    for tag in sorted(BASE_ZK49):
        b = base.get(tag)
        if b is None:
            print("   %s：**基线不在基线根里 ⇒ 该维未审**（不要拿别的批次顶替）" % tag)
            continue
        if abs(b["max"] - BASE_ZK49[tag]) > 0.05 + 1e-6:
            raise SystemExit("在册基线 %s 读到 max=%.2f，与预登记 §4 印的 %.1f 不符 ⇒ 档案或口径被动过，拒绝出表"
                             % (tag, b["max"], BASE_ZK49[tag]))
        print("   在册 %s max %.1f 余量 %+.1f（与 §4 印值一致）" % (tag, b["max"], b["margin"]))
    for r in f13:
        for tag, bmax in sorted(BASE_ZK49.items()):
            if abs(r["max"] - bmax) > DELTA_THR:
                drift.append("%s(%0.1f) vs %s(%0.1f) 偏移 %+.1fµs" % (r["tag"], r["max"], tag, bmax, r["max"] - bmax))
    if drift:
        print("   ⇒ 任一发偏移 > 5µs ⇒ 单列「整窗漂移」，同时把 Δ 的解释降级为「同窗内两臂各自可读，跨窗不可比」：")
        for line in drift:
            print("      · " + line)
    elif f13:
        print("   ⇒ 两发对在册基线偏移都不过 5µs ⇒ 未触发「整窗漂移」这一行。")

    # ── §4 第 5 行：尖刺（与上面几行并行单列）─────────────────────────────────
    row("【§4 第 5 行：尖刺（格读数 − 该格池内跨轮中位 ≥ %gµs，§5.5.77 定义）】" % SPIKE_THR)
    s = spike_stats(c69, SPIKE_THR)
    if s is None:
        print("   C69 池为空 ⇒ 未审")
    else:
        print("   C69 %d 轮 / %d 读数：尖刺 %d 处，尖刺轮 %d/%d；幅度 中位 %s / 最大 %sµs"
              % (s["n"], s["n_read"], s["hits"], s["rounds_hit"], s["n"],
                 "—" if s["amp_med"] is None else "%.1f" % s["amp_med"],
                 "—" if s["amp_max"] is None else "%.1f" % s["amp_max"]))
        if s["hits"]:
            print("   尖刺格位：", " ".join("%s×%d" % (label(i), c) for i, c in sorted(s["per_cell"].items())),
                  "｜尖刺轮：", " ".join(s["tags"]))
        print("   ⇒ 检出功效只有 %.1f%% ⇒ 抓到 0 发**不能**写「尾部风险低」。" % (100 * SPIKE_POWER))
        print("   ⚠ 与上面四行**并行单列**，不互相覆盖。")
        fs = spike_stats(f13, SPIKE_THR) if len(f13) >= 2 else None
        if fs:
            print("   （对照 F13 两发：尖刺 %d 处 / %d 读数，n=2 只作形态不作率）" % (fs["hits"], fs["n_read"]))

    print("\n【口径与边界】（固定文本，不随数变）")
    print("  · 这是**离线重放 result.json**，不是 GPU 实测轮；判定权在 `score_run.py` + evidence 原件。")
    print("  · 判据全部继承在册工装与预登记 §4，本文件不新造任何一条，也不接受命令行放宽。")
    print("  · 两臂两组指纹绝不合并凑 --need；golden 不在本批（§7 单列，要单独点头）。")
    print("  · 交付档仍是 **K=49 boost + 臂 F13**；升 K=50 / 换臂 C69 / 豁免 P5 = **用户裁定**。")


if __name__ == "__main__":
    main()
