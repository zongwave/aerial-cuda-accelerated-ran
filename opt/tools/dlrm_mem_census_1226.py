#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""dlrm_mem_census_1226.py -- F13 fused_dl_rm_and_modulation 的**访存指令**画像（离线）

动机：ncu 原件（ncu_f13base/raw.csv）显示这枚核在**独占**下 DRAM 只 9.1%、L2 只 10.9%，
 hottest unit 是 LSU/L1（sm__inst_executed_pipe_lsu = 63.0%、l1tex__throughput = 63.3%）
 且**零 spill**（sass__inst_executed_register_spilling = 0、localMemoryPerThread = 0）。
 => "减 DRAM 字节"在这枚核上没有价格；能动的只有** LSU/L1 的波前数**（访存指令的条数与位宽）。
本件按 SASS 助记符统计**已执行 warp 指令数**（rows_f13.json，与 attr_f13 同一把尺），
把访存拆成 全局/共享/其他，并给出全局访存的**位宽分布**（.128/.64/.32/.16/.U8…）
——位宽越窄，同样的数据要的波前越多，这是唯一还剩下的"少 IO"形状。
用法: dlrm_mem_census_1226.py [rows_f13.json]
"""
import collections
import json
import re
import sys

p = sys.argv[1] if len(sys.argv) > 1 else (
    "/home/ft/wzong/workspace/silicraft/airan/evidence/patches1226/f13attr_1226/rows_f13.json")
rows = json.load(open(p))
tot = sum(r[2] for r in rows)
by_op = collections.Counter()
by_op_n = collections.Counter()
mem_glob = collections.Counter()
mem_sh = collections.Counter()
width = collections.Counter()
for addr, sass, ie in rows:
    toks = sass.strip().split()
    if not toks:
        continue
    op = toks[0].split(".")[0]
    full = toks[0]
    by_op[full] += ie
    by_op_n[full] += 1
    if op in ("LDG", "STG"):
        mem_glob[full] += ie
        w = "other"
        for cand in ("128", "64", "32", "16", "8"):
            if "." + cand in full:
                w = cand + "bit"
                break
        width[(op, w)] += ie
    elif op in ("LDS", "STS", "LDSM", "STSM", "LDSU", "STSU"):
        mem_sh[full] += ie
print("总已执行 warp 指令 = %.0f（%d 条静态指令）" % (tot, len(rows)))
g = sum(mem_glob.values())
s = sum(mem_sh.values())
print("全局访存 LDG/STG = %.0f (%.2f%%)   共享访存 LDS/STS/LDSM = %.0f (%.2f%%)   合计 LSU 类 = %.2f%%"
      % (g, 100.0 * g / tot, s, 100.0 * s / tot, 100.0 * (g + s) / tot))
print("\n== 全局访存位宽分布（按已执行 warp 指令；波前数下界 = 条数 × ceil(位宽/…)，此处只列条数占比）")
for (op, w), v in sorted(width.items(), key=lambda x: -x[1]):
    print("  %-4s %-8s %12.0f  占全局 %.1f%%  占全核 %.2f%%" % (op, w, v, 100.0 * v / g, 100.0 * v / tot))
print("\n== 访存指令助记符 top15")
mm = collections.Counter(mem_glob)
mm.update(mem_sh)
for k, v in mm.most_common(15):
    print("  %-24s %12.0f  %.2f%%" % (k, v, 100.0 * v / tot))
print("\n== 全核助记符 top25")
for k, v in by_op.most_common(25):
    print("  %-24s %12.0f  %.2f%%" % (k, v, 100.0 * v / tot))
print("\n== 按流水线大类合计（warp 指令占比）")
cat = {" LSU(全局)": ("LDG", "STG"), "LSU(共享)": ("LDS", "STS", "LDSM", "STSM"),
       "ALU/IMAD": ("IMAD", "IADD3", "ISETP", "IADD", "LOP3", "LOP", "SHF", "SGXT", "PRMT", "MOV", "SEL",
                    "SET", "ISETP", "ISCADD"),
       "FMA/浮点": ("FFMA", "FADD", "FMUL", "FMNMX", "FSEL", "DADD", "DMUL", "DFMA"),
       "转换": ("I2F", "F2I", "I2I", "F2F", "I2IP", "CVT"),
       "分支/控制": ("BRA", "EXIT", "BSSY", "BSYNC", "BREAK", "RET", "YIELD", "NOP", "PLOP3"),
       "比较/选择": ("SLCT", "FSETP", "ISETP"),
       "归约/shfl": ("SHFL", "REDUX", "VOTE", "MATCH"),
       "常量/Uniform": ("ULDC", "UMOV", "UIMAD", "UIADD", "USETP", "UPRMT", "USHF", "ULOP")}
for cname, ops in cat.items():
    v = sum(x for k, x in by_op.items() if k.split(".")[0] in ops)
    print("  %-14s %12.0f  %.2f%%" % (cname, v, 100.0 * v / tot))
