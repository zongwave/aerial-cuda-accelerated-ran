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

# --- 门 b：cuphy.map 里不得再留 S2 fuse 导出（26-3 迁移后端点）-----------------------------
# 旧基（26-2）这扇门要求 .dynsym 里**恰好 2 枚** S2 fuse 旋钮（交付态 pusch_rx 跨库调它们）。
# 26-3 上 S2 融合簇整体没有落点（channel_eq.cu 已还原成上游原样，宿主侧门控也已回退，
# 见 "rebase 26-3 排雷①"）⇒ 判据反向：**命中必须为 0**。留着导出 = 导出了没有定义体的符号，
# 也会让下一个人以为融合路径还在。
# ⚠ 假绿警告：**CMake 不把 .map 当链接依赖**，改过 cuPHY/src/cuphy/cuphy.map 之后
#    cmake --build 只会打印 "Built target cuphy" 而**不重链**，这一门读到的还是旧 .dynsym。
#    动过 map 必须手跑一次重链再判这门：
#      cd $BUILD/cuPHY/src/cuphy && bash CMakeFiles/cuphy.dir/link.txt
#    （$LINK_TXT）
echo "--- gate b: cuphy.map 不得残留 S2 fuse 导出（26-3 基：要求 0）---"
nmap="$(nm -D --defined-only "$LIB_CUPHY" | { grep -cE 'cuphySetRmFuse|cuphyGetRmFuseDelta|cuphyGetRmScatDbg|cuphyGetRmLast' || true; })"
echo "    .dynsym 命中 = $nmap（要求 0）  链接行：$LINK_TXT"
if [ "${nmap:-0}" -ne 0 ]; then
  echo "FAIL(b): 命中 $nmap ≠ 0 ⇒ cuphy.map 还留着 S2 fuse 导出，而 26-3 基上已经没有它们的定义体" >&2
  echo "        （要么就是改了 map 但**没重链**：CMake 视 .map 为非依赖，只会 'Built target cuphy'。" >&2
  echo "          手跑上面那行 link.txt 再判。）" >&2
  rc=1
fi

# --- 门 d：依赖树纯净性（硬门）----------------------------------------------------
# 要防的是**依赖搜索命中 conda**（12-23 实际后果：conda 自带 fmt=v11 与前缀树的 v10 混进
# 同一个 so ⇒ 报出来是 fmtlog.h 里 "arg_mapper is not a member of fmt::v11::detail" 这种
# 与真实改动毫无关系的天书）。configure_repro.sh 已负责剔除 CONDA_*，这道门是兜底：
# 有人绕过脚本直接 cmake，也必须在这里被拦下，而不是让产物带着混版本出门。
#
# ⚠ 有一类 conda 路径**不是**污染，别误杀（12-23 实测踩到，差点把这扇门整个关掉）：
#   $PYBIN 那棵 venv 本身就是**用 miniconda 的 python 建的**（pyvenv.cfg 里 home=~/miniconda3/bin），
#   所以凡是要 CPython 头的 target —— 26-3 的 gpu3GPPChan nanobind 模块 —— 必然带
#   ~/miniconda3/include/python3.13。那是"**解释器自己的头**"，跟 find_package 命中 conda 依赖
#   是两回事，而且它**不在交付面上**（交付只要 libcuphy / libcuphy_ldpc / cubb_gpu_test_bench，
#   这三枚的 flags.make 实测 conda 命中 = 0）。
#   ⇒ 白名单只放这一条**精确**路径（向 PYBIN 自己问 sysconfig include，不硬编码版本号），
#     其余任何 conda 路径一律硬 FAIL；交付面的 target 连这条白名单都不许出现。
#   交付配方里默认连那个 python 模块都不生成（configure_repro.sh 的
#   ACAR_GPU3GPPCHAN_BUILD_NANOBIND=OFF），所以正常树应当 0 命中；出 WARN 就说明有人打开了它，
#   照实看是哪几个 target，别当成"构建坏了"。
echo "--- 门 d：依赖树纯净性（交付面不得混入 conda 依赖；CPython 自带头单列）"
PYBIN="${PYBIN:-$HOME/wzong/venvs/oran/bin/python}"
PYINC=""
if [ -x "$PYBIN" ]; then
  PYINC="$("$PYBIN" -c 'import sysconfig;print(sysconfig.get_paths()["include"])' 2>/dev/null || true)"
fi
echo "    解释器 $PYBIN  ⇒  CPython 头 $PYINC（仅此一条进白名单）"
bad=""; warned=""; ndeliv=0; nflags=0
while IFS= read -r f; do
  [ -n "$f" ] || continue
  nflags=$((nflags+1))
  hits="$(grep -o -E '[[:graph:]]*conda[[:graph:]]*' "$f" 2>/dev/null | sort -u || true)"
  [ -n "$hits" ] || continue
  # 比白名单前先剔掉 -I 前缀：flags.make 里同一枚目录可能写成
  # `-I/path`、`-isystem /path` 或裸路径（nanobind 那两枚就是裸的），三种都得认。
  if [ -n "$PYINC" ]; then
    hits="$(printf '%s\n' "$hits" | sed 's/^-I//' | grep -v -F -x -- "$PYINC" || true)"
  else
    hits="$(printf '%s\n' "$hits" | sed 's/^-I//' || true)"
  fi
  [ -n "$hits" ] || { warned="${warned}${f}"$'\n'; continue; }
  bad="${bad}${f}"$'\n        '="$(printf '%s\n' "$hits" | paste -sd' ')"$'\n'
done < <(find "$BUILD" -name flags.make 2>/dev/null | sort)
ndeliv="$(find "$BUILD" -path '*/cuPHY/*' -name flags.make 2>/dev/null | wc -l)"
if [ -n "$bad" ]; then
    echo "FAIL: 有 target 的编译参数里混进了 conda **依赖**路径（不是解释器自带头）："
    printf '%s' "$bad" | sed 's#^#        #' | head -20
    echo "  修法：用 opt/scripts/configure_repro.sh 重新配置（它会剔除 CONDA_*），"
    echo "        并**换一个新的 BUILD 目录**重配 —— 旧 cache 已把 conda 路径记进 *_INCLUDE_DIR，"
    echo "        光改环境变量不清 cache 没用。"
    rc=1
else
    echo "PASS: $nflags 个 target 的编译参数均未混入 conda 依赖（其中交付面 cuPHY 侧 $ndeliv 个）"
    if [ -n "$warned" ]; then
        echo "WARN: 以下 target 只带了\$PYBIN 解释器自己的 CPython 头（conda 建的 venv ⇒ 必然如此，非污染）："
        printf '%s' "$warned" | sed 's#^#        #' | head -6
        echo "      交付配方本不该生成它们 ⇒ 检查顶层 ENABLE_GPU3GPPCHAN_PYTHON（缺省 ON）/ ENABLE_PYAERIAL 是否被打开。"
    fi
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
=== 运行期：零环境变量（26-3 基口径）===
  本基上**没有** S2_FOLD / S2_THIN_GX1 / S2_NO_FUSE 这三个旋钮 —— S2 融合簇在 26-3 上还没有
  落点（channel_eq.cu 与上游逐字节相同），设了也没人读；run_cmcc_bench.sh 照旧拒绝它们，
  是为了防止把旧基（prebase-26r2-1223）的跑分环境原样搬过来。
  CRC_PREP_MIN 在 26-3 上是**缺省 0 且无消费点**（optN/optU 被上游 aligned/consumeSegments 取代，
  见 "rebase 26-3 排雷②"）。
  仍然是"缺省即交付态"的编译期开关：CUPHY_PUSCH_RX_PDBG=0、CRC_DL_FP=0、CRC_FOLD_PREPARE=0、
  CRC_PREP_MIN=0、CUPHY_DL_CRC_CB_SEG=0、ALGO1219K_ET_PROBE/LAG/MIN=2/1/3、
  OPT1218 helper 塌缩（挂在上游 bufferGridDim 上）。
  跑 bench 依然**不要注入任何开关**；做 A/B 负对照时才临时设，且要在记录里写明是负对照。
NOTE
exit "$rc"
