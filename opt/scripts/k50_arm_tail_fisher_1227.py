#!/usr/bin/env python3
"""k50_arm_tail_fisher_1227.py —— 「换臂能不能少踩单格尖刺」的 Fisher 精确检验（离线，0 板窗）。

为什么做这件事：§5.5.75 已经把「再优化一枚 kernel」算死（单点收益天花板 5.2µs，达标要 14.2µs），
§5.5.76 量到 C69@K=50 自研壳轮 max 中位 334.3µs。于是换臂剩下的唯一性能卖点就是那句
「C69 的带只有 3.1µs 宽，没见过尖刺」。但 F13 的尖刺率本来就只有 ~1/22 轮，C69 池只有 6~9 轮
⇒ **「没看见」和「没有」差着一个抽样问题**。本工具把它变成可检验的数，纯离线重放。

尖刺定义（写死在代码里，不读环境变量）：
    某格读数 − 该格**在本池跨轮的中位** ≥ --spike（缺省 20µs = 在册最小事件抬升 +26µs 的下取整保守值）
统计两层，因为轮内 28 格**不独立**（一发事件往往同帧几格一起抬）：
    读数级：尖刺处数 / 读数总数（n 轮 × 28 格）——样本多但相关性虚增功效；
    轮  级：出现 ≥1 处尖刺的轮数 / 总轮数——**保守口径，结论只认这一行**。
对照：--base 池对每个 --pool 做**双侧 Fisher 精确检验**（超几何式手算，纯标准库，无 scipy）。

⚠ 三条必须跟着输出说的限制：
  1) **离线重放**既有 result.json，不是 GPU 实测，也不判分（判分只有 score_run.py）；
  2) n 很小 ⇒ Fisher 只保证「不会误报显著」，功效很低。工具因此**同时输出功效侧读数**：
     若该池与基准同率，按基准尖刺率算「这池看到 0 尖刺轮」的概率有多大——它一旦不小，
     「0 尖刺」就不是证据；
  3) 中位基准是**池内自算**，池里含尖刺轮会轻微自污染（n≥6 时中位受单点影响很小，未修正）。
"""
import argparse
import math
import random
import os
import statistics as st
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from f13_k50_cell_ceiling_1227 import NCELL, label, load_vectors          # noqa: E402
from k50_tail_rate_1226 import clopper_pearson                            # noqa: E402


def parse_spec(spec):
    """池规格 `ARM:K:SHELL` ⇒ (arm, k, shell)。SHELL 可省（缺省 own）。"""
    parts = spec.split(":")
    if len(parts) == 2:
        parts.append("own")
    if len(parts) != 3 or not parts[0] or not parts[1]:
        raise SystemExit("--pool/--base 要写成 ARM:K:SHELL（如 C69:50:own），收到 %r" % spec)
    if parts[2] not in ("own", "repo", "all"):
        raise SystemExit("壳只认 own/repo/all，收到 %r" % parts[2])
    return parts[0], parts[1], parts[2]


def spike_stats(rounds, thr):
    """返回该池的尖刺统计。基线 = 每格跨轮中位（池内自算）。"""
    n = len(rounds)
    if not n:
        return None
    cols = {i: sorted(r["v"][i] for r in rounds) for i in range(NCELL)}
    base = {i: st.median(cols[i]) for i in range(NCELL)}
    hits, rounds_hit, amps = 0, set(), []
    per_cell = {}
    for r in rounds:
        for i in range(NCELL):
            d = r["v"][i] - base[i]
            if d >= thr:
                hits += 1
                amps.append(d)
                rounds_hit.add(r["tag"])
                per_cell[i] = per_cell.get(i, 0) + 1
    n_read = n * NCELL
    wr = len(rounds_hit)
    lo_r, hi_r = clopper_pearson(wr, n)
    lo_c, hi_c = clopper_pearson(hits, n_read)
    return {"n": n, "n_read": n_read, "hits": hits,
            "rate_read": hits / float(n_read), "read_ci": (lo_c, hi_c),
            "rounds_hit": wr, "rate_round": wr / float(n), "round_ci": (lo_r, hi_r),
            "amp_med": (st.median(amps) if amps else None),
            "amp_max": (max(amps) if amps else None),
            "per_cell": per_cell, "tags": sorted(rounds_hit)}


def fisher_two_sided(a, b, c, d):
    """[[a,b],[c,d]] 的双侧 Fisher 精确 p（行=池，列=尖刺/非尖刺）。纯超几何求和。

    双侧定义用标准的「把不高于观测表概率的所有表概率相加」（R 的 fisher.test 同一定义），
    不用 2×单侧 —— 后者在小样本上会把 p 顶到 2 以上再截断，是常见的错法。
    """
    n1, n2, k = a + b, c + d, a + c
    tot = n1 + n2
    if k > tot or n1 > tot or n2 > tot or min(a, b, c, d) < 0:
        raise ValueError("列联表不合法：%r" % ((a, b, c, d),))
    if n1 == 0 or n2 == 0 or k == 0 or k == tot:
        return 1.0                                   # 边缘退化 ⇒ 没有可比性

    def pmf(x):
        return math.comb(n1, x) * math.comb(n2, k - x) / float(math.comb(tot, k))

    lo, hi = max(0, k - n2), min(n1, k)
    p_obs = pmf(a)
    p = sum(pmf(x) for x in range(lo, hi + 1) if pmf(x) <= p_obs * (1.0 + 1e-9))
    return min(1.0, p)


def _p90(xs):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(round(0.90 * (len(xs) - 1))))]


def disp_stat_sd(xs):
    """轮 max 的总体标准差（对单发离群点敏感——正是要考它）。"""
    return st.pstdev(xs) if len(xs) > 1 else 0.0


def disp_stat_p90med(xs):
    """轮 max 的 p90 − 中位（稳健版：不看最极端那一发，只看上尾的厚度）。"""
    return (_p90(xs) - st.median(xs)) if len(xs) > 1 else 0.0


def perm_two_sided(a, b, stat, nperm=20000, seed=20261227, center=True):
    """两池**离散度**的置换检验（固定种子，纯标准库）。返回 (p 双侧, p 同向, 观测差)。

    p 双侧 = 「两池的轮混起来重新分堆，|差| ≥ 实测 |差| 的频率」；p 同向 = 只数**同方向**的那些。
    两者都含 +1/(nperm+1) 的保守修正 ⇒ 置换检验永远报不出 0。它只考**散布**，不考位置。
    为什么用置换而不是 F 检验：这些读数是 **1µs 量化**的、F13 池里有两发离群点（379.9 / 388.1），
    正态假设根本不成立 ⇒ F 检验会给出 1e-6 这种**假精确**的 p（本工装实测过，见 §5.5.77）。
    """
    if len(a) < 2 or len(b) < 2:
        return (None, None, None)
    obs = stat(a) - stat(b)
    if center:      # 两池中位不同（348 vs 334）⇒ 裸置换把"位置差"混进零分布，会让 p 偏**保守**；
        pool = [x - st.median(a) for x in a] + [x - st.median(b) for x in b]
    else:           # 不居中 = 更保守的口径，留着当对照，两个都给才看得见位置差值多少
        pool = list(a) + list(b)
    na = len(a)
    rng = random.Random(seed)
    hits_two = hits_one = 0
    for _ in range(nperm):
        rng.shuffle(pool)
        d = stat(pool[:na]) - stat(pool[na:])
        if abs(d) >= abs(obs) - 1e-12:
            hits_two += 1
        if (d >= obs - 1e-12) if obs >= 0 else (d <= obs + 1e-12):
            hits_one += 1
    return ((hits_two + 1) / float(nperm + 1), (hits_one + 1) / float(nperm + 1), obs)


def sep_p(a, b):
    """两池轮 max 的**完全分离**判定 + Mann–Whitney 最极端那一端的精确 p。

    完全分离（一池的最小值仍高于另一池的最大值）时 U 取到端点，精确 p 就是 1 / C(na+nb, nb)
    ——不用查表、不用正态近似，纯组合数。没有完全分离时本工装**不给近似 p**，只报 overlap
    （宁可少给一个数，也不给一个靠假设撑起来的数）。
    """
    na, nb = len(a), len(b)
    if not na or not nb:
        return ("empty", None)
    if min(a) > max(b):
        return ("a_high", 1.0 / math.comb(na + nb, min(na, nb)))
    if max(a) < min(b):
        return ("a_low", 1.0 / math.comb(na + nb, min(na, nb)))
    return ("overlap", None)


def fmt_ci(ci):
    return "n/a" if ci[0] is None else "%.1f%%~%.1f%%" % (100 * ci[0], 100 * ci[1])


def main():
    ap = argparse.ArgumentParser(description="跨臂单格尖刺率 Fisher 精确检验（离线重放，读数非判分）")
    ap.add_argument("--root", action="append", default=[], help="档案根目录（可重复）")
    ap.add_argument("--base", default="F13:50:own", help="基准池 ARM:K:SHELL（缺省 F13:50:own）")
    ap.add_argument("--pool", action="append", default=[],
                    help="对照池 ARM:K:SHELL（可重复）；不给则用 C69:50:own / C69:50:all / C69:51:own")
    ap.add_argument("--spike", type=float, default=20.0, help="尖刺阈值（µs，格读数 − 该格跨轮中位）")
    ap.add_argument("--budget", type=float, default=375.0, help="单槽预算（CMCC 配置，勿改）")
    ap.add_argument("--margin", type=float, default=15.0, help="交付余量门槛（勿改）")
    ap.add_argument("--drop", nargs="*", default=["zE50lk"], help="目录前缀黑名单（lk=锁频口径）")
    ap.add_argument("--slotmap", default="vectors", choices=["vectors", "dlpos"])
    ap.add_argument("--cell", type=int, default=-1,
                    help="把 [3]/[3b]/[4] 从轮 max 换成**某一格**（0..27 的样本号；−1 = 轮 max）。"
                         "轮 max 会把结构位与事件位混在一起，要看某一格自己的散布就给它，例如 2 = 帧0槽4")
    ap.add_argument("--nperm", type=int, default=20000, help="置换检验重排次数（固定种子，可复算）")
    ap.add_argument("--verbose", action="store_true", help="列出尖刺轮与尖刺格位")
    a = ap.parse_args()
    if not a.root:
        raise SystemExit("至少要给一个 --root")
    if a.cell < -1 or a.cell >= NCELL:
        raise SystemExit("--cell 只认 −1（轮 max）或 0..%d，收到 %d" % (NCELL - 1, a.cell))
    pools = [parse_spec(a.base)] + [parse_spec(x) for x in (a.pool or ["C69:50:own", "C69:50:all", "C69:51:own"])]
    L = lambda i: label(i, a.slotmap)                                    # noqa: E731

    stats = []
    for arm, k, shell in pools:
        rounds = []
        for root in a.root:
            rounds += load_vectors(root, k, a.budget, a.margin, a.drop, arm, shell, a.slotmap)
        seen, dedup = set(), []
        for r in rounds:                                  # 多个 root 里同一批次名只算一次
            if r["tag"] not in seen:
                seen.add(r["tag"])
                dedup.append(r)
        s = spike_stats(dedup, a.spike)
        if s is None:
            raise SystemExit("池 %s:%s:%s 为空（n=0）⇒ 拒绝出空表" % (arm, k, shell))
        s["spec"] = "%s:K=%s:%s" % (arm, k, shell)
        s["med_max"] = st.median([r["max"] for r in dedup])
        s["maxes"] = [(r["v"][a.cell] if a.cell >= 0 else r["max"]) for r in dedup]
        s["maxes_core"] = [(r["v"][a.cell] if a.cell >= 0 else r["max"])
                           for r in dedup if r["tag"] not in s["tags"]]
        stats.append(s)

    base = stats[0]
    print("=" * 84)
    print("跨臂**单格尖刺**发生率（离线重放 result.json，**不是 GPU 实测**；判定权在 score_run.py）")
    print("尖刺 = 格读数 − 该格在本池跨轮中位 ≥ %.0fµs（在册最小事件抬升 +26µs，取 20 作保守下界）" % a.spike)
    print("槽号口径=%s（vectors 正本 = DL 位次 j → 槽 2+j）｜线：预算 %.0f − 门槛 %.0f = %.0fµs"
          % (a.slotmap, a.budget, a.margin, a.budget - a.margin))
    print()
    print("[1] 每池尖刺统计")
    print("    %-18s %3s %7s %9s %-16s %9s %-16s %-14s" %
          ("池", "n轮", "读数", "尖刺处数", "读数级率(95%CI)", "尖刺轮", "轮级率(95%CI)", "幅度 中位/最大"))
    for s in stats:
        print("    %-18s %3d %7d %9d %6.1f%% %-16s %4d/%-4d %6.1f%% %-16s %s" %
              (s["spec"], s["n"], s["n_read"], s["hits"], 100 * s["rate_read"], fmt_ci(s["read_ci"]),
               s["rounds_hit"], s["n"], 100 * s["rate_round"], fmt_ci(s["round_ci"]),
               ("%.1f / %.1fµs" % (s["amp_med"], s["amp_max"])) if s["hits"] else "—"))
    print("    轮 max 中位：" + "｜".join("%s %.1fµs" % (s["spec"], s["med_max"]) for s in stats))
    if a.verbose:
        for s in stats:
            if s["hits"]:
                print("      %s 尖刺轮：%s" % (s["spec"], " ".join(s["tags"])))
                print("      %s 尖刺格位：%s" % (s["spec"], " ".join(
                    "%s×%d" % (L(i), c) for i, c in sorted(s["per_cell"].items(), key=lambda x: -x[1]))))
    print()
    print("[2] 对照基准池 %s 的双侧 Fisher 精确检验" % base["spec"])
    print("    %-18s %22s %10s %22s %10s %s" %
          ("对照池", "读数级 尖刺/读数 (p)", "", "轮级 尖刺轮/轮数 (p)", "", "同率下该池 0 尖刺轮的概率"))
    for s in stats[1:]:
        pr = fisher_two_sided(base["hits"], base["n_read"] - base["hits"],
                              s["hits"], s["n_read"] - s["hits"])
        pw = fisher_two_sided(base["rounds_hit"], base["n"] - base["rounds_hit"],
                              s["rounds_hit"], s["n"] - s["rounds_hit"])
        p0 = (1.0 - base["rate_round"]) ** s["n"]
        print("    %-18s %8d/%-6d p=%-9.4f %12d/%-4d p=%-9.4f %8.1f%%" %
              (s["spec"], s["hits"], s["n_read"], pr, s["rounds_hit"], s["n"], pw, 100 * p0))
    print()
    print("    最后一列才是这一节真正要看的数：**如果该臂与基准同率，仅凭抽样就有这么大机会一次尖刺都抓不到**。")
    print("    它不小 ⇒ 「这池 0 尖刺」不构成「该臂尖刺更少」的证据，只能说没有反证。")
    pbase = base["rate_round"]
    n80 = None if pbase <= 0.0 else next(
        (n for n in range(1, 4001) if (1.0 - pbase) ** n <= 0.20), None)
    if pbase <= 0.0:
        print("    功效换算：基准池本身 0 尖刺 ⇒ 换算无意义（0 率下跑多少轮都抓不到尖刺），下面那句忽略。")
    else:
        print("    功效换算：基准轮级尖刺率 %.1f%% ⇒ 想在「同率」时也以 ≥80%% 的概率抓到至少一发尖刺轮，"
              % (100 * pbase))
        print("    该档需要 **%s 轮**（现在手里 %s）。换算给裁定用：换臂前若要先把尖刺率证清楚，"
              "板窗成本就是这个量级。" % (n80, "、".join("n=%d" % s["n"] for s in stats[1:])))
    print()
    statname = "轮 max" if a.cell < 0 else ("第 %d 格 %s 的读数" % (a.cell, L(a.cell)))
    if a.cell >= 0:
        print("※ 本节 [3]/[3b]/[4] 的统计对象已换成 %s（不是轮 max）；[1][2] 的尖刺定义仍按全 28 格。" % statname)
    print("[3] %s**散布**的置换检验（双侧，固定种子 %d 次重排 ⇒ p 有 ±%.3f 蒙特卡洛抖动）"
          % (statname, a.nperm, 1.96 * math.sqrt(0.25 / a.nperm)))
    print("    尖刺是稀有事件，n 小的时候**计数**考不出来；散布每轮都在产生样本，所以另考一维。")
    print("    零分布用**各自居中后**再重排（两池中位差 14µs，裸置换会把位置差混进去），括号里给不居中的对照；")
    print("    格式 = 双侧 / 同向（同向 = 基准更散）。同向那一栏只能当参考：方向是先看数据才定的。")
    print("    %-18s %-9s %-9s %-26s" % ("对照池", "基准 sd", "对照 sd", "p(sd) 居中[裸]"))
    def quad(x, y, u, v):
        if None in (x, y, u, v):
            return "n/a（有池不足 2 轮 ⇒ 散布无从谈起）"
        return "%.4f/%.4f [%.4f/%.4f]" % (x, y, u, v)

    for s in stats[1:]:
        pc, qc, _ = perm_two_sided(base["maxes"], s["maxes"], disp_stat_sd, a.nperm, center=True)
        pn, qn, _ = perm_two_sided(base["maxes"], s["maxes"], disp_stat_sd, a.nperm, center=False)
        print("    %-18s %9.2f  %9.2f  %s"
              % (s["spec"], disp_stat_sd(base["maxes"]), disp_stat_sd(s["maxes"]), quad(pc, qc, pn, qn)))

    print()
    print("[3b] 把尖刺轮剔掉之后再量一次散布（核心散布）—— 这一步是**冲着 §5.5.76 那句「窄一个数量级」去的**")
    print("    %-18s %-14s %-14s %-26s" % ("对照池", "基准核心 sd(n)", "对照核心 sd(n)", "p(核心 sd) 居中[裸]"))
    for s in stats[1:]:
        bc, sc = base["maxes_core"], s["maxes_core"]
        if len(bc) < 3 or len(sc) < 3:
            print("    %-18s 核心样本不足（%d / %d）⇒ 不出数" % (s["spec"], len(bc), len(sc)))
            continue
        pc, qc, _ = perm_two_sided(bc, sc, disp_stat_sd, a.nperm, center=True)
        pn, qn, _ = perm_two_sided(bc, sc, disp_stat_sd, a.nperm, center=False)
        print("    %-18s %10.2f (%2d) %10.2f (%2d)  %s"
              % (s["spec"], disp_stat_sd(bc), len(bc), disp_stat_sd(sc), len(sc), quad(pc, qc, pn, qn)))
    print("    ⇒ 若基准的 sd 主要由尖刺轮撑着，那「数量级」其实是那一发事件，不是常态散布。")

    print()
    print("[4] %s 的**位置**：完全分离判定（Mann–Whitney 端点的精确 p = 1/C(na+nb, 小 n)）" % statname)
    print("    %-18s %-24s %-24s %-16s" % ("对照池", "基准 min~max", "对照 min~max", "判定 / 精确 p 单侧"))
    for s in stats[1:]:
        kind, one = sep_p(base["maxes"], s["maxes"])
        say = {"a_high": "基准整体更高", "a_low": "对照整体更低",
               "overlap": "有重叠 ⇒ 不给近似 p", "empty": "空池"}[kind]
        print("    %-18s %24s %24s   %s%s"
              % (s["spec"], "%.1f~%.1f" % (min(base["maxes"]), max(base["maxes"])),
                 "%.1f~%.1f" % (min(s["maxes"]), max(s["maxes"])), say,
                 "" if one is None else " ⇒ p=%.2e（双侧 %.2e）" % (one, min(1.0, 2 * one))))
    print("    ⇒ 位置差和散布差是**两件事**：位置差在这里是硬证据，散布差与尖刺率差在现有 n 下都不是。")

    print("⚠ 限制（不许删）：")
    print("  1) 离线重放既有档案，n 很小（对照池 6~9 轮）⇒ Fisher 保证不误报，但功效很低；")
    print("  2) 轮内 28 格不独立（一发事件常同帧几格一起抬）⇒ 读数级 p 会**虚高显著性**，结论只认轮级；")
    print("  3) 中位基准池内自算，池含尖刺轮会轻微自污染（n≥6 未修正）；轮间独立性同样未证；")
    print("  4) 散布的置换检验只考散布，且轮 max 之间有批次相关性（同窗轮共享环境）；p 的蒙特卡洛抖动已给在表头；")
    print("  5) 读数本身是 **1µs 量化**的 ⇒ 六轮池的 sd≈1.1µs 已在测量地板附近，别把「没散布」当成属性；")
    print("  6) 本表**不是通过率**：尖刺率、核心散布、位置分离三件事都只描述形态，越线与否仍由 score_run.py 判。")

if __name__ == "__main__":
    main()
