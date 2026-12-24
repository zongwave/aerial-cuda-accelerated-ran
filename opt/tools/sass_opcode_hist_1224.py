#!/usr/bin/env python3
"""sass_opcode_hist_1224.py —— 把 ncu SourceCounters 的逐 SASS 动态计数按**助记符**汇总（0 板窗）。

和 `sass_line_attr_1224.py` 的分工：那一枚回答"钱花在**源码哪一行**"，这一枚回答
"钱花在**哪一类指令 / 哪个发射口**"。为什么必须有这一枚（12-24 19:2x 踩出来的）：
`pipe_lsu=63%` 这一行差点把下一棒指错方向——看着像"LSU 满了，减指令白干"。
但 **LSU 占用（L1TEX 数据通路/wavefront）和 LSU 指令条数是两回事**：
把逐 SASS 计数按助记符一加，访存类只占 **9.3%** 的动态指令，
于是 63% 那个数只能是**数据通路占用**（访问形态），不是指令发射。
⇒ "减指令有没有用"这个问题**不能靠 pipe 百分比拍脑袋**，要看指令到底堆在哪一类。

用法：
  sass_opcode_hist_1224.py <rows_dedup.json> [--warps N] [--metric inst_executed]
                           [--top 30] [--scale N] [--reconcile dur_us,SM数,MHz]
rows_dedup.json 的形状（`opt/scripts/dl_p3_census_1224.py` / SourceCounters 导出那条链的产物）：
  [[addr, "IMAD.SHL.U32 R3, ...", 执行次数], ...]   # 一条 SASS 一行，次数是 **warp 级**
退出码：0=正常；2=档案形状不对；3=给了 --metric 但对不上（差 >0.5% ⇒ 这份 rows 不是那个 launch 的）
"""
import argparse
import collections
import json
import sys

# 发射口归属（sm_89 的经验分箱；只用来读"堆在哪一类"，不当真值表用）
FAMILY = {
    "LDG": "LSU/访存", "STG": "LSU/访存", "LDS": "LSU/访存", "STS": "LSU/访存",
    "LD": "LSU/访存", "ST": "LSU/访存", "LDGSTS": "LSU/访存", "LDSM": "LSU/访存",
    "ATOM": "LSU/访存", "RED": "LSU/访存", "SHFL": "LSU/访存",
    "IMAD": "整数乘加(FMA/ALU)", "FFMA": "浮点(FMA)", "FADD": "浮点(FMA)", "FMUL": "浮点(FMA)",
    "LEA": "整数ALU", "IADD3": "整数ALU", "ISETP": "整数ALU", "SEL": "整数ALU",
    "LOP3": "整数ALU", "SHF": "整数ALU", "SHFD": "整数ALU", "PRMT": "整数ALU",
    "SGXT": "整数ALU", "IABS": "整数ALU", "IMNMX": "整数ALU", "POPC": "整数ALU",
    "FLO": "整数ALU", "BREV": "整数ALU", "CS2R": "整数ALU", "S2R": "整数ALU",
    "MOV": "整数ALU", "IADD": "整数ALU", "ISCADD": "整数ALU",
    "MUFU": "XU(特殊函数)", "I2F": "XU(转换)", "F2I": "XU(转换)", "I2F32": "XU(转换)",
    "DADD": "FP64", "DMUL": "FP64", "DFMA": "FP64",
    "BRA": "分支/同步", "BSYNC": "分支/同步", "BSSY": "分支/同步", "BREAK": "分支/同步",
    "RET": "分支/同步", "EXIT": "分支/同步", "BAR": "分支/同步", "YIELD": "分支/同步",
    "EXITX": "分支/同步", "RETREL": "分支/同步",
}


def mnemonic(s):
    s = s.strip()
    while s.startswith("@"):                    # 剥谓词 @P0 / @!P0（不剥会把同族拆成两堆）
        parts = s.split(None, 1)
        if len(parts) < 2:
            return s
        s = parts[1]
    return s.split()[0].replace(".reuse", "")   # reuse 标志 ncu 不显示，归一掉


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("rows")
    ap.add_argument("--warps", type=int, default=0, help="档案里的 warp 数（用于 instr/warp，0=不换算）")
    ap.add_argument("--metric", type=float, default=0.0, help="ncu inst_executed，用于对照（0=跳过）")
    ap.add_argument("--top", type=int, default=30)
    ap.add_argument("--scale", type=float, default=0.0,
                    help="档案与对账口径不是同一次采集时：按比例换算到 N 条总指令（用**比例**不用绝对数）")
    ap.add_argument("--reconcile", default=None,
                    help="dur_us,SM数,MHz ⇒ 把访存条数折算成 LSU 发射口占用，检验 pipe_lsu 是不是指令受限")
    a = ap.parse_args()

    try:
        rows = json.load(open(a.rows))
    except Exception as e:
        print("读不动 %s：%s" % (a.rows, e), file=sys.stderr)
        return 2
    if not isinstance(rows, list) or not rows or len(rows[0]) < 3:
        print("%s 形状不对（要 [[addr,\"SASS\",count],…]）" % a.rows, file=sys.stderr)
        return 2
    tot = 0
    by_op = collections.Counter()
    by_fam = collections.Counter()
    for r in rows:
        try:
            n = float(r[2])
        except Exception:
            continue
        op = mnemonic(str(r[1]))
        by_op[op] += n
        by_fam[FAMILY.get(op.split(".")[0], "其它(%s)" % op.split(".")[0])] += n
        tot += n
    if tot <= 0:
        print("计数全 0 ⇒ 这份档案不是采集出来的", file=sys.stderr)
        return 2
    W = a.warps if a.warps else 0
    per = (lambda n: "%8.2f" % (n / W)) if W else (lambda n: "%8s" % "-")

    print("总 warp 指令 = %.0f；静态 SASS 行 = %d%s"
          % (tot, len(rows), "" if not W else "；warp 数 = %d ⇒ %.1f instr/warp" % (W, tot / W)))
    if a.metric:
        d = abs(tot - a.metric) / a.metric
        print("--metric 对照：档案 %.0f vs ncu %.0f ⇒ 差 %.3f%%" % (tot, a.metric, 100 * d))
        if d > 0.005:
            print("⇒ **对不上**（这份 rows 与那个 launch 不是同一个 ⇒ 别混着用）", file=sys.stderr)
            return 3

    print("\n== 按发射口家族 ==")
    for k, v in [(k, v) for k, v in by_fam.most_common() if v > 0]:
        print("  %-18s %12.0f  %6.2f%%  %s instr/warp" % (k, v, 100.0 * v / tot, per(v)))

    print("\n== 助记符 top %d ==" % a.top)
    for k, v in by_op.most_common(a.top):
        print("  %-28s %12.0f  %6.2f%%  %s instr/warp" % (k, v, 100.0 * v / tot, per(v)))

    mem = sum(v for k, v in by_fam.items() if k == "LSU/访存")
    print("\n访存类合计 %.2f%%（%s instr/warp）"
          % (100.0 * mem / tot, ("%.2f" % (mem / W)) if W else "-"))
    if a.scale:
        print("--scale：按比例换算到总指令 %.0f 条（**只用比例**，绝对数属于另一次采集）" % a.scale)
        mem = mem / tot * a.scale
        tot = a.scale
    if a.reconcile:
        dur_us, sms, mhz = [float(x) for x in a.reconcile.split(",")]
        slots = sms * 4 * (mhz * 1e6) * (dur_us * 1e-6)      # 每 SM 4 个 SMSP，每 SMSP 每 cycle 1 条 LSU
        print("-- 发射口对账：--reconcile dur=%.1fus SM=%d clock=%.0fMHz ⇒ LSU 发射槽 %.3e"
              % (dur_us, sms, mhz, slots))
        print("   访存条数 %.3e（总指令 %.3e 的 %.2f%%）⇒ 只占 LSU **发射口** %.2f%%"
              % (mem, tot, 100.0 * mem / tot, 100.0 * mem / slots))
        print("   ⇒ 若 ncu 报的 pipe_lsu 远高于这个数，那个百分比是 **L1TEX 数据通路/wavefront 占用**，"
              "不是\"访存指令发射满了\"；判\"减指令不兑现\"要另找证据。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
