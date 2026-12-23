#!/usr/bin/env bash
# =============================================================================
# opt/scripts/get_26r3_deps.sh —— 取 26-3 基线**新增/升级**的三方依赖（可重复执行）
#
# 为什么需要这支脚本：Release 26-3 抬了三处依赖门槛，26-2 交付档那套前缀树满足不了
# （详见 opt/BASE_BUMP_26R3.md 的"前提失效表"）：
#   1) cuFFTDx  >= 1.7   —— 26-3 prach 融合前端对全部 arch 实例化 cufftdx::BlockDim<>，
#                            1.5.0 里该特性是 static_assert；旧基线的 1.5.0 来自
#                            pip nvidia-mathdx 25.6.0 wheel。
#   2) NamedType         —— 26-3 新用 fluent::NamedType 做 strong typedef，旧前缀树没装；
#                            commit 钉在仓库自己声明的 76668abe。
#   3) fmtlog 可见性补丁 —— 26-3 从类外调用 registerLogInfo/formatTo（上游 master 已 public），
#                            2.0.0 是 private ⇒ 单独开一份 -26r3 副本，不动 26-2 共用的那份。
#
# 全部**钉版本 + 校验和**，缺什么补什么，已在位就跳过（幂等）。绝不覆盖旧的 mathdx 1.5.0
# 和 fmtlog-2.0.0 —— 那是 K=49 交付档重建要用的。
#
# 用法：  bash opt/scripts/get_26r3_deps.sh
# 可覆盖：PREFIX(~$HOME/acar-prefix) ACAR_SRC(~$HOME/acar-src) TMP(~/acar-src/dl)
# =============================================================================
set -euo pipefail

PREFIX="${PREFIX:-$HOME/acar-prefix}"
ACAR_SRC="${ACAR_SRC:-$HOME/acar-src}"
TMP="${TMP:-$ACAR_SRC/dl}"

# 默认装 **cuda12 系**的 MathDx 25.12.0（cuFFTDx 1.6.0，只要 CUDA >= 12.0）：
#   本仓交付工具链是 CUDA 12.8，而 26.06.1 那份是 cuda13 构建 —— 它的 detail/system_checks.hpp
#   里写死 `static_assert(CUDA_VERSION >= 13000, "cuFFTDx requires CUDA Toolkit 13.0 or newer")`，
#   拿它编会在 channel_eq.cu / prach_receiver.cu 直接炸（12-23 踩过，见 BASE_BUMP §7b）。
#   1.6.0 已把 cufftdx::BlockDim<> 实现出来（1.5.0 里是 static_assert 占位），够用。
# 要走 CUDA 13 + cuFFTDx 1.7.3：`MATHDX_FLAVOR=cuda13 bash opt/scripts/get_26r3_deps.sh`，
#   再把 configure 的 MATHDX_CMAKE 指到 $PREFIX/lib/cmake/mathdx-26.06、CUDA 指到 cuda-13.0。
if [ "${MATHDX_FLAVOR:-cuda12}" = "cuda13" ]; then
    MATHDX_VER="26.06.1"; MATHDX_CUDA="cuda13"
    MATHDX_SHA="c691252f1c7dc8bce2f96f4166604efe11eb11735998f492ffcf9bc2835e424f"
else
    MATHDX_VER="25.12.0"; MATHDX_CUDA="cuda12"
    MATHDX_SHA="aa89730fa6e4c289e09cab194769f879a2682910b6b91a390c12089e2e3c384b"
fi
MATHDX_ZIP="nvidia-mathdx-$MATHDX_VER-$MATHDX_CUDA.zip"
MATHDX_URL="https://developer.nvidia.com/downloads/compute/cuFFTDx/redist/cuFFTDx/$MATHDX_CUDA/$MATHDX_ZIP"
MATHDX_DIR="$PREFIX/mathdx-${MATHDX_VER%.*}"          # 25.12 / 26.06
MATHDX_CMAKE_DIR="$PREFIX/lib/cmake/mathdx-${MATHDX_VER%.*}"

NT_COMMIT="76668abe"                       # 仓库内 nv_cell_id_types.hpp:46 自己钉的
NT_URL="https://api.github.com/repos/joboccara/NamedType/tarball/$NT_COMMIT"
NT_PREFIX="$PREFIX/include/NamedType"

FMTLOG_BASE="$ACAR_SRC/fmtlog-2.0.0"       # aerial-fork 那份（带 PATCH(acar) fmt10 等），26-2 交付档共用
FMTLOG_26R3="$ACAR_SRC/fmtlog-2.0.0-26r3"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FMTLOG_PATCH="$REPO/opt/patches/fmtlog-2.0.0_acar26r3_visibility.patch"

mkdir -p "$TMP" "$PREFIX/lib/cmake"

# ---- 1/3 cuFFTDx 1.7.3（MathDx 26.06.1 redist zip，纯头文件，跨平台）-----------
if [ -f "$MATHDX_DIR/include/cufftdx/cufftdx_version.hpp" ]; then
    echo "[1/5] cuFFTDx 已在位：$MATHDX_DIR —— 跳过"
else
    ZIP="$TMP/$MATHDX_ZIP"
    if [ ! -f "$ZIP" ] || [ "$(sha256sum "$ZIP" | cut -d' ' -f1)" != "$MATHDX_SHA" ]; then
        echo "[1/5] 下载 MathDx $MATHDX_VER/$MATHDX_CUDA ($MATHDX_URL)"
        curl -sSL --retry 3 --max-time 1800 -o "$ZIP.part" "$MATHDX_URL"
        got="$(sha256sum "$ZIP.part" | cut -d' ' -f1)"
        [ "$got" = "$MATHDX_SHA" ] || { echo "✗ sha256 不匹配：$got"; mv "$ZIP.part" "$ZIP.bad"; exit 1; }
        mv "$ZIP.part" "$ZIP"
    else
        echo "[1/5] zip 已在缓存且校验通过"
    fi
    rm -rf "$TMP/mathdx-x" 2>/dev/null || true      # 纯解包临时目录，允许清
    mkdir -p "$TMP/mathdx-x"
    unzip -q -o "$ZIP" -d "$TMP/mathdx-x"
    INC="$(find "$TMP/mathdx-x" -maxdepth 5 -type d -name include -path "*/nvidia/mathdx/*/include" | head -1)"
    [ -n "$INC" ] || { echo "✗ zip 里找不到 include 目录"; exit 1; }
    mkdir -p "$MATHDX_DIR"
    cp -a "$INC" "$MATHDX_DIR/"
    VER="$(sed -n 's/\#define CUFFTDX_VERSION_MAJOR //p;s/\#define CUFFTDX_VERSION_MINOR //p;s/\#define CUFFTDX_VERSION_PATCH //p' "$MATHDX_DIR/include/cufftdx/cufftdx_version.hpp" | paste -sd.)"
    echo "[1/5] 装好：cuFFTDx $VER -> $MATHDX_DIR"
fi

# stub config：只给 include，不引 commonDx/cutlass target（cuPHY 只要头）
cat > "$MATHDX_CMAKE_DIR/mathdxConfig.cmake" <<EOF
# Stub config: MathDx 26.06.1 redist zip (cuFFTDx $(sed -n 's/#define CUFFTDX_VERSION_MAJOR //p;s/#define CUFFTDX_VERSION_MINOR //p;s/#define CUFFTDX_VERSION_PATCH //p' "$MATHDX_DIR/include/cufftdx/cufftdx_version.hpp" | paste -sd.)) / commonDx, headers only.
# 26-3 的 prach_receiver.cu 对所有 arch 都实例化 cufftdx::BlockDim<>，cuFFTDx 1.5.0 里
# 该特性是 static_assert("BlockDim<> feature is not implemented yet")，必须 >= 1.6。
# 由 opt/scripts/get_26r3_deps.sh 生成；sha256=$MATHDX_SHA
if(NOT TARGET mathdx::cufftdx)
  add_library(mathdx::cufftdx INTERFACE IMPORTED)
  set_target_properties(mathdx::cufftdx PROPERTIES
    INTERFACE_INCLUDE_DIRECTORIES "$MATHDX_DIR/include")
endif()
foreach(_comp \${mathdx_FIND_COMPONENTS})
  if(_comp STREQUAL "cufftdx")
    set(mathdx_cufftdx_FOUND TRUE)
    set(mathdx_cufftdx_INCLUDE_DIR "$MATHDX_DIR/include")
  else()
    set(mathdx_\${_comp}_FOUND FALSE)
    set(mathdx_NOT_FOUND_MESSAGE "Unsupported component: \${_comp}")
  endif()
endforeach()
set(mathdx_FOUND TRUE)
EOF
echo "      config -> $MATHDX_CMAKE_DIR/mathdxConfig.cmake"

# ---- 2/5 NamedType @76668abe --------------------------------------------------
if [ -f "$NT_PREFIX/named_type.hpp" ]; then
    echo "[2/5] NamedType 已在位：$NT_PREFIX —— 跳过"
else
    TGZ="$TMP/namedtype-$NT_COMMIT.tar.gz"
    [ -s "$TGZ" ] || curl -sSL --retry 3 --max-time 300 -o "$TGZ" "$NT_URL"
    tar xzf "$TGZ" -C "$TMP"
    SRCNT="$(find "$TMP" -maxdepth 2 -type d -name 'joboccara-NamedType-*' | head -1)/include/NamedType"
    [ -f "$SRCNT/named_type.hpp" ] || { echo "✗ tarball 里没有 include/NamedType"; exit 1; }
    mkdir -p "$NT_PREFIX"
    cp -a "$SRCNT/." "$NT_PREFIX/"
    echo "[2/5] 装好：$NT_PREFIX（$(ls "$NT_PREFIX" | wc -l) 个头）"
fi

# ---- 3/5 tl::expected（TartanLlama/expected v1.1.0，header-only）----------------
# 26-3 起 cuPHY/src/cuphy_channels 直接 link tl::expected，Dependencies.cmake 还
# find_package(tl-expected CONFIG REQUIRED)。这台机器上它此前由 ~/miniconda3 顶包，
# 连带把 conda 的 include（含 fmt **v11**）混进 target ⇒ 必须自己给一份（版本同为 1.1.0）。
TLEX_SHA="cc7e413672b1ca822119fffbe79bb18f61edf67b72b58efbb2cd3daae0c0a110"
TLEX_INC="$PREFIX/include/tl/expected.hpp"
TLEX_CMAKE_DIR="$PREFIX/lib/cmake/tl-expected"
if [ -f "$TLEX_INC" ] && grep -q "define TL_EXPECTED_VERSION_MINOR 1" "$TLEX_INC"; then
    echo "[3/5] tl::expected 已在位：$TLEX_INC —— 跳过"
else
    TGZ="$TMP/tlexp-1.1.0.tar.gz"
    if [ ! -s "$TGZ" ] || [ "$(sha256sum "$TGZ" | cut -d' ' -f1)" != "$TLEX_SHA" ]; then
        curl -sSL --retry 3 --max-time 300 -o "$TGZ.part" \
             https://api.github.com/repos/TartanLlama/expected/tarball/v1.1.0
        got="$(sha256sum "$TGZ.part" | cut -d' ' -f1)"
        [ "$got" = "$TLEX_SHA" ] || { echo "✗ tl-expected sha256 不匹配：$got"; mv "$TGZ.part" "$TGZ.bad"; exit 1; }
        mv "$TGZ.part" "$TGZ"
    fi
    tar xzf "$TGZ" -C "$TMP"
    SRCDIR="$(find "$TMP" -maxdepth 1 -type d -name 'TartanLlama-expected-*' | head -1)/include/tl"
    [ -f "$SRCDIR/expected.hpp" ] || { echo "✗ tarball 里没有 include/tl/expected.hpp"; exit 1; }
    mkdir -p "$PREFIX/include/tl"
    cp -a "$SRCDIR/." "$PREFIX/include/tl/"
    echo "[3/5] 装好：$TLEX_INC"
fi
mkdir -p "$TLEX_CMAKE_DIR"
cat > "$TLEX_CMAKE_DIR/tl-expectedConfig.cmake" <<EOF
# Stub config: TartanLlama/expected v1.1.0 (header-only). 26-3 的 cuphy_channels 直接 link
# tl::expected，Dependencies.cmake 又 find_package(tl-expected CONFIG REQUIRED)。
# 由 opt/scripts/get_26r3_deps.sh 生成；tarball sha256=$TLEX_SHA
if(NOT TARGET tl::expected)
  add_library(tl::expected INTERFACE IMPORTED GLOBAL)
  set_target_properties(tl::expected PROPERTIES
    INTERFACE_INCLUDE_DIRECTORIES "$PREFIX/include")
endif()
set(tl-expected_FOUND TRUE)
set(TL-EXPECTED_FOUND TRUE)
EOF
cat > "$TLEX_CMAKE_DIR/tl-expectedConfig-version.cmake" <<'EOF'
set(PACKAGE_VERSION "1.1.0")
set(PACKAGE_VERSION_COMPATIBLE TRUE)
set(PACKAGE_VERSION_EXACT TRUE)
EOF
echo "      config -> $TLEX_CMAKE_DIR/tl-expectedConfig.cmake"

# ---- 4/5 phmap（parallel-hashmap v2.0.0，header-only；装了 configure 就不必联网）----
PHMAP_VER="2.0.0"
PHMAP_INC="$PREFIX/include/parallel_hashmap/phmap.h"
# 版本宏在 phmap_config.h 里（phmap.h 本身没有），判据别看错文件
if [ -f "$PHMAP_INC" ] && grep -q "define PHMAP_VERSION_MAJOR 2" \
        "$PREFIX/include/parallel_hashmap/phmap_config.h" 2>/dev/null; then
    echo "[4/5] phmap 已在位：$(dirname "$PHMAP_INC") —— 跳过"
else
    # 上游 cmake/Dependencies.cmake 自己钉 v2.0.0；这里同源同版本，只是提前装进前缀树，
    # 让 inject.cmake 能直接定义 phmap::phmap（离线机器 / CI 沙箱上 configure 不再 clone GitHub）。
    TGZ="$TMP/phmap-$PHMAP_VER.tar.gz"
    if [ ! -s "$TGZ" ]; then
        curl -sSL --retry 3 --max-time 300 -o "$TGZ.part" \
             https://api.github.com/repos/greg7mdp/parallel-hashmap/tarball/v$PHMAP_VER
        mv "$TGZ.part" "$TGZ"
    fi
    tar xzf "$TGZ" -C "$TMP"
    SRCDIR="$(find "$TMP" -maxdepth 1 -type d -name 'greg7mdp-parallel-hashmap-*' | head -1)/parallel_hashmap"
    [ -f "$SRCDIR/phmap.h" ] || { echo "✗ tarball 里没有 parallel_hashmap/phmap.h"; exit 1; }
    mkdir -p "$PREFIX/include/parallel_hashmap"
    cp -a "$SRCDIR/." "$PREFIX/include/parallel_hashmap/"
    echo "[4/5] 装好：$PHMAP_INC（v$PHMAP_VER）"
fi

# ---- 5/5 fmtlog 26r3 副本（访问说明符补丁）------------------------------------
if [ -f "$FMTLOG_26R3/fmtlog.h" ] && grep -q "PATCH(acar 26-3)" "$FMTLOG_26R3/fmtlog.h"; then
    echo "[5/5] fmtlog-2.0.0-26r3 已在位且已打补丁 —— 跳过"
else
    [ -d "$FMTLOG_BASE" ] || { echo "✗ 缺基线 fmtlog：$FMTLOG_BASE（26-2 那套前置依赖，见 opt/BUILD_REPRO.md）"; exit 1; }
    [ -f "$FMTLOG_PATCH" ] || { echo "✗ 缺补丁 $FMTLOG_PATCH"; exit 1; }
    [ -d "$FMTLOG_26R3" ] || cp -a "$FMTLOG_BASE" "$FMTLOG_26R3"
    patch -p1 -N -d "$FMTLOG_26R3" < "$FMTLOG_PATCH"
    grep -q "PATCH(acar 26-3)" "$FMTLOG_26R3/fmtlog.h" || { echo "✗ 补丁没生效"; exit 1; }
    echo "[5/5] 打好：$FMTLOG_26R3（仅访问说明符，函数体零改动）"
fi

echo
echo "全部就位。下一刀："
echo "  TARGET=bench bash opt/scripts/configure_repro.sh   # 已默认指到 mathdx-${MATHDX_VER%.*} / tl-expected / fmtlog-2.0.0-26r3"
