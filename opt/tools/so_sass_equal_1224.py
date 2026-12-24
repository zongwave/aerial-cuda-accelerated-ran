#!/usr/bin/env python3
"""so_sass_equal_1224.py —— 判两枚 .so 的**全部 device 代码是否逐指令相同**（关臂 A/B 的根）。

为什么不用 md5（这是本轮踩出来的，写死在这里免得下次又建一枚假门）：
  12-24 实测：同一棵树把 -DCUPHY_INCR_SCRAMBLING=0 关掉之后，361 颗核的 SASS **逐指令全同**，
  但 libcuphy_ldpc.so 的 md5 仍与交付件不同 —— 因为 .so 里嵌了**构建目录绝对路径**
  （RPATH 一条 + 共 134 条 /home/... 路径串）。交付件那枚是在 airan/build-clone1222b 里编的，
  关臂在 acar-c4n32/../build-c4off 里编 ⇒ 跨构建目录的 md5 等式**永远不可能成立**。
  ⇒ 于是"关掉就是交付件"这句话**不能**拿 md5 当证据，必须逐指令比 SASS。
  （同一条教训的另一面见 sassmulti.py 的 --norm 注释：换目录会假报 differing=140。）

判定：把每颗核的 (归一化后的名字, 指令文本序列) 抠出来比对。
  * 归一化只动两样：匿名 namespace 名里的**路径哈希**、以及每条指令前的地址/编码列；
  * 除此之外任何一条指令不同都算不同，并打印第一处差异（±3 行上下文）。
退出码：0=逐指令全同 / 1=有差异 / 2=用法或工具缺失 / 3=核集合不一致（缺一颗或多一颗，独立于内容）。
用法：so_sass_equal_1224.py A.so B.so [名字正则：只看匹配的核]
"""
import os, re, shutil, subprocess, sys

CU = os.environ.get("CUDA_CUOBJDUMP") or "/usr/local/cuda-12.8/bin/cuobjdump"
if not os.path.exists(CU):
    CU = shutil.which("cuobjdump") or CU
if not os.path.exists(CU):
    sys.exit("找不到 cuobjdump（可用 CUDA_CUOBJDUMP=<路径> 指定）")

INST = re.compile(r"^\s+/\*[0-9a-f]{4,}\*/(.*)$")
NAME = re.compile(r"Function : (\S+)")

def norm_name(s):
    # nvcc 给匿名 namespace 内部符号加的哈希取自源文件/构建目录路径 ⇒ 换目录必变，归一掉
    return re.sub(r"_GLOBAL__N__[0-9a-f]{8}_", "_GLOBAL__N__PATHHASH_", s)

def norm_inst(s):
    s = s.split("//", 1)[0].strip()          # 行尾注释（寄存器编号之类）不参与比较
    return re.sub(r"\s+", " ", s)

def dump(art):
    r = subprocess.run([CU, "-sass", art], capture_output=True, text=True)
    if r.returncode != 0 and not r.stdout:
        sys.exit("cuobjdump 读不动 %s：rc=%d %s" % (art, r.returncode, r.stderr[:300]))
    out, cur = {}, None
    for ln in r.stdout.splitlines():
        m = NAME.search(ln)
        if m:
            raw = norm_name(m.group(1))
            cur = raw
            n = 0
            while cur in out:               # 同名多份：按出现次序编号，别静默覆盖
                n += 1; cur = "%s#%d" % (raw, n)
            out[cur] = []
            continue
        m2 = INST.match(ln)
        if m2 and cur is not None:
            t = norm_inst(m2.group(1))
            if t:
                out[cur].append(t)
    if not out:
        sys.exit("FAIL: %s 里 dump 出 0 颗核 —— 别把这次比对当结论" % art)
    return out

def main():
    argv = [a for a in sys.argv[1:]]
    if len(argv) < 2:
        sys.exit(__doc__)
    pat = re.compile(argv[2]) if len(argv) > 2 else None
    a, b = dump(argv[0]), dump(argv[1])
    ka, kb = set(a), set(b)
    if pat:
        ka = {k for k in ka if pat.search(k)}
        kb = {k for k in kb if pat.search(k)}
    print("A=%s  kernels=%d" % (os.path.basename(argv[0]), len(ka)))
    print("B=%s  kernels=%d" % (os.path.basename(argv[1]), len(kb)))
    rc = 0
    only_a, only_b = sorted(ka - kb), sorted(kb - ka)
    if only_a or only_b:
        rc = 3
        print("核集合不一致：只在 A=%d 只在 B=%d" % (len(only_a), len(only_b)))
        for k in only_a[:10]: print("  只在 A:", k)
        for k in only_b[:10]: print("  只在 B:", k)
    bad = []
    for k in sorted(ka & kb):
        if a[k] != b[k]:
            bad.append(k)
    print("共有核=%d  逐指令不同=%d" % (len(ka & kb), len(bad)))
    for k in bad[:5]:
        la, lb = a[k], b[k]
        i = next((j for j in range(min(len(la), len(lb))) if la[j] != lb[j]), min(len(la), len(lb)))
        rc = 1
        print("---- %s  A=%d 条 B=%d 条  首条差异在第 %d 条" % (k, len(la), len(lb), i))
        for j in range(max(0, i - 3), min(max(len(la), len(lb)), i + 4)):
            print("     A%-5d %s" % (j, la[j] if j < len(la) else "-"))
            print("     B%-5d %s" % (j, lb[j] if j < len(lb) else "-"))
    if rc == 0:
        print("⇒ device 代码逐指令全同（构建目录路径串不算，见文件头）")
    print("RC=%d" % rc)
    sys.exit(rc)

main()
