#!/usr/bin/env bash
# =============================================================================
# configure_repro.sh —— 复现用 cuPHY configure 配方（从工作区外的手写命令烤进仓库）
#
# 来源（逐条对齐，未凭记忆增删）：
#   * 工作区外 airan/scripts/configure-1222.sh（库树）/ configure-1222u.sh（bench 树）
#   * 两棵树实际生效值 airan/build-1222/CMakeCache.txt 与 airan/build-1222u/CMakeCache.txt
# 口径背景见 opt/BUILD_REPRO.md 与 HANDOFF (90)：12-21~12-22 三次事故的正根都是
# "优化只活在一条手写命令行上，从未进仓库"，所以这条命令行本身必须进仓库。
#
# 用法（缺省 TARGET=bench）：
#   TARGET=lib   bash opt/scripts/configure_repro.sh          # 等价 build-1222  库树
#   TARGET=bench bash opt/scripts/configure_repro.sh          # 等价 build-1222u bench 树
#   BUILD=/tmp/x TARGET=lib bash opt/scripts/configure_repro.sh -DFOO=BAR   # 末尾参数原样追加给 cmake
#
# 可覆盖变量（全部 ${VAR:-默认} 形式）：
#   SRC（默认=本脚本上两级=仓库根）PREFIX(~$HOME/acar-prefix) PREFIX_TRT(~$HOME/acar-prefix-trt)
#   CUTLASS(~$HOME/acar-src/cutlass-3.8.0/include) CUDA(/usr/local/cuda-12.8) CUPTI_LIB(自动探测)
#   FMTLOG(~$HOME/acar-src/fmtlog-2.0.0) PROJECT_INCLUDE(仓库内 opt/cmake/inject.cmake)
#   BUILD($PWD/build-repro) PYBIN(~$HOME/wzong/venvs/oran/bin/python)
#   TARGET(lib|bench) BENCH_LINK_FLAGS(-Wl,--allow-shlib-undefined)
#
# ⚠⚠ 硬性约定：本脚本内绝不出现下列编译期定义，也拒绝调用方从命令行追加 ——
#       OPT1221_*（如 OPT1221_T0PREFIX） / CRC_FOLD_PREPARE / CRC_PREP_MIN / CUPHY_DL_CRC_CB_SEG
#   原因：这四类定义**已烤进源码默认值**（cuPHY/src/cuphy/crc/crc.cu 里的 #ifndef 兜底，
#   S2_* 那几个则是 getenv 的缺省分支）。命令行再传一次 = 凭空造出**第二个真值**：
#   一旦命令行值与源码默认值不一致，仓库里读到的代码就不再是二进制里跑的代码，
#   而这正是当年"文本没丢、丢的是编译参数"那三次事故的形状。要回退请单独建树用
#   源码里写明的逃生口子，不要混进这条复现口径（opt/BUILD_REPRO.md 的验收门也会失效）。
#
# 另两条沿用原配方的环境坑（原样抄录，别删）：
#   * 漏掉 -DDOCA_* 时 configure 照样"通过"，但 FindPkgConfig 落到 acar-prefix/doca-stub
#     （INCLUDEDIR/LIBDIR 为空），编译期才炸 doca_gpunetio.h 找不到 + 链接期 "/libdoca_gpunetio.a" 前缀为空。
#     本配方走 cuPHY 核心树（toolchains/native），不启 FH 栈；若要 cuPHY-CP 另见 configure-acar-cp.sh。
#   * acar-prefix 里 libsz.so 等是指向 ~/acar-prefix-szip 的绝对 symlink，
#     新机 rsync acar-prefix 时必须连 acar-prefix-szip 一起拷，否则 -lsz 断链。
# =============================================================================
set -euo pipefail

# ---- 路径：全部允许环境变量覆盖 --------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SRC:-$(cd "$SCRIPT_DIR/../.." && pwd)}"          # 仓库根（opt/scripts/ 的上两级）
PREFIX="${PREFIX:-$HOME/acar-prefix}"                   # 无 root 依赖包树
PREFIX_TRT="${PREFIX_TRT:-$HOME/acar-prefix-trt}"        # TensorRT 单独一棵
CUTLASS="${CUTLASS:-$HOME/acar-src/cutlass-3.8.0/include}"
FMTLOG="${FMTLOG:-$HOME/acar-src/fmtlog-2.0.0}"            # inject.cmake 靠它做 fmtlog-shared/-static 两个 target
# 注入配方（gsl_CONFIG_DEFAULTS_VERSION=1 + fmtlog target + imported 提升 GLOBAL）都在里面。
# 12-22 起默认用**仓库内**那份 opt/cmake/inject.cmake；历史原件在 $PREFIX/cmake/inject.cmake，
# 想比对可 PROJECT_INCLUDE=$HOME/acar-prefix/cmake/inject.cmake 显式指回去（两边语义应等价）。
PROJECT_INCLUDE="${PROJECT_INCLUDE:-$SCRIPT_DIR/../cmake/inject.cmake}"
PROJECT_INCLUDE="${PROJECT_INCLUDE/#\~/$HOME}"                       # 允许写 ~/...
case "$PROJECT_INCLUDE" in
  /*) ;;
  *) PROJECT_INCLUDE="$PWD/$PROJECT_INCLUDE" ;;                      # cmake 需要绝对路径
esac
[ -f "$PROJECT_INCLUDE" ] || { echo "configure_repro: 注入配方不存在 PROJECT_INCLUDE=$PROJECT_INCLUDE（仓库里的应在 opt/cmake/inject.cmake；被 sparse-checkout 裁掉也会这样）" >&2; exit 4; }
CUDA="${CUDA:-/usr/local/cuda-12.8}"
BUILD="${BUILD:-$PWD/build-repro}"
PYBIN="${PYBIN:-$HOME/wzong/venvs/oran/bin/python}"      # pybind11 的来源解释器
TARGET="${TARGET:-bench}"

case "$TARGET" in
  lib|bench) ;;
  *) echo "configure_repro: TARGET 只能是 lib 或 bench（收到 '$TARGET'）" >&2; exit 2 ;;
esac

# ---- 拒绝"第二个真值"： forbidden 定义一律拦下（名字不带 -D，脚本里就不会出现 -D 形态）----
FORBIDDEN="OPT1221_ CRC_FOLD_PREPARE CRC_PREP_MIN CUPHY_DL_CRC_CB_SEG"
for arg in "$@"; do
  for f in $FORBIDDEN; do
    case "$arg" in
      -D${f}*)
        echo "configure_repro: 拒绝 $arg —— 这些定义已烤进源码默认值，命令行再传就是第二个真值（见脚本头部注释）" >&2
        exit 3 ;;
    esac
  done
done

# ---- 运行期环境（原配方那四条 export，逐条搬）------------------------------------
export PATH="$PREFIX/bin:$(dirname "$PYBIN"):$PATH"
export LD_LIBRARY_PATH="$PREFIX/usr/lib/aarch64-linux-gnu"
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:$PREFIX/opt/mellanox/dpdk/lib/aarch64-linux-gnu/pkgconfig:$PREFIX/opt/mellanox/doca/lib/aarch64-linux-gnu/pkgconfig:$PREFIX/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig"
export CMAKE_PREFIX_PATH="$PREFIX"
PYB="$("$PYBIN" -m pybind11 --cmakedir)"

# ---- 影响代码生成/口径的三串公共参数 ---------------------------------------------
ARCH="aarch64-linux-gnu"                                 # .12/.30 都是 sbsa；换 x86 改这里
LDFLAGS="-L$PREFIX/usr/lib/$ARCH -L$PREFIX_TRT/usr/lib/$ARCH -L$PREFIX/lib -L$PREFIX/opt/mellanox/dpdk/lib/$ARCH -L$PREFIX/opt/mellanox/doca/lib/$ARCH"
# bench 树（build-1222u）实测**必须**多这一枚，否则 bench 链接期 undefined reference 直接 RC=2；
# 原配方没写，是当时命令行后面手追的 —— 这里显式做成变量，只在 TARGET=bench 时进 EXE_LINKER_FLAGS。
BENCH_LINK_FLAGS="${BENCH_LINK_FLAGS:--Wl,--allow-shlib-undefined}"
# CUPTI 的真值在 $CUDA/targets/<triplet>/lib/libcupti.so，而 **triplet 不等于 $ARCH**：
# sbsa 版 CUDA 只有 `targets/sbsa-linux`，$ARCH 是 `aarch64-linux-gnu`，拿它拼路径必然不存在。
# 12-22 从 fork 全新克隆整树编译时炸在这里，而且旧写法有两层错：
#   ① 用 $ARCH 拼 targets 目录 ⇒ 一定 miss；
#   ② miss 之后回退到 `$CUDA/extras/CUPTI/lib64/libcupti.so`（sbsa 上连目录都没有）却**不验存在性**，
#      configure 照样绿；要到链接 `cuphy` 才报
#      　make: *** 没有规则可制作目标 "…/extras/CUPTI/lib64/libcupti.so"
#      更阴的是那时 `cuphy_ldpc` 已经编完 ⇒ 只编 ldpc 的实验看得见"成功"，只有 TARGET=bench 才暴露。
# ⇒ 规则：**显式给的 CUPTI_LIB 必须存在，否则直接停**；没给就按候选表找，全找不到也停。
CUPTI_CANDIDATES=(
  "$CUDA/targets/sbsa-linux/lib/libcupti.so"
  "$CUDA/targets/aarch64-linux/lib/libcupti.so"
  "$CUDA/targets/$ARCH/lib/libcupti.so"
  "$CUDA/extras/CUPTI/lib64/libcupti.so"
  "$PREFIX/lib/libcupti.so"
)
if [ -n "${CUPTI_LIB:-}" ]; then
  [ -e "$CUPTI_LIB" ] || { echo "configure_repro: 你给的 CUPTI_LIB=$CUPTI_LIB 不存在 —— 拒绝静默换路径" >&2; exit 2; }
else
  CUPTI_LIB=""
  for _c in "${CUPTI_CANDIDATES[@]}"; do
    [ -e "$_c" ] || continue
    CUPTI_LIB="$_c"; break
  done
  [ -n "$CUPTI_LIB" ] || { echo "configure_repro: 找不到 libcupti.so，试过的路径：" >&2
                           for _c in "${CUPTI_CANDIDATES[@]}"; do echo "  $_c" >&2; done
                           echo "configure_repro: 用 CUPTI_LIB=<路径> 显式指定" >&2; exit 2; }
fi
ISYSTEM="-isystem $PREFIX/include -isystem $CUTLASS -isystem $PREFIX_TRT/usr/include/$ARCH"

if [ "$TARGET" = bench ]; then
  EXE_LDFLAGS="$LDFLAGS $BENCH_LINK_FLAGS"
else
  EXE_LDFLAGS="$LDFLAGS"
fi

ARGS=(
  -S "$SRC" -B "$BUILD"
  "-DCMAKE_PROJECT_INCLUDE=$PROJECT_INCLUDE"
  "-DACAR_FMTLOG_SRC=$FMTLOG"
  "-DCMAKE_TOOLCHAIN_FILE=$SRC/cuPHY/cmake/toolchains/native"
  "-DCMAKE_CUDA_COMPILER=$CUDA/bin/nvcc"
  "-DCMAKE_CUDA_ARCHITECTURES=89-real"
  "-DCMAKE_CXX_STANDARD_LIBRARIES=-lz -lsz"
  "-DCMAKE_EXE_LINKER_FLAGS=$EXE_LDFLAGS"
  "-DCMAKE_SHARED_LINKER_FLAGS=$LDFLAGS"
  "-DAERIAL_SDK_VERSION=26-2-cubb96"
  "-DCLI11_DIR=$PREFIX/lib/cmake/CLI11"
  "-Dgsl-lite_DIR=$PREFIX/lib/cmake/gsl-lite"
  "-Dfmt_DIR=$PREFIX/lib/cmake/fmt"
  "-DHDF5_ROOT=$PREFIX/usr/lib/$ARCH/hdf5/serial"
  "-Dmathdx_DIR=$PREFIX/lib/cmake/mathdx"
  "-Dpybind11_DIR=$PYB"
  "-DEigen3_DIR=$PREFIX/usr/share/eigen3/cmake"
  "-DGRPCPP_REFLECTION_LIBRARY=$PREFIX/usr/lib/$ARCH/libgrpc++_reflection.so"
  "-DProtobuf_INCLUDE_DIR=$PREFIX/usr/include"
  "-DProtobuf_LIBRARY=$PREFIX/usr/lib/$ARCH/libprotobuf.so"
  "-DCURL_LIBRARY=$PREFIX/usr/lib/$ARCH/libcurl.so"
  "-DCURL_LIBRARY_RELEASE=$PREFIX/usr/lib/$ARCH/libcurl.so"
  "-DCURL_INCLUDE_DIR=$PREFIX/usr/include/$ARCH"
  "-DCUDA_cupti_LIBRARY=$CUPTI_LIB"
  "-DNVINFER=$PREFIX_TRT/usr/lib/$ARCH/libnvinfer.so"
  "-DNVONNXPARSER=$PREFIX_TRT/usr/lib/$ARCH/libnvonnxparser.so"
  "-DCMAKE_CXX_FLAGS=$ISYSTEM"
  "-DCMAKE_CUDA_FLAGS=$ISYSTEM"
  "-DBUILD_DOCS=OFF"
  "-DENABLE_SCTP_CHECK=OFF"
  "-DENABLE_CCACHE=OFF"
  "-DENABLE_CPPCHECK=OFF"
)

# 两棵树的唯一口径差异（对齐 build-1222 / build-1222u 的 CMakeCache）：
#   lib   → ENABLE_TESTS=OFF，CUMAC 不传（走 CMake 默认 ON）＝ build-1222
#   bench → ENABLE_TESTS=ON + ENABLE_CUMAC=OFF ＋ EXE_LINKER_FLAGS 里那枚 allow-shlib-undefined ＝ build-1222u
if [ "$TARGET" = bench ]; then
  ARGS+=("-DENABLE_TESTS=ON" "-DENABLE_CUMAC=OFF")
else
  ARGS+=("-DENABLE_TESTS=OFF")
fi

ARGS+=("$@")

echo "configure_repro: TARGET=$TARGET"
echo "configure_repro: SRC=$SRC"
echo "configure_repro: BUILD=$BUILD"
echo "configure_repro: EXE_LINKER_FLAGS=$EXE_LDFLAGS"
exec cmake "${ARGS[@]}"
