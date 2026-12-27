#!/usr/bin/env python3
"""selftest_k50_arm_tail_fisher_1227.py —— 跨臂尖刺率工装的离线自检（**合成档案，不是 GPU 实测**）。

跑法： python3 opt/scripts/selftest_k50_arm_tail_fisher_1227.py

这工具的数要进裁定材料，所以自检重点在"会不会把证据说大"：
  * Fisher 双侧 p 必须钉在教科书的已知值上（Fisher 茶歇 0.242857…、202/184756、2/184756），
    特别要钉住**两侧定义用"不高于观测表概率的所有表"**，不许写成 2×单侧（小样本会顶到 2 再截断）；
  * 尖刺必须按"格读数 − 该格跨轮中位 ≥ 阈值"，边界 20.0 算命中、19.9 不算；
  * 轮级统计必须是"轮为单位"（同一轮里两处尖刺只算 1 轮）——这层是保守口径，结论只认它；
  * 池口径必须继承 k50_tail_rate_1226 / f13_k50_cell_ceiling_1227（28 样本门、臂只认 so_attr 的
    ldpc md5、cloneRepo 前缀认壳、K 分开、summary 对账不过就拒绝出表），且 K 要当**字符串**传；
  * 两个 root 里同一批次名只算一次（重复归档不许把 n 翻倍）；
  * 基准池 0 尖刺时**不许**给出"需要 N 轮"的假换算。
"""
import json
import os
import re
import statistics as st
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import k50_arm_tail_fisher_1227 as F                                       # noqa: E402

CASES = []


def case(name, want, got):
    CASES.append((name, want == got, "want=%r got=%r" % (want, got)))


def rnd(*pairs, base=300.0, n=28, tag=""):
    v = [base] * n
    for i, x in pairs:
        v[i] = x
    return {"v": v, "tag": tag, "max": max(v), "margin": 375.0 - max(v),
            "med": st.median(v), "shell": "own"}


# ── 1) Fisher 双侧精确 p：钉教科书值 ──────────────────────────────────────
# 茶歇常被引用的 0.242857 是 R 的 alternative="greater"（单侧）；本工装出的是双侧 17*2+2 / 70 = 0.485714
case("Fisher 茶歇 [[3,1],[1,3]] 双侧 ⇒ 0.485714（单侧才是被引用的 0.242857）",
     0.485714, round(F.fisher_two_sided(3, 1, 1, 3), 6))
case("[[1,9],[9,1]] ⇒ 202/184756 = 0.001093（**不是** 0.000541 的单侧×2）",
     0.001093, round(F.fisher_two_sided(1, 9, 9, 1), 6))
case("[[0,10],[10,0]] ⇒ 2/184756 = 0.00001083", 1.083e-05, round(F.fisher_two_sided(0, 10, 10, 0), 8))
case("[[5,5],[5,5]] 完全对称 ⇒ p=1.0", 1.0, F.fisher_two_sided(5, 5, 5, 5))
case("[[2,782],[0,168]] 小样本 0 命中 ⇒ p=1.0（不许假装显著）",
     1.0, F.fisher_two_sided(2, 782, 0, 168))
case("边缘退化 k=0 ⇒ p=1.0", 1.0, F.fisher_two_sided(0, 10, 0, 10))
case("某行空 ⇒ p=1.0（没有可比性，不是显著）", 1.0, F.fisher_two_sided(3, 20, 0, 0))
case("大效应 [[20,80],[0,100]] ⇒ p<0.001", True, F.fisher_two_sided(20, 80, 0, 100) < 0.001)
try:
    F.fisher_two_sided(-1, 5, 1, 5)
    case("负数格子 ⇒ ValueError", True, False)
except ValueError:
    case("负数格子 ⇒ ValueError", True, True)

# ── 2) 尖刺判定：格读数 − 该格跨轮中位 ≥ 阈值 ─────────────────────────────
R = [rnd((2, 325.0), tag="t1"), rnd(tag="t2"), rnd(tag="t3")]       # t1 的格2 抬 25µs
s = F.spike_stats(R, 20.0)
case("阈值 20 ⇒ 抬 25µs 的那格算 1 处尖刺", 1, s["hits"])
case("读数总数 = n×28", 84, s["n_read"])
case("尖刺轮数 = 1", 1, s["rounds_hit"])
case("幅度 = 25.0（基线取该格跨轮中位 300，不是全表均值）", 25.0, s["amp_max"])
case("尖刺格位记到具体格", {2: 1}, s["per_cell"])
case("0 尖刺池 ⇒ 幅度 None 而不是 0", None, F.spike_stats([rnd(tag="x")], 20.0)["amp_med"])
case("空池 ⇒ None（由调用方拒绝出表）", None, F.spike_stats([], 20.0))
# 边界：正好 20.0 算命中，19.9 不算
case("边界 ≥ 取等号：抬 20.0 ⇒ 1 处", 1, F.spike_stats([rnd((2, 320.0), tag="a"), rnd(tag="b"),
                                                        rnd(tag="c")], 20.0)["hits"])
case("19.9 ⇒ 0 处", 0, F.spike_stats([rnd((2, 319.9), tag="a"), rnd(tag="b"), rnd(tag="c")], 20.0)["hits"])
# 同一轮两处 ⇒ 读数 2 处 / 轮级 1 轮（保守口径的意义就在这）
s2 = F.spike_stats([rnd((2, 330.0), (9, 340.0), tag="a"), rnd(tag="b"), rnd(tag="c")], 20.0)
case("同轮两处尖刺 ⇒ 读数级 2 处", 2, s2["hits"])
case("同轮两处尖刺 ⇒ 轮级只算 1 轮（结论只认这层）", 1, s2["rounds_hit"])
case("轮级率 = 1/3", round(1 / 3.0, 4), round(s2["rate_round"], 4))
case("CP 区间上界随 n 小得很宽（n=3 时 0 命中也要给区间不是 0）",
     True, F.spike_stats([rnd(tag="a"), rnd(tag="b"), rnd(tag="c")], 20.0)["round_ci"][1] > 0.4)

# ── 3) 池规格解析 ────────────────────────────────────────────────────────
case("C69:50:own 解析", ("C69", "50", "own"), F.parse_spec("C69:50:own"))
case("省略壳 ⇒ 缺省 own", ("F13", "51", "own"), F.parse_spec("F13:51"))
for bad in ("C69", "C69:50:wrong", ":50:own", "C69::own"):
    try:
        F.parse_spec(bad)
        case("非法规格 %s ⇒ SystemExit" % bad, True, False)
    except SystemExit:
        case("非法规格 %s ⇒ SystemExit" % bad, True, True)

# ── 3b) 散布统计量、核心口径、位置分离 ───────────────────────────────────
case("sd：单值池 ⇒ 0（不许抛异常）", 0.0, F.disp_stat_sd([5.0]))
case("sd：[0,2] 总体口径 ⇒ 1.0", 1.0, F.disp_stat_sd([0.0, 2.0]))
case("p90−中位：[1,2,3,4] ⇒ p90=4.0 减中位 2.5 = 1.5", 1.5, round(F.disp_stat_p90med([1.0, 2.0, 3.0, 4.0]), 2))
case("p90−中位：单值 ⇒ 0", 0.0, F.disp_stat_p90med([7.0]))
case("置换：某池不足 2 轮 ⇒ 全 None（不硬算）", (None, None, None), F.perm_two_sided([1.0], [2.0, 3.0], F.disp_stat_sd, 200))
_pt = F.perm_two_sided([1.0, 2.0, 3.0, 4.0, 5.0], [2.9, 3.0, 3.1], F.disp_stat_sd, 2000)
case("置换：明显更散的一侧 ⇒ p 小（同向 ≤ 双侧）", True, _pt[0] <= 0.2 and _pt[1] <= _pt[0] + 1e-9)
case("置换：同一组数据自己比自己 ⇒ p 大", True, F.perm_two_sided(
    [1.0, 2.0, 3.0, 9.0, 10.0], [1.0, 2.0, 3.0, 9.0, 10.0], F.disp_stat_sd, 500)[0] > 0.9)
case("置换：固定种子 ⇒ 可复算（两次一模一样）",
     F.perm_two_sided([1.0, 5.0, 9.0], [2.0, 3.0], F.disp_stat_sd, 500),
     F.perm_two_sided([1.0, 5.0, 9.0], [2.0, 3.0], F.disp_stat_sd, 500))
case("置换：p 永远不许是 0（+1/(n+1) 修正）", True, min(F.perm_two_sided(
    [1.0, 20.0, 40.0], [2.0, 3.0, 4.0], F.disp_stat_sd, 500)[:2]) > 0.0)
case("完全分离 ⇒ a_high 且精确 p = 1/C(6,3) = 0.05", ("a_high", 0.05), F.sep_p([10.0, 11.0, 12.0], [1.0, 2.0, 3.0]))
case("完全分离反过来 ⇒ a_low 同一个 p", ("a_low", 0.05), F.sep_p([1.0, 2.0, 3.0], [10.0, 11.0, 12.0]))
case("有重叠 ⇒ 只报 overlap，不给近似 p", ("overlap", None), F.sep_p([10.0, 11.0, 12.0], [11.0, 12.0, 13.0]))
case("空池 ⇒ empty", ("empty", None), F.sep_p([], [1.0]))
case("大样本完全分离 ⇒ p 极小（1/C(43,9) ≈ 7.4e-7 量级）", True,
     F.sep_p([40.0] * 34, [10.0] * 9)[1] < 1e-6)
S3 = [rnd((2, 330.0), tag="hit"), rnd(tag="q1"), rnd(tag="q2")]
_s = F.spike_stats(S3, 20.0)
case("尖刺轮集合能被调用方拿去剔（核心口径的前提）", {"hit"}, set(_s["tags"]))

# ── 4) 端到端：合成档案（臂 / 壳 / K / 28 样本门 / 去重 / 拒绝出表）────────
SCRIPT = os.path.join(HERE, "k50_arm_tail_fisher_1227.py")


def mk(d, tag, vals, ldpc="fb83ddf9", key="50+00"):
    os.makedirs(os.path.join(d, tag), exist_ok=True)
    with open(os.path.join(d, tag, "result.json"), "w", encoding="utf-8") as f:
        json.dump({key: {"PDSCH": vals}}, f)
    if ldpc:
        with open(os.path.join(d, tag, "so_attr"), "w", encoding="utf-8") as f:
            f.write("%s /x/libs/arm/libcuphy_ldpc.so\n" % ldpc)
    mx = max(vals)
    with open(os.path.join(d, tag, "summary.txt"), "w", encoding="utf-8") as f:
        f.write("%s | PDSCH n=%d med %.1f/max %.1f(+%.1f) |\n"
                % (tag, len(vals), st.median(vals), mx, 375.0 - mx))
    return os.path.join(d, tag)


def run(extra, *roots):
    argv = [sys.executable, SCRIPT]
    for r in roots:
        argv += ["--root", r]
    p = subprocess.run(argv + list(extra), capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


def pool_line(out, spec):
    m = re.search(r"^\s+%s\s+(\d+)\s+(\d+)\s+(\d+).*?(\d+)/(\d+)\s+" % re.escape(spec), out, re.M)
    return None if m is None else tuple(int(x) for x in m.groups())


def p_line(out, spec):
    m = re.search(r"^\s+%s\s+\d+/\d+\s+p=([\d.]+)\s+\d+/\d+\s+p=([\d.]+)" % re.escape(spec), out, re.M)
    return None if m is None else (float(m.group(1)), float(m.group(2)))


with tempfile.TemporaryDirectory() as t1, tempfile.TemporaryDirectory() as t2:
    for i in range(4):                                        # F13 4 轮，其中 1 轮格2 抬 30µs
        v = [300.0] * 28
        if i == 0:
            v[2] = 330.0
        mk(t1, "zE50f13_b%d" % i, v)
    for i in range(3):                                        # C69 3 轮，全部平稳
        mk(t1, "zE50c69_b%d" % i, [300.0] * 28, ldpc="7206838a")
    rc, out = run(["--pool", "C69:50:own"], t1)
    case("端到端 rc=0", 0, rc)
    case("基准池 F13:K=50:own ⇒ n=4 读数112 尖刺1 尖刺轮1", (4, 112, 1, 1, 4), pool_line(out, "F13:K=50:own"))
    case("对照池 C69:K=50:own ⇒ n=3 全 0", (3, 84, 0, 0, 3), pool_line(out, "C69:K=50:own"))
    case("0 vs 1 的 Fisher 双侧 p = 1.0（不许报显著）", (1.0, 1.0), p_line(out, "C69:K=50:own"))
    rc2, out2 = run(["--base", "C69:50:own", "--pool", "F13:50:own"], t1)
    case("基准换成 0 尖刺池 ⇒ rc=0", 0, rc2)
    case("基准 0 尖刺 ⇒ 不给假的「需要 N 轮」换算", True, "换算无意义" in out2 and "该档需要" not in out2)
    # 臂识别：未知 md5 直接把 md5 当臂名（可追溯），不并入 F13
    mk(t2, "zE50f13_t2", [300.0] * 28)                    # t2 里也放一发 F13，保证对照池非空
    mk(t2, "zE50x_b1", [300.0] * 28, ldpc="99999999")
    rc3, out3 = run(["--base", "99999999:50:own", "--pool", "F13:50:own"], t2)
    case("未知 ldpc md5 ⇒ 臂名就是 md5（不静默归类）", 0, rc3)
    case("该池进表 n=1", (1, 28, 0, 0, 1), pool_line(out3, "99999999:K=50:own"))
    # 仓库壳：目录前缀 cloneRepo ⇒ shell=repo，臂靠批次台账
    mk(t2, "cloneRepo_c69c_k50_r1", [300.0] * 28, ldpc=None)
    _, out4 = run(["--base", "C69:50:repo", "--pool", "F13:50:own"], t2)
    case("仓库壳按前缀归 shell=repo 且臂靠台账认出 C69", (1, 28, 0, 0, 1), pool_line(out4, "C69:K=50:repo"))
    _, out5 = run(["--base", "C69:50:all", "--pool", "F13:50:own"], t2)
    case("--shell all ⇒ 自研 0 轮 + 仓库 1 轮 = 1 轮", (1, 28, 0, 0, 1), pool_line(out5, "C69:K=50:all"))
    # K 分开 + 28 样本门
    mk(t2, "zE51c69_b1", [300.0] * 28, ldpc="7206838a", key="51+00")
    _, out6 = run(["--base", "C69:51:own", "--pool", "F13:50:own"], t2)
    case("K=51 与 K=50 不混池", (1, 28, 0, 0, 1), pool_line(out6, "C69:K=51:own"))
    mk(t2, "zE50c69_short", [300.0] * 27, ldpc="7206838a")
    _, out7 = run(["--base", "C69:50:own", "--pool", "99999999:50:own"], t2)
    case("基准池为空 ⇒ 拒绝出表（27 样本的轮被 28 样本门剔掉）", True,
         "为空" in out7)
    # 两个 root 里同名批次只算一次
    mk(t2, "zE50dup_1", [300.0] * 28, ldpc="7206838a")
    import shutil
    shutil.copytree(os.path.join(t2, "zE50dup_1"), os.path.join(t1, "zE50dup_1"))
    _, out8 = run(["--base", "C69:50:own"], t1, t2)
    case("跨 root 同名批次只算一次（C69 = 3 轮 + dup 1 轮 = 4 轮，不是 5 轮）",
         (4, 112, 0, 0, 4), pool_line(out8, "C69:K=50:own"))
    # 缺 root / 阈值随动
    case("缺 --root ⇒ rc≠0", True, subprocess.run([sys.executable, SCRIPT],
         capture_output=True, text=True).returncode != 0)
    _, out9 = run(["--pool", "C69:50:own", "--spike", "40"], t1)
    case("--spike 40 ⇒ 抬 30µs 不再算尖刺（阈值真的随动）", (4, 112, 0, 0, 4), pool_line(out9, "F13:K=50:own"))
    _, outA = run(["--pool", "C69:50:own", "--nperm", "500"], t1)
    case("[3] 散布表出得来（含居中与裸置换两栏）", True,
         "[3] 轮 max" in outA and re.search(r"\d\.\d{4}/\d\.\d{4} \[\d\.\d{4}/\d\.\d{4}\]", outA) is not None)
    case("[3b] 核心散布出得来，且基准核心样本 = 3（剔掉那发尖刺轮）", True,
         "[3b]" in outA and "( 3)" in outA.split("[3b]")[1].split("[4]")[0])
    case("[4] 位置分离：合成池重叠 ⇒ 明说「不给近似 p」", True,
         "[4]" in outA and "不给近似 p" in outA.split("[4]")[1])
    outB = run(["--pool", "C69:50:own", "--cell", "2", "--nperm", "500"], t1)
    case("--cell 2 ⇒ [3] 换成具体格，且仍 rc=0", (0, True), (outB[0], "帧0槽4(j2) 的读数" in outB[1]))
    case("--cell 越界 ⇒ 拒绝", True, run(["--cell", "28"], t1)[0] != 0)
    case("--cell 越界的理由是「只认 −1 或 0..27」", True, "只认" in run(["--cell", "28"], t1)[1])
    _, outC = run(["--pool", "99999999:50:own", "--nperm", "200"], t2)
    case("有池不足 2 轮 ⇒ 散布写 n/a 而不是崩", True, "n/a" in outC)

ok = sum(1 for _, o, _ in CASES if o)
for n, o, why in CASES:
    print("  %s %s%s" % ("✓" if o else "✗", n, "" if o else "  " + why))
print("selftest_k50_arm_tail_fisher_1227: PASS=%d FAIL=%d（**合成档案自检，不是 GPU 实测**）"
      % (ok, len(CASES) - ok))
sys.exit(0 if ok == len(CASES) else 1)
