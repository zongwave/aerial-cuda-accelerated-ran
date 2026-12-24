#!/usr/bin/env python3
"""sec_hash_1224.py —— 两枚 .so 的 **md5 不等时，到底差在哪一段**（按 ELF 段逐个哈希）。

用途：交付等式写的是"tip 重建 ⇒ md5 相同"。一旦不等，第一件该做的事不是猜，是**定位**：
  * `.nv_fatbin` / `.nv_module_*` 不同  ⇒ device 代码真的变了（真差异，必须归因）
  * 只有 `.dynstr` / `.rodata` / `.comment` / `.note.gnu.build-id` / `.rpath` 不同
                                  ⇒ 多半是**构建目录绝对路径**被嵌进产物（RPATH、断言字符串、
                                     build-id 输入含路径），代码没变，md5 等式在这种机器上
                                     本来就不可能成立 ⇒ 判据要换成"逐指令相同"（so_sass_equal_1224.py）
12-24 实测：关臂（-DCUPHY_INCR_SCRAMBLING=0）与交付件 md5 不同，本工具确认差异只在
  嵌了构建目录路径的那几段 + .text（宿主码里的路径串/断言行号），SASS 361 颗核逐指令全同。
用法：sec_hash_1224.py A.so B.so        （退出码 0=段级无差异，1=有差异）
"""
import hashlib, subprocess, sys

RD = "/usr/bin/readelf"

def sections(path):
    out = subprocess.run([RD, "-S", "-W", path], capture_output=True, text=True).stdout
    res = {}
    for ln in out.splitlines():
        if not ln.strip().startswith("["):
            continue
        t = ln.split()
        if len(t) < 6 or not t[0].startswith("["):
            continue
        # readelf -S -W 的列是 [Num] Name Type Address Off Size ES Flg Lk Inf Al
        # ⇒ 偏移在第 5 列、大小在第 6 列（t[4]/t[5]）。写成 t[3]/t[4] 会把 Address 当偏移，
        #   于是**每一段都被切成同一块无关字节**，比对出来的"22/22 段全不同"是假的。
        try:
            name = ln.split("]", 1)[1].split()[0]
            off, size = int(t[4], 16), int(t[5], 16)
        except (IndexError, ValueError):
            continue
        if size and name not in ("", "[NULL]"):
            res[name] = (off, size)
    return res

def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    a, b = sys.argv[1], sys.argv[2]
    sa, sb = sections(a), sections(b)
    blob = {p: open(p, "rb").read() for p in (a, b)}
    h = {}
    for p, s in ((a, sa), (b, sb)):
        h[p] = {n: (sz, hashlib.sha256(blob[p][o:o + sz]).hexdigest()[:12]) for n, (o, sz) in s.items()}
    names = sorted(set(sa) | set(sb))
    diff = [n for n in names if h[a].get(n) != h[b].get(n)]
    print("A=%s  段=%d" % (a, len(sa)))
    print("B=%s  段=%d" % (b, len(sb)))
    print("不同段=%d / %d" % (len(diff), len(names)))
    DEV = (".nv_", ".text")
    for n in diff:
        x, y = h[a].get(n), h[b].get(n)
        tag = "DEVICE" if n.startswith(DEV[0]) or n == DEV[1] else "      "
        print("  %s %-20s A=%-10s %s   B=%-10s %s" % (tag, n,
              x[0] if x else "-", x[1] if x else "-", y[0] if y else "-", y[1] if y else "-"))
    dev = [n for n in diff if n.startswith(".nv_")]
    print("⇒ device 段有差异的：%s" % (dev if dev else "无（差异不在 device 代码里）"))
    sys.exit(1 if diff else 0)

main()
