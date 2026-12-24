#!/usr/bin/env bash
# =============================================================================
# cand4_off_build.sh —— 出候选 4 的**关臂**（-DCUPHY_INCR_SCRAMBLING=0）
#
# 这枚脚本存在的唯一理由：A/B 要有根。
#   候选 4 声称"关掉开关就逐字回到交付件"。这句话要么被机器证明，要么不许说。
#   所以这里不是"编一版关臂"就完事，而是加两道门，**硬门是 SASS 全等，不是 md5**：
#     GATE-2（NOTE）  md5 与交付件比对 —— 只有**同一个构建目录**才可能相等（见下）
#     GATE-3（硬门）  opt/tools/so_sass_equal_1224.py 逐核逐指令全等（device 码层面"关掉就是交付件"）
#   GATE-3 不成立 ⇒ 这臂不是干净的对照（多半是 descrambling.cuh 新增的 __device__ 函数
#   在关态下仍被 nvcc 发进 cubin），此时**不许**拿它当 A/B 基线，先查 SASS 差集。
#
# ⚠ 为什么 md5 从硬门降级成 NOTE（12-24 08:1x 实测，`.30`，档案 logs/tipctrl_gate_1224.log）：
#   把**交付支 tip 原样**（未加任何 -D）在**另一个构建目录** `build-tipctrl` 里重建，
#   两枚 .so 的 md5 与交付档案**不等**（aba86ee5 / 60c83423 vs e5db91ea / 639ca66a），
#   但逐核逐指令门 **361/361 + 1082/1082 全同（RC=0）**。
#   ⇒ .so 里嵌了构建目录绝对路径（RPATH + 上百条 /home/... 字符串，交付件嵌的是
#     `airan/build-clone1222b`），**跨目录 md5 等式在物理上就不可能成立**。
#   所以"clone 编译即复现"这句话里那条 md5 等式**只对同一构建路径成立**；
#   跨目录复现的判据一律用 GATE-3（SASS 逐指令）+ 位级 golden，不要用 md5。
#
# flags 的抄法与 cand4_arm_build.sh 同一个理由：configure_repro.sh 已经放过一次
# -DCMAKE_CUDA_FLAGS，再传同名 -D 会被 cmake 后写覆盖 ⇒ 从**已配置好的参照树**原样抄来再追加。
#
# 用法：bash opt/scripts/cand4_off_build.sh [JOBS]           缺省 JOBS=48
#       DELIVERED_DIR=/path/to/E bash opt/scripts/cand4_off_build.sh
# =============================================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
JOBS="${1:-48}"

REF_BUILD="$REPO/build-c4n32"
REF_CACHE="$REF_BUILD/CMakeCache.txt"
[ -f "$REF_CACHE" ] || { echo "缺参照树 $REF_CACHE —— 先跑一次默认构建树（N=32）" >&2; exit 2; }
BASE_FLAGS="$(sed -n 's/^CMAKE_CUDA_FLAGS:STRING=//p' "$REF_CACHE" | head -1)"
[ -n "$BASE_FLAGS" ] || { echo "参照树里抄不到 CMAKE_CUDA_FLAGS ⇒ 别猜，去看 $REF_CACHE" >&2; exit 2; }

# 交付参照件（缺省用本机 .so 归档里那两枚，md5 前缀先自证再比对）
DELIVERED_DIR="${DELIVERED_DIR:-/home/ft/wzong/workspace/airan/optwork}"
DEL_CUPHY="${DEL_CUPHY:-$DELIVERED_DIR/cand1_sass_1223/libcuphy_E.so}"
DEL_LDPC="${DEL_LDPC:-$DELIVERED_DIR/cand3_1224/libcuphy_ldpc_E.so}"
for f in "$DEL_CUPHY" "$DEL_LDPC"; do
  [ -f "$f" ] || { echo "缺交付参照件 $f —— 用 DEL_CUPHY/DEL_LDPC 指过来，别跳过这道门" >&2; exit 2; }
done

BUILD="$REPO/build-c4off"
echo "=== cand4 关臂：CUPHY_INCR_SCRAMBLING=0  BUILD=$BUILD"
echo "    追加 flags = $BASE_FLAGS -DCUPHY_INCR_SCRAMBLING=0"
CUDA="${CUDA:-/usr/local/cuda-12.8}" BUILD="$BUILD" JOBS="$JOBS" \
  bash "$SCRIPT_DIR/build_repro.sh" lib \
  "-DCMAKE_CUDA_FLAGS=$BASE_FLAGS -DCUPHY_INCR_SCRAMBLING=0"

# ---- 门 1：这枚 -D 到底进没进配置（没进去 = 这臂其实是开臂）----
if ! grep -q "CUPHY_INCR_SCRAMBLING=0" "$BUILD/CMakeCache.txt"; then
  echo "GATE-FAIL: $BUILD/CMakeCache.txt 里没有 CUPHY_INCR_SCRAMBLING=0 ⇒ 这臂其实是开臂" >&2
  exit 3
fi
echo "GATE-1 OK: 缓存里确认 CUPHY_INCR_SCRAMBLING=0"

# ---- 门 2：md5（NOTE，不是硬门；只有同目录重建才可能相等）----
LIB_DIR="cuPHY/src/cuphy"
rc=0
SAME_BUILD_DIR=1
for pair in "libcuphy.so:$DEL_CUPHY" "libcuphy_ldpc.so:$DEL_LDPC"; do
  mine="$BUILD/$LIB_DIR/${pair%%:*}"; ref="${pair##*:}"
  [ -f "$mine" ] || { echo "GATE-FAIL: 没产出 $mine" >&2; rc=1; continue; }
  a="$(md5sum "$mine" | cut -d' ' -f1)"; b="$(md5sum "$ref" | cut -d' ' -f1)"
  if [ "$a" = "$b" ]; then
    echo "GATE-2 OK   ${pair%%:*}  $a  == 交付件（同目录重建才会这样）"
  else
    echo "GATE-2 NOTE ${pair%%:*}  关臂=$a  交付件=$b"
    echo "            跨构建目录 md5 不等是**预期**（.so 嵌了构建目录路径）⇒ 不作判定，看 GATE-3。"
    SAME_BUILD_DIR=0
  fi
done

# ---- 门 3：逐核逐指令 SASS 全等（这才是"关掉就是交付件"的硬门）----
SASS_EQ="$REPO/opt/tools/so_sass_equal_1224.py"
[ -f "$SASS_EQ" ] || { echo "GATE-FAIL: 缺 $SASS_EQ ⇒ 没有硬门就不许出关臂" >&2; exit 5; }
for pair in "libcuphy.so:$DEL_CUPHY" "libcuphy_ldpc.so:$DEL_LDPC"; do
  mine="$BUILD/$LIB_DIR/${pair%%:*}"; ref="${pair##*:}"
  [ -f "$mine" ] || continue
  if python3 "$SASS_EQ" "$ref" "$mine" | tail -3; then
    echo "GATE-3 OK   ${pair%%:*}  与交付件逐指令全同 ⇒ A/B 有根"
  else
    echo "GATE-3 FAIL ${pair%%:*}  关臂 device 码不等于交付件 ⇒ A/B 没根，别上板" >&2
    rc=4
  fi
done
[ "$SAME_BUILD_DIR" = 0 ] && echo "（提示：本轮 md5 与交付件不等只说明构建目录不同；复现判据 = GATE-3 + 位级 golden）"
exit $rc
