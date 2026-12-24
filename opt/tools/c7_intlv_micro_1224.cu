// 候选 7 的微基准：只放 bit_interleave_256qam_rv0 的三种写法，编成 cubin 数静态条数。
// 目的：在写全域穷举器之前先确认"这一刀到底省下多少条 SASS"，别拿估算去排队。
#include <cstdint>
#ifndef C7_VARIANT
#define C7_VARIANT 0
#endif
#define QM 8u

// ---- A：交付支原文（逐字照抄 dl_rate_matching.cu:1349-1404 的内层两段的循环体） ----
extern "C" __device__ void c7_a(const uint32_t* __restrict__ src, int Kd, uint32_t F_val,
                                int CB_Er, uint32_t num_QAM, uint32_t* dl_rm_shmem)
{
    uint8_t*       dst         = reinterpret_cast<uint8_t*>(dl_rm_shmem);
    const uint32_t num_batches = num_QAM / 32;
    const uint32_t warp_id     = threadIdx.x / 32;
    const uint32_t lane_id     = threadIdx.x % 32;
    const uint32_t num_warps   = blockDim.x / 32;
    const uint32_t stride      = CB_Er / QM;
    for(uint32_t batch = warp_id; batch < num_batches; batch += num_warps) {
        uint32_t s = batch * 32 + lane_id;
        uint8_t  b{};
#pragma unroll 8
        for(uint32_t q = 0; q < QM; ++q) {
            uint32_t r  = s + ((s >= (uint32_t)Kd) ? F_val : 0);
            uint32_t w  = r / 32;
            uint32_t o  = r % 32;
            b |= (uint8_t)(((src[w] >> o) & 1u) << q);
            s += stride;
        }
        dst[batch * 32 + lane_id] = b;
    }
}

// ---- B：单调谓词一次算翻转点 q0 + 位号递推（word/off 各自维护，不再 /32 %32） ----
extern "C" __device__ void c7_b(const uint32_t* __restrict__ src, int Kd, uint32_t F_val,
                                int CB_Er, uint32_t num_QAM, uint32_t* dl_rm_shmem)
{
    uint8_t*       dst         = reinterpret_cast<uint8_t*>(dl_rm_shmem);
    const uint32_t num_batches = num_QAM / 32;
    const uint32_t warp_id     = threadIdx.x / 32;
    const uint32_t lane_id     = threadIdx.x % 32;
    const uint32_t num_warps   = blockDim.x / 32;
    const uint32_t stride      = CB_Er / QM;
    for(uint32_t batch = warp_id; batch < num_batches; batch += num_warps) {
        const uint32_t base = batch * 32 + lane_id;
        uint8_t        b{0};
        // q0 = 最小的 q 使 base + q*stride >= Kd（stride==0 时谓词与 q 无关）
        uint32_t q0;
        if(stride == 0u)      q0 = (base >= (uint32_t)Kd) ? 0u : QM;
        else if(base >= (uint32_t)Kd) q0 = 0u;
        else {
            const uint32_t need = (uint32_t)Kd - base;                 // >0
            q0 = (need + stride - 1u) / stride;                        // ceil
            if(q0 > QM) q0 = QM;
        }
        uint32_t bitpos = base + q0 * stride + ((q0 < QM) ? F_val : 0u);
        uint32_t word   = bitpos >> 5;
        uint32_t off    = bitpos & 31u;
#pragma unroll
        for(uint32_t q = q0; q < QM; ++q) {                             // 段 2：恒 >=Kd
            b |= (uint8_t)(((src[word] >> off) & 1u) << q);
            off += stride; word += off >> 5; off &= 31u;
        }
        bitpos = base;
        word   = bitpos >> 5;
        off    = bitpos & 31u;
#pragma unroll
        for(uint32_t q = 0; q < q0; ++q) {                              // 段 1：恒 <Kd
            b |= (uint8_t)(((src[word] >> off) & 1u) << q);
            off += stride; word += off >> 5; off &= 31u;
        }
        dst[base] = b;
    }
}

// ---- C：同 B，但取数改成"每 q 一次 32 位读 + 漏斗移位"？先只加 __ldg，验证地址空间那一刀值几条 ----
extern "C" __device__ void c7_c(const uint32_t* __restrict__ src, int Kd, uint32_t F_val,
                                int CB_Er, uint32_t num_QAM, uint32_t* dl_rm_shmem)
{
    uint8_t*       dst         = reinterpret_cast<uint8_t*>(dl_rm_shmem);
    const uint32_t num_batches = num_QAM / 32;
    const uint32_t warp_id     = threadIdx.x / 32;
    const uint32_t lane_id     = threadIdx.x % 32;
    const uint32_t num_warps   = blockDim.x / 32;
    const uint32_t stride      = CB_Er / QM;
    for(uint32_t batch = warp_id; batch < num_batches; batch += num_warps) {
        uint32_t s = batch * 32 + lane_id;
        uint8_t  b{};
#pragma unroll 8
        for(uint32_t q = 0; q < QM; ++q) {
            uint32_t r  = s + ((s >= (uint32_t)Kd) ? F_val : 0);
            uint32_t w  = r / 32;
            uint32_t o  = r % 32;
            b |= (uint8_t)(((__ldg(src + w) >> o) & 1u) << q);
            s += stride;
        }
        dst[batch * 32 + lane_id] = b;
    }
}

// 三个 __global__ 壳：cubin 只在被 global 引用时才发射设备函数；壳里不内联(见 -lineinfo 计数即可)
extern "C" __global__ void k_a(const uint32_t* src, int Kd, uint32_t F_val, int CB_Er, uint32_t num_QAM, uint32_t* o){ c7_a(src,Kd,F_val,CB_Er,num_QAM,o); }
extern "C" __global__ void k_b(const uint32_t* src, int Kd, uint32_t F_val, int CB_Er, uint32_t num_QAM, uint32_t* o){ c7_b(src,Kd,F_val,CB_Er,num_QAM,o); }
extern "C" __global__ void k_c(const uint32_t* src, int Kd, uint32_t F_val, int CB_Er, uint32_t num_QAM, uint32_t* o){ c7_c(src,Kd,F_val,CB_Er,num_QAM,o); }
