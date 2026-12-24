#!/usr/bin/env python3
"""cand6_fastdiv_variants_1224.py —— 从**未改动的** dl_rate_matching.cu 生成候选 6 的两个变体。

候选 6 = 把 fused_dl_rm_and_modulation 里每 QAM 符号一次的**运行期整数除法**
（§5.5.22：dl_rate_matching.cu:400 = 动态指令 8.29%，25 条 SASS/次）换成
"预计算倒数 + 一次 __umulhi + 一次修正"，**逐位等于 x/d**（证明见 patch 内注释，
全域穷举见 opt/tools/fastdiv_domain_check_1224.cpp）。

两个变体只差"magic 在哪儿算"：
  A = 就地算（patch 只碰 2 行除法 + 1 块 helper）⇒ 靠 ptxas 把 magic 除法 hoist 出符号循环。
      风险：不 hoist 就是**两次**除法，比交付件还慢 ⇒ 必须静态 SASS 验，不许想当然。
  B = 提到 work 函数头（8 处定义点）再当参数传下去（2 个 helper 签名 + 17 个调用点）
      ⇒ 除数每次 launch 只除一次，**不依赖** ptxas 的 LICM。代价：+1 个贯穿全函数的活寄存器、diff 大 20 倍。

用法：python3 cand6_fastdiv_variants_1224.py <pristine.cu> <out_dir>
      然后拿 out_dir/{A,B}.cu 过 opt/scripts/fastdiv_sass_gate_1224.sh 比静态指令数/寄存器。
"""
import re
import sys
from pathlib import Path

HELPER = r"""
/* ---- cand6 (§5.5.22 / §5.5.23)：把 RE 映射热路径上的运行期整数除法做强度削减 ----
   dl_rate_matching.cu 的 `qam_in_num_qams_per_layer_per_TB / REs_per_OFDM_symbol` 每 QAM 符号
   执行一次，编成 25 条 SASS（IABS/I2F.RP/MUFU.RCP/F2I/IMAD.HI + 符号修正）= 该核动态指令的 8.29%。
   换成 magic = floor((2^32-1)/d) 后：
     上界 magic <= (2^32-1)/d < 2^32/d          =>  x*magic/2^32 <  x/d        =>  q <= Q
     下界 magic >  (2^32-1-d)/d                 =>  x*magic/2^32 >  x/d - eps,
                                                 eps = x*(1+d)/(d*2^32)
   对 0 <= x <= INT_MAX、1 <= d <= INT_MAX：eps <= 2*x/2^32 < 1 ⇒ q ∈ {Q-1, Q}（Q = floor(x/d)）。
   于是**一次**修正 q + ((x - q*d) >= d) 就逐位返回 floor(x/d)（d==1 也对：q=x-1、r=1 -> +1 = x）。
   定义域之外（x<0、d<=0）走原来那条 `x/d`，一个 bit 都不会变。
   全域穷举：opt/tools/fastdiv_domain_check_1224.cpp（CPU，d<=3276 全 x 域）。
   置 CUPHY_DL_RM_FAST_DIV=0 即逐字回到交付支写法。                                        */
#ifndef CUPHY_DL_RM_FAST_DIV
#define CUPHY_DL_RM_FAST_DIV CAND6_MODE   // 生成器替换成字面量：1=带兜底 2=不带兜底 0=回退交付写法
#endif

__device__ __forceinline__ uint32_t dl_rm_recip31(int d) {
    return (d >= 1) ? (0xFFFFFFFFu / static_cast<uint32_t>(d)) : 0u;
}

__device__ __forceinline__ int dl_rm_div_exact(int x, int d, uint32_t magic) {
#if CUPHY_DL_RM_FAST_DIV == 2
    // C 档：**不带**越界兜底。不是因为懒得写，而是这两条不变式在调用点上本来就成立，
    // 且交付支自己已经在依赖它：d = num_Rbs*12，num_Rbs==0 时交付支本身就是**除零 UB**；
    // x 是 QAM 符号下标恒 >=0（负数进去交付支算的已经是错的东西）。
    // 全域证明覆盖 x∈[0,INT_MAX] × d∈[1,3276]（跳变点穷举 1.86e10，反例 0）⇒ 定义域内逐位相同；
    // 定义域外两边同为未定义行为 ⇒ 没有"可观测的行为差"。
    // 附带好处：兜底那条除法不再被编进每个站点 ⇒ 静态条数**真的会降**（B 档它还在，只是运行时不走，
    // 静态门看不见收益，这正是 A/B/C 三档要分开量的原因）。
    const uint32_t xu = static_cast<uint32_t>(x);
    const uint32_t du = static_cast<uint32_t>(d);
    const uint32_t q  = __umulhi(xu, magic);
    return static_cast<int>(q + ((xu - q * du) >= du ? 1u : 0u));
#elif CUPHY_DL_RM_FAST_DIV == 1
    if (x >= 0 && d >= 1) {                        // B/A 档：带越界兜底，越界逐字走交付支的 x/d
        const uint32_t xu = static_cast<uint32_t>(x);
        const uint32_t du = static_cast<uint32_t>(d);
        const uint32_t q  = __umulhi(xu, magic);
        return static_cast<int>(q + ((xu - q * du) >= du ? 1u : 0u));
    }
    return x / d;
#else
    (void)magic;
    return x / d;                                   // 0 档 = 交付支原文（留逃生口子，用于板上 A/B 对照）
#endif
}

"""

DIV_OLD = "int potential_symbol = qam_in_num_qams_per_layer_per_TB / REs_per_OFDM_symbol;"
SIG_RE = re.compile(r"^(\s*)int REs_per_OFDM_symbol, const PdschDmrsParams\* (dmrs_params|__restrict__ dmrs_params),")
DEF_RE = re.compile(r"^(\s*)int REs_per_OFDM_symbol =  dmrs_params->num_Rbs \* CUPHY_N_TONES_PER_PRB;$")
CALL_OLD = "REs_per_OFDM_symbol, dmrs_params, ue_grp_params,"
ANCHOR = "// No precoding for this specific UE. It is possible that other UEs in the cell have precoding enabled."


def expect(n, got, want, what):
    if got != want:
        raise SystemExit(f"[FAIL] {what}: 命中 {got} 处，期望 {want} 处（源码变了，先看清楚再改）")
    print(f"  {what}: {got} 处 OK")


def build(src_lines, variant):
    lines = list(src_lines)
    expect(0, sum(1 for l in lines if DIV_OLD in l), 2, "除法点")
    expect(0, sum(1 for l in lines if SIG_RE.match(l)), 2, "helper 签名")
    expect(0, sum(1 for l in lines if DEF_RE.match(l)), 8, "REs 定义点")
    expect(0, sum(1 for l in lines if CALL_OLD in l), 17, "helper 调用点")
    mode = {"A": "1", "B": "1", "C": "2", "D": "0"}.get(variant)
    if mode is None:
        raise SystemExit("variant 只支持 A / B / C / D")
    magic_arg = "dl_rm_recip31(REs_per_OFDM_symbol)" if variant == "A" else "REs_div_magic"
    hoist = variant in ("B", "C", "D")

    out = []
    for l in lines:
        if l.startswith(ANCHOR):
            out.append(HELPER)
        m = SIG_RE.match(l)
        if m and hoist:
            l = l.replace("int REs_per_OFDM_symbol, const",
                          "int REs_per_OFDM_symbol, uint32_t REs_div_magic, const", 1)
        if DIV_OLD in l:
            l = l.replace(DIV_OLD,
                          "int potential_symbol = dl_rm_div_exact(qam_in_num_qams_per_layer_per_TB, "
                          f"REs_per_OFDM_symbol, {magic_arg});")
        if CALL_OLD in l and hoist:
            l = l.replace(CALL_OLD, "REs_per_OFDM_symbol, REs_div_magic, dmrs_params, ue_grp_params,")
        out.append(l)
        m = DEF_RE.match(l)
        if m and hoist:
            out.append(m.group(1) + "uint32_t REs_div_magic = dl_rm_recip31(REs_per_OFDM_symbol);\n")
    return "".join(out)


def mode_of(v):
    return {"A": "1", "B": "1", "C": "2", "D": "0"}[v]


def main():
    src, outdir = Path(sys.argv[1]), Path(sys.argv[2])
    raw = src.read_text()
    lines = raw.splitlines(keepends=True)
    outdir.mkdir(parents=True, exist_ok=True)
    (outdir / "E_ref.cu").write_text(raw)
    for v in ("A", "B", "C", "D"):
        txt = build(lines, v).replace("CAND6_MODE", mode_of(v))
        (outdir / f"{v}.cu").write_text(txt)
        delta = sum(1 for a, b in zip(raw.splitlines(), txt.splitlines()) if a != b)
        print(f"[OK] {v}.cu  helper 长度 {len(txt.splitlines())} 行（源 {len(raw.splitlines())}）")


if __name__ == "__main__":
    main()
