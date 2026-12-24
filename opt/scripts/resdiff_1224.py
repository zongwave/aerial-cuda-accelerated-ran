#!/usr/bin/env python3
"""resdiff_1224.py —— 两枚 .so 的 REG/STACK/LOCAL/SHARED 逐核对照（cuobjdump -res-usage）。

为什么单独写一支：build_repro.sh 的验收门只报"哪几枚核的**指令数**变了"，
而候选 3 这类"改寄存器分配目标"的改动，**指令数可能几乎不动，但 STACK/LOCAL 一冒头就是坑**
（溢出只会变慢不会变值 ⇒ 位级门照样 PASS，纯靠性能门才能抓）。
所以位级/归因两道门之外，必须单独看一眼资源表。

用法：
  resdiff_1224.py A.so B.so [名字正则，缺省 eqMmseSoftDemapKernel]
输出只列**有差异**的核（外加匹配正则的全量，便于看目标族整体）。
"""
import re, subprocess, sys, shutil, os

CU = os.environ.get("CUDA_CUOBJDUMP") or "/usr/local/cuda-12.8/bin/cuobjdump"
if not os.path.exists(CU):
    CU = shutil.which("cuobjdump") or CU

def res(art):
    out = subprocess.run([CU, "-res-usage", art], capture_output=True, text=True).stdout
    d, cur = {}, None
    for line in out.splitlines():
        m = re.search(r"Function (\S+):", line)
        if m:
            cur = m.group(1); continue
        m2 = re.search(r"REG:(\d+) STACK:(\d+) SHARED:(\d+) LOCAL:(\d+)", line)
        if m2 and cur:
            d[cur] = tuple(int(x) for x in m2.groups()); cur = None
    return d

def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    a, b = res(sys.argv[1]), res(sys.argv[2])
    pat = re.compile(sys.argv[3] if len(sys.argv) > 3 else r"eqMmseSoftDemapKernel")
    only64 = lambda n: "AfterDft" not in n and "_64R" not in n
    print(f"A={sys.argv[1]}  kernels={len(a)}")
    print(f"B={sys.argv[2]}  kernels={len(b)}")
    diff = [k for k in set(a) | set(b) if a.get(k) != b.get(k)]
    print(f"== 全库有差异的核：{len(diff)} / {len(set(a)|set(b))} ==")
    for k in sorted(diff):
        ta, tb = a.get(k), b.get(k)
        tag = "命中正则" if pat.search(k) and only64(k) else ("正则外的连带改动!" if only64(k) else "-")
        print(f"  [{tag}] REG {ta and ta[0]}->{tb and tb[0]}  STACK {ta and ta[1]}->{tb and tb[1]}  "
              f"LOCAL {ta and ta[3]}->{tb and tb[3]}  SHARED {ta and ta[2]}->{tb and tb[2]}")
        print(f"        {k[:150]}")
    print(f"== 目标族（{pat.pattern}）全量 ==")
    spill = 0
    for k in sorted(set(a) | set(b)):
        if pat.search(k) and only64(k):
            ta, tb = a.get(k), b.get(k)
            args = re.search(r"Lj(\d+)ELt(\d+)ELb(\d)E", k)
            arg = "NANTS=%s mask=%s dbg=%s" % tuple(args.groups()) if args else "?"
            flag = ""
            if tb and (tb[1] or tb[3]):
                flag = "  <== 有溢出"
                spill += 1
            print(f"  {arg:<30} REG {ta and ta[0]:>3}->{tb and tb[0]:>3}  STACK {tb and tb[1]}  LOCAL {tb and tb[3]}{flag}")
    print(f"目标族溢出核数 = {spill}（>0 就要停下来先算溢出代价，别上板）")

main()
