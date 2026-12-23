#!/usr/bin/env bash
# dlrm_probe_1223.sh —— 在 .30 本地把 dl_rate_matching.cu 单独编一次，取
#   ① fused_dl_rm_and_modulation<0> 的寄存器数（**>56 就把 4 block/SM 打成 3，直接判死**）
#   ② spill（必须 0）
#   ③ 该核的静态 SASS 指令数 + gold32 那段（IMAD/LOP3/SHF 密集、带 BREV 的连续块）的条数
# 目的：把"指令数有没有降"这道门放在**不占板窗**的地方先过一遍；板上只留 golden 与 ncu。
# 用法：bash dlrm_probe_1223.sh [输出.o]      （默认 /tmp/dlrm_probe.o）
# 依赖：/home/ft/wzong/workspace/repro-clone1223-2132/build-repro 里现成的 includes_CUDA.rsp 与 LUTS
set -euo pipefail
TREE=${TREE:-/home/ft/wzong/workspace/upstream/aerial-cuda-accelerated-ran}
REPRO=${REPRO:-/home/ft/wzong/workspace/repro-clone1223-2132}
OUT=${1:-/tmp/dlrm_probe.o}
LAB=/tmp/dlrm_probe_lab
mkdir -p "$LAB"
sed "s#$REPRO/cuPHY#$TREE/cuPHY#g" \
  "$REPRO/build-repro/cuPHY/src/cuphy/CMakeFiles/cuphy_ldpc.dir/includes_CUDA.rsp" > "$LAB/inc.rsp"
NVCC=${NVCC:-/usr/local/cuda-12.8/bin/nvcc}   # 与板上一致的 12.8：clmad 在这条链上不可用
"$NVCC" -forward-unknown-to-host-compiler -DAERIAL_METRICS -DAERIAL_SDK_VERSION='"probe"' \
  -DCUPHY_CLMAD_BUILD_ENABLED=0 -DCUPHY_LDPC_SPLIT_DUMP_KERNELS=0 -DENABLE_20C -DENABLE_L2_SLT_RSP \
  -DENABLE_SCHED_FIFO_ALL_RT -DFORCE_SLEEP_OF_L2A_MSG_THREAD -DNVIPC_FMTLOG_ENABLE \
  -DUSE_PUSCH_PER_UE_PREQ_NOISE_VAR=1 -Dcuphy_ldpc_EXPORTS -Dgsl_CONFIG_DEFAULTS_VERSION=1 \
  --options-file "$LAB/inc.rsp" -isystem /home/ft/acar-prefix/include \
  -isystem /home/ft/acar-src/cutlass-3.8.0/include -isystem /home/ft/acar-prefix-trt/usr/include/aarch64-linux-gnu \
  -O3 -DNDEBUG -std=c++17 "--generate-code=arch=compute_89,code=[sm_89]" -Xcompiler=-fPIC \
  --options-file /dev/null -march=armv8.2-a --cudart static --threads 0 --expt-relaxed-constexpr \
  -lineinfo --ptxas-options=-v -x cu -c "$TREE/cuPHY/src/cuphy/dl_rate_matching/dl_rate_matching.cu" \
  -o "$OUT" 2>&1 | tee "$LAB/log.txt" | grep -A2 "fused_dl_rm_and_modulationILb0E" | grep -E "registers|spill|smem" || true
# 静态指令数：把目标核的 SASS 抠出来数
"$NVCC" -arch=sm_89 -cubin -o /dev/null /dev/null 2>/dev/null || true
cuobjdump -sass "$OUT" > "$LAB/sass.txt" 2>/dev/null || true
python3 "$(dirname "$0")/dlrm_sass_summary_1223.py" "$LAB/sass.txt"
