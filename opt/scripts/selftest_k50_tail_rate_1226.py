#!/usr/bin/env python3
"""selftest_k50_tail_rate_1226.py —— 尾率读数器的离线自检（**合成档案，不是 GPU 实测**）。
跑法： python3 opt/scripts/selftest_k50_tail_rate_1226.py
钉住四件最容易出错的事：闭式可查的精确二项区间、golden/样本数不全的轮必须被剔、
臂只认 so_attr 里的 ldpc md5、以及"与 summary.txt 对账"这道口径门真的能拦下漂移。
"""
import json
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import k50_tail_rate_1226 as T                                        # noqa: E402

CASES = []


def case(name, want, got):
    CASES.append((name, want == got, "want=%r got=%r" % (want, got)))


def close(name, want, got, tol=2e-4):
    CASES.append((name, abs(want - got) <= tol, "want≈%r got=%r" % (want, got)))


# ── 1) Clopper–Pearson：能用闭式/手册值抽查的地方全查一遍 ──────────────────
close("k=0,n=10 上界 = 1-0.025^(1/10)", 1 - 0.025 ** 0.1, T.clopper_pearson(0, 10)[1])
close("k=1,n=22 下界 = 1-0.975^(1/22)", 1 - 0.975 ** (1 / 22.0), T.clopper_pearson(1, 22)[0])
close("k=6,n=6  下界 = 0.025^(1/6)", 0.025 ** (1 / 6.0), T.clopper_pearson(6, 6)[0])
case("k=n ⇒ 上界恒为 1", 1.0, T.clopper_pearson(4, 4)[1])
case("k=0 ⇒ 下界恒为 0", 0.0, T.clopper_pearson(0, 7)[0])
close("手册值 3/9 下界 ≈0.0749", 0.0749, T.clopper_pearson(3, 9)[0], 3e-4)
close("手册值 3/9 上界 ≈0.7007", 0.7007, T.clopper_pearson(3, 9)[1], 3e-4)
case("n=0 ⇒ 两个 None（不给假数）", (None, None), T.clopper_pearson(0, 0))
# 第一版那两个 bug 必须再也回不来
close("回归：k=1,n=22 不再是 P(X>=k-1) 那个错值 0.0112", 0.00115, T.clopper_pearson(1, 22)[0], 1e-4)
close("回归：k=0,n=10 不再是方向反了的 0.0025", 0.30850, T.clopper_pearson(0, 10)[1], 1e-4)

# ── 2) rate()：0 越线时不许说"把握 100%"，要给出区间上沿 ────────────────────
def mk(tag, arm_max, ldpc="fb83ddf9", n=28, shell="own", summary=True):
    return tag, arm_max, ldpc, n, shell, summary


with tempfile.TemporaryDirectory() as td:
    def mkdir(tag, vals, ldpc="fb83ddf9", summ=None):
        d = os.path.join(td, tag)
        os.makedirs(d)
        with open(os.path.join(d, "result.json"), "w", encoding="utf-8") as f:
            json.dump({"50+00": {"PDSCH": vals}}, f)
        if ldpc:
            with open(os.path.join(d, "so_attr"), "w", encoding="utf-8") as f:
                f.write("libcuphy.so 11111111 /x/libcuphy.so\n")
                f.write("libcuphy_ldpc.so %s /x/libcuphy_ldpc.so\n" % ldpc)
        if summ:
            with open(os.path.join(d, "summary.txt"), "w", encoding="utf-8") as f:
                f.write(summ)
        return d

    # 干净池：3 轮都在 360 以下
    for i in range(3):
        mkdir("zE50f13q_b%d" % (i + 1), [300.0 + i] * 28)
    # golden 轮（样本 >1e5）必须被剔
    mkdir("zG50f13q_g1", [300.0] * 27 + [9.9e5])
    # n≠28 的轮必须被剔
    mkdir("zE50f13q_short", [300.0] * 21)
    # 锁频前缀必须被剔（黑名单 zE50lk）
    mkdir("zE50lk_x1", [300.0] * 28)
    # C69 臂（另一枚 ldpc md5）
    mkdir("zE50c69_b1", [330.0] * 28, ldpc="7206838a")
    # 仓库壳：没有 so_attr ⇒ 只认台账
    mkdir("cloneRepo_abB2_r1", [379.9] * 28, ldpc=None)
    # 未知壳（没 so_attr 也不在台账）⇒ arm=None
    mkdir("mystery_round", [340.0] * 28, ldpc=None)

    recs, mism = T.load_rounds(td, "50", 375.0, 15.0, ["zE50lk"])
    tags = sorted(r["tag"] for r in recs)
    case("golden / n≠28 / 锁频 三类轮都被剔掉",
         ["cloneRepo_abB2_r1", "mystery_round", "zE50c69_b1", "zE50f13q_b1", "zE50f13q_b2", "zE50f13q_b3"], tags)
    case("臂按 so_attr 的 ldpc md5 认（F13）", "F13", [r for r in recs if r["tag"] == "zE50f13q_b1"][0]["arm"])
    case("换一枚 ldpc md5 就换臂（C69）", "C69", [r for r in recs if r["tag"] == "zE50c69_b1"][0]["arm"])
    case("仓库壳走台账白名单", "F13", [r for r in recs if r["tag"] == "cloneRepo_abB2_r1"][0]["arm"])
    case("台账外且没 so_attr ⇒ 记 '?'（宁可标未知，不硬猜成 F13）", "?", [r for r in recs if r["tag"] == "mystery_round"][0]["arm"])
    # 口径自证：档案里那枚在册越线轮的原文是"max 379.9µs ⇒ 余量 −4.9µs"
    case("余量口径 = 预算−max ⇒ 379.9 那枚应当是 −4.9µs（与 §5.5.65 原文对上）",
         -4.9, round([r for r in recs if r["tag"] == "cloneRepo_abB2_r1"][0]["margin"], 1))

    f13 = [r for r in recs if r["arm"] == "F13" and r["shell"] == "own"]
    s = T.rate(f13, 375.0, 15.0, 6)
    case("干净池 n=3 越线 0", 0, s["fails"])
    case("干净池点估计 0%", 0.0, s["p_hat"])
    case("干净池不许把'把握'写成 100%（区间上沿必须 <1）", True, s["all6"][2] < 1.0 and s["all6"][0] == 1.0)
    s2 = T.rate([r for r in recs if r["arm"] == "F13" and r["shell"] == "repo"], 375.0, 15.0, 6)
    case("仓库壳只有 1 轮且越线 ⇒ p̂=1.0（n=1 就别说'尾率 100%'，区间会宽到没意义）",
         1.0, s2["p_hat"])
    six = ([{"tag": "ok%d" % i, "max": 340.0, "margin": 20.0} for i in range(5)]
           + [{"tag": "over1", "max": 365.0, "margin": -5.0}])
    s6 = T.rate(six, 375.0, 15.0, 6)
    case("6 轮里 1 轮越线 ⇒ p̂=1/6", 0.1667, s6["p_hat"])
    case("p̂=1/6 时 P(6 轮全过)=(5/6)^6≈0.335", 0.335, s6["all6"][0])
    case("越线轮要能被点名（便于回档案查）", ["over1"], s6["fail_tags"])
    case("P(6 轮全过) 随 p 单调下降", True, s2["all6"][0] < 1.0)
    case("空池 ⇒ n=0（不除零）", {"n": 0}, T.rate([], 375.0, 15.0, 6))

    # ── 3) 与 summary.txt 对账：一致时 0 条，漂了必须报出来 ────────────────
    d = os.path.join(td, "zE50f13q_b1")
    with open(os.path.join(d, "summary.txt"), "w", encoding="utf-8") as f:
        f.write("zE50f13q_b1 | ldpc=fb83ddf9 | PDSCH n=28 med 300.0/max 300.0(+75.0) |\n")
    _, mism = T.load_rounds(td, "50", 375.0, 15.0, ["zE50lk"])
    case("summary 与实算一致 ⇒ 对账 0 条", 0, len(mism))
    with open(os.path.join(d, "summary.txt"), "w", encoding="utf-8") as f:
        f.write("zE50f13q_b1 | ldpc=fb83ddf9 | PDSCH n=28 med 300.0/max 351.0(+9.0) |\n")
    _, mism2 = T.load_rounds(td, "50", 375.0, 15.0, ["zE50lk"])
    case("summary 漂了 ⇒ 必须报这一轮", ["zE50f13q_b1"], [x.split(":")[0] for x in mism2])

# ── 4) 半格边界：原始读数 .x5 四舍五入成一位小数，不许判成"口径已漂" ─────────
#     （12-27 收摊前预演真踩过：`zE50c69n_b6` 原始 max 恰为 330.75，
#       旧代码 `abs(smax-mx) > 0.05` 里 330.8 − 330.75 = 0.050000000000011371 ⇒ 判漂 ⇒ 整张判读表出不来）
with tempfile.TemporaryDirectory() as td4:
    def mkdir4(tag, vals, summ):
        d4 = os.path.join(td4, tag)
        os.makedirs(d4)
        with open(os.path.join(d4, "result.json"), "w", encoding="utf-8") as f:
            json.dump({"50+00": {"PDSCH": vals}}, f)
        with open(os.path.join(d4, "so_attr"), "w", encoding="utf-8") as f:
            f.write("libcuphy_ldpc.so 7206838a /x/libcuphy_ldpc.so\n")
        with open(os.path.join(d4, "summary.txt"), "w", encoding="utf-8") as f:
            f.write(summ)
        return d4
    SUM_8 = "PDSCH n=28 med 330.8/max 330.8(+44.2) |"
    mkdir4("zE50c69n_half", [330.75] * 28, "zE50c69n_half | ldpc=7206838a | " + SUM_8 + "\n")
    mkdir4("zE50c69n_plain", [330.8] * 28, "zE50c69n_plain | ldpc=7206838a | " + SUM_8 + "\n")
    _, mh = T.load_rounds(td4, "50", 375.0, 15.0, ["zE50lk"])
    case("半格读数（原始 330.75 印成 330.8）与普通读数一起 ⇒ 对账 0 条", [], [x.split(":")[0] for x in mh])
    recs4, _ = T.load_rounds(td4, "50", 375.0, 15.0, ["zE50lk"])
    case("半格那轮照常进池（不是被跳过，是分母里要有它）", 2, len(recs4))
    # 放宽只放宽浮点尘埃：真漂 0.15µs 必须还抓得住
    with open(os.path.join(td4, "zE50c69n_half", "result.json"), "w", encoding="utf-8") as f:
        json.dump({"50+00": {"PDSCH": [330.65] * 28}}, f)
    _, md = T.load_rounds(td4, "50", 375.0, 15.0, ["zE50lk"])
    case("原始改成 330.65 而 summary 仍印 330.8（差 0.15µs）⇒ 必须报这一轮",
         ["zE50c69n_half"], [x.split(":")[0] for x in md])
    case("报错要能看出差在哪个量级（印到 0.01µs，不许两边一模一样）",
         True, bool(md) and ("330.65" in md[0]) and ("330.80" in md[0]))

ok = sum(1 for _, o, _ in CASES if o)
for n, o, why in CASES:
    print("  %s %s%s" % ("✓" if o else "✗", n, "" if o else "  " + why))
print("selftest_k50_tail_rate_1226: PASS=%d FAIL=%d" % (ok, len(CASES) - ok))
sys.exit(0 if ok == len(CASES) else 1)
