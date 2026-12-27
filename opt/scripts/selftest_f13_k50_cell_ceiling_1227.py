#!/usr/bin/env python3
"""selftest_f13_k50_cell_ceiling_1227.py —— 逐格天花板工装的离线自检（**合成档案，不是 GPU 实测**）。

跑法： python3 opt/scripts/selftest_f13_k50_cell_ceiling_1227.py

它要钉住的是"这个数能不能拿去当决策依据"，所以重点是**补位逻辑**（最容易把收益算大的地方）：
  * 天花板必须是"该格减到 0 之后，被第二名的值接管"，不许写成"该格比均值快多少"；
  * 达标所需 δ 必须在**每一轮**上都成立之前先看轮 max 的**中位**，不能只看单轮；
  * oracle（每轮削自己最差格）必须有平台期 —— 平台期就是单点优化的上限；
  * 池的口径必须继承 k50_tail_rate_1226.load_rounds()（28 样本门 / 臂只认 so_attr 的 ldpc md5 /
    壳按 cloneRepo 前缀 / golden 轮剔除 / summary 对账不过就拒绝出表）；
  * 槽号口径：默认 vectors 正本（DL 位次 j → 槽 2+j），`--slotmap dlpos` 复现旧标签差 1 槽。
"""
import json
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import f13_k50_cell_ceiling_1227 as C                                      # noqa: E402

CASES = []


def case(name, want, got):
    CASES.append((name, want == got, "want=%r got=%r" % (want, got)))


def rnd(*pairs, base=300.0, n=28):
    v = [base] * n
    for i, x in pairs:
        v[i] = x
    return {"v": v, "tag": "", "max": max(v), "margin": 375.0 - max(v), "med": 0.0, "shell": "own"}


# ── 1) 槽号口径（12-27 复核：vectors 是正本，DL_POS 数组不是槽号）──────────
case("vectors：j0 → 槽2", 2, C.slot_of_j(0))
case("vectors：j2 → 槽4", 4, C.slot_of_j(2))
case("vectors：j6 → 槽8", 8, C.slot_of_j(6))
case("dlpos（旧标签）：j0 → 槽0", 0, C.slot_of_j(0, "dlpos"))
case("dlpos（旧标签）：j5 → 槽8", 8, C.slot_of_j(5, "dlpos"))
try:
    C.slot_of_j(3, "wrong")
    case("非法 slotmap ⇒ ValueError", True, False)
except ValueError:
    case("非法 slotmap ⇒ ValueError", True, True)
case("i=2 ⇒ 帧0槽4(j2)（与 §5.5.74 的『结构位 帧0 槽4』同一口径）", "帧0槽4(j2)", C.label(2))
case("i=19 ⇒ 帧2槽7(j5)（vectors 正本）", "帧2槽7(j5)", C.label(19))
case("i=19 ⇒ 帧2槽8(j5)（旧 DL_POS 标签，差 1 槽）", "帧2槽8(j5)", C.label(19, "dlpos"))
case("格数恒 28（7 根/帧 × 4 帧）", 28, C.NCELL)

# ── 2) 池的自证：med_round_max 的减法只作用在指定格，且不许减成负数 ────────
R = [rnd((2, 350.0), (9, 347.0)), rnd((2, 352.0), (9, 346.0)), rnd((2, 349.0), (9, 345.0))]
case("未减时 = 轮 max 的中位", 350.0, C.med_round_max(R, [], 0.0))
case("只减指定格，别的格不动（δ=6 → 第二名 347 补位）",
     346.0, C.med_round_max(R, [2], 6.0))
case("δ 超过格值也不许变负数（减 999 后其余格照旧）",
     346.0, C.med_round_max(R, [2], 999.0))
case("减的不是 max ⇒ 轮 max 不变", 350.0, C.med_round_max(R, [9], 2.0))
case("argmax：拿每轮最差格的位次", [2, 2, 2], [C.argmax_of(r) for r in R])
case("runner-up gap：350-347 = 3", 3.0, C.runnerup_gap(R[0]))

# ── 3) 天花板 = 被第二名接管后的读数（不是"这一格比别人快多少"）───────────
ce = C.ceiling(R, 350.0, 2, 347.0)
case("天花板 = 350 − 346（第二名的中位）= 4.0µs", 4.0, round(ce["gain"], 1))
case("地板 = 第二名的中位 346.0", 346.0, ce["floor"])
case("target=347 ⇒ 最小 δ = 3.0（中位口径，不是每轮都压到 347）", 3.0, ce["delta"])
case("target 低于地板 ⇒ 判不可达，不许给假 δ", None, C.ceiling(R, 350.0, 2, 340.0)["delta"])
case("非最差格（这里没有别的高格）天花板 = 0",
     0.0, round(C.ceiling(R, 350.0, 5, 340.0)["gain"], 1))

# ── 4) oracle：单点优化必有平台期，平台期就是上限 ─────────────────────────
curve, best = C.oracle_curve(R, 347.0, deltas=(0, 3, 6, 99))
case("oracle δ=0 ⇒ 原中位 350", 350.0, dict(curve)[0])
case("oracle δ=3 ⇒ 347", 347.0, dict(curve)[3])
case("oracle δ=6 与 δ=99 都停在 346（平台期 = 第二名的中位）",
     (346.0, 346.0), (dict(curve)[6], dict(curve)[99]))
case("oracle 达标 δ = 3.0", 3.0, best)
case("oracle 也够不着的 target ⇒ None", None, C.oracle_curve(R, 344.0)[1])

# ── 5) 贪心：最少几格一起减；做不到必须报"做不到"，不许硬凑一个数 ──────────
ch, cur, ok = C.greedy_set(R, 350.0, 6.0, 346.0)
case("δ=6 达标 346 ⇒ 最少 1 格（就是帧0槽4 那格）", [2], ch)
case("贪心读数 346 / ok", (346.0, True), (cur, ok))
# 「达标」= **轮 max 的中位**，所以中位口径下只要**过半轮**压下去就行：2 格就够（12-27 手算复核）
ch2, cur2, ok2 = C.greedy_set(R, 350.0, 6.0, 344.0)
case("δ=6 到中位 344 ⇒ 2 格就够（中位口径：过半轮达标即可，不是每轮都达标）",
     (True, 2, 344.0), (ok2, len(ch2), cur2))
ch3, cur3, ok3 = C.greedy_set(R, 350.0, 6.0, 340.0)
case("δ=6 到中位 340 ⇒ 全 28 格都减也 ok=False（地板 344，不许假称可达）",
     (False, 28, 344.0), (ok3, len(ch3), cur3))

# ── 6) 端到端：池口径必须继承 load_rounds()，空池/漂账一律拒绝出表 ─────────
SCRIPT = os.path.join(HERE, "f13_k50_cell_ceiling_1227.py")


def pool_n(out):
    """从表头里取 `池 n=X 轮`（表头换行/措辞变了就返回 None，宁可自检失败也不许默认通过）。"""
    m = re.search(r"池 n=(\d+) 轮", out)
    return None if m is None else int(m.group(1))


def hit_label(out):
    """取 [1] 表里第一行（每轮最差格）的格名。"""
    m = re.search(r"\n    (帧\d槽\(j?\d|帧\d槽\d\(j\d\))\s+\d+/\d+ 轮", out)
    return None if m is None else m.group(1)


def run(root, *extra):
    p = subprocess.run([sys.executable, SCRIPT, "--root", root] + list(extra),
                       capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


def mk(d, tag, vals, ldpc="fb83ddf9", key="50+00", summ=True):
    os.makedirs(os.path.join(d, tag), exist_ok=True)
    with open(os.path.join(d, tag, "result.json"), "w", encoding="utf-8") as f:
        json.dump({key: {"PDSCH": vals}}, f)
    if ldpc:
        with open(os.path.join(d, tag, "so_attr"), "w", encoding="utf-8") as f:
            f.write("%s /x/libs/F13/libcuphy_ldpc.so\n11111111 /x/libs/F13/libairan.so\n" % ldpc)
    if summ:
        mx = max(vals)
        with open(os.path.join(d, tag, "summary.txt"), "w", encoding="utf-8") as f:
            f.write("%s | PDSCH n=%d med %.1f/max %.1f(+%.1f) |\n"
                    % (tag, len(vals), sorted(vals)[len(vals) // 2], mx, 375.0 - mx))
    return os.path.join(d, tag)


with tempfile.TemporaryDirectory() as td:
    mk(td, "zE50f13q2_b1", [300.0] * 28 + [0])            # 29 个样本 ⇒ 样本数门该剔
    mk(td, "zE50f13q2_b2", [300.0] * 28)
    mk(td, "zE50f13q2_b3", [300.0] * 27)                  # 27 个 ⇒ 剔
    mk(td, "zE50f13q2_b4", [300.0] * 28, ldpc="99999999") # 臂不是 F13 ⇒ --arm F13 时剔
    mk(td, "zE50f13q2_b5", [300.0] * 28, key="49+00")     # K 不是 50 ⇒ 剔
    mk(td, "zE50f13q2_b6", [300.0] * 28 + [999999.0][:0] + [300.0])  # 29 ⇒ 剔
    rc, out = run(td, "--arm", "F13", "--shell", "own")
    case("28 样本门：只有 b2 合格 ⇒ n=1", 1, pool_n(out))
    case("正常出表 ⇒ rc=0", 0, rc)

    with tempfile.TemporaryDirectory() as t2:
        mk(t2, "zE_ok", [300.0] * 28)
        rc2, out2 = run(t2, "--arm", "NOTARM")
        case("臂不匹配 ⇒ 空池 ⇒ 拒绝出表 rc≠0", True, rc2 != 0)
        case("空池的措辞不许是 0 行的表", True, "池为空" in out2)
        d3 = mk(t2, "cloneRepo_abB1_r1", [300.0] * 28)
        rc3, out3 = run(t2, "--shell", "own")
        case("仓库壳按 cloneRepo 前缀归类 ⇒ --shell own 时只有 zE_ok", 1, pool_n(out3))
        rc4, out4 = run(t2, "--shell", "all")
        case("--shell all ⇒ 两发都进池", 2, pool_n(out4))
        with open(os.path.join(d3, "so_attr"), "w", encoding="utf-8") as f:
            f.write("fb83ddf9 /x/libs/F13/libcuphy_ldpc.so\n")
        case("仓库壳没有 so_attr 也能靠台账白名单认臂（--shell all）", 2, pool_n(run(t2, "--shell", "all")[1]))
        # summary 漂了 ⇒ 必须拒绝
        bad = mk(t2, "zE_drift", [300.0] * 28, summ=False)
        with open(os.path.join(bad, "summary.txt"), "w", encoding="utf-8") as f:
            f.write("zE_drift | PDSCH n=28 med 300.0/max 351.0(+24.0) |\n")
        rc5, out5 = run(t2, "--shell", "all")
        case("summary 与实算不一致 ⇒ 拒绝出表（口径门真的会拦）", True, rc5 != 0 and "对账不过" in out5)

    # 端到端出标签：i=19 那格在两种口径下差 1 槽
    with tempfile.TemporaryDirectory() as t3:
        v = [300.0] * 28
        v[19] = 358.0
        v[2] = 340.0
        mk(t3, "zE_lab", v)
        _, o_v = run(t3)
        _, o_d = run(t3, "--slotmap", "dlpos")
        case("默认口径把 i=19 标成 帧2槽7", "帧2槽7(j5)", hit_label(o_v))
        case("旧口径把同一格标成 帧2槽8", "帧2槽8(j5)", hit_label(o_d))
        case("缺 --root ⇒ 拒绝", True, subprocess.run([sys.executable, SCRIPT],
             capture_output=True, text=True).returncode != 0)

ok = sum(1 for _, o, _ in CASES if o)
for n, o, why in CASES:
    print("  %s %s%s" % ("✓" if o else "✗", n, "" if o else "  " + why))
print("selftest_f13_k50_cell_ceiling_1227: PASS=%d FAIL=%d（**合成档案自检，不是 GPU 实测**）"
      % (ok, len(CASES) - ok))
sys.exit(0 if ok == len(CASES) else 1)
