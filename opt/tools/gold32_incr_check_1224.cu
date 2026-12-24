// gold32_incr_check_1224.cu —— **候选 4（把 26-3 的增量式 PDSCH 扰码回搬到交付支）的位级对拍**
//
// 为什么要这份（§5.5.14 预登记的三门之 (a)）：
//   上游 26-3 自己在 descrambling.cuh 里加了 gold32_seed2_state / gold32_init_word_states /
//   gold32_advance_word，并在注释里写"Verified bit-identical over 163,840 words across 4096
//   random (cinit, base_word) cases"。那条断言是**上游的**（git blame = 8881528 Release 26-3），
//   不是我们的实测。而"上游写的"≠"与交付支逐位相同"⇒ 必须自己跑一遍才算数。
//
// 与 gold32_tab_check_1223.cu 同一套纪律：**零抄写**。
//   本文件直接 #include 真实的 dl_rate_matching.cu，比的是**同一 TU 里那两枚真函数**
//   compute_pdsch_scrambling_seq（交付支快路径现在用的）与
//   compute_pdsch_scrambling_seq_incremental（候选要换成的）。
//   ⇒ 参考侧和候选侧都不是我手抄的，抄错/改错的可能性从源头消掉。
//   （唯一"抄"的地方是 K3：那只比头文件里的三枚原语，用途是**扫满整张 GOLD_*_LUT**，
//     它兜的是"LUT 项 bit31 是否被 &0x7FFFFFFF 削掉"这一件事，不承担分块/覆盖逻辑的举证。）
//
// 除了"值相等"，本 harness 还兜两件交付支会真炸的事：
//   1) **覆盖率**：调用前把整段填哨兵，候选若因 threadIdx.x<32 的写法在尾部留未初始化字 ⇒ g_cand_uninit>0；
//      （§5.5.14 三门之 (c)：交付支 NUM_FUSED_DL_RM_FAST_THREADS=128，static_assert 只保证 ≥32，
//        真正要证的是**每个 er 取值下 32 个分块都盖满 [0, er]**。）
//   2) **越界写**：候选区后面挂 64 字哨兵，若候选写到 [er+1, er+1+64) ⇒ g_cand_ovf>0。
//      真实共享内存布局是 [interleaver out][scrambling][...]，多写一个字就会踩邻居。
//
// 判定（只有一条）：**bad=0 且 uninit=0 且 ovf=0 且 cmp>0**；负控制必须**炸**（bad>0），
// 否则"全 0 反例"和"核根本没起来"在输出上长得一样。
//
// 编译（.30，与板上 cuphy 同一条链：aarch64 + CUDA 12.8 + sm_89）：
//   B=/home/ft/wzong/workspace/upstream/acar-rebase-26r3
//   LAB=/home/ft/wzong/workspace/offline_1224; mkdir -p $LAB
//   cp $B/build-repro/cuPHY/src/cuphy/CMakeFiles/cuphy_ldpc.dir/includes_CUDA.rsp $LAB/inc.rsp
//   /usr/local/cuda-12.8/bin/nvcc -O3 -std=c++17 --expt-relaxed-constexpr -arch=sm_89 \
//     -DCUPHY_HAVE_GOLD32_INCR --options-file $LAB/inc.rsp -o $LAB/gold32_incr_check \
//     $B/opt/tools/gold32_incr_check_1224.cu
// 跑：CUDA_VISIBLE_DEVICES=<空闲卡> $LAB/gold32_incr_check
//   退出码 0 = 三门全过；非 0 = 有反例/未初始化/越界/正控制为 0/负控制没炸。
//
// **哪支编得过**：只有带增量式原语的树（26-3 迁移支 / 将来的候选 4 支）。交付支 25-3 没有
//   gold32_seed2_state 这些符号 ⇒ 在这支编不过是**预期**（同 gold32_tab_check 的 #error 硬闸），
//   不要为了编过去往头文件塞第二份实现。
//
// 12-24 实测（.30 / sm_89 / CUDA 12.8）：三种块几何 288/96/128 各 ≈2.71 亿字**反例 0**，
//   负控制全炸 ⇒ §5.5.18 三门之 (a) 位级**过**、(c) 未初始化=0。
//   过程中抓到**上游** GOLD_1_SEQ_LUT 末尾 50 项是零填充 ⇒ 位级域必须 cut 在 w<120334（见下 GOLD_1_VALID_WORDS）。
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cuda_runtime.h>

#ifndef CUPHY_HAVE_GOLD32_INCR
#error "增量式扰码（gold32_seed2_state / gold32_init_word_states / gold32_advance_word 与 compute_pdsch_scrambling_seq_incremental）只存在于上游 26-3 起的树里。在交付支（opt/cmcc-l20，基线尚无该实现）上编不过是**预期**，别为了让它编过去往头文件塞第二份实现。"
#endif

// 真实现，同一个编译单元：参考侧与候选侧都从这里来
#include "dl_rate_matching.cu"
#include "descrambling/descrambling.cuh"


// 上游表生成器（cuPHY/src/cuphy/crc/gen_crc_LUTs.cpp:genGoldSeqLUT 一带）写了
//     for(i=0..MAX_INPUT_TB_SIZE_IN_WORDS) { w=fibonacciLFSR1(state,32); if(i*32 >= NC) seq.push_back(w); }
// 再按 MAX_INPUT_TB_SIZE_IN_WORDS 声明数组长度 ⇒ 前 NC/32=50 项被跳过，**末尾 50 项没人初始化**，
// C++ 聚合初始化把它们填成 0。于是 gold32() 在 w ≥ 120334 读到 output1=0（LFSR1 分量消失），
// 而增量式在那里给出**真** Gold 字 ⇒ 两者只在最后 50 个字上不同。这是上游表的缺陷，不是回搬引入的。
// 所以位级域 = w < GOLD_1_VALID_WORDS；末尾那 50 个字单独由 K4 取证（必须是 0，否则本段说明作废）。
#define GOLD_1_VALID_WORDS (GOLD_1_SEQ_LUT_SIZE - (descrambling::NC / 32u))
#define MAXW   2048                 // er_elems ≤ MAXW-1（真实 ~271，扫到 2047 足够富余）
#define CANARY 64                   // 候选区后面的越界哨兵字数
#define SENT   0xA5A5F00Du

__device__ unsigned long long g_cmp = 0;          // 正控制：真的比过
__device__ unsigned long long g_bad = 0;          // 唯一硬判据：反例
__device__ unsigned long long g_cand_uninit = 0;  // 候选尾部未初始化
__device__ unsigned long long g_ref_uninit = 0;   // 参考未初始化（说明 harness 自己错了）
__device__ unsigned long long g_cand_ovf = 0;     // 候选越界写
__device__ unsigned long long g_ref_ovf = 0;
__device__ unsigned long long g_skipped = 0;
// 反例取证：前 24 条留 (seed, start, i, base, ref, cand)，用来判断"到底哪一段分歧"
#define NDBG 24
__device__ unsigned long long g_dbg[NDBG][6];
__device__ unsigned long long g_dbg_slot = 0;   // **独立**槽位计数器
__device__ void dbg_record(uint32_t seed, uint32_t start, uint32_t i, uint32_t base,
                           uint32_t r, uint32_t c) {
    // 坑（本轮踩过）：早先用 atomicAdd(&g_bad, 0) 当槽位，同一瞬间几十条线程拿到同一个槽，
    // 六个字段被不同线程各写各的 ⇒ 打出来的行自相矛盾（ref==cand 也标成反例、base!=start>>5），
    // 看起来像"候选在 LUT 之外分歧"，其实是取证数组被写坏。取证代码自己也要是原子的。
    const unsigned long long slot = atomicAdd(&g_dbg_slot, 1ull);
    if(slot < NDBG) {
        g_dbg[slot][0] = seed; g_dbg[slot][1] = start; g_dbg[slot][2] = i;
        g_dbg[slot][3] = base; g_dbg[slot][4] = r;      g_dbg[slot][5] = c;
    }
}   // 落在 LUT 之外的字：两侧都是**越界读**，比对无意义

// blockDim.x **必须** = 快路径的真实块线程数：参考实现按 blockDim.x stride，
// 用错了块大小 = 比了一个生产里不存在的配置。
template<int NEG>
__global__ void sweep_kernel(const uint32_t* __restrict__ seeds, uint32_t nseeds,
                             const uint32_t* __restrict__ starts, uint32_t nstarts,
                             const int* __restrict__ ers, int ners)
{
    __shared__ uint32_t ref[MAXW + CANARY];
    __shared__ uint32_t cand[MAXW + CANARY];

    const unsigned long long ncases = (unsigned long long)nseeds * nstarts;
    const unsigned long long span   = (unsigned long long)gridDim.x * gridDim.y * gridDim.z;
    for(unsigned long long c = (unsigned long long)blockIdx.x
                             + (unsigned long long)blockIdx.y * gridDim.x
                             + (unsigned long long)blockIdx.z * gridDim.x * gridDim.y;
        c < ncases; c += span) {
        const uint32_t seed0 = seeds[c % nseeds];
        const uint32_t start = starts[c / nseeds];
        // 每个 case 转着取 8 枚 er，保证整张 er 列表在多轮里都被盖到
        for(int k = 0; k < 8; k++) {
            const int er = ers[(c + k) % ners];
            for(int i = threadIdx.x; i < MAXW + CANARY; i += blockDim.x) { ref[i] = SENT; cand[i] = SENT; }
            __syncthreads();
            const uint32_t seed_dbg = seed0;
            compute_pdsch_scrambling_seq(seed0, start, er, ref);
            compute_pdsch_scrambling_seq_incremental(NEG ? (seed0 ^ 0x1u) : seed0, start, er, cand);
            __syncthreads();
            const int numw = er + 1;
            const uint32_t base_word = start >> 5;
            for(int i = threadIdx.x; i < MAXW + CANARY; i += blockDim.x) {
                if(i < numw) {
                    const bool r0 = (ref[i] == SENT), c0 = (cand[i] == SENT);
                    if(r0) atomicAdd(&g_ref_uninit, 1ull);
                    if(c0) atomicAdd(&g_cand_uninit, 1ull);
                    if(!r0 && !c0) {
                        // 参考侧逐字读 LUT[n/32]，候选侧只在段头读一次；base+i 越出 120384 之后
                        // 两侧读到各自的越界垃圾 ⇒ 那是**域外**不是分歧：单独计数，不参与判定。
                        if((base_word + (uint32_t)i) < GOLD_1_VALID_WORDS) {
                            atomicAdd(&g_cmp, 1ull);
                            if(ref[i] != cand[i]) {
                                dbg_record(seed_dbg, start, (uint32_t)i, base_word, ref[i], cand[i]);
                                atomicAdd(&g_bad, 1ull);
                            }
                        } else {
                            atomicAdd(&g_skipped, 1ull);
                        }
                    }
                } else if(i < numw + CANARY) {
                    if(ref[i]  != SENT) atomicAdd(&g_ref_ovf, 1ull);
                    if(cand[i] != SENT) atomicAdd(&g_cand_ovf, 1ull);
                }
            }
            __syncthreads();
        }
    }
}

// er 穷举（1..MAXW-1）：专治"32 线程分块在 num_words 不是 32 的倍数时漏尾巴 / 写过头"。
// 每块领一个 er，块内 blockDim.x=128（与快路径一致）。
template<int NEG>
__global__ void er_exhaustive_kernel(uint32_t seed, uint32_t start)
{
    __shared__ uint32_t ref[MAXW + CANARY];
    __shared__ uint32_t cand[MAXW + CANARY];
    for(int er = blockIdx.x; er < MAXW; er += gridDim.x) {
        for(int i = threadIdx.x; i < MAXW + CANARY; i += blockDim.x) { ref[i] = SENT; cand[i] = SENT; }
        __syncthreads();
        const uint32_t seed_dbg = seed;
        compute_pdsch_scrambling_seq(seed, start, er, ref);
        compute_pdsch_scrambling_seq_incremental(NEG ? (seed ^ 0x1u) : seed, start, er, cand);
        __syncthreads();
        const int numw = er + 1;
        const uint32_t base_word = start >> 5;
        for(int i = threadIdx.x; i < MAXW + CANARY; i += blockDim.x) {
            if(i < numw) {
                const bool r0 = (ref[i] == SENT), c0 = (cand[i] == SENT);
                if(r0) atomicAdd(&g_ref_uninit, 1ull);
                if(c0) atomicAdd(&g_cand_uninit, 1ull);
                if(!r0 && !c0) {
                    // 参考侧逐字读 LUT[n/32]，候选侧只在段头读一次；base+i 越出 120384 之后
                    // 两侧读到各自的越界垃圾 ⇒ 那是**域外**不是分歧：单独计数，不参与判定。
                    if((base_word + (uint32_t)i) < GOLD_1_SEQ_LUT_SIZE) {
                        atomicAdd(&g_cmp, 1ull);
                        if(ref[i] != cand[i]) {
                            dbg_record(seed_dbg, start, (uint32_t)i, base_word, ref[i], cand[i]);
                            atomicAdd(&g_bad, 1ull);
                        }
                    } else {
                        atomicAdd(&g_skipped, 1ull);
                    }
                }
            } else if(i < numw + CANARY) {
                if(ref[i]  != SENT) atomicAdd(&g_ref_ovf, 1ull);
                if(cand[i] != SENT) atomicAdd(&g_cand_ovf, 1ull);
            }
        }
        __syncthreads();
    }
}

// 扫满整张设备侧 GOLD_*_LUT（120384 字）：gold32(seed, 32w) vs 头文件原语的单字推进。
// 兜的是 gold32 用**原样** LUT 项、增量式 init 用 **&0x7FFFFFFF** 这一点差别。
template<int NEG>
__global__ void lut_exhaustive_kernel(const uint32_t* __restrict__ seeds, uint32_t nseeds)
{
    const uint32_t nw = GOLD_1_SEQ_LUT_SIZE;
    for(unsigned long long s = blockIdx.x; s < nseeds; s += gridDim.x) {
        const uint32_t seed    = seeds[s];
        const uint32_t seed_st = descrambling::gold32_seed2_state(NEG ? (seed ^ 0x1u) : seed);
        for(uint32_t w = threadIdx.x; w < nw; w += blockDim.x) {
            uint32_t s1, s2;
            descrambling::gold32_init_word_states(seed_st, w, s1, s2);
            const uint32_t got = descrambling::gold32_advance_word(s1, s2);
            const uint32_t exp = descrambling::gold32(seed, w * 32u);
            atomicAdd(&g_cmp, 1ull);
            if(got != exp) atomicAdd(&g_bad, 1ull);
        }
    }
}

// K4：把 GOLD_1_SEQ_LUT 的表尾读出来——[VALID, SIZE) 必须全 0，且 VALID-1 必须非 0。
// 这条不是"候选 vs 参考"，是把上面那段域定义的证据钉在程序里：以后表再生成变了，这里先炸。
__global__ void lut_tail_kernel(uint32_t* out) {
    const uint32_t v = GOLD_1_VALID_WORDS, n = GOLD_1_SEQ_LUT_SIZE;
    for(uint32_t w = threadIdx.x; w < n; w += blockDim.x) out[w] = GOLD_1_SEQ_LUT[w];
}

static uint32_t lcg(uint32_t& st) { st = st * 1664525u + 1013904223u; return st; }

template<typename T>
static T* to_dev(const T* h, size_t n) {
    T* d = nullptr;
    if(cudaMalloc(&d, n * sizeof(T)) != cudaSuccess) { fprintf(stderr, "cudaMalloc 失败\n"); exit(3); }
    if(cudaMemcpy(d, h, n * sizeof(T), cudaMemcpyHostToDevice) != cudaSuccess) { fprintf(stderr, "cudaMemcpy 失败\n"); exit(3); }
    return d;
}

#define CHK(expr) do { cudaError_t e_ = (expr); if(e_ != cudaSuccess) { \
    fprintf(stderr, "CUDA 错误 %s @%d\n", cudaGetErrorString(e_), __LINE__); return 4; } } while(0)

// 计数器是设备端**累加**量：每一棒之前清零。不清零的后果实测过一次——
// 负控制灌进去的 7.5e7 反例留在里面，后面所有正控制都被读成"反例非 0"。
static void reset_counters() {
    const unsigned long long z = 0;
    cudaMemcpyToSymbol(g_cmp, &z, sizeof(z));
    cudaMemcpyToSymbol(g_bad, &z, sizeof(z));
    cudaMemcpyToSymbol(g_cand_uninit, &z, sizeof(z));
    cudaMemcpyToSymbol(g_cand_ovf, &z, sizeof(z));
    cudaMemcpyToSymbol(g_ref_uninit, &z, sizeof(z));
    cudaMemcpyToSymbol(g_ref_ovf, &z, sizeof(z));
    cudaMemcpyToSymbol(g_skipped, &z, sizeof(z));
    { unsigned long long z2[NDBG][6] = {}; cudaMemcpyToSymbol(g_dbg, z2, sizeof(z2));
      cudaMemcpyToSymbol(g_dbg_slot, &z, sizeof(z)); }
    cudaDeviceSynchronize();
}

static int report(const char* name, int expect_bad) {
    CHK(cudaDeviceSynchronize());
    unsigned long long h[5];
    void* names[6];
    cudaGetSymbolAddress(&names[0], g_cmp);
    cudaGetSymbolAddress(&names[1], g_bad);
    cudaGetSymbolAddress(&names[2], g_cand_uninit);
    cudaGetSymbolAddress(&names[3], g_cand_ovf);
    cudaGetSymbolAddress(&names[4], g_ref_uninit);
    cudaGetSymbolAddress(&names[5], g_skipped);
    if(cudaMemcpy(h, names[0], sizeof(unsigned long long), cudaMemcpyDeviceToHost) != cudaSuccess) return 4;
    unsigned long long cmp = h[0];
    cudaMemcpy(h, names[1], sizeof(unsigned long long), cudaMemcpyDeviceToHost); unsigned long long bad = h[0];
    cudaMemcpy(h, names[2], sizeof(unsigned long long), cudaMemcpyDeviceToHost); unsigned long long uninit = h[0];
    cudaMemcpy(h, names[3], sizeof(unsigned long long), cudaMemcpyDeviceToHost); unsigned long long ovf = h[0];
    unsigned long long refbad = 0;
    cudaMemcpy(h, names[4], sizeof(unsigned long long), cudaMemcpyDeviceToHost); refbad = h[0];
    unsigned long long skipped = 0;
    cudaMemcpy(h, names[5], sizeof(unsigned long long), cudaMemcpyDeviceToHost); skipped = h[0];

    printf("%-26s cmp=%-12llu bad=%-6llu cand_uninit=%-5llu cand_ovf=%-4llu ref_uninit=%llu LUT_out=%llu\n",
           name, cmp, bad, uninit, ovf, refbad, skipped);
    if(bad && !expect_bad) {
        unsigned long long dbg[NDBG][6];
        void* p = nullptr; cudaGetSymbolAddress(&p, g_dbg);
        cudaMemcpy(dbg, p, sizeof(dbg), cudaMemcpyDeviceToHost);
        printf("  ---- 反例取证（最多 %d 条）----\n", NDBG);
        for(int k = 0; k < NDBG; k++) {
            if(!dbg[k][0] && !dbg[k][1] && !dbg[k][2] && !dbg[k][3] && !dbg[k][4] && !dbg[k][5]) continue;
            printf("    seed=%08x start=%08x i=%-6llu base=%-8llu ref=%08x cand=%08x\n",
                   (uint32_t)dbg[k][0], (uint32_t)dbg[k][1], dbg[k][2], dbg[k][3],
                   (uint32_t)dbg[k][4], (uint32_t)dbg[k][5]);
        }
    }
    if(expect_bad) {
        if(bad == 0) { printf("  ⇒ 负控制**没炸**：harness 失去意义（核没起来 / 被 dead-strip / 比的是同一份代码）\n"); return 5; }
        printf("  ⇒ 负控制按预期炸（bad=%llu）\n", bad);
        return 0;
    }
    if(cmp == 0)          { printf("  ⇒ 正控制为 0：根本没比过\n"); return 5; }
    if(bad)               { printf("  ⇒ 反例非 0：候选与交付支**不逐位相同**\n"); return 1; }
    if(uninit)            { printf("  ⇒ 候选尾部留未初始化字：块几何不允许这样回搬\n"); return 1; }
    if(ovf)               { printf("  ⇒ 候选越界写：会踩共享内存邻居\n"); return 1; }
    if(refbad)            { printf("  ⇒ 参考侧未初始化 = harness 自身有 bug\n"); return 2; }
    printf("  ⇒ 过（值全等 / 盖满 / 不越界）\n");
    return 0;
}

int main() {
    int dev = 0; cudaGetDevice(&dev);
    cudaDeviceProp prop{}; cudaGetDeviceProperties(&prop, dev);
    printf("设备 %s sm_%d%d  LUT_SIZE=%u  位级域 w<%u（末尾 %u 项是零填充）\n",
           prop.name, prop.major, prop.minor, GOLD_1_SEQ_LUT_SIZE, GOLD_1_VALID_WORDS,
           GOLD_1_SEQ_LUT_SIZE - GOLD_1_VALID_WORDS);
    printf("可达域（本配置）：rounded_Er_elements≤287（由 ncu 实测 dynamic shmem=2.252KB/block 反推）、"
           "CB≤152 ⇒ w_reach ≤ 152*288+288 ≈ 4.4e4 ≪ %u，余量 ≥2.7x\n", GOLD_1_VALID_WORDS);

    // ---- 种子域：真实 cinit（10bit 全枚举）+ 任意 32bit（含 bit31=1）----
    const uint32_t NSEED = 512;
    uint32_t seeds[NSEED];
    for(uint32_t i = 0; i < 256; i++) seeds[i] = i * 4u;              // 0..1020 全覆盖
    uint32_t st = 0xC0FFEE11u;
    for(uint32_t i = 256; i < NSEED; i++) seeds[i] = lcg(st);         // 任意 32bit
    // ---- start 域：gold32_CB_start_output = CB_start_qam*256 ⇒ 快路径恒 32 对齐；
    //      但 generic 路径不必 ⇒ 余数 0..31 全扫 + 跨界字基址（含 LUT 尾部）----
    const uint32_t NSTART = 9 * 32;
    uint32_t starts[NSTART];
    // 含两枚"贴着 LUT 尾部"的基址：er 一大就越过 120384 ⇒ 两侧都越界。越界那部分计入
    // LUT_out（报数不判），域内部分照判。生产里 gold32_CB_start_output+Er 恒在预算内。
    const uint32_t bases[] = {0u, 1u, 2u, 271u, 272u, 1023u, 65535u,
                              GOLD_1_SEQ_LUT_SIZE - 2u, GOLD_1_SEQ_LUT_SIZE - MAXW - 1u};
    int ns = 0;
    for(int b = 0; b < 9; b++) for(uint32_t rem = 0; rem < 32 && ns < NSTART; rem++)
        starts[ns++] = bases[b] * 32u + rem;
    // ---- er 域：小值全枚举 + 2 的幂附近 + 32 的倍数前后 + 真实 ~271 附近 ----
    int ers[192]; int ne = 0;
    for(int e = 1; e <= 40 && ne < 192; e++) ers[ne++] = e;
    const int probes[] = {31,32,33,63,64,65,95,96,127,128,129,255,256,257,
                          269,270,271,272,273,287,288,289,511,512,513,1023,1024,1025,2046,2047};
    for(size_t i = 0; i < sizeof(probes)/sizeof(probes[0]) && ne < 192; i++) ers[ne++] = probes[i];

    uint32_t* dseeds  = to_dev(seeds, NSEED);
    uint32_t* dstarts = to_dev(starts, NSTART);
    int*      ders    = to_dev(ers, ne);

    // 块大小**必须**取被 include 的那份源码里的真常量：参考实现按 blockDim.x stride，
    // 写死数字 = 可能比了一个生产里不存在的几何（上游改常量时本文件会直接编不过，这是故意的）。
    // 本支（26-3）= 96，交付支 = 128 ⇒ 两种几何都跑，别把"我这边的块大小"当成对面的。
    // 288 = NUM_FUSED_DL_RM_GENERIC_THREADS：**这才是本配置真正在跑的几何**
    //（ncu 档案里实跑的是 fused_dl_rm_and_modulation<false>，grid=(152,K,1)，288 线程；
    //  快路径 _fast 在 precoding==0 时不走）。快路径几何只是顺手多覆盖一条 stride。
    const int BLOCKS[3] = {(int)NUM_FUSED_DL_RM_GENERIC_THREADS,
                           (int)NUM_FUSED_DL_RM_FAST_THREADS, 128};
    printf("块大小：generic=%d（实跑）/ fast=%d / 128（交付支快路径几何）\n",
           (int)NUM_FUSED_DL_RM_GENERIC_THREADS, (int)NUM_FUSED_DL_RM_FAST_THREADS);
    int rc = 0;
    for(int bi = 0; bi < 3; bi++) {
      dim3 blk(BLOCKS[bi]);
      dim3 grd(256, 1, 4);   // 1024 块
      char tag[32]; snprintf(tag, sizeof(tag), "blk%d", BLOCKS[bi]);
    // K1 扫描：值全等 + 覆盖 + 越界
    reset_counters();
    sweep_kernel<0><<<grd, blk>>>(dseeds, NSEED, dstarts, NSTART, ders, ne);
    { char n2[64]; snprintf(n2,sizeof(n2),"K1 sweep [%s] 真函数 vs 真函数", tag); rc |= report(n2, 0); }
    // K1 负控制
    reset_counters();
    sweep_kernel<1><<<grd, blk>>>(dseeds, NSEED, dstarts, NSTART, ders, ne);
    { char n2[64]; snprintf(n2,sizeof(n2),"K1n 负控制 [%s]", tag); rc |= report(n2, 1); }

    // K2 er 穷举：每个 er 都盖满/不越界
    for(int s = 0; s < 4; s++) {
        reset_counters();
        er_exhaustive_kernel<0><<<64, blk>>>(seeds[s], starts[s * 31]);
        char nm[64]; snprintf(nm, sizeof(nm), "K2 er 穷举 [%s] seed%d", tag, s);
        rc |= report(nm, 0);
    }
    reset_counters();
    er_exhaustive_kernel<1><<<64, blk>>>(seeds[0], starts[0]);
    { char n2[64]; snprintf(n2,sizeof(n2),"K2n 负控制 er 穷举 [%s]", tag); rc |= report(n2, 1); }

    // K3 扫满整张 LUT（头文件原语 vs gold32）
    reset_counters();
    lut_exhaustive_kernel<0><<<256, 256>>>(dseeds, NSEED);
    rc |= report("K3 LUT 全域 原语 vs gold32", 0);
    reset_counters();
    lut_exhaustive_kernel<1><<<64, 256>>>(dseeds, 64);
    rc |= report("K3n 负控制 LUT 全域", 1);

    }  // for bi

    // K4：表尾取证 + 可达域说明
    {
        uint32_t* d_lut; cudaMalloc(&d_lut, (size_t)GOLD_1_SEQ_LUT_SIZE * 4);
        lut_tail_kernel<<<1, 256>>>(d_lut);
        uint32_t* h = (uint32_t*)malloc((size_t)GOLD_1_SEQ_LUT_SIZE * 4);
        CHK(cudaDeviceSynchronize());
        cudaMemcpy(h, d_lut, (size_t)GOLD_1_SEQ_LUT_SIZE * 4, cudaMemcpyDeviceToHost);
        uint32_t nz = 0;
        for(uint32_t w = GOLD_1_VALID_WORDS; w < GOLD_1_SEQ_LUT_SIZE; w++) nz += (h[w] != 0u);
        printf("K4 表尾自证                    GOLD_1_SEQ_LUT：声明 %u 项 / 有效 %u 项 / 末尾 %u 项中非零 %u 个"
               "（有效项最后一枚=%08x，第一枚零=%08x）\n",
               GOLD_1_SEQ_LUT_SIZE, GOLD_1_VALID_WORDS, GOLD_1_SEQ_LUT_SIZE - GOLD_1_VALID_WORDS, nz,
               h[GOLD_1_VALID_WORDS - 1], h[GOLD_1_VALID_WORDS]);
        if(nz != 0u || h[GOLD_1_VALID_WORDS - 1] == 0u) {
            printf("  ⇒ 域定义与表实际形状不符：本 harness 的「域外」边界要重算，别照抄结论\n");
            rc |= 2;
        }
        free(h); cudaFree(d_lut);
    }

    printf("\n总判定：%s\n", rc == 0 ? "候选 4 的三门之 (a) 位级：**过**（性能另算）" : "**不过**");
    return rc;
}
