#!/usr/bin/env python3
"""`c69k49_judread_1228.py` 的自检（**合成档案自检，不是 GPU 实测**）。

覆盖预登记 `opt/notes/c69k49_prereg_1228.md` §4 五行各自的分支，加三条"必须拒绝出表"的边界：
  1 Δ≤−5µs / 2 |Δ|<5µs / 3 Δ>+5µs 三个分支各打各的话术；
  4 六轮里有一轮余量不足 ⇒ 落第 2 行；
  5 F13 对照只有一发 ⇒ Δ 写「未定」，不许拿跨窗基线代凑；
  6 整窗漂移（F13 那发对在册基线偏移 > 5µs）⇒ 单列并降级；
  7 诱饵指纹（同目录形状、ldpc md5 不是在册那枚）⇒ 直接拒绝；
  8 同名轮跨根不同内容 ⇒ 拒绝（分母不确定）；
  9 在册基线值与 §4 印值不符 ⇒ 拒绝（档案被动过）；
 10 summary.txt 半格读数（原始 .x5）⇒ 不许判"口径已漂"（§5.5.88 的回归）。
"""
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
JUD = os.path.join(HERE, "c69k49_judread_1228.py")
C69, F13 = "7206838a", "fb83ddf9"
DECOY = "aaaaaaaa"
CASES = []


def case(name, ok, why=""):
    CASES.append((name, bool(ok), why))


def mk(td, tag, ldpc, vals, smax=None, smar=None):
    d = os.path.join(td, tag)
    os.makedirs(d)
    with open(os.path.join(d, "result.json"), "w", encoding="utf-8") as f:
        json.dump({"49+00": {"PDSCH": [float(x) for x in vals]}}, f)
    with open(os.path.join(d, "so_attr"), "w", encoding="utf-8") as f:
        f.write("81814e3a /x/libs/%s/libcuphy.so\n%s /x/libs/%s/libcuphy_ldpc.so\n"
                % ("C69onf13" if ldpc == C69 else "F13", ldpc, "C69onf13" if ldpc == C69 else "F13"))
    if smax is not None:
        with open(os.path.join(d, "summary.txt"), "w", encoding="utf-8") as f:
            f.write("%s | ldpc=%s | PDSCH n=28 med %.1f/max %.1f(%+.1f) |\n"
                    % (tag, ldpc, smax, smax, smar))
    return d


def vec(mxs, spike_idx=None, spike_by=0.0):
    v = [100.0 + i for i in range(28)]
    v[27] = mxs
    if spike_idx is not None:
        v[spike_idx] += spike_by
    return v


def run(roots, baseline):
    cmd = [sys.executable, JUD]
    for r in roots:
        cmd += ["--root", r]
    cmd += ["--baseline-root", baseline]
    p = subprocess.run(cmd, capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


with tempfile.TemporaryDirectory() as td:
    base = os.path.join(td, "baseline")
    os.makedirs(base)
    # 在册基线：§4 印的 338.9 / 340.0
    mk(base, "zK49f13_r1", F13, vec(338.9), smax=338.9, smar=36.1)
    mk(base, "zK49f13_r2", F13, vec(340.0), smax=340.0, smar=35.0)

    def batch(name, c69max, f13max):
        b = os.path.join(td, name)
        os.makedirs(b)
        for i, mx in enumerate(c69max, 1):
            mk(b, "zF49c69_b%d" % i, C69, vec(mx), smax=round(mx, 1), smar=round(375.0 - mx, 1))
        for i, mx in enumerate(f13max, 1):
            mk(b, "zF49f13_a%d" % i, F13, vec(mx), smax=round(mx, 1), smar=round(375.0 - mx, 1))
        return b

    # 1) Δ = 330 − 340 = −10 ⇒ 复现
    rc, out = run([batch("b1", [330.0] * 6, [339.0, 341.0])], base)
    case("1 Δ=-10µs ⇒ 落「位置差在 K=49 复现」",
         rc == 0 and "位置差在 K=49 **复现**" in out and "Δ = -10.0" in out, out[-400:])
    case("1b 六轮 0 越线 ⇒ 第 1 行话术带 CP 上界 45.9% 与 P(6 连过) 2.5%",
         "当代实测 6/6" in out and "45.9%" in out and "下界只有 **2.5%**" in out, out[-400:])
    # 1b-数字：话术说下界 2.5%，那这行**数字**的下界必须也是 2.5%。
    # 12-28 的真实缺陷就是话术对、数字反（印成"下界 100.0%"），而旧断言只看话术 ⇒ 全绿放过。
    case("1c 数字行下界 = 2.5%（不是 100.0%）⇒ 上下界不许写反",
         "下界 **2.5%**" in out and "下界 **100.0%**" not in out, out[-400:])
    case("1d 负控：旧写法在这格上必须被抓住（它把 100.0% 标成下界）",
         "上界 100.0%" in out, out[-400:])

    # 2) Δ = 338 − 340 = −2 ⇒ 不复现
    rc, out = run([batch("b2", [338.0] * 6, [339.0, 341.0])], base)
    case("2 |Δ|=2µs ⇒ 落「降级为 K=50 一处观测」",
         rc == 0 and "降级为「K=50 一处观测」" in out, out[-300:])

    # 3) Δ = 350 − 340 = +10 ⇒ 顶回
    rc, out = run([batch("b3", [350.0] * 6, [339.0, 341.0])], base)
    case("3 Δ=+10µs ⇒ 落「换臂理由直接顶回」", rc == 0 and "直接顶回" in out, out[-300:])

    # 4) 一轮余量不足（361 > 360）⇒ 第 2 行
    rc, out = run([batch("b4", [330.0, 361.0, 330.0, 330.0, 330.0, 330.0], [339.0, 341.0])], base)
    case("4 有一轮余量不足 ⇒ 落第 2 行「候选臂出现交付臂没有的失败」",
         rc == 0 and "候选臂在交付档上出现了交付臂没有的失败" in out and "zF49c69_b2" in out, out[-300:])

    # 5) F13 对照只有一发 ⇒ Δ 未定
    b5 = os.path.join(td, "b5")
    os.makedirs(b5)
    for i in range(1, 7):
        mk(b5, "zF49c69_b%d" % i, C69, vec(330.0), smax=330.0, smar=45.0)
    mk(b5, "zF49f13_a1", F13, vec(339.0), smax=339.0, smar=36.0)
    rc, out = run([b5], base)
    case("5 F13 对照只 1 发 ⇒ Δ 写「未定」而不是拿基线代凑",
         rc == 0 and "未定：F13 对照读到 1 发" in out, out[-300:])

    # 6) 整窗漂移：F13 那发 320（对基线 338.9 偏 −18.9）
    rc, out = run([batch("b6", [330.0] * 6, [320.0, 322.0])], base)
    case("6 F13 对在册基线偏移 > 5µs ⇒ 单列「整窗漂移」并降级 Δ 解释",
         rc == 0 and "整窗漂移" in out and "跨窗不可比" in out, out[-400:])

    # 7) 诱饵指纹 ⇒ 拒绝
    b7 = os.path.join(td, "b7")
    os.makedirs(b7)
    mk(b7, "zF49c69_b1", DECOY, vec(330.0), smax=330.0, smar=45.0)
    rc, out = run([b7], base)
    case("7 诱饵 ldpc 指纹 ⇒ 拒绝出表（rc≠0 且点名不是那枚 .so）",
         rc != 0 and "不是那枚 .so" in out, out[-300:])

    # 8) 同名轮跨根不同内容 ⇒ 拒绝
    b8a, b8b = os.path.join(td, "b8a"), os.path.join(td, "b8b")
    os.makedirs(b8a); os.makedirs(b8b)
    mk(b8a, "zF49c69_b1", C69, vec(330.0), smax=330.0, smar=45.0)
    mk(b8b, "zF49c69_b1", C69, vec(331.0), smax=331.0, smar=44.0)
    rc, out = run([b8a, b8b], base)
    case("8 同名轮两根内容不同 ⇒ 拒绝（分母不确定）", rc != 0 and "同名轮" in out, out[-300:])

    # 9) 在册基线被换过 ⇒ 拒绝
    bad = os.path.join(td, "badbase")
    os.makedirs(bad)
    mk(bad, "zK49f13_r1", F13, vec(345.0), smax=345.0, smar=30.0)
    mk(bad, "zK49f13_r2", F13, vec(340.0), smax=340.0, smar=35.0)
    rc, out = run([batch("b9", [330.0] * 6, [339.0, 341.0])], bad)
    case("9 基线值与 §4 印值不符 ⇒ 拒绝出表", rc != 0 and "与预登记 §4 印的" in out, out[-300:])

    # 10) 半格读数（原始 330.75 印成 330.8）⇒ 不许判口径已漂
    b10 = os.path.join(td, "b10")
    os.makedirs(b10)
    for i in range(1, 7):
        mk(b10, "zF49c69_b%d" % i, C69, vec(330.75), smax=330.8, smar=44.2)
    mk(b10, "zF49f13_a1", F13, vec(339.0), smax=339.0, smar=36.0)
    mk(b10, "zF49f13_a2", F13, vec(341.0), smax=341.0, smar=34.0)
    rc, out = run([b10], base)
    case("10 原始读数压在半格（330.75 印 330.8）⇒ 照常出表（§5.5.88 回归）",
         rc == 0 and "读到的 C69 轮 n=6" in out, out[-400:])

    # 11) 尖刺：某格抬 25µs ⇒ 点名格位
    b11 = os.path.join(td, "b11")
    os.makedirs(b11)
    for i in range(1, 7):
        v = vec(330.0, spike_idx=(8 if i == 3 else None), spike_by=25.0)
        mk(b11, "zF49c69_b%d" % i, C69, v, smax=330.0, smar=45.0)
    mk(b11, "zF49f13_a1", F13, vec(339.0), smax=339.0, smar=36.0)
    mk(b11, "zF49f13_a2", F13, vec(341.0), smax=341.0, smar=34.0)
    rc, out = run([b11], base)
    case("11 尖刺格 ⇒ 点名格位并带上功效 35.9%（抓到 0 发不能写尾部风险低）",
         rc == 0 and "尖刺格位" in out and "35.9%" in out, out[-500:])

    # 12) 空池 ⇒ 不许当 FAIL，要报"还没数"
    rc, out = run([os.path.join(td, "empty")], base)
    case("12 空池 ⇒ 报「还没落地/认不出臂」而不是判 FAIL",
         rc != 0 and "还没落地" in out, out[-200:])

    # 13) 上下界单调性：把 1~6 各档都扫一遍，点估必须夹在下界与上界之间
    import re as _re
    def _bounds(text):
        m = _re.search(r"P\(同指纹 (\d+) 连过\)：点估 ([\d.]+)%，下界 \*\*([\d.]+)%\*\*，上界 ([\d.]+)%", text)
        return None if not m else (float(m.group(2)), float(m.group(3)), float(m.group(4)))
    scans, ok_scan = [], True
    for k in range(0, 7):
        mxs = [330.0] * 6
        for j in range(k):
            mxs[j] = 361.0 + j          # 前 k 轮越线
        rc, out = run([batch("s%d" % k, mxs, [339.0, 341.0])], base)
        b = _bounds(out)
        scans.append((k, b))
        if rc != 0 or b is None or not (b[1] <= b[0] <= b[2] + 1e-9):
            ok_scan = False
    case("13 越线 0~6 全扫：点估恒在 [下界, 上界] 内（下界不可能=100%）", ok_scan,
         " ".join("k=%d→%s" % s_ for s_ in scans))
    # 14) 直接验工装函数：0/6 的 CP 上界 45.9% 必须换算成通过率下界 2.5%
    sys.path.insert(0, HERE)
    from c69k49_judread_1228 import six_pass_bounds as _spb
    from k50_tail_rate_1226 import clopper_pearson as _cp
    lo6, hi6 = _cp(0, 6)
    b6 = _spb(0.0, lo6, hi6, 6)
    case("14 six_pass_bounds(0/6)：下界 %.1f%% ≈ 预登记的 2.5%%、上界 = 100%%" % (100 * b6["low"]),
         abs(100 * b6["low"] - 2.5) < 0.15 and abs(b6["high"] - 1.0) < 1e-9,
         "low=%.4f high=%.4f cp_hi=%.4f" % (b6["low"], b6["high"], hi6))

bad = [n for n, o, _ in CASES if not o]
for n, o, why in CASES:
    print("  %s %s%s" % ("✓" if o else "✗", n, "" if o else "\n     " + why.replace("\n", "\n     ")))
print("selftest_c69k49_judread_1228: %d/%d（**合成档案自检，不是 GPU 实测**）" % (len(CASES) - len(bad), len(CASES)))
sys.exit(1 if bad else 0)
