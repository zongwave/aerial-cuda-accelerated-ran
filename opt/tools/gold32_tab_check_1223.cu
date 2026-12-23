// gold32_tab_check_1223.cu —— **真表头对拍**：直接 #include 上游 descrambling.cuh，
// 在 GPU 上逐位比对 `descrambling::gold32(seed2, n)`（上游原式，含 31 步串行 mulModPoly31LUT）
// 与 `descrambling::gold32_tab(n, tab)`（候选：以块内常量算子 a 为键的 8x16 nibble 表）。
//
// 为什么还要多这一份（opt/tools/goldmul_tab_1223.cu 已经证明模乘本身逐位一致）：
//   那份 harness 的参考实现是**手抄**的 31 步循环 —— 抄对了才算数，而"抄对了"这件事
//   本身没有证据。这一份不抄任何东西：参考与候选**同源同表头**，同一个编译单元，
//   比的是被新增的代码与被它替换掉的那段代码。顺带把模乘之外的三步
//   （polyBMulHigh31 / galois31MaskLFSRWord / fibonacciLFSR2_1bit）和两张 LUT 的取数一起兜住。
// 判定只有一条：**反例数 = 0**。本程序不报性能数字（性能看 dlrm_probe_1223.sh）。
//
// 编译（本机 aarch64 + CUDA 12.8，与板上 cuphy 同一条链；include 复用 dlrm_probe 的那份 .rsp）：
//   TREE=/home/ft/wzong/workspace/upstream/aerial-cuda-accelerated-ran
//   REPRO=/home/ft/wzong/workspace/repro-clone1223-2132
//   LAB=/tmp/dlrm_probe_lab; mkdir -p $LAB
//   sed "s#$REPRO/cuPHY#$TREE/cuPHY#g" \
//     $REPRO/build-repro/cuPHY/src/cuphy/CMakeFiles/cuphy_ldpc.dir/includes_CUDA.rsp > $LAB/inc.rsp
//   /usr/local/cuda-12.8/bin/nvcc -O3 -std=c++17 --expt-relaxed-constexpr -arch=sm_89 \
//     --options-file $LAB/inc.rsp -I$TREE/cuPHY/src -o /tmp/gold32_tab_check gold32_tab_check_1223.cu
// 跑：/tmp/gold32_tab_check <mode>
//   0 = 对齐域（n=32w，扫满整张 GOLD_2_32_P_LUT）× 2^16 个随机 32bit 种子
//   1 = 同上的字域 + 8 个**非 32 对齐**偏移（上游 CB_Er 可以不是 32 的倍数）× 2^12 个种子
//   2 = NR 真实 cinit 域（10bit，0..1023）× 对齐域 + 32 个偏移（全枚举）
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cuda_runtime.h>
// ⚠⚠ 12-23 交付支已 revert 掉候选 1（`gold32_tab` / `gold_nibble_*` 不在交付支上）⇒
//   **在本支（opt/cmcc-l20）上这份 harness 编不过是预期的**：没有候选实现可对拍，
//   不要为了让它编过去去改这份文件或往头文件里塞实现。
//   要跑位级对拍就去候选支：`git checkout opt/cmcc-l20-cand1` 并在编译行加 `-DCUPHY_HAVE_GOLD32_TAB`。
//   位级结论（3.55e10 次比对、反例 0、负控制会炸）已记在 `opt/OPTIMIZATIONS.md` §5.5.13。
//   顺带保留一条与候选无关的上游事实：CPU 侧 `GOLD_2_32_P_LUT_CPU.h` 是 **110880** 项，
//   设备侧 `LUTS/GOLD_2_32_P_LUT.h` 是 **120384** 项，两份**不一致** ⇒ 任何"扫满整张 LUT"的说法
//   都以**设备侧**为准（本 harness 就是按设备侧写的）。
#ifndef CUPHY_HAVE_GOLD32_TAB
#error "gold32_tab 只在分支 opt/cmcc-l20-cand1 上（候选 1 已从交付支 revert）。切到候选支并加 -DCUPHY_HAVE_GOLD32_TAB 再编本 harness。"
#endif
#include "descrambling/descrambling.cuh"     // 上游原式 gold32 + 本次新增的 gold_nibble_build/gold32_tab

using descrambling::gold32;
using descrambling::gold32_tab;
using descrambling::gold_nibble_tab;
using descrambling::gold_nibble_build;

__device__ unsigned long long g_bad = 0;
__device__ unsigned long long g_cmp = 0;   // **正控制**：反例=0 也可能是"根本没比"⇒ 必须同时报比过多少次

// 每块一个 seed2（= 上游 TB_params->cinit 在该块内的取值），块内 288 线程按字号 stride 扫描。
// MODE: 0=随机种子/对齐  1=随机种子/带偏移  2=10bit cinit/全偏移
template<int MODE>
__global__ void diff_kernel(unsigned long long nblocks, uint32_t noff)
{
    __shared__ gold_nibble_tab tab;
    __shared__ uint32_t        sD[32];
    const unsigned long long span = (unsigned long long)gridDim.x * gridDim.y * gridDim.z;
    const unsigned int       nw   = GOLD_2_32_P_LUT_SIZE;
    for(unsigned long long blk = (unsigned long long)blockIdx.x
                              + (unsigned long long)blockIdx.y * gridDim.x
                              + (unsigned long long)blockIdx.z * gridDim.x * gridDim.y;
        blk < nblocks; blk += span) {
        uint32_t seed2;
        if(MODE == 2) {
            seed2 = (uint32_t)(blk & 0x3FFu);                    // 真实 cinit：10 bit
        } else {
            seed2 = (uint32_t)(blk * 2654435761u) ^ 0x9E3779B9u; // 打散成任意 32 bit（含 bit31=1 的种子）
            seed2 ^= seed2 >> 13; seed2 *= 0xC2B2AE3Du; seed2 ^= seed2 >> 16;
        }
        // NEG=1 = 负控制：拿**另一个种子**建的表去解本种子的序列 ⇒ 反例必须炸。
        // 没有这一条，"反例=0"和"核根本没起来/被 dead-strip"在输出上长得一模一样。
        gold_nibble_build(MODE == 3 ? (seed2 ^ 0x1u) : seed2, &tab, sD);   // 块一致控制流；内部两次 __syncthreads
        for(unsigned long long j = threadIdx.x; j < (unsigned long long)nw * noff; j += blockDim.x) {
            const uint32_t w   = (uint32_t)(j % nw);
            const uint32_t off = (MODE == 0 || MODE == 3) ? 0u : (uint32_t)(j / nw);
            const uint32_t n   = w * 32u + off;
            if(gold32(seed2, n) != gold32_tab(n, tab)) atomicAdd(&g_bad, 1ull);
            atomicAdd(&g_cmp, 1ull);
        }
        __syncthreads();
    }
}

static int run(int mode)
{
    unsigned long long nblocks = (mode == 2) ? 1024ull : (mode == 1 ? 4096ull : 65536ull);
    uint32_t           noff    = (mode == 0) ? 1u : (mode == 1 ? 8u : 32u);
    printf("mode=%d 种子=%llu 每种子比对=%u(全 LUT %u 字 x %u 偏移)\n",
           mode, nblocks, GOLD_2_32_P_LUT_SIZE * noff,
           GOLD_2_32_P_LUT_SIZE, noff);
    fflush(stdout);
    cudaDeviceSynchronize();
    unsigned long long hostBad = 0, hostCmp = 0;
    switch(mode) {
        case 0: diff_kernel<0><<<dim3(1024, 8, 8), 288>>>(nblocks, noff); break;
        case 1: diff_kernel<1><<<dim3(1024, 8, 8), 288>>>(nblocks, noff); break;
        case 3: diff_kernel<3><<<dim3(64, 8, 1), 288>>>(nblocks, noff); break;   // 只跑 512 个种子就够炸
        default: diff_kernel<2><<<dim3(128, 8, 1), 288>>>(nblocks, noff); break;
    }
    const char* err = cudaGetErrorString(cudaGetLastError());
    cudaMemcpyFromSymbol(&hostBad, g_bad, sizeof(hostBad));
    cudaMemcpyFromSymbol(&hostCmp, g_cmp, sizeof(hostCmp));
    printf("  实跑比对=%llu 反例=%llu ⇒ %s / cuda: %s\n", hostCmp, hostBad,
           (hostCmp == 0) ? "NO_COMPARISON_RAN(无效，别当通过)"
                          : (hostBad ? "BITEXACT_FAIL" : "BITEXACT_PASS"),
           err);
    // mode 3 是负控制：它的"通过条件"是**必须失败**，且必须真的比过
    if(mode == 3) return (hostCmp == 0 || hostBad == 0) ? 1 : 0;
    return (hostCmp == 0 || hostBad != 0);
}

int main(int argc, char** argv)
{
    int bad = 0;
    if(argc > 1) bad |= run(atoi(argv[1]));
    else { for(int m = 0; m <= 2; m++) bad |= run(m); printf("负控制（表用错种子，必须报反例）：\n"); bad |= run(3); }
    printf("%s\n", bad ? "GOLD32_TAB_BITEXACT_FAIL" : "GOLD32_TAB_BITEXACT_PASS");
    return bad;
}
