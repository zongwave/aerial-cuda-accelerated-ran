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
#   FMTLOG(~$HOME/acar-src/fmtlog-2.0.0-26r3) MATHDX_CMAKE(~$PREFIX/lib/cmake/mathdx-26.06)
#   PROJECT_INCLUDE(仓库内 opt/cmake/inject.cmake)
#   BUILD($PWD/build-repro) PYBIN(~$HOME/wzong/venvs/oran/bin/python)
#   TARGET(lib|bench) BENCH_LINK_FLAGS(-Wl,--allow-shlib-undefined) SDKVER(26-3-cubb)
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

# ---- 把调用壳里的 conda 环境摘掉（12-23 踩坑，别删）--------------------------------
# 症状：从"conda base 自动激活"的 shell 里发起构建时，CMake 的若干 find_package 会
#   在 $CONDA_PREFIX 里命中依赖（实测命中 hdf5），于是那些 target 的 include 路径里
#   混进 ~/miniconda3/include —— 而 conda 自带的 fmt 是 **v11**， acar-prefix 里那份是
#   **v10**。结果就是**同一个 so 里一半 TU 用 fmt::v10、一半用 fmt::v11**：
#   轻则 fmtlog.h 里一片 "arg_mapper is not a member of fmt::v11::detail" 之类的天书错误，
#   重则侥幸编过而 ODR 不一致。更糟的是这**取决于发起构建的人当天开没开 conda**
#   —— 正是"换台机器/换个人就复现不出来"的那类隐患，必须在这里掐死，不能靠口头约定。
if [ -n "${CONDA_PREFIX:-}" ] || [ -n "${CONDA_DEFAULT_ENV:-}" ]; then
    echo "NOTE: 检测到 conda 环境（CONDA_PREFIX=${CONDA_PREFIX:-未设} env=${CONDA_DEFAULT_ENV:-未设}）"
    echo "      ⇒ 已从本脚本的搜索环境里剔除；否则 find_package 会命中 conda 里的依赖"
    echo "        （实测：conda 的 fmt=v11 vs acar-prefix 的 fmt=v10 ⇒ 同一个 so 混两个 fmt 大版本）"
    unset CONDA_PREFIX CONDA_PREFIX_1 CONDA_PREFIX_2 CONDA_DEFAULT_ENV CONDA_SHLVL CONDA_EXE CONDA_PYTHON_EXE
    # PATH / *_INCLUDE_PATH / LD_LIBRARY_PATH 里凡是指向 conda 树的条目一并剔掉
    PATH="$(printf '%s' "$PATH" | tr ':' '\n' | grep -v -E 'conda|miniconda|anaconda' | paste -sd:)"
    for v in CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH LIBRARY_PATH LD_LIBRARY_PATH CMAKE_PREFIX_PATH PKG_CONFIG_PATH; do
        [ -n "${!v:-}" ] || continue
        clean="$(printf '%s' "${!v}" | tr ':' '\n' | grep -v -E 'conda|miniconda|anaconda' | paste -sd:)"
        export "$v=$clean"
    done
fi

# ---- 路径：全部允许环境变量覆盖 --------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SRC:-$(cd "$SCRIPT_DIR/../.." && pwd)}"          # 仓库根（opt/scripts/ 的上两级）
PREFIX="${PREFIX:-$HOME/acar-prefix}"                   # 无 root 依赖包树
PREFIX_TRT="${PREFIX_TRT:-$HOME/acar-prefix-trt}"        # TensorRT 单独一棵
CUTLASS="${CUTLASS:-$HOME/acar-src/cutlass-3.8.0/include}"
FMTLOG="${FMTLOG:-$HOME/acar-src/fmtlog-2.0.0-26r3}"      # inject.cmake 靠它做 fmtlog-shared/-static 两个 target
# [26-3] 必须用 fmtlog-2.0.0-**26r3** 那份副本：26-3 的 ml_chest_logging.hpp 从类外调用
#   fmtlog::registerLogInfo / fmtlog::formatTo，而 fmtlog 2.0.0 把这俩放在 private 区
#   （上游 master 已改 public）。副本只加了 4 行访问说明符，函数体零改动
#   （见 opt/patches/fmtlog-2.0.0_acar26r3_visibility.patch，取法 opt/scripts/get_26r3_deps.sh）。
#   为什么不直接改 ~acar-src/fmtlog-2.0.0：那是 26-2 交付档共用的源，改了会让旧基线
#   重建出来的 libfmtlog-shared.so 与登记在册的 md5 10032ee8… 对不上。
MATHDX_CMAKE="${MATHDX_CMAKE:-$PREFIX/lib/cmake/mathdx-25.12}"
# [26-3] 还多一个硬依赖 tl::expected（cuPHY/src/cuphy_channels/CMakeLists.txt:34 直接 link；
#   cmake/Dependencies.cmake:32 find_package(tl-expected CONFIG REQUIRED)）。
#   12-23 差点没发现它：这台机器上它一直由 ~/miniconda3 的 conda 包**顺手**提供，
#   于是"看起来能配过"。但 conda 那份连带把 ~/miniconda3/include 塞进 target 的 include 路径，
#   而 conda 自带 fmt=v11、acar-prefix 是 v10 ⇒ 同一个 so 里混两个 fmt 大版本。
#   现在 conda 被剔除、这里显式指向前缀树（TartanLlama/expected v1.1.0，与 conda 同版本）。
# [26-3] cuFFTDx 必须 >= 1.6：26-3 的 prach_receiver.cu 对**全部 8 个 arch**(800/860/870/890/900/1000/1200/1210)
#   都实例化 cufftdx::BlockDim<>，而 1.5.0 里该特性是 static_assert("BlockDim<> feature is not
#   implemented yet") —— 一个 arch 编不过就整份 prach_receiver.cu 挂掉，与 -D 开关无关。
#   为什么是 1.6.0 而不是最新的 1.7.3：1.7.3 只随 cuda13 包发布，头里写死
#   static_assert(CUDA_VERSION >= 13000)，与本配方钉死的 CUDA 12.8 直接冲突；1.6.0 门槛是
#   CUDA >= 12.0 且 BlockDim 已实现，正好落在 12.8 上。将来转 CUDA 13 再换 mathdx-26.06。
#   旧值 $PREFIX/lib/cmake/mathdx = pip nvidia-mathdx 25.6.0 wheel（cuFFTDx 1.5.0），仍保留给旧基线。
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
  "-DAERIAL_SDK_VERSION=${SDKVER:-26-3-cubb}"
  "-DCLI11_DIR=$PREFIX/lib/cmake/CLI11"
  "-Dgsl-lite_DIR=$PREFIX/lib/cmake/gsl-lite"
  "-Dfmt_DIR=$PREFIX/lib/cmake/fmt"
  "-DHDF5_ROOT=$PREFIX/usr/lib/$ARCH/hdf5/serial"
  "-Dmathdx_DIR=$MATHDX_CMAKE"
  "-Dtl-expected_DIR=$PREFIX/lib/cmake/tl-expected"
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

# ---- 26-3 起必须显式关掉的两个子栈（都不在交付面上：libcuphy/libcuphy_ldpc + cubb_gpu_test_bench）----
#   * ENABLE_PYAERIAL=OFF：26-3 把 pyaerial 从 pybind11 **换成 nanobind**，并硬要求
#     find_package(nanobind 2.5...<3)。本机/板侧跑分 venv 里是 nanobind 3.1.0 ⇒ configure 直接
#     "Could not find a configuration file for package nanobind"。库与 bench 都不链 pyaerial，
#     所以复现口径默认关。要出 python 绑定就另建一棵 venv 装 "nanobind>=2.5,<3"，
#     然后追加 -DENABLE_PYAERIAL=ON（后面的 "$@" 会覆盖这里，后传者胜）。
#   * ENABLE_YANG_PARSER=OFF：OAM(cuphyoam) 要 libyang>=2.1.88 + libyang-cpp>=1.1.0，
#     26-3 把它改成 find_path(... NO_DEFAULT_PATH REQUIRED) 后， acar-prefix 里那套
#     只能过 pkg-config 版本检查、头文件不在 pkg-config 报的 includedir 里 ⇒ configure 停在
#     "Could not find LIBYANG_INCLUDE_DIR"。这与旧基 effective cache 一致
#     （build-1222u/CMakeCache.txt 里 ENABLE_YANG_PARSER=OFF），只是原配方没把它写进仓库。
ARGS+=("-DENABLE_PYAERIAL=OFF" "-DENABLE_YANG_PARSER=OFF")

# ---- 26-3 新出现的第三个 python 入口：gpu3GPPChan 的 nanobind 模块（交付面不需要）-----------
# 26-3 的 simulators/channels/gpu3GPPChan/python 会 find_package(Python3 ... Development.Module)，
# 而本机的 PYBIN（~/wzong/venvs/oran）是**用 miniconda 的 python 建的**
# （pyvenv.cfg: home=/home/ft/miniconda3/bin）⇒ 这个 target 的编译参数里必然出现
#   /home/ft/miniconda3/include/python3.13
# 这不是 find_package 命中 conda 依赖（那是 12-23 fmt v10/v11 混版的真机制），而是"解释器自己的
# CPython 头"——但 build_repro.sh 的门 d 只能看见一条 conda 路径，不区分就会误报。
# 交付面只要 libcuphy / libcuphy_ldpc / cubb_gpu_test_bench，**根本不碰 python**，所以这里直接
# 不生成该模块（门 d 对全新建树就能保持严格）。
#   * 要那个模块：追加 -DACAR_GPU3GPPCHAN_BUILD_NANOBIND=ON，并同时给一个**非 conda 基底**的解释器
#     -DACAR_GPU3GPPCHAN_PYTHON_EXECUTABLE=/path/to/python（>=3.12 且能 import nanobind），
#     否则门 d 会把它列进 WARN 名单（照实看，不是构建坏了）。
#   * 这里同时把解释器显式钉成 PYBIN：上游那段 auto-detect 是"先扫 PATH 再试 Python3_EXECUTABLE"，
#     从开着 conda 的 shell 里发起构建就会挑到 conda 的 python 并把路径 FORCE 进 cache。
# ⚠ 真正的总闸是**顶层** CMakeLists.txt:214 的 ENABLE_GPU3GPPCHAN_PYTHON（缺省 ON，:356 用它
#   add_subdirectory(simulators/channels/gpu3GPPChan/python)）；gpu3GPPChan 自己那枚
#   ACAR_GPU3GPPCHAN_BUILD_NANOBIND 只是子目录内部的第二道闸，单独关它**没用**
#   （12-23 实测：只关子目录那枚，_gpu3gppchan/nanobind-static 两枚 target 照样生成）。
#   两枚都关：子目录被人直接引入时也不会长出来。
#   注意 :353 —— ENABLE_PYAERIAL=ON 会把 ENABLE_GPU3GPPCHAN_PYTHON **FORCE 成 ON**；
#   本配方 ENABLE_PYAERIAL=OFF，所以这里关得掉（两枚必须成对，别只留一枚）。
ARGS+=("-DENABLE_GPU3GPPCHAN_PYTHON=OFF" "-DACAR_GPU3GPPCHAN_BUILD_NANOBIND=OFF")
ARGS+=("-DACAR_GPU3GPPCHAN_PYTHON_EXECUTABLE=$PYBIN")

ARGS+=("$@")

echo "configure_repro: TARGET=$TARGET"
echo "configure_repro: SRC=$SRC"
echo "configure_repro: BUILD=$BUILD"
echo "configure_repro: EXE_LINKER_FLAGS=$EXE_LDFLAGS"
exec cmake "${ARGS[@]}"
