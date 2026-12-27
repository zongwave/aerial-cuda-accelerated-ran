#!/usr/bin/env python3
"""selftest_c69k50n30_judread_1227.py —— 判读表执行器的离线自检（**合成档案，不是 GPU 实测**）。

跑法： python3 opt/scripts/selftest_c69k50n30_judread_1227.py

这工具要在出数之后替人按 §4 落档，所以自检全部围绕"会不会把话说大 / 说歪"：
  * 三档越线的**分档边界**：0 / 1 / ≥2；余量恰好 15.0µs（max=360.0）**不算越线**；
  * 预登记里那三个百分数必须由代码自己算出来对上：0/30 ⇒ 上界 11.6% 与 6 连过下界 47.8%、
    1/30 ⇒ 3.3% / 17.2%、0 尖刺那句的"抓到 0 发的概率" ⇒ 10.8%；
  * 第 4 档（尖刺）与第 1~3 档（越线）**并行不覆盖**：造一发不越线的尖刺，两档要同时出现；
  * 第 5 档是**二值观测**（固定格 19 = 帧2槽7(j5)），第 6 档是**嫌疑**（只记不改判）——
    造一个"整池中位抬 10µs 但没人越线"的池，第 6 档必须响、越线档必须仍是第 1 档；
  * 同名轮在两个根里内容不同 ⇒ **拒绝出表**（不许按参数顺序静默挑一份）；
  * 容量锚（`zE50c69w*`）与仓库壳轮**不进分母**；样本数 ≠28 的轮不进分母；
  * 池规模 ≠ 预登记 30 ⇒ 必须自己喊出来，不许照抄 §4 的百分数。
"""
import json
import os
import statistics as st
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import c69k50n30_judread_1227 as J                                          # noqa: E402

SCRIPT = os.path.join(HERE, "c69k50n30_judread_1227.py")
CASES = []


def case(name, want, got):
    CASES.append((name, want == got, "want=%r got=%r" % (want, got)))


def mk(d, tag, vals, ldpc="7206838a", key="50+00", shell_md5=True):
    """造一枚合成轮：result.json + so_attr（7206838a = C69）+ summary.txt（供口径对账）。"""
    os.makedirs(os.path.join(d, tag), exist_ok=True)
    with open(os.path.join(d, tag, "result.json"), "w", encoding="utf-8") as f:
        json.dump({key: {"PDSCH": vals}}, f)
    if ldpc and shell_md5:
        with open(os.path.join(d, tag, "so_attr"), "w", encoding="utf-8") as f:
            f.write("%s /x/libs/arm/libcuphy_ldpc.so\n" % ldpc)
    mx = max(vals)
    with open(os.path.join(d, tag, "summary.txt"), "w", encoding="utf-8") as f:
        f.write("%s | PDSCH n=%d med %.1f/max %.1f(+%.1f) |\n"
                % (tag, len(vals), st.median(vals), mx, 375.0 - mx))
    return os.path.join(d, tag)


def run(roots, extra=()):
    argv = [sys.executable, SCRIPT]
    for r in roots:
        argv += ["--root", r]
    p = subprocess.run(argv + list(extra), capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


def flat(n, base=330.0, **spots):
    v = [base] * n
    for k, x in spots.items():
        v[int(k[1:])] = x
    return v


def pool(n=30, **kw):
    return [{"tag": "zE50c69n_b%02d" % i, "v": flat(28, **kw.get("spot", {})) if kw.get("spot") and i in kw["spot"]["on"] else flat(28),
             "max": 0.0, "margin": 0.0, "med": 0.0, "shell": "own"} for i in range(1, n + 1)]


# ── 1) 越线三档与预登记百分数（函数级，直接算） ────────────────────────────
def recs(vals):
    out = []
    for i, mx in enumerate(vals):
        out.append({"tag": "zE50c69n_b%02d" % (i + 1), "max": mx, "margin": 375.0 - mx})
    return out


e0 = J.exceed_stats(recs([330.0] * 30), 15.0, 6)
case("0/30 越线 ⇒ 上界 11.6%（预登记那句）", "11.6%", J.pct(e0["cp"][1]))
case("0/30 ⇒ P(6 连过) 下界 47.8%（预登记那句）", "47.8%", J.pct(e0["all_pass"][2]))
case("0/30 ⇒ 落第 1 档", True, J.row_overline(e0, 6).startswith("第 1 档"))
e1 = J.exceed_stats(recs([330.0] * 29 + [361.0]), 15.0, 6)
case("1/30 ⇒ 点估计 3.3% / 上界 17.2%（预登记那句）", ("3.3%", "17.2%"),
     (J.pct(e1["p"]), J.pct(e1["cp"][1])))
case("1/30 ⇒ 落第 2 档", True, J.row_overline(e1, 6).startswith("第 2 档"))
e2 = J.exceed_stats(recs([330.0] * 28 + [361.0, 362.0]), 15.0, 6)
case("2/30 ⇒ 落第 3 档", True, J.row_overline(e2, 6).startswith("第 3 档"))
edge = J.exceed_stats(recs([330.0] * 29 + [360.0]), 15.0, 6)
case("max 恰好 360.0（余量恰好 15.0）⇒ **不算**越线，仍第 1 档", ("0", "第 1 档"),
     (str(edge["fails"]), J.row_overline(edge, 6)[:5]))

# ── 2) 第 4 档那句"抓到 0 发的概率" ───────────────────────────────────────
zero = {"n": 30, "n_read": 840, "hits": 0, "rounds_hit": 0, "tags": [], "per_cell": {},
        "amp_med": None, "amp_max": None}
case("0 尖刺 + F13 轮级率 2/28 ⇒ 抓到 0 发的概率 10.8%（预登记那句）",
     True, "10.8%" in J.row_spike(zero, 2.0 / 28.0))
case("0 尖刺 ⇒ 文案写「仍未抓到」而不是「证明没有尖刺」", True,
     "仍未抓到" in J.row_spike(zero, 2.0 / 28.0))
some = dict(zero, hits=1, rounds_hit=1, tags=["zE50c69n_b07"], per_cell={6: 1},
            amp_med=25.6, amp_max=25.6)
case("1 处尖刺 ⇒ 第 4 档说「仍未证」并点名格位（帧0槽8(j6)）", True,
     "仍未证" in J.row_spike(some, 2.0 / 28.0) and "帧0槽8(j6)×1" in J.row_spike(some, 2.0 / 28.0))

# ── 3) 第 5 档固定格的标签与二值 ──────────────────────────────────────────
rr = [{"tag": "r%d" % i, "v": flat(28)} for i in range(10)]
h, txt = J.row_cell(rr, 19, 20.0)
case("格 19 的标签 = 帧2槽7(j5)（§4 第 5 档那一格）", True, "第 5 档｜帧2槽7(j5)：" in txt)
case("全平稳 ⇒ 第 5 档不触发", False, h)
rr2 = [dict(x) for x in rr]
rr2[3]["v"][19] = 356.0
h2, txt2 = J.row_cell(rr2, 19, 20.0)
case("某轮格 19 抬 25µs ⇒ 第 5 档触发二值观测", True, h2 and "二值观测" in txt2)

# ── 4) 端到端：分档并行 / 并行不覆盖 / 安静度 / 池卫生 ─────────────────────
with tempfile.TemporaryDirectory() as t:
    for i in range(1, 31):
        mk(t, "zE50c69n_b%02d" % i, flat(28))
    rc, out = run([t])
    case("端到端 30 轮全平稳 ⇒ rc=0", 0, rc)
    case("  └ 第 1 档 + 第 4 档『仍未抓到』同时出现", True,
         "第 1 档" in out and "仍未抓到" in out)
    case("  └ 预登记三个百分数在输出里都出现（11.6% / 47.8% / 10.8%）", True,
         all(x in out for x in ("11.6%", "47.8%", "10.8%")))
    case("  └ 未触发安静度嫌疑", True, "未触发" in out.split("第 6 档")[1][:200])

with tempfile.TemporaryDirectory() as t:
    for i in range(1, 31):
        v = flat(28)
        if i == 7:
            v[6] = 355.0                              # 单格 +25µs，整轮 max 仍 355 ⇒ 不越线
        mk(t, "zE50c69n_b%02d" % i, v)
    rc, out = run([t])
    case("一发不越线的尖刺 ⇒ 第 1 档与第 4 档**并行**（不互相覆盖）", True,
         "第 1 档" in out and "第 4 档" in out and "抓到尖刺 1 处" in out)

with tempfile.TemporaryDirectory() as t:
    for i in range(1, 31):
        mk(t, "zE50c69n_b%02d" % i, flat(28, base=340.0))   # 整体抬 10µs，仍无人越线
    rc, out = run([t])
    case("整池中位抬 10µs ⇒ 第 6 档「窗口不安静」嫌疑", True, "窗口不安静" in out)
    case("  └ 只记不改判：越线层仍第 1 档", True, "第 1 档" in out and "第 2 档" not in out)

with tempfile.TemporaryDirectory() as t:
    for i in range(1, 31):
        mk(t, "zE50c69n_b%02d" % i, flat(28))
    mk(t, "zE50c69w_a1", flat(28, base=334.8))              # 同窗位级 golden 的容量锚
    mk(t, "cloneRepo_c69c_k50_r1", flat(28), ldpc=None)      # 仓库壳（臂按台账）
    mk(t, "zE50c69n_short", flat(27))                        # 样本数不齐
    rc, out = run([t])
    case("容量锚 / 仓库壳 / 27 样本轮 ⇒ 都不进分母（n 仍是 30）", True,
         "n=30" in out and "zE50c69w_a1" not in out and "cloneRepo_c69c_k50_r1" not in out
         and "zE50c69n_short" not in out)

with tempfile.TemporaryDirectory() as t1, tempfile.TemporaryDirectory() as t2:
    for i in range(1, 31):
        mk(t1, "zE50c69n_b%02d" % i, flat(28))
    mk(t2, "zE50c69p_b01", flat(28))                         # 只在 t2 的一轮 ⇒ 合法并入，n=31
    rc, out = run([t1, t2])
    case("两个根各有独立轮 ⇒ 合并（n=31）并自己喊「池规模 ≠ 30」", True,
         "n=31" in out and "池规模 31 ≠ 预登记 30" in out)
    mk(t2, "zE50c69n_b01", flat(28, base=331.0))             # 同名不同内容
    rc2, out2 = run([t1, t2])
    case("同名轮在两格里内容不同 ⇒ **拒绝出表**（rc≠0，不静默挑一份）", True,
         rc2 != 0 and "拒绝出表" in out2)

n_ok = sum(1 for _, ok, _ in CASES if ok)
for name, ok, why in CASES:
    print("%-5s %s%s" % ("OK" if ok else "FAIL", name, "" if ok else "  " + why))
print("\n自检 %d/%d 合预期（**合成档案自检，不是 GPU 实测**）" % (n_ok, len(CASES)))
sys.exit(0 if n_ok == len(CASES) else 1)
