#!/usr/bin/env python3
"""sass_div_census_1224.py —— 一枚 cubin 里**每颗核有多少处运行期整除**的静态普查（0 板窗，只做筛选）。

为什么需要它：候选 6 的收益全部来自"把一处运行期整除换成预计算倒数"（§5.5.22 行号归因
= fused_dl_rm_and_modulation 动态指令的 8.29%）。下一步该不该在别的核上重复这一招，
取决于**别的核里到底还有没有整除站点**——这是静态可数的问题，不该占板窗。

口径（照 §5.5.21/§5.5.23 的规矩写死，别拿它宣布收益）：
  · 站点数代理 = SASS 里 `MUFU.RCP` 的出现次数。一条运行期整除的快速路径固定含一枚 RCP
    （E_ref 的 fused_dl_rm_and_modulation<false> = 155，C 臂换掉 109 处后 = 46，与源码站点数对得上）。
  · **静态条数只证明编译器照做，不证明变快**：占用率受限的核上减指令不兑现（§5.5.13/§5.5.21 的 LATENT 教训）。
    所以这张表只用来**决定下一颗该归因的核**，兑现与否一律回到 ncu 门（H2 用 inst_executed 动态计数）。
  · 除法在 SASS 里还可能走 `MUFU.RCP` 之外的整数长除（`IABS`+`IMAD.HI` 链），故附带 `IABS`/`F2I`/`I2F`
    三列做交叉核对：RCP=0 而 IABS 高 ⇒ 有长除，另算。
用法：sass_div_census_1224.py <cubin> [核名子串 ...]
"""
import re
import subprocess
import sys
from collections import Counter

HDR = re.compile(r"^\s*Function : (\S+)")
INS = re.compile(r"/\*[0-9a-f]{4,}\*/\s+(@!?U?P\d+\s+)?(\S+)")
MARKS = ("MUFU.RCP", "IABS", "F2I", "I2F", "IMAD")


def census(cubin):
    out = subprocess.run(["cuobjdump", "-sass", cubin], capture_output=True, text=True, check=True).stdout
    rows, cur, cnt = [], None, Counter()
    for line in out.splitlines():
        m = HDR.match(line)
        if m:
            if cur:
                rows.append((cur, sum(cnt.values()), dict(cnt)))
            cur, cnt = m.group(1), Counter()
            continue
        if cur:
            mi = INS.search(line)
            if mi:
                op = mi.group(2).split(".")[0] if mi.group(2).startswith(("MUFU",)) else mi.group(2).split(" ")[0]
                tok = mi.group(2).split(";")[0].strip()
                key = tok if tok.startswith("MUFU.RCP") else tok.split(".")[0]
                if key in MARKS:
                    cnt[key] += 1
    if cur:
        rows.append((cur, sum(cnt.values()), dict(cnt)))
    return rows


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 9
    cubin = sys.argv[1]
    pats = sys.argv[2:]
    rows = census(cubin)
    if pats:
        rows = [r for r in rows if any(p in r[0] for p in pats)]
    rows.sort(key=lambda r: -r[2].get("MUFU.RCP", 0))
    print("%-58s %7s %6s %6s %6s %6s" % ("kernel(截断)", "命中指令", "RCP", "IABS", "F2I", "I2F"))
    for name, tot, cnt in rows[:40]:
        print("%-58s %7d %6d %6d %6d %6d" % (
            name[:58], tot, cnt.get("MUFU.RCP", 0), cnt.get("IABS", 0), cnt.get("F2I", 0), cnt.get("I2F", 0)))
    if not rows:
        print("(没有命中任何核 ⇒ 子串写错了)")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
