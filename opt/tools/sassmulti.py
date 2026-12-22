#!/usr/bin/env python3
"""Per-kernel SASS instruction census across N artifacts (.o or .so).

Usage: sassmulti.py [--norm] A.o B.o C.so ...
Prints only kernels whose instruction count differs across the artifacts
(or that are missing from some artifact, shown as '-').

--norm：把匿名 namespace 内部符号名里的**源文件路径哈希**归一化后再比，用于
**跨构建目录**对拍（12-22 实测：同一分支同一工具链，换目录重编 libcuphy.so 会假报
differing=140，全是这类内部名换了哈希；归一后 1082 颗核逐核同）。同目录/同路径对拍
**不要**加它 —— 加了就把"路径变了"这一格证据抹平了。
"""
import os, re, shutil, subprocess, sys
# cuobjdump 定位：环境变量 CUDA_CUOBJDUMP > /usr/local/cuda-12.8/bin > PATH。
# 以前这里把 12.8 写死，换台机器就"静默查不出核"，很坏。
CU = os.environ.get("CUDA_CUOBJDUMP") or "/usr/local/cuda-12.8/bin/cuobjdump"
if not os.path.exists(CU):
    CU = shutil.which("cuobjdump") or CU


def census(art):
    r = subprocess.run([CU, "-sass", art], capture_output=True, text=True)
    return r.stdout, r.returncode


argv = sys.argv[1:]
NORM = "--norm" in argv
arts = [a for a in argv if a != "--norm"]
if not arts:
    sys.exit("用法: sassmulti.py [--norm] A.so B.so [...]（至少两份产物；期望 361 颗核，"
             "与交付对拍 differing 要能逐条归因；**换了构建目录**才加 --norm）")

names = [a.split("/")[-1] for a in arts]
data = []
for a, n in zip(arts, names):
    if not os.path.exists(a):
        sys.exit("FAIL: 输入不存在：%s\n      这个工具**不会**为不存在的文件报错，只把它整列打成 '-'，\n"
                 "      于是 kernels_total/differing 看着像'全量对拍'，其实那份根本没进对拍。先查路径。" % a)
    out, rc = census(a)
    d = {}; cur = None; seen = {}
    for ln in out.split("\n"):
        m = re.search(r"Function : (\S+)", ln)
        if m:
            raw = m.group(1)
            if NORM:
                # nvcc 给匿名 namespace 内部符号加的哈希取自**源文件路径**（12-22 实测：
                # 换构建目录只变 _GLOBAL__N__<这 8 位>，后面的 _cu_<8 位> 不变）
                raw = re.sub(r"_GLOBAL__N__[0-9a-f]{8}_", "_GLOBAL__N__PATHHASH_", raw)
                c = seen.get(raw, 0); seen[raw] = c + 1
                if c:
                    # 归一后撞名就按出现次序编号；两份产物若顺序不同会露成一对 '-'
                    raw = "%s#%d" % (raw, c + 1)
            cur = re.sub(r"_ZN3?(crc|ldpc|rm)?\d*", "", raw); d[cur] = 0
        elif cur and re.match(r"\s+/\*[0-9a-f]{4,}\*/", ln):
            d[cur] += 1
    if not d:
        sys.exit("FAIL: %s 里 dump 出 0 颗核（cuobjdump rc=%d，用的 %s）。\n"
                 "      要么它不是含 cubin 的产物，要么 cuobjdump 版本读不动它 —— 别把这次普查当结论。\n"
                 "      可用 CUDA_CUOBJDUMP=<路径> 换一份 cuobjdump。" % (a, rc, CU))
    sys.stderr.write("census: %-28s kernels=%d\n" % (n, len(d)))
    data.append(d)
keys = sorted(set().union(*[set(d) for d in data]))
rows = []
for k in keys:
    vals = [d.get(k) for d in data]
    if len(set(v for v in vals if v is not None)) > 1 or None in vals:
        rows.append((k, vals))
print("%-56s %s" % ("kernel", " ".join("%10s" % n[:10] for n in names)))
for k, vals in rows:
    print("%-56s %s" % (k[:56], " ".join("%10s" % ("-" if v is None else v) for v in vals)))
print("kernels_total=%d differing=%d" % (len(keys), len(rows)))
