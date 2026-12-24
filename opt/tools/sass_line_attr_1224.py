#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""sass_line_attr_1224.py —— 把 ncu **SourceCounters** 的逐 SASS 动态计数落到**源码行**（0 板窗）。

为什么要这一枚：`sass_dyn_hot_1224.py` 能回答"哪段地址贵"，但地址段→源码一直靠**人读指纹猜**
（"看到 MUFU.RCP 就当是运行期除法"）。猜错过方向：§5.5.21 那轮曾把"每 warp 跑一次的直线段"
当成"per-block 描述符冗余"（若成立=提升 23% 指令），行号一落下来才发现它是 gold32 的
`mulModPoly31LUT` 展开——**跟 blockIdx 无关，一次都省不掉**。这类误判的代价是一整个板窗。

原理（三条都要成立，脚本逐条自检，不成立就 rc=2 拒答而不是硬猜）：
  1) `-lineinfo` **只加调试信息，不改代码生成** ⇒ 同 flags 重编出来的 cubin，
     与板上那份的**指令流逐条同序同数**（实测 49,000 = 49,000）。
  2) 于是"按序号对齐"就是对的。对齐的**证明**=①条数相等 ②逐条助记符全等（实测 49000/49000）。
     操作数文本允许不同：分支目标在 nvdisasm 里是符号名（`(.L_x_10696)`）而 ncu 里是绝对地址、
     `R14.reuse` 的 reuse 标志 ncu 不显示 —— 这两类差异按助记符比较即被吸收。
  3) 行号来自 `nvdisasm -g` 的 `//## File "...", line N`。

⚠ 读数纪律：这里数的是**warp 级指令数**，能不能兑现在于发射口占用（`dl_p3_census_1224.py` 分 ISSUE/LSU/LATENT）。
   LATENT 的核减指令=白干（§5.5.13 烧过一轮）。本表只回答"钱花在源码哪一行"。

用法：
  python3 sass_line_attr_1224.py <cubin 带 -lineinfo> <rows_dedup.json> --fn <函数名片段> [选项]
  选项：--top 25 | --bucket 起:止:文件标签（可多次，用来按"函数/家族"归并）| --line FILE:N | --metric N
"""
import argparse
import collections
import json
import os
import re
import subprocess
import sys

ap = argparse.ArgumentParser()
ap.add_argument("cubin")
ap.add_argument("rows")
ap.add_argument("--fn", required=True, help="mangled 函数名片段（如 fused_dl_rm_and_modulationILb0E）")
ap.add_argument("--nvdisasm", default=None)
ap.add_argument("--top", type=int, default=25)
ap.add_argument("--metric", type=float, default=0.0, help="ncu metric inst_executed，用于对照（0=跳过）")
ap.add_argument("--warps", type=int, default=53352)
ap.add_argument("--bucket", action="append", default=[],
                help="归并桶 FILE:LO:HI[:标签]，按源码行号区间把计数并成一块（可重复）")
ap.add_argument("--line", default=None, help="打印某个源码行 FILE:N 的全部 SASS 行及计数")
a = ap.parse_args()


def die(msg, rc):
    print("R%d  %s" % (rc, msg), file=sys.stderr)
    sys.exit(rc)


# ---------- 1) 反汇编带行号的 cubin ----------
nd = a.nvdisasm
if nd is None:
    for cand in ("nvdisasm", "/usr/local/cuda/bin/nvdisasm"):
        if os.system("command -v %s >/dev/null 2>&1" % cand) == 0:
            nd = cand
            break
if nd is None:
    die("找不到 nvdisasm（用 --nvdisasm 指绝对路径）", 2)
sass = subprocess.run([nd, "-g", "-c", a.cubin], capture_output=True, text=True)
if sass.returncode != 0:
    die("nvdisasm 失败：%s" % sass.stderr.strip()[:300], 2)

funcs = collections.OrderedDict()
cur, src = None, None
re_instr = re.compile(r'^\s+/\*([0-9a-f]{4,})\*/\s+(.*?)(?:\s*/\*\s*0x[0-9a-f]+\s*\*/\s*)?$')
for ln in sass.stdout.split("\n"):
    m = re.match(r"^(_Z\w+):$", ln.strip())
    if m:
        cur = funcs.setdefault(m.group(1), [])
        src = None
        continue
    if cur is None:
        continue
    g = re.search(r'File "([^"]+)", line (\d+)', ln)
    if g:
        src = (os.path.basename(g.group(1)), int(g.group(2)))
        continue
    m = re_instr.match(ln)
    if not m or not m.group(2).strip():
        continue
    op = m.group(2).strip().rstrip(";").strip()
    if not op or op[0] in ".//":
        continue
    cur.append((int(m.group(1), 16), op, src))

hits = [k for k in funcs if a.fn in k]
if len(hits) != 1:
    die("函数名片段 %r 命中 %d 枚（要恰好 1 枚）：%s" % (a.fn, len(hits), [k[:48] for k in hits][:6]), 2)
mine = funcs[hits[0]]

# ---------- 2) 对齐门 ----------
rows = json.load(open(a.rows))
if len(mine) != len(rows):
    die("条数不等：本地带行号 cubin %d 条 vs ncu 档案 %d 条 ⇒ 不是同一次代码生成，**不许按序号对齐**"
        "（flags/源码/编译器任一不同都会走到这里）" % (len(mine), len(rows)), 2)
def mnem(t):
    """取**真助记符**：先丢掉 `@P0`/`@!P1` 谓词前缀（它是个独立 token，
    不丢的话所有带谓词的行都会被比成同一个串，对齐门就形同虚设），再丢掉 .VARIANT 后缀。"""
    toks = t.strip().split()
    if toks and toks[0].startswith("@"):
        toks = toks[1:]
    return toks[0].split(".")[0] if toks else ""
bad = []
for i, ((addr, op, s), r) in enumerate(zip(mine, rows)):
    if mnem(op) != mnem(r[1]):
        bad.append((i, op[:40], r[1][:40]))
        if len(bad) > 5:
            break
if bad:
    die("逐条助记符在第 %s 条处不一致 ⇒ 指令流不同序，按序号对齐会得到**张冠李戴的行号**" % bad[:3], 2)
print("对齐门：条数 %d == %d ✅   逐条助记符全等 ✅（函数 %s）" % (len(mine), len(rows), hits[0][:60]))

tot = float(sum(r[2] for r in rows))
if a.metric:
    print("动态合计 %.6g（对照 metric %.6g ⇒ 差 %.2f%%）  %.1f instr/warp"
          % (tot, a.metric, 100.0 * (tot - a.metric) / a.metric, tot / a.warps))
if tot <= 0:
    die("档案里没有任何非零计数", 2)

buckets = []
for b in a.bucket:
    p = b.split(":")
    if len(p) < 3:
        die("--bucket 要 FILE:LO:HI[:标签]，收到 %r" % b, 2)
    buckets.append((p[0], int(p[1]), int(p[2]), p[3] if len(p) > 3 else "%s:%s-%s" % tuple(p[:3])))

agg = collections.Counter()
cnt = collections.Counter()
fa = collections.Counter()
bk = collections.Counter()
for (addr, op, s), r in zip(mine, rows):
    if not r[2]:
        continue
    if s is None:
        die("第 %d 条没有行号（-lineinfo 没生效？）" % addr, 2)
    f, l = s
    key = "%s:%d" % (f, l)
    agg[key] += r[2]
    cnt[key] += 1
    fa[f] += r[2]
    for bf, lo, hi, tag in buckets:
        if f == bf and lo <= l <= hi:
            bk[tag] += r[2]
            break

print("\n=== 按文件 ===")
for f, c in fa.most_common(8):
    print("  %-26s %6.2f%%" % (f, 100.0 * c / tot))
if buckets:
    print("\n=== 按桶（--bucket）===")
    for tag, c in bk.most_common():
        print("  %-56s %6.2f%%  %7.1f/warp" % (tag, 100.0 * c / tot, c / a.warps))
    rest = tot - sum(bk.values())
    print("  %-56s %6.2f%%" % ("（桶外 + 零散行）", 100.0 * rest / tot))

print("\n=== 按源码行 Top %d（占比 / 静态条数 / instr每warp）===" % a.top)
for key, c in agg.most_common(a.top):
    print("  %6.2f%%  n=%4d  %7.1f  %s" % (100.0 * c / tot, cnt[key], c / a.warps, key))

if a.line:
    f, _, n = a.line.rpartition(":")
    want = (f, int(n))
    print("\n=== %s 的 SASS（%d 条）===" % (a.line, sum(1 for x in mine if x[2] == want)))
    for (addr, op, s), r in zip(mine, rows):
        if s == want:
            print("  %10.3f/warp  %s" % (r[2] / a.warps, op[:88]))
