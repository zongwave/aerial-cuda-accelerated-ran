#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""selftest_xshell_pair_1228.py —— 同窗配对判读器的自检（**合成档案自检，不是 GPU 实测**）

覆盖：Q2 三种话术各自的触发形状、两对异号必须吞掉"方向确认"、fail-closed 的三格
（缺发 / 缺通道 / 对数不足）、以及一条负控：拿 12-26 在册那组「上行同向偏 3~5µs」的实测中位数
喂给本工具，它必须当场把 PUSCH1.med 判成"仓库壳读得更快"（若这里放行，说明阈值写松了）。
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
JUD = os.path.join(HERE, "xshell_pair_judread_1228.py")

PASS = FAIL = 0


def line(tag, pdsch_med, pdsch_max, pus1_med, pus1_max, pus2_med, pus2_max, pr_med, pr_max,
         margin, verdict=None, hard=None):
    """造一发档案的首行。margin 可带符号：`-4.9` 就是越线那一发（score_run 用 `%+.1f` 原样印）。
    verdict 缺省按符号给 PASS/FAIL；hard 用来造"壳说 PASS 但 fork 硬门 FAIL"那种混合串。"""
    if not margin[:1] in ("+", "-"):
        margin = "+" + margin
    vtag = verdict or ("FAIL" if margin.startswith("-") else "PASS")
    htag = hard or vtag
    return (f"{tag} | ldpc=7206838a | keys=51+00 | "
            f"PUSCH1 n=4 med {pus1_med}/max {pus1_max}(+70.0) | "
            f"PUSCH2 n=4 med {pus2_med}/max {pus2_max}(+110.0) | "
            f"PRACH n=4 med {pr_med}/max {pr_max}(+850.0) | "
            f"PDSCH n=28 med {pdsch_med}/max {pdsch_max}({margin}) || "
            f"最差余量 {margin}µs {vtag} || fork硬门={htag}\n")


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
                    pus2_med="1113.0", pus2_max="1140.0", pr_med="310.0", pr_max="342.0", margin="+37.0")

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

        # 10) 越线那一发不许让整批作废（12-28 抓到的实现缺陷）：
        #     早先余量式子只认正号 ⇒ repo1 印 "-4.9µs FAIL" 时判读器直接 rc=2，
        #     等于把同窗配对最想看的形状（K=50 真会越线，§12.4c 那个 -4.9µs）当成缺档案。
        d10 = os.path.join(tmp, "t10")
        o = four(d10, line("own1", **base),
                 line("repo1", **{**base, "pdsch_max": "379.9", "margin": "-4.9"}),
                 line("own2", **base), line("repo2", **base))
        rc, out = run(o)
        check("T10 有一发越线仍出表（rc=0，不是 rc=2）", rc == 0, f"rc={rc} {out[:300]}")
        check("T10 负余量原样印出（不被吞成正数）", "最差余量 -4.9µs FAIL" in out, out[:400])
        check("T10 越线那一发的 max 进了表也进了配对差",
              "379.9" in out and "PDSCH.max: mean Δ -2" in out, out[:600])
        check("T10 点名哪几发不是 PASS", "这 1 发不是 PASS" in out and "repo1" in out, out[:400])

        # 10b) 两发越线也照出表（不许"越过一次线就只信剩下两发"）
        d10b = os.path.join(tmp, "t10b")
        o = four(d10b, line("own1", **{**base, "margin": "-4.9"}),
                 line("repo1", **{**base, "margin": "-8.0"}),
                 line("own2", **base), line("repo2", **base))
        rc, out = run(o)
        check("T10b 两发越线仍 rc=0 且点名两发", rc == 0 and "这 2 发不是 PASS" in out, f"rc={rc} {out[:300]}")

        # 11) 负控：真的没有余量字段时**必须**还是 rc=2（改正号不等于放宽 fail-closed）
        d11 = os.path.join(tmp, "t11")
        nomargin = ("zNM | ldpc=7206838a | keys=51+00 | PUSCH1 n=4 med 1134.0/max 1183.0(+70.0) | "
                    "PUSCH2 n=4 med 1113.0/max 1140.0(+110.0) | PRACH n=4 med 310.0/max 342.0(+850.0) | "
                    "PDSCH n=28 med 318.0/max 337.0(+37.0)\n")
        four(d11, nomargin, line("repo1", **base), line("own2", **base), line("repo2", **base))
        rc, out = run(d11)
        check("T11 真缺统计行/余量 ⇒ 仍 rc=2（改正号与加现算都不等于放宽 fail-closed）",
              rc == 2 and ("读不到最差余量" in out or "取不到逐通道统计行" in out), f"rc={rc} {out[:300]}")

        # 12) 混合串不许读成 PASS：壳说 PASS、fork 硬门 FAIL ⇒ 表里要印 FAIL
        d12 = os.path.join(tmp, "t12")
        o = four(d12, line("own1", **base, hard="FAIL"), line("repo1", **base),
                 line("own2", **base), line("repo2", **base))
        rc, out = run(o)
        check("T12 壳说 PASS 但 fork 硬门 FAIL ⇒ 表里记 FAIL",
              rc == 0 and "最差余量 +37.0µs FAIL" in out and "这 1 发不是 PASS" in out, out[:600])

        # 13) 仓库自带壳那侧 summary.txt **没有**逐通道那一行（只有 rc=/mode=/bench=）
        #     ⇒ 必须走 report31.py 从 result.json 现算，而不是把配对判读直接打死。
        d13 = os.path.join(tmp, "t13")
        os.makedirs(d13)
        four(d13, line("own1", **base), line("repo1", **base),
             line("own2", **base), line("repo2", **base))
        for t in ("repo1", "repo2"):
            dd = os.path.join(d13, f"xpair_C69_k51_{t}")
            open(os.path.join(dd, "summary.txt"), "w", encoding="utf-8").write(
                f"xpair_C69_k51_{t} | rc=0 mode=cap K=51 gpu=4(GPU-98ff209b) numa=4 bench=82f41c66\n"
                "gpu_guard on_target=40 other=[]\n")
        # 给 repo 那两发补一枚最小 result.json（同 report31.py 读的形状：多个 "K+prio" 键 + constraints）
        # ⇒ 现算这一档必须真出数，而且来源要印成 src=现算:report31.py，不许混成 src=summary.txt。
        for t in ("repo1", "repo2"):
            dd = os.path.join(d13, f"xpair_C69_k51_{t}")
            json.dump({"51+00": {"PDSCH": [337.0] * 28, "PUSCH1": [1134.0] * 4,
                                 "PUSCH2": [1113.0] * 4, "PRACH": [310.0] * 4},
                       "constraints": {"PDSCH": 375.0, "PUSCH1": 1250.0,
                                       "PUSCH2": 1250.0, "PRACH": 1196.0}},
                      open(os.path.join(dd, "result.json"), "w", encoding="utf-8"))
        rc, out = run(d13)
        check("T13 仓库壳缺统计行 ⇒ 现算出表（rc=0，不是 rc=2）", rc == 0, f"rc={rc} {out[:300]}")
        check("T13 现算那一发的来源如实印成 src=现算:report31.py", "src=现算:report31.py" in out, out[:600])
        check("T13 自研壳那两发仍记 src=summary.txt（两档来源不许混）", "src=summary.txt" in out, out[:600])

        # 14) 第三种判定词：余量在 0~15µs 之间时跑分壳印的是「过线但余量不足」（在册 147 支里有 5 支这种形状）
        #     ⇒ 不许因为不是 PASS/FAIL 就把这一发作废；表里要原样带出，并算进"非 PASS"那一列。
        d14 = os.path.join(tmp, "t14")
        o = four(d14, line("own1", **{**base, "margin": "+5.3", "verdict": "过线但余量不足"}),
                 line("repo1", **base), line("own2", **base), line("repo2", **base))
        rc, out = run(o)
        check("T14 第三种判定词不作废（rc=0）", rc == 0, f"rc={rc} {out[:300]}")
        check("T14 判定词原样印出", "最差余量 +5.3µs 过线但余量不足" in out, out[:600])
        check("T14 余量不足那一发记进非 PASS 名单", "这 1 发不是 PASS" in out and "own1" in out, out[:600])

        print(f"\n自检 {PASS}/{PASS + FAIL} 合预期（**合成档案自检，不是 GPU 实测**）")
        return 0 if FAIL == 0 else 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
