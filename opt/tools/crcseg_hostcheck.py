#!/usr/bin/env python3
"""crcseg_hostcheck.py —— sp4（DL CB-CRC 分段化）**离线**位级对拍，不占板卡。

板上 golden `[ref_check 50 cells] PASS` 是最终硬门，但那要排队等 GPU；这里先用主机把
"分段法 == 厂商逐字 24 步乘"这件事证到穷尽，省一轮板时（历史上 12-18 的 UL 臂就是这么先证后上板）。

跑的四件事：
  ① `CUPHY_CRC24{A,B}_ADV32` 表 **穷尽** 2^24 个状态：表值 == 32 步 shift/reduce（24B 那张表从未进过生产码，重点查它）；
  ② 单项式表恒等式 `P[k] == ADV32(P[k+1])`（= 相邻字只差 x^32，分段恒等式的全部前提）；
  ③ `crc24RingMul(a,b) == mulModCRCPolyLUT(a,b)`（环乘与厂商乘同一件事）；
  ④ **端到端**：size 0..264 × {24A,24B} × SEG{4,8} × reverseBytes{0,1} × 4 种图样，
     把生成源里**原样抠出来**的 `cbCrcSeg24` 按 128 线程 XOR，对拍生产码那条逐字循环
     （单线程顺序 XOR 与多线程 strided + 归约等价，因为 XOR 可交换结合）。
退出码：0=HOSTCHECK PASS / 1=有 FAIL / 2=编不过 / 3=找不到构建期生成的 P_LUT 表。

默认**全部从本仓库解析**，不依赖任何 scratch 目录（历史上它写死在某个工作目录，换个机器就跑不了）：
  --gen  默认 cuPHY/src/cuphy/crc/crc.cu —— 被测体就是那笔 sp4 提交的生产源本身；
  --luts 三张 P_LUT 表**不在版本库里**，是构建期由 genLUT 现生成的
         （cuPHY/src/cuphy/CMakeLists.txt 的 CRCLUTGEN ⇒ `<build>/cuPHY/src/cuphy/LUTS/`）。
         发现顺序：--luts > $CRCSEG_LUTS > 在 $AIRAN_BUILD_ROOT（默认 ~/wzong/workspace/airan）
         与仓库根下 glob build*/cuPHY/src/cuphy/LUTS；全找不到 ⇒ 退出码 3 并告诉你怎么生成。
跑法：python3 opt/tools/crcseg_hostcheck.py        # 约 1~2 分钟，纯 CPU，不碰 GPU
"""
import argparse, os, subprocess, sys, textwrap

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))                       # opt/tools/ -> 仓库根
CRC_DIR = os.path.join(REPO, 'cuPHY', 'src', 'cuphy', 'crc')        # crc.cu / crc_seg24.cuh / CRC_256_LUTS.h
DEF_GEN = os.path.join(CRC_DIR, 'crc.cu')
LUT_REL = os.path.join('cuPHY', 'src', 'cuphy', 'LUTS')             # CMake 的 LUTS_DIR 相对构建树的位置
GEN_HDRS = ['G_CRC_24_A_P_LUT.h', 'G_CRC_24_B_P_LUT.h']
SRC_HDRS = ['crc_seg24.cuh', 'CRC_256_LUTS.h']


def find_luts():
    """找构建期生成的 P_LUT 表目录；找不到返回 None（调用方给退出码 3 + 生成命令）。"""
    cands = []
    if os.environ.get('CRCSEG_LUTS'):
        cands.append(os.environ['CRCSEG_LUTS'])
    roots = [os.environ.get('AIRAN_BUILD_ROOT', os.path.expanduser('~/wzong/workspace/airan')), REPO]
    for root in roots:
        if not root or not os.path.isdir(root):
            continue
        cands.append(os.path.join(root, LUT_REL))
        # 多个构建树时优先最新的：表由 genLUT 现生成，最新的树最可能等于当前 tip
        def _mt(d):
            try:
                return os.path.getmtime(os.path.join(root, d))
            except OSError:
                return 0
        for d in sorted(os.listdir(root), key=_mt, reverse=True):
            cands.append(os.path.join(root, d, LUT_REL))
    for c in cands:
        if os.path.isdir(c) and all(os.path.exists(os.path.join(c, h)) for h in GEN_HDRS):
            return c
    return None


def stage_inc(luts, work):
    """把两边头汇到一个临时 -I 目录（符号链接，不拷贝，源树只读）。"""
    inc = os.path.join(work, 'inc')
    os.makedirs(inc, exist_ok=True)
    for h in GEN_HDRS:
        os.symlink(os.path.abspath(os.path.join(luts, h)), os.path.join(inc, h))
    for h in SRC_HDRS:
        os.symlink(os.path.abspath(os.path.join(CRC_DIR, h)), os.path.join(inc, h))
    return inc

PROG = r'''
// 自动生成：opt/tools/crcseg_hostcheck.py —— 请勿手改，改生成器
#define __device__
#define __forceinline__ inline
#define __restrict__
#define CUPHY_DL_CRC_CB_SEG 1
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <cstring>
#include <algorithm>

static inline uint32_t __brev(uint32_t v){ v = ((v & 0x55555555u) << 1) | ((v >> 1) & 0x55555555u);
  v = ((v & 0x00FF00FFu) << 8) | ((v >> 8) & 0x00FF00FFu); return (v << 16) | (v >> 16); }
struct Dim3 { uint32_t x, y, z; };
static Dim3 threadIdx = {0, 0, 0};
static inline int32_t min(int32_t a, int32_t b){ return a < b ? a : b; }
static inline int32_t min(int32_t a, int32_t b, int32_t) { return a < b ? a : b; }

#include "G_CRC_24_A_P_LUT.h"
#include "G_CRC_24_B_P_LUT.h"
#include "crc_seg24.cuh"

namespace crc {
// 与 crc.cuh:33 逐字同（case 4 分支即字节序反转；本程序只会用 bitsize=32）
template <int bitsize>
static inline uint32_t swap(uint32_t val)
{
    int size = bitsize >> 3;
    if(size == 4) {
        return ((val & 0x000000FFu) << 24) | ((val & 0x0000FF00u) << 8) |
               ((val & 0x00FF0000u) >> 8) | ((val & 0xFF000000u) >> 24);
    }
    return val;
}

// ↓↓↓ 生成源里抠出来的被测体（逐字，未改）↓↓↓
__HELPER__
// ↑↑↑ 被测体结束 ↑↑↑
} // namespace crc

// 厂商逐字乘，crc.cuh:150 逐字搬来当参考模型（T=uint32_t / size=24 那一支）
template <typename T, int size>
static inline uint32_t mulModCRCPolyLUT_ref(uint32_t a, T b, uint32_t LUT[4][256], T poly)
{
    T prod = 0;
    T crc  = LUT[3][static_cast<uint8_t>(a)] ^ LUT[2][static_cast<uint8_t>(a >> 8)] ^ LUT[1][static_cast<uint8_t>(a >> 16)] ^ LUT[0][static_cast<uint8_t>(a >> 24)];
#pragma unroll
    for(int i = 0; i < size; i++)
    {
        prod ^= (crc & 1) ? b : 0;
        b = (b << 1) ^ (b & (1 << (size - 1)) ? poly : 0);
        crc >>= 1;
    }
    return prod;
}

static const uint32_t POLY_A = 0x01864CFBu;
static const uint32_t POLY_B = 0x01800063u;
static const int      BLOCK  = 128;   // crc::GLOBAL_BLOCK_SIZE

// 生产码那条 while(tid < size) 的等价单线程形式（strided 多线程 + XOR 归约与顺序无关）
static uint32_t ref_crc(const uint32_t* w, uint32_t size, bool rev, bool is24b)
{
    const uint32_t* PL   = is24b ? G_CRC_24_B_P_LUT : G_CRC_24_A_P_LUT;
    const uint32_t  S    = is24b ? G_CRC_24_B_P_LUT_SIZE : G_CRC_24_A_P_LUT_SIZE;
    uint32_t        crc  = 0;
    for(uint32_t tid = 0; tid < size; tid++)
    {
        uint32_t inVal = w[tid];
        if(rev) { inVal = __brev(inVal); inVal = crc::swap<32>(inVal); }
        uint32_t tabVal;
        if(tid == size - 1) { inVal <<= 24; tabVal = 1; }
        else                { tabVal = PL[S - size + tid + 1]; }
        crc ^= is24b ? mulModCRCPolyLUT_ref<uint32_t, 24>(inVal, tabVal, G_CRC_24_B_256_LUT, POLY_B)
                     : mulModCRCPolyLUT_ref<uint32_t, 24>(inVal, tabVal, G_CRC_24_A_256_LUT, POLY_A);
    }
    return crc;
}

template <bool IS24B, int SEG>
static uint32_t seg_crc(const uint32_t* w, uint32_t size, bool rev)
{
    uint32_t acc = 0;
    for(int t = 0; t < BLOCK; t++)
    {
        threadIdx.x = static_cast<uint32_t>(t);
        acc ^= crc::cbCrcSeg24<IS24B, static_cast<uint32_t>(SEG)>(w, size, rev);
    }
    return acc;
}

static uint32_t rng = 123456789u;
static uint32_t rnd(){ rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; }

static int fails = 0;
static void chk(bool ok, const char* what){ if(!ok){ printf("FAIL %s\n", what); fails++; } }

int main()
{
    // ① ADV32 表穷尽：表值 == 32 步 shift/reduce
    for(int which = 0; which < 2; which++)
    {
        uint32_t poly = which ? POLY_B : POLY_A;
        long bad = 0;
        for(uint32_t s = 0; s < (1u << 24); s++)
        {
            uint32_t v = s;
#pragma unroll
            for(int i = 0; i < 32; i++) v = (v << 1) ^ ((v & (1u << 23)) ? poly : 0u);
            uint32_t t = which ? crc::crc24bAdvance32(s) : crc::crc24aAdvance32(s);
            if(v != t) { if(!bad) printf("FAIL ADV32[%s] s=%06x tab=%06x ref=%06x\n", which ? "24B" : "24A", s, t, v); bad++; }
        }
        chk(bad == 0, which ? "ADV32-24B 穷尽" : "ADV32-24A 穷尽");
        printf("OK ADV32-%s 穷尽 2^24 状态%s\n", which ? "24B" : "24A", bad ? " ✗" : " 一致");
    }

    // ② 单项式表：P[k] == ADV32(P[k+1])（分段恒等式的全部前提）
    for(int which = 0; which < 2; which++)
    {
        const uint32_t* PL = which ? G_CRC_24_B_P_LUT : G_CRC_24_A_P_LUT;
        uint32_t S = which ? G_CRC_24_B_P_LUT_SIZE : G_CRC_24_A_P_LUT_SIZE;
        long bad = 0;
        for(uint32_t k = 0; k + 1 < S; k++)
            if(PL[k] != (which ? crc::crc24bAdvance32(PL[k + 1]) : crc::crc24aAdvance32(PL[k + 1]))) bad++;
        chk(bad == 0, which ? "P_LUT-24B 递推" : "P_LUT-24A 递推");
        printf("OK P_LUT-%s 递推 P[k]==ADV32(P[k+1]) 全 %u 项%s\n", which ? "24B" : "24A", S - 1, bad ? " ✗" : " 一致");
    }

    // ③ 厂商乘的真实语义：mulModCRCPolyLUT(a,b) == RingMul(MulLut(a), b)（先把 a 过一遍 4 字节表，再环乘）
    //    —— 这是分段恒等式的第二条前提；①② 是第一和第三条。
    {
        long bad = 0;
        auto powX = [](uint32_t poly, int n){ uint32_t v = 1u; for(int i = 0; i < n; i++) v = (v << 1) ^ ((v & (1u << 23)) ? poly : 0u); return v; };
        for(int i = 0; i < 20000; i++)
        {
            uint32_t a = rnd() & 0xFFFFFFu;
            uint32_t b = G_CRC_24_B_P_LUT[rnd() % G_CRC_24_B_P_LUT_SIZE];
            uint32_t c = G_CRC_24_A_P_LUT[rnd() % G_CRC_24_A_P_LUT_SIZE];
            if(crc::crc24bRingMul(crc::crc24bMulLut(a), b) != mulModCRCPolyLUT_ref<uint32_t, 24>(a, b, G_CRC_24_B_256_LUT, POLY_B)) { if(!bad) printf("  首个反例 24B a=%06x b=%06x\n", a, b); bad++; }
            if(crc::crc24aRingMul(crc::crc24aMulLut(a), c) != mulModCRCPolyLUT_ref<uint32_t, 24>(a, c, G_CRC_24_A_256_LUT, POLY_A)) { if(!bad) printf("  首个反例 24A a=%06x c=%06x\n", a, c); bad++; }
        }
        chk(bad == 0, "mulMod==MulLut 后环乘");
        printf("OK mulModCRCPolyLUT(a,b)==RingMul(MulLut(a),b) 抽样 40000%s\n", bad ? " ✗" : " 一致");
        // 顺带把"厂商 256 行字节表 M 是不是单项式倍乘"量一次：实测**不是**（任何 e 都对不上），
        // 说明分段恒等式的成立**不依赖** M 的形状，只依赖 ①ADV32 表 + ②T 表 x^32 递推 + ③mulMod==RingMul∘M。
        // （crc_seg24.cuh 里"M 即 a (*) x^48"那句按实测改掉，别再照抄。）
        for(int which = 0; which < 2; which++)
        {
            uint32_t poly = which ? POLY_B : POLY_A;
            int found = -1;
            for(int e = 0; e <= 4095 && found < 0; e++)
            {
                uint32_t xe = powX(poly, e);
                bool     ok = true;
                for(int i = 0; i < 64 && ok; i++)
                {
                    uint32_t a = rnd() & 0xFFFFFFu;
                    ok = which ? (crc::crc24bMulLut(a) == crc::crc24bRingMul(a, xe)) : (crc::crc24aMulLut(a) == crc::crc24aRingMul(a, xe));
                }
                if(ok) found = e;
            }
            if(found < 0) printf("INFO MulLut-%s 不是单项式倍乘（分段恒等式不需要它）\n", which ? "24B" : "24A");
            else          printf("INFO MulLut-%s 等于 a (*) x^%d\n", which ? "24B" : "24A", found);
        }
    }

    // ④ 端到端：size 0..264 × {24A,24B} × SEG{4,8} × rev{0,1} × 4 图样
    static uint32_t w[300];
    long cases = 0;
    for(int is24b = 0; is24b <= 1; is24b++)
      for(int rev = 0; rev <= 1; rev++)
        for(uint32_t size = 0; size <= 264; size++)
          for(int pat = 0; pat < 4; pat++)
          {
              for(uint32_t i = 0; i < size; i++)
                  w[i] = pat == 0 ? 0u : pat == 1 ? 0xFFFFFFFFu : pat == 2 ? (i * 2654435761u) : rnd();
              uint32_t r = ref_crc(w, size, rev != 0, is24b != 0);
              uint32_t s4 = seg_crc<true, 4>(w, size, rev != 0);
              uint32_t s8 = seg_crc<true, 8>(w, size, rev != 0);
              uint32_t t4 = seg_crc<false, 4>(w, size, rev != 0);
              uint32_t t8 = seg_crc<false, 8>(w, size, rev != 0);
              if(is24b) { chk(r == s4 && r == s8, "端到端 24B"); }
              else      { chk(r == t4 && r == t8, "端到端 24A"); }
              cases += 4;
          }
    printf("%s size 0..264 × {24A,24B} × SEG{4,8} × rev{0,1} × 4 图样 = %ld 次对拍%s\n",
           fails ? "FAIL" : "OK", cases, fails ? "" : " 全部逐位一致");
    printf(fails ? "HOSTCHECK FAIL (%d)\n" : "HOSTCHECK PASS\n", fails);
    return fails ? 1 : 0;
}
'''


def main():
    import shutil
    import tempfile
    ap = argparse.ArgumentParser()
    ap.add_argument('--gen', default=DEF_GEN, help='被测体出处（默认 = 仓库生产源 crc.cu）')
    ap.add_argument('--luts', '--inc', dest='luts', default=None,
                    help='含构建期生成的 G_CRC_24_{A,B}_P_LUT.h 的目录（默认自动发现）')
    ap.add_argument('--out', default='', help='中间产物前缀（默认临时目录，退出即删）')
    ap.add_argument('--keep', action='store_true', help='保留临时目录（.cpp / 二进制 / 拼出来的 inc）并打印路径')
    a = ap.parse_args()

    work = a.out + '.work' if a.out else tempfile.mkdtemp(prefix='crcseg_hostcheck.')
    os.makedirs(work, exist_ok=True)
    out = a.out or os.path.join(work, 'crcseg_hostcheck')
    keep = a.keep

    luts = a.luts or find_luts()
    if not luts:
        sys.stderr.write(
            '找不到构建期生成的 P_LUT 表（G_CRC_24_A_P_LUT.h / G_CRC_24_B_P_LUT.h）。\n'
            '这三张表不在版本库里，是构建时由 genLUT 现生成的（见 cuPHY/src/cuphy/CMakeLists.txt 的 CRCLUTGEN）：\n'
            '  cmake --build <build-dir> --target CRCLUTGEN\n'
            '产物在 <build-dir>/%s/；或直接把 --luts 指到那个目录。\n' % LUT_REL)
        return 3
    print('# luts(构建期生成) = %s' % luts)
    print('# gen(被测体源)    = %s' % a.gen)
    inc = stage_inc(luts, work)

    src_txt = open(a.gen, encoding='utf-8').read()
    i = src_txt.find('#if CUPHY_DL_CRC_CB_SEG')
    assert i >= 0, '源里没有 sp4 helper（CUPHY_DL_CRC_CB_SEG 那一段）—— 这份源早于 sp4 提交'
    j = src_txt.find('\n#endif', i)
    assert j > i, 'helper 没配平'
    helper = src_txt[i:j].replace('#if CUPHY_DL_CRC_CB_SEG\n', '', 1)
    assert 'cbCrcSeg24' in helper and 'crc24bAdvance32' in helper, '抠出来的不是 cbCrcSeg24'

    cpp = PROG.replace('__HELPER__', helper)
    cu = out + '.cpp'
    open(cu, 'w', encoding='utf-8').write(cpp)
    cmd = ['g++', '-std=c++17', '-O2', '-w', '-I' + inc, cu, '-o', out]
    print('$ ' + ' '.join(cmd))
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stderr[-4000:])
        print('保留目录: %s' % work)
        return 2
    run = subprocess.run([out], capture_output=True, text=True)
    print(run.stdout, end='')
    if run.stderr.strip():
        print(run.stderr, end='')
    if keep:
        print('保留目录: %s（%s / %s）' % (work, cu, out))
    else:
        shutil.rmtree(work, ignore_errors=True)
    return run.returncode


if __name__ == '__main__':
    raise SystemExit(main())
