#!/usr/bin/env python3
"""opt/scripts/hostload_profile_1228.py 的自检（**合成档案自检，不是板上实测**）。

fixtures 全部现场生成到临时目录（tempfile.mkdtemp 是既有先例），不读板端、不碰 GPU。
它钉的是"这把尺本身没弯"：段长统计、跨午夜回绕、空目录必须报错而不是假装过。
"""
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "hostload_profile_1228.py")
P = F = 0


def ok(name):
    global P
    P += 1
    print(f"OK    {name}")


def no(name, why):
    global F
    F += 1
    print(f"FAIL  {name}（{why}）")


def line(sec, load, selfrun=1):
    hh, rem = divmod(sec % 86400, 3600)
    mm, ss = divmod(rem, 60)
    return f"{hh:02d}:{mm:02d}:{ss:02d} load5={load:.2f} gpu4util=0 gpu4mem=150 " \
           f"bench_self={selfrun} bench_other=0\n"


def run(root):
    r = subprocess.run([sys.executable, TOOL, root], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def main():
    if not os.path.isfile(TOOL):
        no("T0", f"缺工具正本 {TOOL}")
        print(f"\n自检 {P + F} 格：合预期 {P} ／ 不合 {F}")
        return 1
    ok("T0 找到被测工具")

    # T1：一段 4min 安静（30s 一格 = 9 个样本）夹在两段高载之间
    d1 = tempfile.mkdtemp(prefix="hp_t1_")
    os.mkdir(os.path.join(d1, "zA_r1"))
    with open(os.path.join(d1, "zA_r1", "loadprofile.txt"), "w", encoding="utf-8") as fh:
        for i in range(6):
            fh.write(line(3600 + i * 30, 40.0))
        for i in range(9):
            fh.write(line(3600 + 180 + i * 30, 20.0))
        for i in range(6):
            fh.write(line(3600 + 180 + 240 + i * 30, 40.0))
    rc, out = run(d1)
    if rc == 0 and "长度 ≥ 2min 的段数：1" in out and "长度 ≥ 5min 的段数：0" in out \
            and "最长 4.0min" in out:
        ok("T1 4min 安静段：计入 ≥2min、不计入 ≥5min，最长 4.0min")
    else:
        no("T1", f"rc={rc} 输出={out.strip()[:150]}")

    # T2：跨午夜回绕（23:58 → 00:04）里的一段安静必须连成一段，不能被切成两截
    d2 = tempfile.mkdtemp(prefix="hp_t2_")
    os.mkdir(os.path.join(d2, "zB_r1"))
    with open(os.path.join(d2, "zB_r1", "loadprofile.txt"), "w", encoding="utf-8") as fh:
        for i in range(12):          # 23:58:00 起每 30s 一格，第 5 格自然跨到次日 00:00:00
            fh.write(line(23 * 3600 + 58 * 60 + i * 30, 20.0))
    rc, out = run(d2)
    if rc == 0 and "最长 5.5min" in out:
        ok("T2 跨午夜回绕：安静段连成一段（最长 5.5min 而不是两截）")
    else:
        no("T2", f"rc={rc} 输出={out.strip()[:150]}")

    # T3：空目录必须 rc!=0 并说清原因（不许印一张全 0 的表冒充"量过了"）
    d3 = tempfile.mkdtemp(prefix="hp_t3_")
    rc, out = run(d3)
    if rc != 0 and "没找到 loadprofile.txt" in out:
        ok("T3 空目录 ⇒ rc!=0 且点名原因")
    else:
        no("T3", f"rc={rc} 输出={out.strip()[:150]}")

    # T4：一次都不低于阈值 ⇒ 明确说"任何 QUIET_MIN 都开不了门"，而不是静默返回 0
    d4 = tempfile.mkdtemp(prefix="hp_t4_")
    os.mkdir(os.path.join(d4, "zC_r1"))
    with open(os.path.join(d4, "zC_r1", "loadprofile.txt"), "w", encoding="utf-8") as fh:
        for i in range(10):
            fh.write(line(3600 + i * 30, 39.0))
    rc, out = run(d4)
    if rc == 1 and "一次都没有连续低于" in out:
        ok("T4 全程高载 ⇒ rc=1 并写死“门开不了”这句话")
    else:
        no("T4", f"rc={rc} 输出={out.strip()[:150]}")

    # T5：bench_self=0 的起跑前样本要单独统计（正文那句“样本偏悲观”靠它）
    d5 = tempfile.mkdtemp(prefix="hp_t5_")
    os.mkdir(os.path.join(d5, "zD_r1"))
    with open(os.path.join(d5, "zD_r1", "loadprofile.txt"), "w", encoding="utf-8") as fh:
        fh.write(line(3600, 22.0, selfrun=0))          # 起跑前
        fh.write(line(3630, 24.0, selfrun=0))          # 起跑前
        for i in range(6):
            fh.write(line(3660 + i * 30, 21.0, selfrun=1))
    rc, out = run(d5)
    if rc == 0 and "起跑前（bench_self=0）样本 2 个：中位 23.00" in out:
        ok("T5 起跑前样本单列并算中位（2 个，中位 23.00）")
    else:
        no("T5", f"rc={rc} 输出={out.strip()[:150]}")
    rc, out = run(d1)
    if "起跑前（bench_self=0）样本 0 个" in out:
        ok("T5b 一个起跑前样本都没有时也要明说 0 个（不许整行消失，像没统计过）")
    else:
        no("T5b", out.strip()[:150])

    print(f"\n自检 {P + F} 格：合预期 {P} ／ 不合 {F}（**合成档案自检，不是板上实测**）")
    return 0 if F == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
