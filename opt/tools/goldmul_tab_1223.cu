// goldmul_tab_1223.cu — 位级对拍：扰码共用的 GF(2)[x]/POLY_2 模乘
//   参考实现 = 上游 descrambling.cuh 中 mulModPoly31LUT 在 CUPHY_CLMAD_AVAILABLE==0 时走的
//              那条 31 次串行循环（板上 cuphy 由 CUDA 13.0 编译，clmad 不存在 ⇒ 实测就是这条）。
//   候选实现 = 以"块内常量算子 a"为键的 8x16 nibble 表：a 在一个 CTA 内对所有线程相同
//              （a 只由 cinit 决定），b 逐线程不同。表只依赖 a 与 POLY_2 ⇒ 每块建一次，
//              每次乘法 = 8 次 shared 读 + 7 次 XOR。
// 判定只有一条：**逐位一致，反例数必须为 0**。这个程序不报性能数字。
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cuda_runtime.h>
#include "GOLD_2_32_P_LUT_CPU.h"   // 真实定义域：板上 gold32 的 b 只可能是这张表里的值

constexpr uint32_t POLY_2 = 0x8000000Fu;   // x^31 + x^3 + x^2 + x + 1

// ---------- 参考：与上游逐字同构 ----------
__device__ __forceinline__ uint32_t ref_mul(uint32_t a, uint32_t b)
{
    uint32_t prod = 0;
    uint32_t crc  = a ^ (a >= POLY_2) * POLY_2;
#pragma unroll
    for(int i = 0; i < 31; i++) {
        prod ^= (crc & 1) * b;
        b = (b << 1) ^ (b & (1 << (30)) ? POLY_2 : 0);
        crc >>= 1;
    }
    return prod;
}

// ---------- 候选 ----------
// T[p][v] = (v * x^(4p) * a) mod POLY_2 ，p=0..7，v=0..15
struct GoldTab { uint32_t t[8][16]; };

__device__ __forceinline__ uint32_t xmul31(uint32_t v)   // (x*v) mod POLY_2, 输入 v<2^31
{
    return (v << 1) ^ ((v & (1u << 30)) ? POLY_2 : 0u);  // 必须异或**整条** POLY_2：
                                    // bit31 就是靠它清掉的（写成 0xF 会漏掉清 bit31）
}

// 注意参考实现只在 crc 的低 31 位上迭代（第 32 次移位后 bit31 被丢掉）⇒ 候选必须显式掩掉
// bit31 才能和它逐位一致。gold32 实际传进来的 a = polyBMulHigh31(__brev(seed)>>1) 恒有
// bit31=0，但**不靠这个前提**：掩码写死，将来上游变了也不会悄悄错位。
__device__ __forceinline__ uint32_t ref_reduce_a(uint32_t a)
{
    return (a ^ ((a >= POLY_2) ? POLY_2 : 0u)) & 0x7FFFFFFFu;
}

// 单块建表（块内 a 相同 ⇒ 每块一次）。调用方负责后续 __syncthreads()。
__device__ __forceinline__ void gold_tab_build(uint32_t a, GoldTab* g, uint32_t* sD)
{
    const uint32_t tid = threadIdx.x;
    if(tid == 0) {
        uint32_t d = ref_reduce_a(a);                     // 与参考同一个规约（含 bit31 掩码）
        sD[0] = d;
#pragma unroll
        for(int k = 1; k < 32; k++) { d = xmul31(d); sD[k] = d; }
    }
    __syncthreads();
    for(uint32_t e = tid; e < 128; e += blockDim.x) {     // 128 表项
        const uint32_t p = e >> 4, v = e & 15u;
        uint32_t acc = 0;
#pragma unroll
        for(int j = 0; j < 4; j++)
            if(v & (1u << j)) acc ^= sD[(p << 2) + j];
        g->t[p][v] = acc;
    }
}

__device__ __forceinline__ uint32_t tab_mul(uint32_t b, const GoldTab& g)
{
    return g.t[0][b & 15u] ^ g.t[1][(b >> 4) & 15u] ^ g.t[2][(b >> 8) & 15u] ^ g.t[3][(b >> 12) & 15u]
         ^ g.t[4][(b >> 16) & 15u] ^ g.t[5][(b >> 20) & 15u] ^ g.t[6][(b >> 24) & 15u] ^ g.t[7][(b >> 28) & 15u];
}

// ---------- 内核 A：穷举 a ∈ [0,2^32)，每个 a 由一个块处理，b 取少量代表值 ----------
__global__ void sweep_a(unsigned long long* bad, const uint32_t* bs, int nb)
{
    __shared__ GoldTab g; __shared__ uint32_t sD[32];
    const uint64_t nblk  = 1ull << 24;                    // a 步长 = 1<<20 ⇒ 2^24 个块位
    const uint64_t span  = (uint64_t)gridDim.x * gridDim.y * gridDim.z;
    for(uint64_t blk = (uint64_t)blockIdx.x + (uint64_t)blockIdx.y * gridDim.x
                    + (uint64_t)blockIdx.z * gridDim.x * gridDim.y; blk < nblk; blk += span) {
        uint32_t a = (uint32_t)(blk * 2654435761u) ^ 0x9E3779B9u;   // 打散：每个块位一个伪随机 a
        a ^= a >> 13; a *= 0xC2B2AE3Du; a ^= a >> 16;
        gold_tab_build(a, &g, sD);
        __syncthreads();
        for(int k = 0; k < nb; k++)
            if(ref_mul(a, bs[k]) != tab_mul(bs[k], g)) atomicAdd(bad, 1ull);
        __syncthreads();
    }
}

// ---------- 内核 B：穷举 b ∈ [0,2^31)，逐线程一份 b；a 取代表值列表 ----------
__global__ void sweep_b(unsigned long long* bad, const uint32_t* as, int na)
{
    __shared__ GoldTab g; __shared__ uint32_t sD[32];
    const uint32_t stride = blockDim.x * gridDim.x;
    for(int i = 0; i < na; i++) {
        gold_tab_build(as[i], &g, sD);
        __syncthreads();
        for(uint32_t b = blockIdx.x * blockDim.x + threadIdx.x; b < (1u << 31); b += stride)
            if(ref_mul(as[i], b) != tab_mul(b, g)) atomicAdd(bad, 1ull);
        __syncthreads();
    }
}

// ---------- 内核 C：真实定义域——CPU 侧表 GOLD_2_32_P_LUT_CPU 的全部 110880 个 b 值 ----------
// ⚠ 这是 **CPU 侧**那份表（110880 项）；设备侧 LUTS/GOLD_2_32_P_LUT.h 是 120384 项，两份上游文件不一致。
//   设备侧全量在 opt/tools/gold32_tab_check_1223.cu 里跑（那份直接 include 设备侧表头）。
__global__ void sweep_lut(unsigned long long* bad, const uint32_t* lut, int nlut, int na,
                          const uint32_t* edgeA)
{
    __shared__ GoldTab g; __shared__ uint32_t sD[32];
    const uint64_t blk = (uint64_t)blockIdx.x + (uint64_t)blockIdx.y * gridDim.x;
    // 前半网格跑伪随机 a，后半网格跑边界 a
    uint32_t a;
    if(blk < (1ull << 16)) { a = (uint32_t)(blk * 2654435761u) ^ 0x9E3779B9u; a ^= a >> 13; a *= 0xC2B2AE3Du; a ^= a >> 16; }
    else { a = edgeA[blk - (1ull << 16)]; }
    gold_tab_build(a, &g, sD);
    __syncthreads();
    for(int k = threadIdx.x; k < nlut; k += blockDim.x) {
        const uint32_t b = lut[k];
        for(int i = 0; i < na; i++)
            if(ref_mul(a, b) != tab_mul(b, g)) atomicAdd(bad, 1ull);
    }
}

int main(int argc, char** argv)
{
    const int nb = 6;
    // b 必须 <2^31：参考实现在 k=0 那一项直接用原始 b（不再规约），b 的 bit31 一旦置位，
    // 它给出的就不是 GF(2) 积的余式了。真实定义域已核实：GOLD_2_32_P_LUT 最大值 0x7fffe730。
    uint32_t hb[nb] = {1u, 2u, 3u, 0x7FFFFFFFu, 0x7FFFFFF0u, 0x0000DEADu};
    const int na = 8;
    uint32_t ha[na] = {0u, 1u, 2u, 0x7FFFFFFFu, 0x80000000u, 0xFFFFFFFFu, POLY_2, 0x13579BDFu};
    uint32_t *db, *da; unsigned long long* dbad;
    cudaMalloc(&db, nb * 4); cudaMemcpy(db, hb, nb * 4, cudaMemcpyHostToDevice);
    cudaMalloc(&da, na * 4); cudaMemcpy(da, ha, na * 4, cudaMemcpyHostToDevice);
    cudaMalloc(&dbad, 8); cudaMemset(dbad, 0, 8);
    unsigned long long hbad = 0;
    const int mode = (argc > 1) ? atoi(argv[1]) : 0;
    if(mode == 0) {   // 穷举 a：2^32 个（块粒度 2^20 ⇒ 2^24 个块位，网格条带循环）
        sweep_a<<<dim3(2048, 2048, 4), 256>>>(dbad, db, nb);
        cudaMemcpy(&hbad, dbad, 8, cudaMemcpyDeviceToHost);
        printf("sweep_a: 2^24 个伪随机 a x %d 个 b ⇒ 反例=%llu（每块 256 线程重复同一组比对，计数是线程级的）\n", nb, hbad);
    } else if(mode == 1) {   // 穷举 b：2^31 个 x na 个 a
        sweep_b<<<8192, 288>>>(dbad, da, na);
        cudaMemcpy(&hbad, dbad, 8, cudaMemcpyDeviceToHost);
        printf("sweep_b: b in [0,2^31) x %d 个 a ⇒ 反例=%llu\n", na, hbad);
    } else {                 // 真实定义域：整张 LUT x（2^16 个伪随机 a + 边界 a）
        uint32_t maxb = 0;
        for(uint32_t i = 0; i < GOLD_2_32_P_LUT_SIZE; i++) if(GOLD_2_32_P_LUT_CPU[i] > maxb) maxb = GOLD_2_32_P_LUT_CPU[i];
        printf("LUT: n=%u max(b)=0x%08x (bit31=%d)\n", GOLD_2_32_P_LUT_SIZE, maxb, (maxb >> 31) & 1u);
        const int nedge = 8;
        uint32_t* de; cudaMalloc(&de, nedge * 4); cudaMemcpy(de, ha, nedge * 4, cudaMemcpyHostToDevice);
        uint32_t* dlut; cudaMalloc(&dlut, GOLD_2_32_P_LUT_SIZE * 4);
        cudaMemcpy(dlut, GOLD_2_32_P_LUT_CPU, GOLD_2_32_P_LUT_SIZE * 4, cudaMemcpyHostToDevice);
        sweep_lut<<<dim3(1024, 64 + nedge / 64), 288>>>(dbad, dlut, GOLD_2_32_P_LUT_SIZE, na, de);
        cudaMemcpy(&hbad, dbad, 8, cudaMemcpyDeviceToHost);
        printf("sweep_lut: 全表 %u 个 b x (2^16 伪随机 a + %d 个边界 a) ⇒ 反例=%llu\n",
               GOLD_2_32_P_LUT_SIZE, nedge, hbad);
    }
    printf("cuda: %s\n", cudaGetErrorString(cudaGetLastError()));
    printf("%s\n", hbad == 0 ? "BITEXACT_PASS" : "BITEXACT_FAIL");
    return hbad != 0;
}
