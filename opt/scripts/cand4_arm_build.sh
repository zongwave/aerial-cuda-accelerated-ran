#!/usr/bin/env bash
# =============================================================================
# cand4_arm_build.sh —— 候选 4（generic 核增量式扰码）一条命令出一臂
#
# 为什么要有这一枚脚本（不是偷懒，是防"静默退化"）：
#   候选 4 的开关注释里写着 `-DCUPHY_INCR_SEQ_THREADS=N`，但本支**没有**动 CMakeLists，
#   所以这个 -D 只能塞进 CMAKE_CUDA_FLAGS。而 configure_repro.sh 已经在 ARGS 里放过一次
#   -DCMAKE_CUDA_FLAGS=<那串 -isystem>，再传一次同名 -D 会被 cmake **后写覆盖前写**
#   ⇒ 轻则丢掉 -isystem 编不过，重则（顺序反过来时）那枚 -D 被丢掉、编出来的还是默认 N=32
#   却自以为是 N=96。所以这里把**已配置好的那棵树**的 CMAKE_CUDA_FLAGS 原样抄来再追加，
#   并在配置后**回查缓存**确认真的带上了这枚 -D，没带上就直接停。
#
# 用法：
#   bash opt/scripts/cand4_arm_build.sh <N> [JOBS]        # 缺省 JOBS=48
#   例：bash opt/scripts/cand4_arm_build.sh 96
# 产物：$REPO/build-c4n<N>/cuPHY/src/cuphy/libcuphy.so + libcuphy_ldpc.so（md5 打屏）
# 参照树：$REPO/build-c4n32（默认构建树；只为抄 flags，不会被改动）
# =============================================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
N="${1:?用法: cand4_arm_build.sh <CUPHY_INCR_SEQ_THREADS> [JOBS]}"
JOBS="${2:-48}"
case "$N" in ''|*[!0-9]*) echo "N 必须是正整数（收到 '$N'）" >&2; exit 2 ;; esac

REF_BUILD="$REPO/build-c4n32"
REF_CACHE="$REF_BUILD/CMakeCache.txt"
[ -f "$REF_CACHE" ] || { echo "缺参照树 $REF_CACHE —— 先跑一次默认构建树（N=32）" >&2; exit 2; }
BASE_FLAGS="$(sed -n 's/^CMAKE_CUDA_FLAGS:STRING=//p' "$REF_CACHE" | head -1)"
[ -n "$BASE_FLAGS" ] || { echo "参照树里抄不到 CMAKE_CUDA_FLAGS ⇒ 别猜，去看 $REF_CACHE" >&2; exit 2; }

BUILD="$REPO/build-c4n$N"
echo "=== cand4 臂：N=$N  BUILD=$BUILD"
echo "    追加 flags = $BASE_FLAGS -DCUPHY_INCR_SEQ_THREADS=$N"
CUDA="${CUDA:-/usr/local/cuda-12.8}" BUILD="$BUILD" JOBS="$JOBS" \
  bash "$SCRIPT_DIR/build_repro.sh" lib \
  "-DCMAKE_CUDA_FLAGS=$BASE_FLAGS -DCUPHY_INCR_SEQ_THREADS=$N"

# ---- 回查：这枚 -D 到底进没进配置（没进去 = 这臂是假的）----
if ! grep -q "CUPHY_INCR_SEQ_THREADS=$N" "$BUILD/CMakeCache.txt"; then
  echo "GATE-FAIL: $BUILD/CMakeCache.txt 里没有 CUPHY_INCR_SEQ_THREADS=$N ⇒ 这臂其实是默认 N，别拿它当 N=$N" >&2
  exit 3
fi
echo "GATE-OK: 缓存里确认 CUPHY_INCR_SEQ_THREADS=$N"
md5sum "$BUILD/cuPHY/src/cuphy/libcuphy_ldpc.so" 2>/dev/null || true
if [ "$N" != 32 ] && [ -f "$REF_BUILD/cuPHY/src/cuphy/libcuphy_ldpc.so" ]; then
  a=$(md5sum "$REF_BUILD/cuPHY/src/cuphy/libcuphy_ldpc.so" | cut -d' ' -f1)
  b=$(md5sum "$BUILD/cuPHY/src/cuphy/libcuphy_ldpc.so" | cut -d' ' -f1)
  [ "$a" != "$b" ] || echo "⚠ N=$N 与 N=32 的 libcuphy_ldpc.so md5 相同 ⇒ 参数八成没生效（或它本来就不敏感），先查 SASS 再上板" >&2
fi
