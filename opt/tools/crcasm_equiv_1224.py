#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""crcasm_equiv_1224.py —— 候选 9（CB 装配循环改按字搬）**逐字节等价的穷举证明**（0 板窗）。

要证的命题：OPT1224-C9 换掉 crc.cu 里那条逐字节装配循环之后，
  ① 写入的**地址集合**一字不差；② 每个地址上的**值**一字不差。
不证"更快"——那是板上 ncu 的事；这里只证位级等价。

为什么能穷举：这段代码没有算术，只有搬 bytes 和写 0，全部状态就是
  (CB_data_byte_size, cbShiftBytes, 站点字节偏移, per_CB_CRC_byte_size, extra_padding,
   CB_output_bytes 的对齐, blockDim.x)
—— 全是小整数，取值域有限，可以逐条枚举，两版各跑一遍再比**整幅字节图像**。

⚠ 口径（照 12-18 crcByteCopy 那次的教训写死）：
  1) 被测函数**从 crc.cu 现场抽**（大括号配对），不复制粘贴 —— 否则证的是抄本，不是交付件。
  2) 参考实现 = git 里被删掉的那段循环**原文**（本文件 REF_LOOP 常量），一字未改。
  3) 区域 (C) 与站点区重叠的情形是**老代码自己的无栅栏竞态**（任何交错都可能），
     穷举器跳过并单独计数；非重叠情形下两版每个字节都只有一个写者 ⇒ 交错无关。
  4) 哨兵值：整幅图像先填 0xA5，未写字节必须仍是 0xA5 ⇒ "写多/写少"当场暴露。

用法：python3 opt/tools/crcasm_equiv_1224.py [--cu path] [--quick]
退出码：0=全等 / 2=抽取失败 / 3=发现不等 / 4=编译器缺失 / 5=可达域内出现未证角落
       6=被测体与参考实现同文 ⇒ 这份树根本没做 C9 改动，这一跑不构成对候选的证明
          （本工具的候选体在分支 opt/cmcc-l20-c9crcasm / opt/cmcc-l20-c69 上；
           在 tip 上跑必然撞上 6，别把它当成"候选 9 已证"。）
"""
import argparse
import os
import re
import subprocess
import sys
import tempfile

ap = argparse.ArgumentParser()
ap.add_argument("--cu", default=None, help="crc.cu 路径（缺省 = 仓库里的 cuPHY/src/cuphy/crc/crc.cu）")
ap.add_argument("--quick", action="store_true", help="只跑 CB_data_byte_size<=200（冒烟）")
ap.add_argument("--keep", action="store_true", help="保留生成的 .cpp 便于看汇编")
a = ap.parse_args()

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
CU = a.cu or os.path.join(REPO, "cuPHY/src/cuphy/crc/crc.cu")


def extract_fn(src, name):
    """按函数名抽整体定义（含签名），大括号配对；失败返回 None。"""
    m = re.search(r"\b(?:static\s+)?__device__[^;\n]*\b" + re.escape(name) + r"\s*\(", src)
    if not m:
        return None
    i = src.index("{", m.end())
    depth = 0
    for j in range(i, len(src)):
        if src[j] == "{":
            depth += 1
        elif src[j] == "}":
            depth -= 1
            if depth == 0:
                return src[m.start():j + 1]
    return None


def extract_new_block(src):
    """抽 OPT1224-C9 的新序列：从 crcSubBytes 定义到 leftover_padding 之前（后者未被本候选改动）。

    锚点抽不到时返回 None（不抛）：没做 C9 改动的树上 `const uint32_t crcZeroBytes =` 根本不存在，
    原来这里直接 src.index() 会抛 ValueError，把"这份树不是候选体"砸成一屏 traceback。
    """
    try:
        a = src.index("const uint32_t crcZeroBytes =")
        b = src.index("int leftover_padding", a)
    except ValueError:
        return None
    return src[a:b]


# 参考实现（= 候选 9 删掉的那条逐字节循环）的特征行。定义一次，两处用。
REF_VERBATIM = "for(int i = threadIdx.x; i < (int)CB_data_byte_size; i += blockDim.x)"


src = open(CU, encoding="utf-8").read()
hpp = os.path.join(os.path.dirname(CU), "crc.hpp")
MAXW = None
hpp_src = open(hpp, encoding="utf-8").read() if os.path.isfile(hpp) else ""
m = re.search(r"MAX_WORDS_PER_CODE_BLOCK\s*=\s*([^;]+);", hpp_src)
if m:
    expr = m.group(1).replace("sizeof(uint32_t)", "4").strip()
    for _ in range(4):                                    # 逐个解开同文件里的常量名
        names = re.findall(r"[A-Za-z_]\w*", expr)
        if not names:
            break
        hit = False
        for nm in names:
            mm = re.search(r"\b" + nm + r"\s*=\s*([^;]+);", hpp_src)
            if mm and mm.group(1).strip() != expr:
                expr = expr.replace(nm, "(" + mm.group(1).replace("sizeof(uint32_t)", "4").strip() + ")")
                hit = True
        if not hit:
            break
    if re.fullmatch(r"[0-9+*/()\s]+", expr):
        MAXW = str(int(eval(expr.replace("/", "//"))))          # 只可能是纯整数表达式：1056 / 4
if not (MAXW and MAXW.isdigit()):
    sys.exit("读不到 MAX_WORDS_PER_CODE_BLOCK（%s）" % hpp)
f_copy = extract_fn(src, "crcCopyStagedBytes")
f_zero = extract_fn(src, "crcZeroStagedBytes")
new_block = extract_new_block(src)
# 防假绿：没做 C9 改动的树（含 tip）上，"被测体"与下面的 REF_LOOP 是同一份代码，穷举必然全等。
# 那种 PASS 只说明被测体没换过，不说明候选被证明 ⇒ 当场拦，单独退出码 6。
if new_block is None or REF_VERBATIM in new_block:
    sys.stderr.write(
        "被测体就是参考实现本身 ⇒ 这份树没做 OPT1224-C9 的改动，这一跑不构成对候选 9 的证明。\n"
        "        候选体在分支 opt/cmcc-l20-c9crcasm（叠加臂 opt/cmcc-l20-c69）上；"
        "要重跑这项位级证明，先 checkout 那一支再跑本工具。\n")
    sys.exit(6)
if not (f_copy and f_zero):
    sys.exit("抽取失败: copy=%s zero=%s new=%s" % (bool(f_copy), bool(f_zero), bool(new_block)))

# 防假绿：在没做 C9 改动的树上跑，被测体和下面的参考实现是同一份代码，穷举必然"全等"。
# 那种 PASS 只说明"被测体没换"，不说明候选被证明 ⇒ 当场拦，单独给退出码 6。
REF_VERBATIM = "for(int i = threadIdx.x; i < (int)CB_data_byte_size; i += blockDim.x)"
if REF_VERBATIM in new_block:
    sys.exit(6)

REF_LOOP = r"""
    // ==== 参考实现：git 里被 OPT1224-C9 删掉的那段循环，原文照抄（一字未改） ====
    for(int i = threadIdx.x; i < (int)CB_data_byte_size; i += blockDim.x)
    {
        uint8_t byte;

        if((CB_id == (tbPrmsArray[TB_id].num_CBs - 1)) && tbPrmsArray[TB_id].num_CBs > 1 && i >= (int)CB_data_byte_size - (int)per_CB_CRC_byte_size) // last CB, read TB CRC
        {
            byte = tbCRCBytes[TB_id * sizeof(uint32_t) + (i - ((int)CB_data_byte_size - (int)per_CB_CRC_byte_size))];
        }
        else
            byte = shmem_CB_input_bytes[i];
        dataBytes[i + cbShiftBytes] = byte;
        if(i < (int)extra_padding)
            CB_output_bytes[CB_data_byte_size + per_CB_CRC_byte_size + i] = 0x0;
        if(i < (int)per_CB_CRC_byte_size)
            dataBytes[i + cbShiftBytes + CB_data_byte_size] = 0x0;
    }
"""

if REF_VERBATIM not in REF_LOOP:      # 有人改了 REF_LOOP 却没同步特征行 ⇒ 上面的守卫会失效
    sys.exit(9)                       # 工具自身失配，与"没过门"分开计数

CPP = r"""
// 自动生成，勿手改：由 opt/tools/crcasm_equiv_1224.py 从 crc.cu 现场抽取后拼装。
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cstdlib>

#define __device__
#define __forceinline__
#define __restrict__

struct Dim3 { uint32_t x, y, z; };
static Dim3 g_thr, g_blk;
#define threadIdx  g_thr
#define blockDim   g_blk
#define tid        ((int)g_thr.x)
namespace crc { constexpr uint32_t MAX_WORDS_PER_CODE_BLOCK = @@MAXWORDS@@u; }

// 只声明到被测片段用到的字段：num_CBs 决定区域 (A') 与 per_CB_CRC 的取法
struct PdschPerTbParams { uint32_t num_CBs; };
static PdschPerTbParams g_tbPrms[64];
#define tbPrmsArray g_tbPrms

static __device__ uint32_t __funnelshift_r(uint32_t lo, uint32_t hi, uint32_t shift)
{
    if((shift & 31u) == 0u) return lo;
    unsigned long long w = ((unsigned long long)hi << 32) | lo;
    return (uint32_t)(w >> (shift & 31u));
}

// ---- 从 crc.cu 抽来的被测函数 ----
@@FN_COPY@@

@@FN_ZERO@@

// ---- 环境全局（模拟 kernel 里同名的量）----
static uint8_t*         dataBytes;             // = (uint8_t*)shmemBuf
static uint32_t*        shmemBuf;              // 站点缓冲（字基址）
static const uint8_t*   shmem_CB_input_bytes;  // = 站点基址 + off
static uint8_t*         CB_output_bytes;
static const uint8_t*   tbCRCBytes;
static uint32_t         CB_data_byte_size, per_CB_CRC_byte_size, cbShiftBytes, extra_padding;
static uint32_t         CB_id, TB_id, MAX_WORDS;

// 循环后那段 leftover_padding 填充：候选 9 没动它，两版都跑一遍，图像才可比
static void leftover_tail(void)
{
    int leftover_padding = (int)extra_padding - (int)CB_data_byte_size;
    if((leftover_padding > 0) && ((int)threadIdx.x < leftover_padding)) {
        CB_output_bytes[2*CB_data_byte_size + per_CB_CRC_byte_size + threadIdx.x] = 0x0;
    }
}

static void run_new(void)
{
@@NEW_BLOCK@@
}

static void run_ref(void)
{
@@REF_LOOP@@
}

#define IMGSH  4096u
#define IMGGLO 8192u

static int g_skipped = 0, g_cases = 0, g_bad = 0;
// 12-24 追加：**可达域**单独计数。理由写在 main() 上方注释里 ——
// per_CB_CRC_byte_size=(num_CBs==1)?0:3，而 PDSCH 的 TB 上限 K=8448 使 num_CBs 恒为 1
// （分段只在 TB > 最大 CB 时发生）⇒ 真实可达的只有 perCRC==0 那一半。
// 老代码的"站点区自竞态"要 perCRC>0 或 cbShift+L>1056 才可能出现，而
//   L + cbShiftBytes = ceil((K-F)/8) + ((32-(K-F)%32)%32)/8 = ceil((K-F)/32)*4 <= 1056
// 恒成立 ⇒ 可达域里 dstHi<=1056=站点基址，**永远碰不到**源区。
// 于是"skipped>0"不再等于"有未证角落"。但那半句只在 **L 与 cbShift 耦合**时才成立，而自由扫描
// 故意把两者解耦（拿不可能的组合压边界）⇒ "perCRC==0 也跳过了"在自由扫描里是**预期内**的
// （L=1100、cbShift=3 这种 x 取不出来的组合）。真正的硬断言在下面那段**耦合扫描**：
// x = K-F 从 1 取到 8448，L 与 cbShift 按源码头上的公式**算出来**，那才是可达域；
// 可达域内必须 0 跳过、0 反例，否则退出码 5。
static int g_reach = 0, g_reach_skipped = 0;
static int g_coupled = 0, g_c_cases = 0, g_c_bad = 0, g_c_skip = 0;

static void one(uint32_t L, uint32_t cbShift, uint32_t off, uint32_t perCRC,
                uint32_t pad, uint32_t gloAlign, uint32_t nlane)
{
    // 站点区与目的区重叠 = 老代码自身的无栅栏竞态：跳过并计数（见文件头口径 3）
    const uint32_t srcLo = 4u * MAX_WORDS + off;
    const uint32_t srcHi = srcLo + L;                     // 读 [srcLo, srcHi)
    const uint32_t dstLo = cbShift;
    const uint32_t dstHi = cbShift + L + perCRC;          // 写 [dstLo, dstHi)
    if(perCRC == 0u) g_reach++;
    if(dstHi > 4u * MAX_WORDS) { g_skipped++; g_c_skip += g_coupled; if(perCRC == 0u) g_reach_skipped++; return; }
    if(dstHi > srcLo && dstLo < srcHi) { g_skipped++; g_c_skip += g_coupled; if(perCRC == 0u) g_reach_skipped++; return; }
    if(srcHi + 8u > IMGSH) return;

    uint8_t* shA = (uint8_t*)malloc(IMGSH);
    uint8_t* shB = (uint8_t*)malloc(IMGSH);
    uint8_t* glA = (uint8_t*)malloc(IMGGLO);
    uint8_t* glB = (uint8_t*)malloc(IMGGLO);
    uint8_t  crc[4] = {0x11, 0x22, 0x33, 0x44};
    for(uint32_t i = 0; i < IMGSH; i++) { shA[i] = 0xA5u; shB[i] = 0xA5u; }
    for(uint32_t i = 0; i < IMGGLO; i++) { glA[i] = 0xA5u; glB[i] = 0xA5u; }
    for(uint32_t i = 0; i < L; i++) shA[srcLo + i] = shB[srcLo + i] = (uint8_t)(0x37u * i + 0x5Au);

    uint8_t* glsA = glA + gloAlign;
    uint8_t* glsB = glB + gloAlign;

    CB_data_byte_size = L; per_CB_CRC_byte_size = perCRC; cbShiftBytes = cbShift;
    extra_padding = pad; CB_id = (perCRC && (L % 7u == 0u)) ? 3u : 1u; TB_id = 2u;
    const uint32_t num_CBs = (perCRC != 0u) ? 4u : 1u;
    for(unsigned q = 0; q < 64u; q++) g_tbPrms[q].num_CBs = num_CBs;
    if(perCRC) CB_id = (CB_id % num_CBs);             // 覆盖"最后一块 CB"与"中间 CB"两条分支
    if(CB_id == num_CBs - 1u) CB_id = num_CBs - 1u;
    g_blk.x = nlane;

    // --- 参考版 ---
    shmemBuf = (uint32_t*)shA; dataBytes = shA; CB_output_bytes = glsA; tbCRCBytes = crc;
    shmem_CB_input_bytes = shA + srcLo;
    for(g_thr.x = 0; g_thr.x < nlane; g_thr.x++) { run_ref(); leftover_tail(); }
    // --- 候选 9 ---
    shmemBuf = (uint32_t*)shB; dataBytes = shB; CB_output_bytes = glsB; tbCRCBytes = crc;
    shmem_CB_input_bytes = shB + srcLo;
    for(g_thr.x = 0; g_thr.x < nlane; g_thr.x++) { run_new(); leftover_tail(); }

    g_cases++; g_c_cases += g_coupled;
    if(memcmp(shA, shB, IMGSH) || memcmp(glA, glB, IMGGLO)) {
        if(g_bad < 8) {
            printf("MISMATCH L=%u cbShift=%u off=%u perCRC=%u pad=%u gloAlign=%u nlane=%u CB_id=%u\n",
                   L, cbShift, off, perCRC, pad, gloAlign, nlane, CB_id);
            for(uint32_t i = 0; i < IMGSH; i++) if(shA[i] != shB[i])
                { printf("   shared[%u]: ref=%02x new=%02x\n", i, shA[i], shB[i]); break; }
            for(uint32_t i = 0; i < IMGGLO; i++) if(glA[i] != glB[i])
                { printf("   global[%u]: ref=%02x new=%02x\n", i, glA[i], glB[i]); break; }
        }
        g_bad++; g_c_bad += g_coupled;
    }
    free(shA); free(shB); free(glA); free(glB);
}

int main(void)
{
    MAX_WORDS = 264u;
    static const uint32_t pads[] = {0u, 1u, 2u, 3u, 4u, 7u, 8u, 128u, 129u, 1050u};
    const uint32_t hi = getenv("CRCASM_HI") ? (uint32_t)atoi(getenv("CRCASM_HI")) : 1100u;
    for(uint32_t L = 1; L <= hi; L++)
      for(uint32_t cbShift = 0; cbShift < 4u; cbShift++)
        for(uint32_t off = 0; off < 4u; off++)
          for(uint32_t pi = 0; pi < 2u; pi++) {
            uint32_t perCRC = pi ? 3u : 0u;
            for(unsigned pk = 0; pk < sizeof(pads)/sizeof(pads[0]); pk++)
              for(uint32_t gloAlign = 0; gloAlign < 4u; gloAlign++) {
                uint32_t pad = pads[pk];
                if(pad > 1056u - (L % 4u ? 0u : 0u) && pad > 1056u) pad = 1056u;
                one(L, cbShift, off, perCRC, pad, gloAlign, 128u);
                if(L <= 140u) one(L, cbShift, off, perCRC, pad, gloAlign, 96u);
              }
          }
    printf("free-sweep : cases=%d  mismatch=%d  skipped(racy-alias)=%d\n", g_cases, g_bad, g_skipped);
    printf("             perCRC==0 那一半 cases=%d skipped=%d（自由扫描里 L 与 cbShift 解耦，"
           "跳过的全是取不出来的组合，仅列作信息）\n", g_reach, g_reach_skipped);

    // ---- 耦合扫描 = **可达域** ----
    // x = K - F（有效比特数）。PDSCH 的 TB 上限 8448 ⇒ num_CBs 恒为 1 ⇒ per_CRC = 0
    //（crc.cu:872 是三元式；分段只在 TB > 最大 CB 时才发生）。
    //   L       = ceil(x/8)                    （crc.cu:876，per_CRC=0）
    //   cbShift = ((32 - x%32) % 32) >> 3      （crc.cu:897-898：cbShiftBits >> 3）
    // 于是恒有 L + cbShift = ceil(x/32)*4 <= 264*4 = 1056 = 站点基址
    //   ⇒ 可达域内 dstHi 永远够不到源区：老代码那条自竞态在 PDSCH 上**根本不可达**，
    //     本候选就没有"未证角落"。这句话现在由程序钉着，不由人嘴说。
    g_coupled = 1;
    for(uint32_t x = 1u; x <= 8448u; x++) {
        uint32_t L       = (x + 7u) >> 3;
        uint32_t cbShift = ((32u - (x % 32u)) % 32u) >> 3;
        for(uint32_t off = 0; off < 4u; off++)                 // off 取超集（可达值其实只有 0）
          for(unsigned pk = 0; pk < sizeof(pads)/sizeof(pads[0]); pk++)
            for(uint32_t gloAlign = 0; gloAlign < 4u; gloAlign++)
                one(L, cbShift, off, 0u, pads[pk], gloAlign, 128u);  // blockDim=128=crc::GLOBAL_BLOCK_SIZE
    }
    printf("coupled    : x=1..8448(K-F) 真实 L/cbShift 配对, perCRC==0, blockDim=128 \n"
           "             cases=%d  mismatch=%d  skipped=%d   <-- 可达域：两项必须都是 0\n",
           g_c_cases, g_c_bad, g_c_skip);
    if(g_c_skip) { printf("FAIL: 可达域内出现未证角落\n"); return g_c_bad ? 3 : 5; }
    return g_bad ? 3 : 0;
}
"""

cpp = (CPP.replace("@@FN_COPY@@", f_copy)
          .replace("@@FN_ZERO@@", f_zero)
          .replace("@@NEW_BLOCK@@", new_block)
          .replace("@@REF_LOOP@@", REF_LOOP).replace("@@MAXWORDS@@", MAXW))

out_dir = tempfile.mkdtemp(prefix="crcasm_")
srcp = os.path.join(out_dir, "crcasm_equiv.cpp")
binp = os.path.join(out_dir, "crcasm_equiv")
open(srcp, "w", encoding="utf-8").write(cpp)
env = dict(os.environ)
if a.quick:
    env["CRCASM_HI"] = "200"
for cxx in ("g++", "c++"):
    r = subprocess.run([cxx, "-O2", "-std=c++14", "-o", binp, srcp], capture_output=True, text=True)
    if r.returncode == 0:
        break
    if "not found" not in r.stderr:
        sys.stderr.write(r.stderr[-4000:] + "\n")
        sys.exit(4)
else:
    sys.exit("找不到 g++/c++")
print("抽取: crcCopyStagedBytes=%d 行, crcZeroStagedBytes=%d 行, 新序列=%d 行  (源 %s)"
      % (f_copy.count("\n"), f_zero.count("\n"), new_block.count("\n"), CU))
run = subprocess.run([binp], env=env, capture_output=True, text=True)
sys.stdout.write(run.stdout)
if run.returncode:
    sys.stderr.write(run.stderr[-2000:] + "\n")
if not a.keep:
    subprocess.run(["python3", "-c", "import os,sys; [os.remove(p) for p in sys.argv[1:] if os.path.isfile(p)]",
                    srcp, binp], check=False)
else:
    print("保留:", srcp)
sys.exit(run.returncode)
