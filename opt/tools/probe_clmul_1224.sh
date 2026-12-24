#!/usr/bin/env bash
# probe_clmul_1224.sh —— 回答一个会反复被问的问题：**"gold32 那 31 步标量展开，是不是把 CLMAD 打开就好了？"**
# 答案（12-24 实测，`.30`）：**编不出来**。本脚本把这件事变成任何人一条命令能重跑的证据。零板窗。
#
# 背景：cuPHY/src/cuphy/descrambling/descrambling.cuh 的 mulModPoly31LUT 有一条
#   `#if CUPHY_CLMAD_AVAILABLE` 的进位无乘快路；宏本身要求 CUDA ≥ 13.3，且构建配置里另有
#   `-DCUPHY_CLMAD_BUILD_ENABLED=0`。就算把这两道都打开，还要 ptxas 认识这条指令才算数 —— 这一步以前没人验过。
# 判读：打印 OK 的格子才叫"这条指令在这台工具链 + 这个 arch 上可用"；ERROR 表示 ptxas 连名字都不认。
set -uo pipefail
NVCC="${NVCC:-nvcc}"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
echo "# nvcc = $NVCC ($($NVCC --version 2>/dev/null | awk '/release/{print $NF}'))"
for asm in 'clmul.lo.u32 %0, %1, %2;|r|r|r|uint32_t' \
           'clmul.hi.u32 %0, %1, %2;|r|r|r|uint32_t' \
           'clmad.lo.u64 %0, %1, %2, 0x0;|l|l|l|uint64_t'; do
  IFS='|' read -r ins pa pb pc ty <<<"$asm"
  for arch in sm_89 sm_90 sm_100; do
      printf '#include <cstdint>\n__global__ void k(const %s* a, const %s* b, %s* o){\n  %s c; asm volatile("%s" : "=%s"(c) : "%s"(a[threadIdx.x]), "%s"(b[threadIdx.x]));\n  o[threadIdx.x]=c; }\n' \
      "$ty" "$ty" "$ty" "$ty" "$ins" "$pa" "$pb" "$pc" > "$WORK/t.cu"
    if out=$("$NVCC" -arch=$arch -cubin -o "$WORK/t.cubin" "$WORK/t.cu" 2>&1); then
      printf "  %-18s %-7s OK      （可用）\n" "${ins%% *}" "$arch"
    else
      printf "  %-18s %-7s ERROR   %s\n" "${ins%% *}" "$arch" "$(echo "$out" | grep -m1 -oE "(Not a name of any known instruction: '[^']*'|not supported on|Error [0-9]+|target .sm_[0-9]+.* does not)")"
    fi
  done
done
