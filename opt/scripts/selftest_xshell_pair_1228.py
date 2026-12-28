#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""selftest_xshell_pair_1228.py —— 同窗配对判读器的自检（**合成档案自检，不是 GPU 实测**）

覆盖：Q2 三种话术各自的触发形状、两对异号必须吞掉"方向确认"、fail-closed 的三格
（缺发 / 缺通道 / 对数不足）、以及一条负控：拿 12-26 在册那组「上行同向偏 3~5µs」的实测中位数
喂给本工具，它必须当场把 PUSCH1.med 判成"仓库壳读得更快"（若这里放行，说明阈值写松了）。
"""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
JUD = os.path.join(HERE, "xshell_pair_judread_1228.py")

PASS = FAIL = 0


def line(tag, pdsch_med, pdsch_max, pus1_med, pus1_max, pus2_med, pus2_max, pr_med, pr_max, margin):
    return (f"{tag} | ldpc=7206838a | keys=51+00 | "
            f"PUSCH1 n=4 med {pus1_med}/max {pus1_max}(+70.0) | "
            f"PUSCH2 n=4 med {pus2_med}/max {pus2_max}(+110.0) | "
            f"PRACH n=4 med {pr_med}/max {pr_max}(+850.0) | "
            f"PDSCH n=28 med {pdsch_med}/max {pdsch_max}(+{margin}) || "
            f"最差余量 +{margin}µs PASS || fork硬门=PASS\n")


def build(root, arm, k, rounds):
    """rounds: {role+idx: 首行文本 或 dict}；返回 root"""
    for tag, txt in rounds.items():
        d = os.path.join(root, f"xpair_{arm}_k{k}_{tag}")
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "summary.txt"), "w", encoding="utf-8") as f:
            f.write(txt)
    return root


def run(root, arm="C69", k=51, pairs="2"):
    p = subprocess.run([sys.executable, JUD, "--root", root, "--arm", arm,
                        "--k", str(k), "--pairs", pairs],
                       capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


def check(name, cond, extra=""):
    global PASS, FAIL
    if cond:
        PASS += 1
        print(f"OK    {name}")
    else:
        FAIL += 1
        print(f"FAIL  {name}  {extra[:400]}")


def four(root, own1, repo1, own2, repo2, arm="C69", k=51):
    return build(root, arm, k, {"own1": own1, "repo1": repo1, "own2": own2, "repo2": repo2})


def main():
    tmp = tempfile.mkdtemp(prefix="xpair_selftest_")
    try:
        base = dict(pdsch_med="318.0", pdsch_max="337.0", pus1_med="1134.0", pus1_max="1183.0",
                    pus2_med="1113.0", pus2_max="1140.0", pr_med="310.0", pr_max="342.0", margin="37.0")

        # 1) 两对同号、上行 repo 快 3.5~4.0µs；下行 max 差 1.0µs ⇒ 上行判"仓库壳更快"，下行判"同一把尺"
        d1 = os.path.join(tmp, "t1")
        o = four(d1, line("own1", **base),
                 line("repo1", **{**base, "pus1_med": "1130.5"}),
                 line("own2", **base),
                 line("repo2", **{**base, "pus1_med": "1130.0", "pdsch_max": "335.0"}))
        rc, out = run(o)
        check("T1 rc=0", rc == 0, out)
        check("T1 PUSCH1.med 判成仓库壳读得更快", "PUSCH1.med: mean Δ +3.8µs ⇒ 仓库壳在这一通道读得更快" in out, out)
        check("T1 PDSCH.max 判成同一把尺", "PDSCH.max: mean Δ +1.0µs |Δ|≤2.0" in out and "可当同一把尺" in out, out)
        check("T1 两对同号写进话术", "（两对同号）" in out, out)

        # 2) 两对异号 ⇒ 即便均值过阈值也不许写方向
        d2 = os.path.join(tmp, "t2")
        o = four(d2, line("own1", **base),
                 line("repo1", **{**base, "pus1_med": "1128.0"}),
                 line("own2", **base),
                 line("repo2", **{**base, "pus1_med": "1135.0"}))
        rc, out = run(o)
        check("T2 异号吞掉方向确认", "本轮分不出方向" in out and "方向确认" not in out.replace("更不许写方向确认", ""), out)

        # 3) 自研壳更快（Δ 正、同号）
        d3 = os.path.join(tmp, "t3")
        # own 更快 ⇒ own 的耗时更小 ⇒ Δ 为负
        o = four(d3, line("own1", **{**base, "pdsch_max": "334.0"}), line("repo1", **base),
                 line("own2", **{**base, "pdsch_max": "333.0"}), line("repo2", **base))
        rc, out = run(o)
        check("T3 判成自研壳读得更快", "自研壳在这一通道读得更快" in out, out)

        # 4) fail-closed：缺一发
        d4 = os.path.join(tmp, "t4")
        os.makedirs(d4)
        four(d4, line("own1", **base), line("repo1", **base), line("own2", **base), line("repo2", **base))
        shutil.rmtree(os.path.join(d4, "xpair_C69_k51_repo2"))
        rc, out = run(d4)
        check("T4 缺发 ⇒ rc=2", rc == 2 and "缺第 2 对的 repo 发档案" in out, f"rc={rc} {out}")

        # 5) fail-closed：缺通道
        d5 = os.path.join(tmp, "t5")
        bad = "zBROKEN | ldpc=7206838a | PDSCH n=28 med 318.0/max 337.0(+37.0) || 最差余量 +37.0µs PASS\n"
        four(d5, bad, line("repo1", **base), line("own2", **base), line("repo2", **base))
        rc, out = run(d5)
        check("T5 缺通道 ⇒ rc=2", rc == 2 and "读不到 PUSCH1" in out, f"rc={rc} {out}")

        # 6) fail-closed：单对不许出判据
        rc, out = run(o, pairs="1")
        check("T6 pairs=1 ⇒ rc=2", rc == 2 and "至少 2" in out, f"rc={rc} {out}")

        # 7) fail-closed：summary.txt 缺失
        d7 = os.path.join(tmp, "t7")
        four(d7, line("own1", **base), line("repo1", **base), line("own2", **base), line("repo2", **base))
        os.remove(os.path.join(d7, "xpair_C69_k51_own1", "summary.txt"))
        rc, out = run(d7)
        check("T7 缺 summary ⇒ rc=2", rc == 2 and "缺 summary.txt" in out, f"rc={rc} {out}")

        # 8) 负控（在册实测形状喂新工具）：12-26 自研六轮 med 1133.0~1136.3 / 仓库三发 1129.7~1132.1
        d8 = os.path.join(tmp, "t8")
        o = four(d8, line("own1", **{**base, "pus1_med": "1134.4"}),
                 line("repo1", **{**base, "pus1_med": "1131.4"}),
                 line("own2", **{**base, "pus1_med": "1135.6"}),
                 line("repo2", **{**base, "pus1_med": "1129.7"}))
        rc, out = run(o)
        check("T8 在册那 3.7µs 级上行偏移必须被本工具抓到",
              "仓库壳在这一通道读得更快" in out, out)

        # 9) 仓库壳目录带 _r1 后缀（cap_repoN 的真实落盘形状）也要认
        d9 = os.path.join(tmp, "t9")
        os.makedirs(d9)
        four(d9, line("own1", **base), line("repo1", **base), line("own2", **base), line("repo2", **base))
        os.rename(os.path.join(d9, "xpair_C69_k51_repo1"),
                  os.path.join(d9, "xpair_C69_k51_repo1_r1"))
        rc, out = run(d9)
        check("T9 仓库壳目录 _r1 后缀认得", rc == 0 and "repo1_r1" in out, f"rc={rc} {out}")

        print(f"\n自检 {PASS}/{PASS + FAIL} 合预期（**合成档案自检，不是 GPU 实测**）")
        return 0 if FAIL == 0 else 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
