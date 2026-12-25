// c13_intlv_micro_1225.cu —— 候选 13 的静态门工装（0 板窗，数 SASS 条数）
//
// 背景（读代码前先核的一件事，12-25 实测确认）：
//   bit_interleave_256qam_rv0 的 q 循环里，**32 个 lane 读的是同一枚字**（src_bit_idx = batch*32 + lane，
//   对固定 q 只差 lane ⇒ 同一 32-bit 字，广播 1 个 wavefront）。所以"非合并访存"这个假设**不成立**，
//   uint2/uint4 化不省指令；候选 7 第二刀（q0 拆两段 + 位号递推）已实测 112→352 条判死，
//   死因是 q0 是运行期值 ⇒ `#pragma unroll 8` 退化成真循环，外加把一次运行期整除装了回来。
//   ⇒ 本工装试的是**没有踩那两个雷**的另一条拆法：**把谓词拆到批循环外面（按批区间拆）**，
//     段内保持 `#pragma unroll 8`，且**全程不出现除法**（阈值只 >>5）。
//
// 判据（出数前写死）：静态条数 **必须 ≤ A**（基线）才准进下一关（全域等价 → 上板归因门）。
#include <cstdint>
#ifndef C13_VARIANT
#define C13_VARIANT 0
#endif
#define QM 8u

// ---- A：交付支原文（逐字照抄 dl_rate_matching/dl_rate_matching.cu:1365-1384 的主循环体） ----
extern "C" __device__ void c13_a(const uint32_t* __restrict__ src, int Kd, uint32_t F_val,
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
            uint32_t r = s + ((s >= (uint32_t)Kd) ? F_val : 0);
            uint32_t w = r / 32;
            uint32_t o = r % 32;
            b |= (uint8_t)(((src[w] >> o) & 1u) << q);
            s += stride;
        }
        dst[batch * 32 + lane_id] = b;
    }
}

// ---- D：按**批区间**拆三段（恒 <Kd / 混合 / 恒 >=Kd）；段内位号递推，unroll 保留，无除法 ----
//   谓词 (s >= Kd) 对固定 batch 关于 q 单调；但拆点 q0 是运行期值 ⇒ 不能拆在 q 循环里（候选 7 的死因）。
//   改成拆在**批维**上：一段批永远整体在 Kd 之下，一段永远整体在之上，只有中间最多 2 批走原文。
//     恒 <Kd 的批 b 满足   b*32 + 31 + 7*stride < Ku   ⇒ b < (Ku-M)/32 ，M = 31+7*stride
//     恒 >=Kd 的批 b 满足  b*32 + 0              >= Ku ⇒ b >= ceil(Ku/32)
//   两个阈值都只有加减和 >>5。Ku = (uint32_t)Kd —— 与原文同一枚 cast，Kd<0 时 Ku 巨大 ⇒ 谓词恒假，
//   与原文逐位同语义（原文就是 `s >= (uint32_t)Kd`）。
extern "C" __device__ void c13_d(const uint32_t* __restrict__ src, int Kd, uint32_t F_val,
                                 int CB_Er, uint32_t num_QAM, uint32_t* dl_rm_shmem)
{
    uint8_t*       dst         = reinterpret_cast<uint8_t*>(dl_rm_shmem);
    const uint32_t num_batches = num_QAM / 32;
    const uint32_t warp_id     = threadIdx.x / 32;
    const uint32_t lane_id     = threadIdx.x % 32;
    const uint32_t num_warps   = blockDim.x / 32;
    const uint32_t stride      = CB_Er / QM;
    const uint32_t Ku          = (uint32_t)Kd;
    // 段界（整型，无除法）
    const uint32_t M       = 31u + 7u * stride;                       // 一批里最大的 s 相对批首的偏移
    const uint32_t n_below = (Ku > M) ? ((Ku - M + 31u) >> 5) : 0u;    // [0,n_below) 恒 <Kd
    const uint32_t b_above = (Ku + 31u) >> 5;                          // [b_above,num_batches) 恒 >=Kd
    const uint32_t lo_mix  = (n_below < b_above) ? n_below : b_above;  // 混合段 [lo_mix,hi_mix)
    const uint32_t hi_mix  = (b_above < num_batches) ? b_above : num_batches;
    const uint32_t nb      = (n_below < num_batches) ? n_below : num_batches;
    const uint32_t ba      = (b_above > num_batches) ? b_above : num_batches;

    // 段 1：恒 <Kd —— r = s，位号递推
    for(uint32_t batch = warp_id; batch < nb; batch += num_warps) {
        uint32_t bit = batch * 32 + lane_id;
        uint32_t w   = bit >> 5, o = bit & 31u;
        uint8_t  b{0};
#pragma unroll 8
        for(uint32_t q = 0; q < QM; ++q) {
            b |= (uint8_t)(((src[w] >> o) & 1u) << q);
            o += stride; w += o >> 5; o &= 31u;
        }
        dst[batch * 32 + lane_id] = b;
    }
    // 段 2：混合 —— 原文照抄（保证逐位同）。范围就是 [lo_mix,hi_mix)，不遍历全区间再 continue。
    for(uint32_t batch = (warp_id > lo_mix) ? warp_id : lo_mix; batch < hi_mix; batch += num_warps) {
        uint32_t s = batch * 32 + lane_id;
        uint8_t  b{};
#pragma unroll 8
        for(uint32_t q = 0; q < QM; ++q) {
            uint32_t r = s + ((s >= Ku) ? F_val : 0);
            b |= (uint8_t)(((src[r >> 5] >> (r & 31u)) & 1u) << q);
            s += stride;
        }
        dst[batch * 32 + lane_id] = b;
    }
    // 段 3：恒 >=Kd —— r = s + F_val，位号递推
    for(uint32_t batch = ba; batch < num_batches; batch += num_warps) {
        uint32_t bit = batch * 32 + lane_id + F_val;
        uint32_t w   = bit >> 5, o = bit & 31u;
        uint8_t  b{0};
#pragma unroll 8
        for(uint32_t q = 0; q < QM; ++q) {
            b |= (uint8_t)(((src[w] >> o) & 1u) << q);
            o += stride; w += o >> 5; o &= 31u;
        }
        dst[batch * 32 + lane_id] = b;
    }
}

// ---- E：只做 F==0 特化（最保守的一刀：F 为 0 时整条谓词+加法本来就没有信息量） ----
extern "C" __device__ void c13_e(const uint32_t* __restrict__ src, int Kd, uint32_t F_val,
                                 int CB_Er, uint32_t num_QAM, uint32_t* dl_rm_shmem)
{
    uint8_t*       dst         = reinterpret_cast<uint8_t*>(dl_rm_shmem);
    const uint32_t num_batches = num_QAM / 32;
    const uint32_t warp_id     = threadIdx.x / 32;
    const uint32_t lane_id     = threadIdx.x % 32;
    const uint32_t num_warps   = blockDim.x / 32;
    const uint32_t stride      = CB_Er / QM;
    if(F_val == 0u) {                       // 分支在批循环**外面**，unroll 不受影响
        for(uint32_t batch = warp_id; batch < num_batches; batch += num_warps) {
            uint32_t bit = batch * 32 + lane_id;
            uint32_t w   = bit >> 5, o = bit & 31u;
            uint8_t  b{0};
#pragma unroll 8
            for(uint32_t q = 0; q < QM; ++q) {
                b |= (uint8_t)(((src[w] >> o) & 1u) << q);
                o += stride; w += o >> 5; o &= 31u;
            }
            dst[batch * 32 + lane_id] = b;
        }
        return;
    }
    for(uint32_t batch = warp_id; batch < num_batches; batch += num_warps) {
        uint32_t s = batch * 32 + lane_id;
        uint8_t  b{};
#pragma unroll 8
        for(uint32_t q = 0; q < QM; ++q) {
            uint32_t r = s + ((s >= (uint32_t)Kd) ? F_val : 0);
            b |= (uint8_t)(((src[r >> 5] >> (r & 31u)) & 1u) << q);
            s += stride;
        }
        dst[batch * 32 + lane_id] = b;
    }
}

extern "C" __global__ void k_a(const uint32_t* s, int Kd, uint32_t F, int E, uint32_t n, uint32_t* o){ c13_a(s,Kd,F,E,n,o); }
extern "C" __global__ void k_d(const uint32_t* s, int Kd, uint32_t F, int E, uint32_t n, uint32_t* o){ c13_d(s,Kd,F,E,n,o); }
extern "C" __global__ void k_e(const uint32_t* s, int Kd, uint32_t F, int E, uint32_t n, uint32_t* o){ c13_e(s,Kd,F,E,n,o); }
