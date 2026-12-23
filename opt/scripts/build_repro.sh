#!/usr/bin/env bash
# =============================================================================
# build_repro.sh —— 一条命令走完 configure → build → 验收门，产物 md5 打屏
#
# 用法：
#   bash opt/scripts/build_repro.sh [lib|bench] [追加给 configure_repro.sh 的 cmake 参数...]
#   （缺省 bench；lib 只出两颗库，bench 连 cubb_gpu_test_bench 一起出）
#   可覆盖：BUILD（默认 $PWD/build-repro，必须与 configure 那次一致） JOBS（默认 nproc）
#           （从仓库根跑 = $REPO/build-repro，即 opt/scripts/run_cmcc_bench.sh 的缺省构建树，两边要对上）
#           DELIVERED_LDPC=/path/to/交付/libcuphy_ldpc.so  → 顺带跑一次对交付的逐核普查
#
# 验收门（任一硬门不过 = 非 0 退出并说明原因）：
#   a. bench harness 干净：strings 里 'PDBG]' 计数必须 0
#   b. cuphy.map 白名单那格：nm -D libcuphy.so 里两枚 S2 fuse 旋钮必须恰好 2
#   c. 逐核 SASS 普查（NOTE，软门）：核数应与交付同量级 361 颗
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"

TARGET="${1:-bench}"
case "$TARGET" in
  lib|bench) ;;
  *) echo "build_repro: 参数只能是 lib 或 bench（收到 '$TARGET'）" >&2; exit 2 ;;
esac
shift || true

BUILD="${BUILD:-$PWD/build-repro}"
case "$BUILD" in /*) ;; *) BUILD="$PWD/$BUILD" ;; esac      # 定死绝对路径，两步共用同一棵
JOBS="${JOBS:-$(nproc)}"
CUDA="${CUDA:-/usr/local/cuda-12.8}"
export BUILD TARGET

cd "$REPO"                                                  # 下面一律用仓库内相对路径

LIB_DIR="cuPHY/src/cuphy"
LIB_CUPHY="$BUILD/$LIB_DIR/libcuphy.so"
LIB_LDPC="$BUILD/$LIB_DIR/libcuphy_ldpc.so"
BENCH_EXE="$BUILD/testBenches/cubb_gpu_test_bench/cubb_gpu_test_bench"
LINK_TXT="$BUILD/$LIB_DIR/CMakeFiles/cuphy.dir/link.txt"

echo "=== [1/4] configure (TARGET=$TARGET BUILD=$BUILD) ==="
bash "$SCRIPT_DIR/configure_repro.sh" "$@"

echo "=== [2/4] build (-j $JOBS) ==="
if [ "$TARGET" = lib ]; then
  cmake --build "$BUILD" --target cuphy cuphy_ldpc -j "$JOBS"
else
  cmake --build "$BUILD" --target cubb_gpu_test_bench -j "$JOBS"
fi

echo "=== [3/4] 产物 md5 ==="
# 六件 md5 是**有条件的**指纹（BUILD_REPRO.md ②的适用前提）：它只对"本次真正用的那套工具链"成立。
# 12-22 实测踩过：provenance 档案里从 PATH 抄来 nvcc=V13.0.88，而 build.make 里用的其实是
# /usr/local/cuda-12.8/bin/nvcc ⇒ 后来的人拿档案一对，得出"这堆 md5 是 13.0 编的"这个错结论。
# 所以 md5 之前先把**真用的**工具链打出来，PATH 上版本不同就单独警示。
echo "--- 工具链自证（md5 等式的前提）---"
echo "    CMakeCache CMAKE_CUDA_COMPILER = $(grep -m1 '^CMAKE_CUDA_COMPILER' "$BUILD/CMakeCache.txt" 2>/dev/null | cut -d= -f2-)"
for t in nvcc ptxas; do
  v="$("$CUDA/bin/$t" --version 2>/dev/null | { grep -oE 'release [0-9.]+' || true; })"
  echo "    $t（本次用的 = \$CUDA/bin）     $CUDA: ${v:-缺失}"
  pv=""
  if command -v "$t" >/dev/null 2>&1; then
    pv="$("$t" --version 2>/dev/null | { grep -oE 'release [0-9.]+' || true; })"
  fi
  if [ -n "$pv" ] && [ "$pv" != "$v" ]; then
    echo "    WARN: PATH 上的 $t 是 ${pv}，**不是**本次用的那个 ⇒ 别把 PATH 版本抄进 provenance 档案"
  fi
done
for f in "$LIB_CUPHY" "$LIB_LDPC"; do
  [ -f "$f" ] || { echo "FAIL: 缺产物 $f（configure/build 有一步没出东西）" >&2; exit 4; }
done
md5sum "$LIB_CUPHY" "$LIB_LDPC"
if [ "$TARGET" = bench ]; then
  [ -f "$BENCH_EXE" ] || { echo "FAIL: 缺 bench 可执行 $BENCH_EXE" >&2; exit 4; }
  md5sum "$BENCH_EXE"
fi

echo "=== [4/4] 验收门 ==="
rc=0

# --- 门 a：harness 必须干净（[PDBG] 是我们自己 12-19 加的调试打印，留在 PUSCH worker
#     关键路径上，属测量工装开销；它在 bench 侧 libcuphy_channels.a 里，不在两颗库内）---
#     现在它由编译期开关 CUPHY_PUSCH_RX_PDBG 兜住（pusch_rx.cpp 默认 0 ⇒ 默认构建就干净，
#     传 -DCUPHY_PUSCH_RX_PDBG=1 才会把打印编回来，那是调试档，别混进复现口径）。
echo "--- gate a: bench harness 无 [PDBG] 打印 ---"
if [ "$TARGET" = bench ]; then
  npdb="$(strings "$BENCH_EXE" | { grep -c 'PDBG]' || true; })"
  echo "    PDBG] 计数 = $npdb（要求 0）"
  if [ "${npdb:-1}" -ne 0 ]; then
    echo "FAIL(a): bench 里还有 $npdb 处 [PDBG] ⇒ 这不是干净 harness，墙钟数不可比。" >&2
    echo "        出处是 pusch_rx.cpp 的每 launch stderr 打印；要么用不带它的对象，要么本轮作废。" >&2
    rc=1
  fi
else
  echo "NOTE: TARGET=lib 不出 bench，门 a 跳过（要验 harness 请用 bench 树）"
fi

# --- 门 b：cuphy.map 导出白名单（交付态 pusch_rx 跨库调这两枚，白名单漏了 bench 链不动）---
# ⚠ 假绿/假红警告：**CMake 不把 .map 当链接依赖**，改过 cuPHY/src/cuphy/cuphy.map 之后
#    cmake --build 只会打印 "Built target cuphy" 而**不重链**，这一门读到的还是旧 .dynsym。
#    动过 map 必须手跑一次重链再判这门：
#      cd $BUILD/cuPHY/src/cuphy && bash CMakeFiles/cuphy.dir/link.txt
#    （$LINK_TXT）
echo "--- gate b: cuphy.map 白名单导出 cuphySetRmFuseDelta / cuphyGetRmScatDbg ---"
nmap="$(nm -D --defined-only "$LIB_CUPHY" | { grep -cE 'cuphySetRmFuseDelta|cuphyGetRmScatDbg' || true; })"
echo "    .dynsym 命中 = $nmap（要求 2）  链接行：$LINK_TXT"
if [ "${nmap:-0}" -ne 2 ]; then
  echo "FAIL(b): 命中 $nmap ≠ 2 ⇒ 要么 cuphy.map 少了这两枚导出，要么改了 map 但**没重链**" >&2
  echo "        （CMake 视 .map 为非依赖，只会 'Built target cuphy'）。手跑上面那行 link.txt 再判。" >&2
  rc=1
fi

# --- 门 c：逐核 SASS 指令数普查（NOTE 软门，不当硬失败）------------------------------------
# 工具 CLI： opt/tools/sassmulti.py A.so B.so ...（多份产物对拍，只列指令数不同/缺失的核，
#            末行打印 kernels_total=<N> differing=<M>；它硬编码 /usr/local/cuda-12.8/bin/cuobjdump，
#            CUDA_HOME 不是 12.8 时按 PATH 里的 cuobjdump 自行改工具或忽略这门）。
# 期望值（opt/BUILD_REPRO.md + HANDOFF (90)）：单份产物 **361 颗核**；与交付库对拍
#            **differing=1**，且唯一那一条必须能归因到 sp4 DL CB-CRC
#            （crcDownlinkPdschCodeBlocksKernel 1120 → 1472）。归不了因的差异 = 版本问题，
#            先查 toolchain（交付 ldpc 的真实 ptxas 是 12.6，不是 12.8），别先谈"环境/掉频"。
# 实测：单份 30MB ldpc.so 普查约 60s（.30 上 cuobjdump -sass 单线程），这门是分钟级不是秒级。
echo "--- gate c: 逐核 SASS 普查（NOTE） ---"
if [ -x "$CUDA/bin/cuobjdump" ]; then
  if out="$(python3 opt/tools/sassmulti.py "$LIB_LDPC" 2>&1)"; then
    echo "$out" | tail -n 3
  else
    echo "NOTE(c): 普查没跑成（不影响交付判据，但要单独查）：$(echo "$out" | tail -n 1)"
  fi
  if [ -n "${DELIVERED_LDPC:-}" ] && [ -f "$DELIVERED_LDPC" ]; then
    echo "    对交付普查：$DELIVERED_LDPC（期望 kernels_total=361，differing=7 且下面 7 行全落在已归因名单内）"
    echo "      名单：1 颗有意差 = sp4 downlinkPdschCodeBlocks 1120→1472（交付那颗没带上）；"
    echo "            6 颗 = 两颗 allreg TU 在交付侧由 ptxas 12.6 编、本仓库缺省 12.8（见 BUILD_REPRO.md 第 8 格）"
    echo "      ⇒ differing 大于 7 或出现名单外的核名，才是真复现偏差，要停下来查"
    python3 opt/tools/sassmulti.py "$DELIVERED_LDPC" "$LIB_LDPC" | tail -n 8 || \
      echo "NOTE(c): 与交付对拍失败（toolchain 或路径问题），这门只作提示"
  else
    echo "    NOTE: 未设 DELIVERED_LDPC，只做了自身核数普查；对交付的门请设 DELIVERED_LDPC=<交付目录>/libcuphy_ldpc.so"
  fi
else
  echo "NOTE(c): 找不到 $CUDA/bin/cuobjdump ⇒ 跳过普查（sassmulti.py 硬编码该路径）"
fi

# --- 收尾：运行期口径提示 ---------------------------------------------------------------
cat <<'NOTE'
=== 运行期：零环境变量 ===
  S2_FOLD / S2_THIN_GX1 / CRC_PREP_MIN / S2_NO_FUSE 现在都是**仓库默认值**
  （channel_eq.cu / rate_matching.cu / crc.cu / pusch_rx.cpp 的缺省分支就是交付态口径）。
  跑 bench **不要再注入**这些变量 —— 注入一次就等于把口径重新挂回环境上，
  下一个人 clone 下来不复现。只有做 A/B 负对照时才临时设（S2_FOLD=0 / S2_THIN_GX1=0 /
  CRC_PREP_MIN=0 / S2_NO_FUSE=1），且要在记录里写明是负对照。
NOTE
exit "$rc"
