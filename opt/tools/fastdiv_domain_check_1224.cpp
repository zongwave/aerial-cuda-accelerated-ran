// fastdiv_domain_check_1224.cpp —— 候选 6 的**位级正确性硬证据**（CPU，0 板窗）。
//
// 待证只有一句：候选 6 在 GPU 上算出的 potential_symbol，对**内核能产生的每个输入**都逐位等于
// 交付支的 `x / d`。这里可以不给抽样，给穷举：
//   除数   d = REs_per_OFDM_symbol = num_Rbs * 12 ≤ 273*12 = 3276        （物理定义域）
//   被除数 x = qam_in_num_qams_per_layer_per_TB ≤ 14 符号 × 3276 RE ≈ 4.6e4（实际值域）
// 与 GPU 侧的等价性：__umulhi(a,b) == (uint64)a*b>>32（无符号精确）⇒ 这段 C++ 与 device 代码是
// **同一条算式**，不是近似。
//
// 三档：
//   Tier-1  d∈[1,3276] × x∈[0,2^20] 全扫描，参考值用**真除法**（3.4e9 组合，秒级）
//   Tier-2  d∈[1,3276] × x 拉到整个非负 int 域，但只扫**必要且充分**的点集（见下方归约证明）
//   Tier-3  物理域之外：d≤2e5 的跳变点集 + 2e8 组随机 (x,d)，兜"哪天 num_Rbs 变大"
//
// Tier-2 的归约（这条是**证出来的**，不是省时间的近似）：
//   q̂(x)=⌊x·m/2^32⌋ 单调、每步最多 +1（m<2^32）；Q(x)=⌊x/d⌋ 单调、每步最多 +1。
//   由 m ≤ (2^32−1)/d < 2^32/d ⇒ x·m/2^32 < x/d ⇒ q̂ ≤ Q ⇒ 误差 e(x)=Q−q̂ ≥ 0 恒成立。
//   e 每步变化 ≤1，且**只在 Q 跳变点 x=k·d 处上升**（其余位置只可能持平或下降）
//   ⇒ max e 必在某 x=k·d 取到 ⇒ 只要在这些点上验 fastdiv(x)==k，就验到了最坏情形；
//     e≤1 时那一次修正 q+((x−q·d)≥d) 逐位返回 Q。点集 Σ_d 2^31/d ≈ 1.86e10，比 7e12 全扫小两个量级。
//
// 【一条踩出来的方法论，别再犯】上一版把 `bad` 放进 OpenMP `reduction(+ : bad)` ⇒ 每线程持有
// **私有副本**，"第一个反例"的 (d,x,got,want) 被多线程各写各的 ⇒ 打出来一个**拼装出来的假反例**
// （d=1 x=1 候选=1 交付=0，而那组数本身自相矛盾）。计数器要用 shared 原子量，报告要与发现者同源。
//
// 编译：g++ -O2 -fopenmp -o fastdiv_domain_check_1224 opt/tools/fastdiv_domain_check_1224.cpp
// 跑法：./fastdiv_domain_check_1224          三档全跑（Tier-2 约 10s @32 线程）
//       ./fastdiv_domain_check_1224 1        只跑指定档
// 退出码：0 全等 / 1 找到反例（打印首处）/ 2 自检没过
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <climits>
#include <random>
#include <string>

static constexpr uint32_t DMAX_PHYS = 273u * 12u;      // 3276：REs_per_OFDM_symbol 的物理上限
static std::atomic<long long> g_bad{0};

static inline uint32_t recip31(uint32_t d) { return d >= 1 ? 0xFFFFFFFFu / d : 0u; }
static inline uint32_t fastdiv(uint32_t x, uint32_t d, uint32_t m) {
    const uint32_t q = (uint32_t)(((uint64_t)x * (uint64_t)m) >> 32);   // == __umulhi
    return q + ((x - q * d) >= d ? 1u : 0u);
}
static inline uint32_t kernel_side(int x, int d) {                      // device 侧那条分支原文
    if (x >= 0 && d >= 1) return fastdiv((uint32_t)x, (uint32_t)d, recip31((uint32_t)d));
    return (uint32_t)(x / d);
}
static void report(uint64_t d, uint64_t x, uint32_t got, uint32_t want) {
    ++g_bad;
    std::fprintf(stderr, "[BAD] d=%llu x=%llu 候选=%u 参考=%u\n",
                 (unsigned long long)d, (unsigned long long)x, got, want);
}

int main(int argc, char** argv) {
    const std::string tiers = argc > 1 ? argv[1] : "123";
    long long n1 = 0, n2 = 0, n3 = 0;

    if (tiers.find('1') != std::string::npos) {                 // 实际值域：真除法逐点对拍
        const uint64_t XMAX = 1ull << 20;
        for (uint32_t d = 1; d <= DMAX_PHYS; ++d) {
            const uint32_t m = recip31(d);
            for (uint64_t x = 0; x <= XMAX; ++x) {
                const uint32_t want = (uint32_t)(x / d);
                const uint32_t got = fastdiv((uint32_t)x, d, m);
                if (got != want) report(d, x, got, want);
            }
            n1 += (long long)XMAX + 1;
        }
        std::printf("[Tier-1] d∈[1,%u] × x∈[0,2^20] × 真除法：%lld 组合，反例 %lld\n",
                    DMAX_PHYS, n1, (long long)g_bad.load());
    }

    if (tiers.find('2') != std::string::npos) {                 // 全域：跳变点点集（必要且充分）
#ifdef _OPENMP
#pragma omp parallel for schedule(dynamic, 8)
#endif
        for (uint32_t d = 1; d <= DMAX_PHYS; ++d) {
            const uint32_t m = recip31(d);
            long long local = 0;
            for (uint32_t k = 1, x = d; x <= (uint32_t)INT_MAX; ++k, x += d) {
                const uint32_t got = fastdiv(x, d, m);
                if (got != k) report(d, x, got, k);
                ++local;
            }
#ifdef _OPENMP
#pragma omp atomic
#endif
            n2 += local;
        }
        std::printf("[Tier-2] d∈[1,%u] × x∈[0,INT_MAX] 跳变点集：%lld 点，反例 %lld\n",
                    DMAX_PHYS, n2, (long long)g_bad.load());
    }

    if (tiers.find('3') != std::string::npos) {                 // 物理域外：宽 d 跳变点 + 随机
#ifdef _OPENMP
#pragma omp parallel for schedule(dynamic, 32) reduction(+ : n3)
#endif
        for (uint32_t d = 1; d <= 200000u; ++d) {
            const uint32_t m = recip31(d);
            long long local = 0;
            for (uint32_t k = 1, x = d; x <= (uint32_t)INT_MAX; x += d, ++k) {
                const uint32_t got = fastdiv(x, d, m);
                if (got != k) report(d, x, got, k);
                ++local;
            }
            n3 += local;
        }
        std::mt19937_64 rng(20261224ull);
        for (long long i = 0; i < 200000000ll; ++i) {
            const uint32_t d = 1u + (uint32_t)(rng() % (uint64_t)INT_MAX);
            const uint32_t x = (uint32_t)(rng() % ((uint64_t)INT_MAX + 1));
            const uint32_t want = x / d;
            const uint32_t got = fastdiv(x, d, recip31(d));
            if (got != want) report(d, x, got, want);
            ++n3;
        }
        std::printf("[Tier-3] d≤2e5 跳变点 + 2e8 随机（d 一直到 INT_MAX）：%lld 组合，反例 %lld\n",
                    n3, (long long)g_bad.load());
    }

    // 自检：d=1 与越界回落。这条曾经因为"假反例"整版翻车，所以留一枚**必须对**的断言。
    if (kernel_side(0, 1) != 0u || kernel_side(INT_MAX, 1) != (uint32_t)INT_MAX ||
        kernel_side(7, 3) != 2u || kernel_side(2, 3) != 0u) {
        std::fprintf(stderr, "[FAIL] 自检没过（d=1 / 商为 0 的边界），后面的结论都不作数\n");
        return 2;
    }
    const long long bad = g_bad.load();
    std::printf("%s 候选 6 vs `x/d`：反例 %lld 处（合计 %lld 组合）\n",
                bad ? "[FAIL]" : "[OK]", bad, n1 + n2 + n3);
    return bad ? 1 : 0;
}
