#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""occ_scan_1224.py —— 从 nsys 档案 + 交付 .so 的 res-usage，算**每枚热核的占用率被什么封住**。

为什么要有它：候选 3 的全部逻辑就是"这枚核是被寄存器封在 3 块/SM，压到 48 就能上 4 块/SM"。
这种机会能不能复用到别的核，必须逐核算，不能凭印象。
⚠ 两个坑（第一版就踩了）：
  * sqlite 的 `sharedMemoryExecuted` **不是**静态 shared 大小（本档里每枚核都是 32768，是 carveout），
    `localMemoryTotal` 是**累计字节**不是每线程溢出 ⇒ 静态 shared/LOCAL 一律以 `cuobjdump -res-usage` 为准；
  * 块小的核（96/128 线程）占用率低多半是**每 SM 24 块的上限**，不是寄存器 ⇒ 压寄存器对它们没用。
sm_89（L20）常量：65536 regs/SM、48 warps/SM、24 blocks/SM、shared 100KB/SM（按 128B 一格，留 1KB）。
判读：`封=regs` 且 `STACK=LOCAL=0` 且 `占用<100%` ⇒ 候选 3 同款（压几枚寄存器就多一档常驻，位级零风险）。
用法：occ_scan_1224.py <prof.sqlite> <libcuphy.so> [libcuphy_ldpc.so ...] [--top=16] [--chan=UL]
"""
import math, os, re, sqlite3, subprocess, sys, collections

CU = os.environ.get("CUDA_CUOBJDUMP") or "cuobjdump"
FILT = os.environ.get("CXXFILT") or "c++filt"
UL = ("eqMmseSoftDemap", "ldpc2_", "windowedChEst", "noiseIntfEst", "chEstFilter", "eqMmseCoefComp",
      "rsrpMeas", "rssiMeas", "crcUplink", "de_rate_matching", "puschRx", "pusch_noise")
DL = ("fused_dl_rm", "fused_post_rm", "crcDownlink", "ldpc_encode", "fused_dmrs", "restructure_rate")
PR = ("prach_",)
SKIP = ("delay_", "convert_kernel", "get_", "graphs_empty", "memcpy", "memsetRssi")


def chan(n):
    if any(k in n for k in SKIP): return None
    for pre, c in ((UL, "UL"), (DL, "DL"), (PR, "PRACH")):
        if any(k in n for k in pre): return c
    return None


def base(n):
    n = re.sub(r"^void ", "", n.strip())
    return re.split(r"[(<]", n, 1)[0]


def res_usage(arts):
    d = {}
    for a in arts:
        out = subprocess.run([CU, "-res-usage", a], capture_output=True, text=True).stdout
        cur = None
        for line in out.splitlines():
            m = re.search(r"Function (\S+):", line)
            if m: cur = m.group(1); continue
            m2 = re.search(r"REG:(\d+) STACK:(\d+) SHARED:(\d+) LOCAL:(\d+)", line)
            if m2 and cur:
                d[cur] = tuple(int(x) for x in m2.groups()); cur = None
    names = list(d)
    dem = subprocess.run([FILT], input="\n".join(names), capture_output=True, text=True).stdout.splitlines()
    by = collections.defaultdict(list)
    for mg, dm in zip(names, dem):
        by[base(dm)].append((base(dm), dm, d[mg]))
    return by


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    db, libs = args[0], args[1:]
    top, want = 16, "all"
    for a in sys.argv[1:]:
        if a.startswith("--top="): top = int(a.split("=")[1])
        if a.startswith("--chan="): want = a.split("=")[1]
    R = res_usage(libs)
    c = sqlite3.connect(db)
    rows = c.execute("select s.value, k.registersPerThread, k.blockX*k.blockY*k.blockZ, "
                     " k.gridX*k.gridY*k.gridZ, (k.end-k.start) from CUPTI_ACTIVITY_KIND_KERNEL k "
                     "join StringIds s on s.id=k.demangledName").fetchall()
    agg, cfg = collections.defaultdict(lambda: [0, 0]), {}
    for name, rg, thr, grid, dur in rows:
        ch = chan(name)
        if ch is None or (want != "all" and ch != want): continue
        k = (ch, name[:46])
        agg[k][0] += 1; agg[k][1] += dur
        cfg[k] = (rg, thr, grid)
    out = []
    for (ch, name), (n, busy) in agg.items():
        rg, thr, grid = cfg[(ch, name)]
        cand = [v for v in R.get(base(name), []) if v[2][0] == rg]
        if not cand: out.append((busy, ch, name, n, rg, thr, None, None, None, None, "无匹配", 0, 0.0)); continue
        _, _, (rg2, stack, shm, local) = cand[0]
        warps = max(1, math.ceil(thr / 32))
        regs_block = warps * max(1, math.ceil(rg * 32 / 256)) * 256
        b_reg = 65536 // max(regs_block, 1)
        b_warp = 48 // warps
        b_shm = (99 * 1024) // max(math.ceil(shm / 128) * 128, 1) if shm else 24
        blocks = max(1, min(b_reg, b_warp, b_shm, 24))
        lim = min((b_reg, "regs"), (b_warp, "warps"), (b_shm, "shared"), (24, "块数"))[1]
        out.append((busy, ch, name, n, rg, thr, shm, blocks, 100.0 * blocks * warps / 48, lim,
                    (stack, local), grid, grid / (blocks * 56)))
    out.sort(reverse=True)
    print(f"{'通道':<5}{'busy合计':>9}{'次数':>5}{'REG':>5}{'线程':>6}{'shrKB':>7}{'块/SM':>7}{'占用%':>7}{'封':>7}{'stk/loc':>9}{'波数':>7}  kernel")
    for busy, ch, name, n, rg, thr, shm, blocks, occ, lim, sl, grid, waves in out[:top]:
        if shm is None:
            print(f"{ch:<5}{busy/1e3:>9.1f}{n:>5}{rg:>5}{thr:>6}{'-':>7}{'-':>7}{'-':>7}{'-':>7}{'-':>9}{'-':>7}  {name}  (res-usage 里没匹配上)")
            continue
        mark = "  <== 候选3同款" if (lim == "regs" and sum(sl) == 0 and occ < 100) else ""
        print(f"{ch:<5}{busy/1e3:>9.1f}{n:>5}{rg:>5}{thr:>6}{shm/1024:>7.1f}{blocks:>7}{occ:>7.1f}{lim:>7}"
              f"{str(sl[0])+'/'+str(sl[1]):>9}{waves:>7.1f}  {name}{mark}")


main()
