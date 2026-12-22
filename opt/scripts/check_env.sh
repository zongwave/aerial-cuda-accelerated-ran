#!/usr/bin/env bash
# =============================================================================
# check_env.sh —— 复现前置条件体检（configure 之前先跑这个，别等编译到 90% 才炸）
#
# 为什么需要它：这条复现链有 **三棵仓库外的树**（acar-prefix / acar-prefix-trt /
# acar-src/fmtlog）+ 一个提供 pybind11 的 python 解释器 + CUDA 工具链。它们任何一件
# 缺失或半残，CMake 的表现从"直接报错"到"静默换口径"都有：
#   * 漏 -DDOCA_* / doca pc 不存在 → configure **照样通过**，落到 $PREFIX/doca-stub
#     （INCLUDEDIR/LIBDIR 为空），到编译期才炸 doca_gpunetio.h、链接期 "/libdoca_gpunetio.a" 前缀为空；
#   * acar-prefix/lib/libsz.so 是指向 acar-prefix-szip 的绝对软链，单独 rsync acar-prefix
#     会把它变成**断链** ⇒ -lsz 找不到；
#   * inject.cmake 里的 gsl_CONFIG_DEFAULTS_VERSION=1 丢了没有任何报错，二进制却不一样
#     （12-22 已把它烤进 opt/cmake/inject.cmake，这一条现在只作对账）。
# 所以判"环境不满足"要用清单，不靠记忆。清单来源：build-1222u/CMakeCache.txt 与
# $PREFIX/cmake/inject.cmake 里**实际生效的绝对路径**逐条抄下来，不是凭印象写的。
#
# 用法：
#   bash opt/scripts/check_env.sh                      # 体检（退出码 1 = 有 FAIL）
#   GPU=4 bash opt/scripts/check_env.sh                # 附带看目标计时卡（显存/负载）
#   CUDA=/usr/local/cuda-12.6 PREFIX=/opt/acar-prefix bash opt/scripts/check_env.sh
# 变量名与 configure_repro.sh 完全一致，可原样复用。
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SRC:-$(cd "$SCRIPT_DIR/../.." && pwd)}"
PREFIX="${PREFIX:-$HOME/acar-prefix}"
PREFIX_TRT="${PREFIX_TRT:-$HOME/acar-prefix-trt}"
CUTLASS="${CUTLASS:-$HOME/acar-src/cutlass-3.8.0/include}"
FMTLOG="${FMTLOG:-$HOME/acar-src/fmtlog-2.0.0}"
CUDA="${CUDA:-/usr/local/cuda-12.8}"
PYBIN="${PYBIN:-$HOME/wzong/venvs/oran/bin/python}"
BUILD_TARGET="${TARGET:-bench}"                       # lib | bench：决定测试类依赖是硬门还是提示
ARCH="${ARCH:-aarch64-linux-gnu}"                     # sbsa；换 x86 改这里（与 configure_repro.sh 同一枚）
GPU="${GPU:-}"

nfail=0; nwarn=0; npass=0
ok()   { npass=$((npass+1)); printf 'PASS  %-26s %s\n' "$1" "$2"; }
bad()  { nfail=$((nfail+1));  printf 'FAIL  %-26s %s\n' "$1" "$2"; }
warn() { nwarn=$((nwarn+1));  printf 'WARN  %-26s %s\n' "$1" "$2"; }
note() {                       printf 'INFO  %-26s %s\n' "$1" "$2"; }

need() {   # need <名字> <路径> <说明>
  if [ -e "$2" ]; then ok "$1" "$2"; else bad "$1" "缺 $2 —— $3"; fi
}
need_lib() {   # need_lib：断链软链也算缺（-e 跟随 symlink，这点是故意的）
  if [ -e "$2" ]; then ok "$1" "$2"; else bad "$1" "不存在或**断链** $2 —— $3"; fi
}

echo "=============== [1/4] 仓库树完整性 ==============="
need "cmake/cubb-utils.cmake" "$SRC/cmake/cubb-utils.cmake" "缺了它任何 re-configure 都 Configuring incomplete（典型症状：被 sparse-checkout 裁过）⇒ git sparse-checkout disable"
need "aerial_common"          "$SRC/aerial_common/CMakeLists.txt" "同上，顶层 add_subdirectory(aerial_common)"
need "pyaerial"               "$SRC/pyaerial/CMakeLists.txt" "顶层条件 add_subdirectory(pyaerial)；缺则 re-configure 失败"
need "cuPHY 工具链文件"        "$SRC/cuPHY/cmake/toolchains/native" "CMAKE_TOOLCHAIN_FILE 指它"
need "opt/cmake/inject.cmake" "$SRC/opt/cmake/inject.cmake" "注入配方（gsl 宏 + fmtlog target）；缺则 PROJECT_INCLUDE 指不过去"
need "opt/configs/k50 yaml"   "$SRC/opt/configs/cmcc_tdd_k50.yaml" "冻结的 CMCC 配置，run_cmcc_bench.sh 要渲染它"
if [ "$BUILD_TARGET" = bench ]; then
  need "bench 目标源" "$SRC/testBenches/cubb_gpu_test_bench/CMakeLists.txt" "TARGET=bench 才需要"
fi
if command -v git >/dev/null 2>&1 && git -C "$SRC" rev-parse --git-dir >/dev/null 2>&1; then
  head_sha="$(git -C "$SRC" rev-parse --short HEAD 2>/dev/null)"
  branch="$(git -C "$SRC" rev-parse --abbrev-ref HEAD 2>/dev/null)"
  note "HEAD" "$branch @ $head_sha（复现口径应为 opt/cmcc-l20；本文数字都是这条线上的）"
  swt="$(git -C "$SRC" ls-files -v | { grep -c '^h ' || true; })"
  if [ "${swt:-0}" -gt 0 ]; then
    warn "skip-worktree 位" "$swt 个文件带 skip-worktree（git ls-files -v 小写 h）⇒ git commit -- <path> 会'提交为空'，先 git update-index --no-skip-worktree"
  else
    ok "skip-worktree 位" "无"
  fi
  dirty="$(git -C "$SRC" status --porcelain | { grep -vc '^??' || true; })"
  if [ "${dirty:-0}" -gt 0 ]; then warn "工作区干净度" "$dirty 个已跟踪文件有改动 ⇒ 这棵树不再等价于分支内容，产物不可当复现证据"
  else ok "工作区干净度" "已跟踪文件无改动"; fi
fi

echo "=============== [2/4] CUDA 工具链 ==============="
need "nvcc" "$CUDA/bin/nvcc" "CMAKE_CUDA_COMPILER 指它；CUDA=<路径> 可覆盖"
if [ -x "$CUDA/bin/nvcc" ]; then
  nv="$("$CUDA/bin/nvcc" --version 2>/dev/null | { grep -oE 'release [0-9.]+' || true; })"
  note "nvcc 版本" "$CUDA: ${nv:-未知}"
fi
if [ -x "$CUDA/bin/ptxas" ]; then
  note "ptxas 版本" "$("$CUDA/bin/ptxas" --version 2>/dev/null | { grep -oE 'release [0-9.]+' || true; })"
  note "ptxas 口径提示" "交付库是**混合工具链**：两颗 allreg TU 出自 12.6，其余出自 12.8。整树 12.6 反而多 6 处差异 ⇒ 默认 12.8 是对的，别整树降 12.6（详见 opt/BUILD_REPRO.md '第 8 格已结'）"
else
  warn "ptxas" "$CUDA/bin/ptxas 不存在"
fi
if [ -x /usr/local/cuda-12.8/bin/cuobjdump ]; then ok "cuobjdump(普查用)" "/usr/local/cuda-12.8/bin/cuobjdump"
else warn "cuobjdump(普查用)" "opt/tools/sassmulti.py 硬编码 /usr/local/cuda-12.8/bin/cuobjdump，没有就改工具里的路径或跳过门 c"; fi
# CUPTI：链接 cuphy 用（bench 树必需）。12-22 全新克隆就是栽在这枚上——configure_repro.sh
# 旧写法把 targets 目录按 $ARCH 拼（正确 triplet 是 sbsa-linux），miss 后回退到 sbsa 上根本不存在的
# extras/CUPTI/lib64 且**不验存在性** ⇒ configure 全绿，链接期才报"没有规则可制作目标 libcupti.so"，
# 而那时 cuphy_ldpc 已经编完，只编 ldpc 的实验根本看不见。所以这枚必须是硬门。
CUPTI_HIT=""
for _c in "$CUDA/targets/sbsa-linux/lib/libcupti.so" "$CUDA/targets/aarch64-linux/lib/libcupti.so" \
          "$CUDA/targets/$ARCH/lib/libcupti.so" "$CUDA/extras/CUPTI/lib64/libcupti.so" \
          "$PREFIX/lib/libcupti.so"; do
  [ -e "$_c" ] || continue; CUPTI_HIT="$_c"; break
done
if [ -n "$CUPTI_HIT" ]; then ok "libcupti.so" "$CUPTI_HIT"
else bad "libcupti.so" "$CUDA 下没有 libcupti.so（sbsa 真值在 targets/sbsa-linux/lib）⇒ cuphy 链不动；configure_repro.sh 会直接停，别硬跑"
fi
case "$(uname -m)" in
  aarch64) ok "宿主架构" "aarch64（与配方里 ARCH=$ARCH 一致）";;
  *) warn "宿主架构" "$(uname -m) ≠ aarch64 ⇒ 必须同时改 configure_repro.sh 的 ARCH 与三棵树，否则必挂";;
esac

echo "=============== [3/4] 仓库外依赖（三棵树 + python） ==============="
need "PREFIX 存在"   "$PREFIX" "无 root 依赖包树；取法见 opt/BUILD_REPRO.md『依赖三棵树』"
need "fmtlog 源"      "$FMTLOG/CMakeLists.txt" "inject.cmake 要它做 fmtlog-shared/-static；nvlog 直接 link。FMTLOG=<dir> 可指过去"
need "TensorRT"       "$PREFIX_TRT/usr/lib/$ARCH/libnvinfer.so" "NVINFER 指它"
need "TensorRT onnx"  "$PREFIX_TRT/usr/lib/$ARCH/libnvonnxparser.so" "NVONNXPARSER 指它"
for c in gsl-lite CLI11 fmt yaml-cpp; do
  need "cmake 包 $c" "$PREFIX/lib/cmake/$c" "inject.cmake find_package($c CONFIG)；缺了静默降级 ⇒ 二进制口径变"
done
need "cmake 包 Eigen3"  "$PREFIX/usr/share/eigen3/cmake" "Eigen3_DIR 指它"
need "hdf5 serial"     "$PREFIX/usr/lib/$ARCH/hdf5/serial" "HDF5_ROOT 指它"
need_lib "libcurl.so"  "$PREFIX/usr/lib/$ARCH/libcurl.so" "CURL_LIBRARY"
need_lib "libprotobuf.so" "$PREFIX/usr/lib/$ARCH/libprotobuf.so" "Protobuf_LIBRARY"
need_lib "libsz.so"    "$PREFIX/lib/libsz.so" "-DCMAKE_CXX_STANDARD_LIBRARIES=-lz -lsz；它是**绝对软链**指向 acar-prefix-szip ⇒ 单独拷 acar-prefix 会断，连 acar-prefix-szip 一起拷（或自建 -L 目录放 libsz.so.2）"
need "doca pc"         "$PREFIX/opt/mellanox/doca/lib/$ARCH/pkgconfig/doca-gpunetio.pc" "缺了 FindPkgConfig 静默落 \$PREFIX/doca-stub（LIBDIR 为空）→ 编译期/链接期才炸，报错还看不出根因"
need "dpdk pc"         "$PREFIX/opt/mellanox/dpdk/lib/$ARCH/pkgconfig/libdpdk.pc" "同上"
need "doca 头"         "$PREFIX/opt/mellanox/doca/include/doca_gpunetio.h" "编译期硬依赖"
if [ -d "$PREFIX/doca-stub" ]; then note "doca-stub 在场" "$PREFIX/doca-stub（pc 缺时 CMake 会静默落到这里，所以 pc 那两条必须绿）"; fi
if [ -e "$CUTLASS/include" ]; then ok "cutlass include" "$CUTLASS（配方里的 -isystem，全仓 grep 不到引用 ⇒ vestigial，缺了不影响这两个 target）"
else note "cutlass include" "$CUTLASS 不存在：全仓 grep 无 cutlass 引用 ⇒ 可缺（保留 isystem 只是与原命令行对齐）"; fi
if [ -x "$PYBIN" ] && "$PYBIN" -c 'import pybind11' >/dev/null 2>&1; then
  ok "pybind11 解释器" "$PYBIN ($("$PYBIN" -c 'import pybind11;print(pybind11.__version__)' 2>/dev/null))"
else
  bad "pybind11 解释器" "$PYBIN 不存在或没有 pybind11 ⇒ pybind11_DIR 解析不出来。取法：python3 -m venv ~/wzong/venvs/oran && ~/wzong/venvs/oran/bin/pip install pybind11；或 PYBIN=<python> 覆盖"
fi

# 跑分用的是**另一颗** python（run_cmcc_bench.sh 的 PYTHON，缺省 python3），依赖和构建那颗不一样：
# measure.py 顶层 `import h5py/yaml/numpy`，measure/nomig.py 顶层 `from cuda.bindings import runtime`。
# 构建机用不着它们 ⇒ 记 WARN 不记 FAIL（两台机器各管一段是本项目的常规）；
# 但"缺了会怎样"必须写在这里：不是少个功能，而是等 MPS 配好、bench 起来之后才在 traceback 里死，
# 12-22 在 .30 上真撞过一次 ModuleNotFoundError: No module named 'cuda' —— 那一轮板时白等。
RUNPY="${PYTHON:-python3}"
if command -v "$RUNPY" >/dev/null 2>&1; then
  _miss=""
  for m in yaml numpy h5py; do
    "$RUNPY" -c "import $m" >/dev/null 2>&1 || _miss="$_miss $m"
  done
  "$RUNPY" -c 'from cuda.bindings import runtime' >/dev/null 2>&1 || _miss="$_miss cuda.bindings(cuda-python)"
  if [ -z "$_miss" ]; then
    ok "跑分 python 运行期依赖" "$RUNPY：yaml/numpy/h5py/cuda.bindings 齐"
  else
    warn "跑分 python 运行期依赖" "$RUNPY 缺:$_miss ⇒ 只编不跑可忽略；要跑分先装"\
"（$RUNPY -m pip install pyyaml numpy h5py cuda-python）。run_cmcc_bench.sh 会拒绝在这种 python 上起 bench"
  fi
else
  warn "跑分 python 运行期依赖" "找不到 $RUNPY（PYTHON=<python> 覆盖）。只编不跑可忽略"
fi

if [ -f "$PREFIX/cmake/inject.cmake" ]; then
  if diff -q "$PREFIX/cmake/inject.cmake" "$SRC/opt/cmake/inject.cmake" >/dev/null 2>&1; then
    note "PREFIX 侧 inject.cmake" "与仓库内那份逐字相同"
  else
    note "PREFIX 侧 inject.cmake" "与仓库内那份不同（无害：configure_repro.sh 默认已改用仓库内 opt/cmake/inject.cmake；历史原件留在这儿只作对账）"
  fi
fi

echo "=============== [4/4] 计时侧（缺 nvidia-smi 就跳过） ==============="
if command -v nvidia-smi >/dev/null 2>&1; then
  gpus="$(nvidia-smi --query-gpu=index,name,memory.total --format=csv,noheader 2>/dev/null | wc -l)"
  note "可见 GPU" "$gpus 张"
  if [ -n "$GPU" ]; then
    line="$(nvidia-smi --query-gpu=index,name,uuid,memory.used,memory.total --format=csv,noheader -i "$GPU" 2>/dev/null)"
    if [ -z "$line" ]; then bad "GPU#$GPU" "nvidia-smi 查不到这张卡"
    else
      used="$(echo "$line" | awk -F', ' '{print $4}' | tr -dc '0-9')"
      total="$(echo "$line" | awk -F', ' '{print $5}' | tr -dc '0-9')"
      free=$(( ${total:-0} - ${used:-0} ))
      if [ "$free" -ge 20000 ]; then ok "GPU#$GPU 空闲显存" "${free} MiB（K=50 经验下限 ~20GB）"
      else bad "GPU#$GPU 空闲显存" "只有 ${free} MiB ⇒ K=50 建不上 CUDA 上下文（历史失败值：剩 6GB 时 setup 直接失败）。这是共享机，换卡或换窗口"; fi
      note "GPU#$GPU" "$line"
    fi
  else
    warn "GPU 选择" "没给 GPU=<index>：本轮只做构建体检。计时前必须指定并核对 uuid（run_cmcc_bench.sh 每 5s 用 nvidia-smi --query-compute-apps 复查，对不上标 GPU_GUARD_FAIL）"
  fi
  l5="$(cut -d' ' -f2 /proc/loadavg)"
  if [ "$(printf '%.0f' "$l5" 2>/dev/null || echo 999)" -lt 14 ]; then ok "load5" "$l5"; else warn "load5" "$l5 ≥ 14 ⇒ 共享机忙，墙钟数不可采信（历史最惨 59~75，setup 慢到像挂死）"; fi
else
  note "nvidia-smi" "本机没有 ⇒ 只作编译机（正常：.30 编译 / .31 计时）"
fi

echo "=================================================="
echo "check_env: PASS=$npass WARN=$nwarn FAIL=$nfail"
if [ "$nfail" -gt 0 ]; then
  echo "有 FAIL：先补齐再跑 opt/scripts/build_repro.sh。清单来源与取法见 opt/BUILD_REPRO.md"
  exit 1
fi
echo "前置齐了 → bash opt/scripts/build_repro.sh bench"
