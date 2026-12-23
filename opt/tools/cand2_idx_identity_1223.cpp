// cand2_idx_identity_1223.cpp — 候选 2 的离线逐位对拍器（纯主机，不碰 GPU）
//
// 被证明的等价式（dl_rate_matching.cu:2117-2125，fused_dl_rm_and_modulation<false> 外层元素循环）：
//     参照实现（现状，每元素一枚除法）
//         index = i << ELEMENT_BITS;                     // i = threadIdx.x, i += blockDim.x
//         EdivQm_block_id = index / EdivQm_bits;
//         EdivQm_bit_id   = index - (EdivQm_bits * EdivQm_block_id);
//     候选实现（每线程一枚除法，之后增量推进 + 回绕）
//         STEP      = blockDim.x << ELEMENT_BITS;        // 实跑 = 288<<5 = 9216
//         STEP_div  = STEP / E;  STEP_mod = STEP % E;    // 每线程一次
//         推进: bit += STEP_mod; blk += STEP_div; if (bit >= E) { bit -= E; blk += 1; }
//
// 为什么"一次条件回绕"就够：不变量 bit < E 且 STEP_mod < E ⇒ bit + STEP_mod < 2E。
// 与内层比特循环无耦合：外层每轮重新赋值 EdivQm_block_id/bit_id，内层怎么改都不外泄
// （源码 2117 行 index 也是每轮重新声明的）。
//
// 覆盖：E 全域穷举 + blockDim.x 穷举 + 每线程起点穷举 + 迭代数取到实域上界，
//       外加下游真正用到的 final_index = bit*Qm + blk（Qm ∈ {2,4,6,8}）相等性。
// 判据：任何一次不等 ⇒ 退出码非 0（候选 2 直接判死，不上板）。
#include <cstdio>
#include <cstdint>
#include <cstdlib>

static const int ELEMENT_BITS = 5;   // 源码 1947 行
static const int QMS[4]         = {2, 4, 6, 8};
static const int BLOCK_DIMS[]   = {288, 128, 64, 96, 144, 192, 256, 320, 384, 512, 576, 1024};

static uint64_t g_checks = 0;

// 对单个 (E, D, t) 把两条实现并行推进，逐元素比对
static void check_one(int E, int D, int t, int n_elems) {
    const int STEP      = D << ELEMENT_BITS;
    // ---- 参照：每元素除法 ----
    // ---- 候选：增量推进 ----
    int bit = t << ELEMENT_BITS;          // 先算第一轮（第一轮两条实现都走一次真除法，与源码一致）
    int blk = bit / E;
    bit     = bit - E * blk;
    const int STEP_div = STEP / E;
    const int STEP_mod = STEP % E;
    for (int i = t, iter = 0; i < n_elems; i += D, ++iter) {
        const int index = i << ELEMENT_BITS;
        const int r_blk = index / E;
        const int r_bit = index - (E * r_blk);
        ++g_checks;
        if (r_blk != blk || r_bit != bit) {
            printf("MISMATCH E=%d D=%d t=%d i=%d index=%d ref=(%d,%d) cand=(%d,%d)\n",
                   E, D, t, i, index, r_blk, r_bit, blk, bit);
            exit(1);
        }
        // 下游 final_index 也必须逐位一致
        for (int q = 0; q < 4; ++q) {
            const int r_f = (r_bit * QMS[q]) + r_blk;
            const int c_f = (bit  * QMS[q]) + blk;
            if (r_f != c_f) {
                printf("MISMATCH final_index E=%d D=%d t=%d i=%d Qm=%d ref=%d cand=%d\n",
                       E, D, t, i, QMS[q], r_f, c_f);
                exit(1);
            }
        }
        // 推进（候选写法）
        bit += STEP_mod;
        blk += STEP_div;
        if (bit >= E) { bit -= E; blk += 1; }
    }
}

int main(int argc, char** argv) {
    const int E_MAX   = (argc > 1) ? atoi(argv[1]) : 65536;   // 实域上界远小于此（≈1.5e4）
    const int ITER_MAX = (argc > 2) ? atoi(argv[2]) : 8;      // 每线程最大迭代数（288 线程 ×8 ≈ 2^14 元素）
    long long cases = 0;

    // 1) 穷举：E 全域 × blockDim 全域 × 线程起点全域 × 迭代深度 ITER_MAX
    for (int E = 1; E <= E_MAX; ++E) {
        for (int D : BLOCK_DIMS) {
            for (int t = 0; t < D; ++t) {
                // n_elems 取到该线程能跑满 ITER_MAX 轮：i_max = t + ITER_MAX*D
                check_one(E, D, t, t + ITER_MAX * D + 1);
                ++cases;
            }
        }
    }
    printf("PASS exhaustive: E<=1..%d D x%d t-all iters<=%d | cases=%lld checks=%llu\n",
           E_MAX, (int)(sizeof(BLOCK_DIMS)/sizeof(BLOCK_DIMS[0])), ITER_MAX, cases,
           (unsigned long long)g_checks);

    // 2) 随机模糊：大 E、随机 D/起点/深度，防止只在小区间成立
    srand(20261223u);
    for (long long c = 0; c < 200000; ++c) {
        int E = 1 + (rand() % ((1 << 24) - 1));
        int D = BLOCK_DIMS[rand() % (int)(sizeof(BLOCK_DIMS)/sizeof(BLOCK_DIMS[0]))];
        int t = rand() % D;
        int k = 1 + (rand() % 4096);
        check_one(E, D, t, t + k * D + 1);
    }
    printf("PASS fuzz 200000 cases (E<2^24, iters<=4096) | checks=%llu\n",
           (unsigned long long)g_checks);
    return 0;
}
