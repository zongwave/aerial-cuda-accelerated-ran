#!/usr/bin/env python3
"""probe_bracket_sim.py —— 把 `probe1980_1223.sh` 的二分+锚点规则离线复算一遍（**不占板窗**）。

为什么要有它：一枚容量轮 ~37 分钟，"3 枚够不够"这种事**不该拿板窗去试**。
12-23 的锚点规则（`5bdc277`）就是为了堵"三枚全烧在不可过的区间、一个实测锚点都没拿到"这个结局，
而那条规则改过一次之后没人证明过它在整段可能区间上都成立。这个脚本就是那个证明：

    python3 opt/scripts/probe_bracket_sim.py            # 复算 + 断言，退出码非 0 = 规则退化
    python3 opt/scripts/probe_bracket_sim.py --lo 28 --hi 41 --maxprobe 3

两条硬断言（对 K*∈[lo,hi] 逐枚验）：
  ① **必有一个实测 PASS 锚点**（`lo_pass` 不许是 None）——否则这枚上限根本定不出来；
  ② **`lo_pass` 必须 ≤ 真值**——宁可低估，绝不虚报。虚报一次，交付档位就是假的。
"""
import argparse, sys


def sim(ktrue, LO=32, HI=40, MAXP=3, STEP=6, FLOOR=22):
    """照抄 probe1980_1223.sh 的循环语义（含"偏上取中"和锚点规则）。返回 (lo_pass, hi_fail, 序列)。"""
    lo_pass = hi_fail = None
    LO_B, HI_B = LO, HI
    hist = []
    for _n in range(MAXP):
        if LO_B > HI_B:
            break
        K = (LO_B + HI_B + 1) // 2                     # 偏上取中：先确认"还能不能更高"
        ok = K <= ktrue
        hist.append((K, "PASS" if ok else "FAIL"))
        if ok:
            lo_pass, LO_B = K, K + 1
        else:
            hi_fail, HI_B = K, K - 1
            if lo_pass is None and STEP > 0:            # 锚点规则：拿到第一个 PASS 之前往外扩下界
                new = LO - STEP
                if new >= FLOOR:
                    LO = new
                    if LO_B > LO:
                        LO_B = LO
    return lo_pass, hi_fail, hist


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lo", type=int, default=32)
    ap.add_argument("--hi", type=int, default=40)
    ap.add_argument("--maxprobe", type=int, default=3)
    ap.add_argument("--step", type=int, default=6)
    ap.add_argument("--floor", type=int, default=22)
    a = ap.parse_args()
    worst = 0
    bad = 0
    print("真值  实测 lo_pass  最低失败  探针序列（MAXPROBE=%d，锚点步长 %d，下界地板 %d）"
          % (a.maxprobe, a.step, a.floor))
    for kt in range(a.lo, a.hi + 1):
        lp, hf, hist = sim(kt, a.lo, a.hi, a.maxprobe, a.step, a.floor)
        note = ""
        if lp is None:
            note = "  ⇒ **没有任何实测锚点**（这枚上限定不出来）"
            bad += 1
        elif lp > kt:
            note = "  ⇒ **虚报**（lo_pass 比真值还高，交付档位会假）"
            bad += 1
        else:
            worst = max(worst, kt - lp)
        print("K*=%2d -> lo_pass=%-4s hi_fail=%-4s  %s%s"
              % (kt, lp, hf, " ".join("%d:%s" % x for x in hist), note))
    print("-- 结论：最多 %d 枚板时%s；最大低估 %d 档（低估是安全方向，可再补一轮夹细）"
          % (a.maxprobe,
             "在 K*∈[%d,%d] 上每枚都能落出一个实测 PASS 锚点" % (a.lo, a.hi) if not bad
             else "**不是每个真值都有锚点**", worst))
    if bad:
        print("-- **规则退化**：%d 个真值上拿不到锚点或虚报 ⇒ 别按 MAXPROBE=%d 排板窗" % (bad, a.maxprobe))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
