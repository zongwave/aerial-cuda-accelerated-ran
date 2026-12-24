#!/usr/bin/env bash
# rebuild_lineinfo_1224.sh —— 用**已配置好的构建树原样 flags** 把单个 .cu 重新编成带 -lineinfo 的 cubin，
# 供 opt/tools/sass_line_attr_1224.py 把 ncu SourceCounters 档案落到**源码行**。零板窗。
#
# 为什么需要它：ncu 的 SourceCounters 只给"每条 SASS 指令执行了多少次"，落到源码要靠**行号**。
# 板上的交付件是 Release 无行号编的（readelf -S 里 .debug_* 一个都没有），所以只能在本机
# 用同一套 flags 重编一次带 -lineinfo 的 cubin，再靠"指令流逐条对齐"把行号搬过去。
#
# 三条不照抄就会翻车的口径（都踩过）：
#  1) flags 必须**从 flags.make 原样取**，只有两处例外：
#     - `-march=armv8.2-a` 要删（那是 cmake 给 host 侧的，nvcc 不认这个写法，直接 "Unknown option"）；
#     - `-DAERIAL_SDK_VERSION=\"...\"` 要删（引号过 shell 会碎成多个输入文件："A single input file is required"）。
#  2) `--generate-code=arch=compute_89,code=[sm_89]` 里的方括号会被 shell 当 **glob** 展开
#     ⇒ 必须先 `set -f`，否则 nvcc 收到多个输入文件（同一个报错，换个坑再踩一遍）。
#  3) 别写回构建树：输出必须落在自己的目录。那份 .o 是证据产生者。
#
# 用法：bash opt/scripts/rebuild_lineinfo_1224.sh <构建树> <flags.make 相对路径> <源文件> <输出 cubin>
#   bash opt/scripts/rebuild_lineinfo_1224.sh \
#        /path/to/build-tipctrl cuPHY/src/cuphy/CMakeFiles/cuphy_ldpc.dir/flags.make \
#        cuPHY/src/cuphy/dl_rate_matching/dl_rate_matching.cu /path/out/dlrm.cubin
set -euo pipefail
set -f                                   # ← 口径 2：禁 glob
BT="${1:?构建树目录}"; FK="${2:?flags.make 相对路径}"; SRC="${3:?源文件}"; OUT="${4:?输出 cubin}"
[ -f "$BT/$FK" ] || { echo "找不到 $BT/$FK（构建树没配置过？先 cmake configure）" >&2; exit 1; }
[ -f "$SRC" ] || { echo "找不到源文件 $SRC" >&2; exit 1; }
SRC=$(readlink -f "$SRC"); mkdir -p "$(dirname "$OUT")"; OUT=$(readlink -f -m "$OUT")
# 口径 5（同样是编出来的，不是猜的）：flags.make 里的 `includes_CUDA.rsp` 是**相对目标产物目录**的路径，
# make 也在该目录下执行编译命令 ⇒ 必须 cd 到 dirname(flags.make)，不能停在构建根；
# 停在根上的症状 = INC 判定为"rsp 不存在"⇒ 静默丢掉整串 -I ⇒ `fatal error: cuphy.h: 没有那个文件或目录`。
OBJDIR="$BT/${FK%/CMakeFiles/*}"      # flags.make 在 <objdir>/CMakeFiles/<target>.dir/ 下 ⇒ 剥到 <objdir>
[ -d "$OBJDIR" ] || { echo "目标产物目录不存在：$OBJDIR" >&2; exit 1; }
FK=$(readlink -f "$BT/$FK"); cd "$OBJDIR"
RSP=$(grep -o 'CMakeFiles/[^ ]*includes_CUDA.rsp' "$FK" | head -1 || true)
INC=()
if [ -n "$RSP" ] && [ -f "$RSP" ]; then INC=(--options-file "$RSP"); else echo "[WARN] 没找到 rsp（$RSP）⇒ 头文件路径会缺" >&2; fi
# 口径 4（12-24 补，这条是**自己踩出来的**）：flags.make 里整行 flags 是**一行**，
# readarray 只按行切 ⇒ 不 tr 就会把整串当**一个** argv 递给 nvcc：
#   nvcc fatal : Unknown option '-isystem ... -O3 -DNDEBUG ...'
# 上一版脚本带着这个 bug 却"跑成功"过，是因为产物其实是另一条手敲命令编的 ⇒ 脚本复现不了自己的证据。
readarray -t CF < <(awk '/^CUDA_FLAGS = /{sub(/^CUDA_FLAGS = /,"");print}' "$FK" \
                    | sed -e 's/-march=[^ ]*//g' -e 's/"//g' | tr -s ' ' '\n' | grep -v '^$')   # ← 口径 1 + 4
readarray -t CD < <(awk '/^CUDA_DEFINES = /{sub(/^CUDA_DEFINES = /,"");print}' "$FK" \
                    | sed -e 's/-DAERIAL_SDK_VERSION=\\?"[^ ]*\\?"//g' | tr -s ' ' '\n' | grep -v '^$')
NVCC=$(awk '/^# compile CUDA with /{print $5}' "$FK"); [ -x "$NVCC" ] || NVCC=nvcc
echo "# $NVCC"
"$NVCC" "${CF[@]}" "${CD[@]}" "${INC[@]}" -lineinfo -cubin -o "$OUT" "$SRC"
echo "OK -> $OUT"
