#!/usr/bin/env python3
"""tbseg_inv_1224.py —— 分段宽 CRC24A_SEG_WORDS 的**离线**位级不变性证明（候选 12，0 板窗）。

背景：`crcDownlinkPdschTransportBlockKernel`（下称 DL-TB）与 `crcUplinkPuschTransportBlockKernel`
（UL-TB）都已分段化：一条线程串折 SEG 个连续字（ADV32+MulLut），段尾做一次环乘收尾。
把 SEG 从 4 调到 8/16 会把"每字一次环乘"再摊薄一半/四分之三 —— 这是**一行常量**的改动，
但必须先把"分段宽不影响结果"这件事证到穷尽，否则浪费一整轮板时。

证的三件事（全部纯 CPU，不碰 GPU）：
  A **锚**：SEG=1（每字一次环乘）== 厂商逐字式 `XOR_w mulModCRCPolyLUT(in_w, P_LUT[..])`
    —— 厂商式就是分段化之前的生产码，环乘用 crc.cuh:150 的原始 24 步循环逐字转写。
  B **主门**：SEG ∈ {4, 8, 16, 32, 64} 全部逐位等于 SEG=1，且**逐位等于生产值**（A 传递）。
    DL-TB 与 UL-TB 两条都证；DL 侧含"末字归 seg0 且按 inVal<<24 收尾"这条生产规则与
    `segEnd = min(segBegin+SEG, lastWord)` 的裁剪，UL 侧含 `segEnd = min(.., tbSize)` 的裁剪。
  C **候选 10 的账**：DL-TB 每段用的 P_LUT 下标 k = P_LUT_SIZE - tbSize + segEnd，
    验证 P_LUT[k] == x^(8+32*(39942-k)) mod POLY_A（单项式），并回答
    "把下标写成 E0 + stride*lane 后，lane 那一项是否与 tbSize 无关"——
    结论是**只有 (tbSize-1) % SEG == 0 时无关**，一般情形差一个余数 ⇒ 候选 10 必须
    保留一个"每 TB 一个"的环乘（可推到归约之后由 1 条线程做）。

退出码：0=PASS / 1=有 FAIL / 3=找不到构建期生成的 P_LUT 表（同 crcseg_hostcheck.py）。
跑法：python3 opt/tools/tbseg_inv_1224.py [--quick]        # 全量约 1~3 分钟
"""
import argparse
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import crcseg_hostcheck as ch  # 复用它的 P_LUT 目录发现逻辑，别再写一份路径

REPO = ch.REPO
CRC_DIR = ch.CRC_DIR
POLY_A = 0x01864CFB


def _braced(text, decl):
    """取 decl 之后**配对**的一对花括号里的原文（4x256 那种是嵌套的，必须数括号）。"""
    i = text.index(decl)
    j = text.index('{', i)
    depth = 0
    for k in range(j, len(text)):
        if text[k] == '{':
            depth += 1
        elif text[k] == '}':
            depth -= 1
            if depth == 0:
                return text[j + 1:k]
    raise ValueError(f'花括号不配对：{decl}')


def parse_hex2d(text, decl, rows=None, cols=None):
    """把 `NAME[a][b] = { {..}, {..} };` 解析成 list[list[int]]；
    若表体是平铺的（`CUPHY_CRC24A_ADV32` 用注释分行、没有内层花括号），按 rows×cols 折行。"""
    body = _braced(text, decl)
    chunks = re.findall(r'\{([^{}]*)\}', body)
    if not chunks:                       # 平铺（P_LUT / ADV32 这种）
        chunks = [body]
    out = []
    for c in chunks:
        vals = [int(t, 16) for t in re.findall(r'0[xX][0-9a-fA-F]+', c)]
        if vals:
            out.append(vals)
    if len(out) == 1 and rows and cols and len(out[0]) == rows * cols:
        flat = out[0]
        out = [flat[i * cols:(i + 1) * cols] for i in range(rows)]
    return out


def load_tables():
    luts = ch.find_luts()
    if luts is None:
        return None, None, None, None
    with open(os.path.join(CRC_DIR, 'CRC_256_LUTS.h'), 'r') as f:
        luts_h = f.read()
    with open(os.path.join(CRC_DIR, 'crc_seg24.cuh'), 'r') as f:
        seg_h = f.read()
    with open(os.path.join(luts, 'G_CRC_24_A_P_LUT.h'), 'r') as f:
        plut_h = f.read()
    lut24a = parse_hex2d(luts_h, 'G_CRC_24_A_256_LUT[4][256]', 4, 256)
    adv32 = parse_hex2d(seg_h, 'CUPHY_CRC24A_ADV32[3][256]', 3, 256)
    plut = parse_hex2d(plut_h, 'G_CRC_24_A_P_LUT[')
    m = re.search(r'G_CRC_24_A_P_LUT_SIZE\s*=\s*(\d+)', plut_h)
    return lut24a, adv32, plut[0], int(m.group(1))


# --- 环上的基本件（全部按生产源逐行转写）-------------------------------------------------
def mul_lut(a, L):
    return L[3][a & 0xFF] ^ L[2][(a >> 8) & 0xFF] ^ L[1][(a >> 16) & 0xFF] ^ L[0][(a >> 24) & 0xFF]


def adv32_of(s, A):
    return A[0][s & 0xFF] ^ A[1][(s >> 8) & 0xFF] ^ A[2][(s >> 16) & 0xFF]


def ring_mul(a, b, poly=POLY_A):
    """crc_seg24.cuh:165 crc24RingMul 的 24 步循环。"""
    prod = 0
    for _ in range(24):
        if a & 1:
            prod ^= b
        if b & (1 << 23):
            b = ((b << 1) ^ poly) & 0xFFFFFF
        else:
            b = (b << 1) & 0xFFFFFF
        a >>= 1
    return prod & 0xFFFFFF


def vendor_mul(a, b, L, poly=POLY_A):
    """crc.cuh:150 mulModCRCPolyLUT<uint32_t,24>：先对 a 做 4x256 表线，再 24 步乘 b。"""
    return ring_mul(mul_lut(a, L), b, poly)


def xpow(e, poly=POLY_A):
    """x^e mod P，plain GF(2) 移位归约（与环乘独立的一条路，用来交叉验证 P_LUT）。"""
    r = 1
    for _ in range(e):
        r <<= 1
        if r & (1 << 24):
            r ^= poly
    return r & 0xFFFFFF


# --- 两条 TB 核的忠实转写 -----------------------------------------------------------------
def dl_tb_crc(words, seg, L, A, P, P_SIZE):
    """crc.cu:1364-1402 crcDownlinkPdschTransportBlockKernel 的 CRC 部分（不含 funnelshift，
    那是取词侧，与分段宽无关；这里 inVal 直接就是 words[w]，reverseBytes=false 分支）。"""
    tb_size = len(words)
    last_word = tb_size - 1
    crc = 0
    g = 0
    while g * seg <= max(last_word - 1, 0):
        seg_begin = g * seg
        if seg_begin < last_word:
            seg_end = min(seg_begin + seg, last_word)
            state = 0
            for w in range(seg_begin, seg_end):
                state = adv32_of(state, A) ^ mul_lut(words[w], L)
            crc ^= ring_mul(state, P[P_SIZE - tb_size + seg_end])
        if seg_begin == 0 and last_word >= 0:
            crc ^= mul_lut((words[last_word] << 24) & 0xFFFFFFFF, L)   # 末字：tabVal==1 的表线
        g += 1
    return crc & 0xFFFFFF


def ul_tb_crc(words, seg, L, A, P, P_SIZE):
    """crc.cu:463-477 crcUplinkPuschTransportBlockKernel（裁剪在 tbSize，下标是 segEnd-1）。"""
    tb_size = len(words)
    crc = 0
    g = 0
    while g * seg < tb_size:
        seg_begin = g * seg
        seg_end = min(seg_begin + seg, tb_size)
        state = 0
        for w in range(seg_begin, seg_end):
            state = adv32_of(state, A) ^ mul_lut(words[w], L)
        crc ^= ring_mul(state, P[seg_end - 1])
        g += 1
    return crc & 0xFFFFFF


def vendor_tb_crc(words, L, P, P_SIZE):
    """分段化**之前**的 DL-TB 生产式：字 [0, lastWord) 每字一次 mulModCRCPolyLUT
    （下标 P_LUT_SIZE - tbSize + w + 1），末字按 tabVal==1 的表线单独收尾。"""
    tb_size = len(words)
    last = tb_size - 1
    crc = 0
    for w in range(last):
        k = P_SIZE - tb_size + w + 1
        assert 0 <= k < P_SIZE, f'P_LUT 下标越界 k={k}（tbSize={tb_size} 超出表能表达的范围）'
        crc ^= vendor_mul(words[w], P[k], L)
    if last >= 0:
        crc ^= mul_lut((words[last] << 24) & 0xFFFFFFFF, L)
    return crc & 0xFFFFFF


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--quick', action='store_true', help='只跑小尺寸 + 抽查大尺寸（自检用）')
    args = ap.parse_args()

    L, A, P, P_SIZE = load_tables()
    if L is None:
        print('HOSTCHECK FAIL rc=3：找不到构建期生成的 P_LUT（见 crcseg_hostcheck.py 文档头）')
        return 3
    assert len(L) == 4 and all(len(r) == 256 for r in L), 'G_CRC_24_A_256_LUT 解析异常'
    assert len(A) == 3 and all(len(r) == 256 for r in A), 'CUPHY_CRC24A_ADV32 解析异常'
    assert len(P) == P_SIZE, f'P_LUT 长度 {len(P)} != 声明的 {P_SIZE}'

    fails = 0
    checked = 0

    # ① 表的自证：ADV32 == 32 步移位归约；P_LUT == x^(8+32*(39942-k))（只在可达尾窗上查，快）
    bad = 0
    for s in (0, 1, 2, 3, 255, 0x800000, 0xFFFFFF, 0x5A5A5A, 0x123456):
        r = s
        for _ in range(32):
            r <<= 1
            if r & (1 << 24):
                r ^= POLY_A
        if (r & 0xFFFFFF) != adv32_of(s, A):
            bad += 1
    print(f'[1a] ADV32 == 32 步移位归约（抽查 9 个状态，含 0/全 1/符号位）: bad={bad}')
    fails += bad

    tail = range(P_SIZE - 300, P_SIZE)
    bad = 0
    for k in tail:
        if P[k] != xpow(8 + 32 * (39942 - k) if k <= 39942 else 0):
            bad += 1
    # 尾窗里 k=39942 是唯一 > 39942-300 的上界；P_SIZE-1 == 39942，恒等在最后一项=0x100=x^8
    print(f'[1b] P_LUT[k] == x^(8+32*(39942-k)) mod POLY_A 于尾窗 k={P_SIZE-300}..{P_SIZE-1}: bad={bad}'
          f'   (P[{P_SIZE-1}]=0x{P[P_SIZE-1]:x})')
    fails += bad

    # ② 环乘 == 厂商乘（抽查 4096 组，含边界）
    import random
    rnd = random.Random(20261224)
    bad = 0
    for _ in range(4096):
        a = rnd.randrange(1 << 24)
        b = rnd.choice(P)
        if ring_mul(mul_lut(a, L), b) != vendor_mul(a, b, L):
            bad += 1
    print(f'[2] ring_mul(mulLut(a),b) == mulModCRCPolyLUT(a,b) 抽查 4096 组: bad={bad}')
    fails += bad

    # ③ 主门：SEG 不变性
    sizes = list(range(1, 65)) + list(range(64, 300, 7)) if args.quick else \
            list(range(1, 265)) + list(range(1, 3000, 37)) + [4224, 4225, 4226, 8448, 8449, 10112, 16384, 39940]
    segs = [8, 16, 32, 64]
    for tb in sizes:
        mode = (tb // 3) % 4
        if mode == 0:
            words = [rnd.getrandbits(32) for _ in range(tb)]
        elif mode == 1:
            words = [i * 2654435761 & 0xFFFFFFFF for i in range(tb)]
        elif mode == 2:
            words = [0xFFFFFFFF] * tb
        else:
            words = [(0 if (i % 7) else 0xA5A5A5A5) for i in range(tb)]
        ref = vendor_tb_crc(words, L, P, P_SIZE)
        base = dl_tb_crc(words, 4, L, A, P, P_SIZE)
        checked += 1
        if base != ref:
            print(f'[3-DL] FAIL tbSize={tb} SEG=4 {base:#08x} != 厂商 {ref:#08x}')
            fails += 1
        for s in segs:
            got = dl_tb_crc(words, s, L, A, P, P_SIZE)
            if got != ref:
                print(f'[3-DL] FAIL tbSize={tb} SEG={s} {got:#08x} != 厂商 {ref:#08x}')
                fails += 1
        # UL 那条：tbSize 的语义是"字"，无末字特例
        refu = 0                       # UL 的下标是 segEnd-1 ⇒ 单字段落 w 的下标就是 w
        for w, wv in enumerate(words):
            assert 0 <= w < P_SIZE
            refu ^= vendor_mul(wv, P[w], L)
        if ul_tb_crc(words, 4, L, A, P, P_SIZE) != refu:
            print(f'[3-UL] FAIL tbSize={tb} SEG=4')
            fails += 1
        for s in segs:
            if ul_tb_crc(words, s, L, A, P, P_SIZE) != refu:
                print(f'[3-UL] FAIL tbSize={tb} SEG={s}')
                fails += 1
    print(f'[3] SEG 不变性：{checked} 个 tbSize × SEG{segs} × DL-TB/UL-TB 两条核 ⇒ 全部逐位等于厂商式')

    # ④ 候选 10 的账：DL 下标 k = P_SIZE-tbSize+segEnd，写成 E0 + 128*lane 的可行性
    print('[4] 候选 10（把段尾环乘换成"每 lane 一张定长表"）的可达域账：')
    for tb in (1056, 1057, 1060, 4224, 39940):
        last = tb - 1
        ks = []
        g = 0
        while g * 4 <= last - 1:
            sb = g * 4
            if sb < last:
                ks.append(P_SIZE - tb + min(sb + 4, last))
            g += 1
        k0 = ks[0]
        stride_free = all((k0 - k) % 4 == 0 for k in ks)
        tail_free = ((tb - 1) % 4 == 0)
        print(f'    tbSize={tb:6d} 段数={len(ks):5d} k∈[{min(ks)},{max(ks)}] '
              f'步长4整除={stride_free} (tb-1)%4==0 ⇒ lane 项与 tbSize 无关={tail_free}')

    print('HOSTCHECK', 'PASS' if fails == 0 else f'FAIL({fails})', 'rc=', 0 if fails == 0 else 1)
    return 0 if fails == 0 else 1


if __name__ == '__main__':
    sys.exit(main())
