#!/usr/bin/env bash
# =============================================================================
# mk_allreg126.sh —— 把两颗 allreg TU 用 ptxas 12.6 重编并重链出 libcuphy_ldpc.so
#                    （"clone+编译 == 交付设备码"的最后一步，12-22 定版）
#
# 为什么需要这一步（数据在这儿，别再去猜）：
#   交付的 libcuphy_ldpc.so(90b64846) 是**混合工具链**的产物，不是一整棵树一个 nvcc 编出来的：
#     · 整树用 CUDA 12.8 重建（= opt/scripts/build_repro.sh 的默认）→ 与交付差 **7** 颗核
#         1 颗 = 有意的 sp4（crcDownlinkPdschCodeBlocksKernel 1120→1472）
#         6 颗 = ldpc2_BG1_index_fp_x2_allreg_* （8944/7768/9040/9040/8944/7768 → 12.8 少 16~24 条）
#     · 整树改用 CUDA 12.6 重建 → 反而差 **13** 颗（allreg 对上了，但 6 颗 fused_dl_rm/scrambling、
#       4 颗 ldpc2_BG2_*、2 颗 crc TB 核各差 8~120 条），而且**根本编不完**：
#       cupti_helper.cpp 用的 CUpti_ActivityDeviceGraphTrace 是 12.8 CUPTI 才有的类型。
#     · 只把 error_correction/ldpc2_index_fp_x2_allreg{,_regapp}.cu 这两颗 TU 换成 12.6 产物
#       → **kernels_total=361 differing=1**，唯一那条就是有意 sp4；19 颗 allreg 核逐条机器码全同。
#   ⇒ 结论：**默认构建必须留在 12.8**（整树降 12.6 是错的方向）；要跟交付逐核对齐，就只换这两颗。
#
# 这条脚本干的事，与 12-22 手工做出 C 臂的过程逐字等价，但**不手抄编译参数**：
# 编译命令是从构建树的 build.make 里 `make -n` 出来的，只把 nvcc 的路径换成 $CUDA126；
# 链接命令用的是同一棵树 CMakeFiles/cuphy_ldpc.dir/link.txt，只替换那两枚 .o 和 -o 输出名（共 3 处）。
# 所有产物只写到 $OUT，**不覆盖构建树里的任何文件**（也绝不碰交付 libcuphy.so）。
#
# 用法：
#   BUILD=$PWD/build-repro bash opt/scripts/mk_allreg126.sh
#   DELIVERED_LDPC=/path/交付/libcuphy_ldpc.so BUILD=... bash opt/scripts/mk_allreg126.sh   # 顺带跑普查门
# 可覆盖：CUDA126(/usr/local/cuda-12.6)  OUT($BUILD/allreg126)
#
# ⚠ 这只解决"**设备码与交付相同**"。它是否**更快**是另一件事，判据只有一个：
#   同一安静窗口与 B 臂（默认 12.8 构建）交错比价 + 板上 `[ref_check 50 cells] PASS`。
#   在那之前不要拿它替交付档（现交付档 = 单卡 K=49）。
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"

BUILD="${BUILD:-$PWD/build-repro}"
case "$BUILD" in /*) ;; *) BUILD="$PWD/$BUILD" ;; esac
CUDA126="${CUDA126:-/usr/local/cuda-12.6}"
OUT="${OUT:-$BUILD/allreg126}"

TOPREL="cuPHY/src/cuphy"                                        # 相对**构建树根**的目录，make -f 要用这个口径
LDPC_DIR="$BUILD/$TOPREL"
LDPC_OBJ_DIR="$LDPC_DIR/CMakeFiles/cuphy_ldpc.dir"
LINK_TXT="$LDPC_OBJ_DIR/link.txt"
BUILD_MAKE_REL="$TOPREL/CMakeFiles/cuphy_ldpc.dir/build.make"    # -C $BUILD -f 之后才是 CMake 认的路径
BUILD_MAKE="$BUILD/$BUILD_MAKE_REL"
LIB="$LDPC_DIR/libcuphy_ldpc.so"

# 要换的两颗 TU（相对 cuphy_ldpc 对象目录），写死在这里是有意的：
# 只有这两颗的交付对象出自 12.6，多换一颗就是凭猜改口径。
TUS=( "error_correction/ldpc2_index_fp_x2_allreg.cu"
      "error_correction/ldpc2_index_fp_x2_allreg_regapp.cu" )

[ -d "$LDPC_OBJ_DIR" ] || { echo "mk_allreg126: 没有构建树对象目录 $LDPC_OBJ_DIR —— 先跑 opt/scripts/build_repro.sh lib" >&2; exit 2; }
[ -f "$LIB" ]          || { echo "mk_allreg126: 构建树里还没有 $LIB（cuphy_ldpc 没编完？）" >&2; exit 2; }
for need in "$LINK_TXT" "$BUILD_MAKE"; do
  [ -f "$need" ] || { echo "mk_allreg126: 缺 $need（cuphy_ldpc 的目标文件目录不完整？先跑 opt/scripts/build_repro.sh lib）" >&2; exit 2; }
done
[ -x "$CUDA126/bin/nvcc" ] || { echo "mk_allreg126: 找不到 $CUDA126/bin/nvcc（CUDA126=<路径> 覆盖）" >&2; exit 2; }
mkdir -p "$OUT"

echo "=== [1/3] 从 build.make 取真实编译命令，只改三处（编译器路径 / 输出对象 / -MF 依赖文件落点） ==="
# 做法：把 make -n 打印出来的那一整行**原样**写成 shell 脚本（它本来就是给 /bin/sh 的命令行，
# 原样落盘再执行 = 引号/转义一定是对的），然后只对两处做 sed：
#   ① 行首 `cd <dir> && <...>/bin/nvcc` 的编译器路径；② 行尾 `-o CMakeFiles/...cu.o` 的输出名；
#   ③ `-MF` 的依赖文件落点（不改它会顺手改写作业构建树里的 *.cu.o.d）。
# 生成的 $OUT/cc_*.sh 留在原地当证据，脚本还会打印 diff：除这三处之外不应有任何差异。
# （别学第一版把命令拆成变量再 eval：make 打印里的 \" 转义在二次引号里会变成另一套 argv，
#   现象是 nvcc 报 "A single input file is required" —— 看着像参数错，其实是被我改坏了。）
OBJS=()
for tu in "${TUS[@]}"; do
  obj="${tu%.cu}.cu.o"
  target="$TOPREL/CMakeFiles/cuphy_ldpc.dir/$obj"
  recipe="$(make -snB -C "$BUILD" -f "$BUILD_MAKE_REL" "$target" 2>/dev/null \
              | { grep -E '(^|&& )[^ ]*/nvcc ' || true; } | head -1)"
  [ -n "$recipe" ] || { echo "mk_allreg126: 从 build.make 没抠出 $obj 的编译命令（构建系统变了？看 $BUILD_MAKE）" >&2; exit 3; }
  case "$recipe" in *" && "*) ;; *) echo "mk_allreg126: 命令行里没有预期的 'cd <dir> && nvcc' 结构，停：$obj" >&2; exit 3 ;; esac
  objtail="CMakeFiles/cuphy_ldpc.dir/$obj"
  dst="$OUT/$(basename "${obj%.o}")_cu126.o"   # basename：否则 dst 会带 error_correction/ 这层不存在的目录
  cc="$OUT/cc_$(basename "${obj%.cu.o}").sh"      # basename：obj 里带 error_correction/ 子目录
  printf '#!/bin/sh\nset -e\n%s\n' "$recipe" > "$cc"
  # sed 改三处：①编译器路径 ②输出对象 ③-MF 依赖文件落点（不改它会顺手改写作业构建树里的 *.cu.o.d）。
  # 替换串里的 & 必须转义：sed 替换段里 & = 整段匹配，裸 && 会把匹配文本复制两遍（12-22 踩过）。
  dptail="CMakeFiles/cuphy_ldpc.dir/$obj.d"
  dstd="$OUT/$(basename "${obj}").d"
  sed -i -e "s#&& [^ ]*/nvcc #\\&\\& $CUDA126/bin/nvcc #" -e "s#-o ${objtail}\$#-o $dst#" -e "s#-o ${objtail} #-o $dst #" -e "s#-MF ${dptail}\$#-MF ${dstd}#" -e "s#-MF ${dptail} #-MF ${dstd} #" "$cc"
  grep -q "$CUDA126/bin/nvcc" "$cc" || { echo "mk_allreg126: 编译器没换成功（$cc）—— 原命令行结构变了，去看这一行" >&2; exit 3; }
  grep -q -- "-o $dst" "$cc"        || { echo "mk_allreg126: 输出对象没换成功（$cc）" >&2; exit 3; }
  echo "    $obj"
  echo "      命令落盘 $cc"
  echo "      diff（原 → 新，除那三处不应有别的变化）："
  # 外面必须包 { … || true; }：diff 有差异时**返回 1**，配上 set -euo pipefail 会把整条脚本静默带走
  # （12-22 就被它咬过两次：现象是打印完 diff 就没了，连报错都没有）。
  { diff <(printf '%s\n' "$recipe") "$cc" || true; } | { grep -E '^[<>]' || true; } | cut -c1-160 | sed 's/^/        /'
  # 重编这两颗 TU 各要几分钟；已存在且比源新就跳过（FORCE=1 强制重编）。
  if [ -z "${FORCE:-}" ] && [ -s "$dst" ] && [ "$dst" -nt "$REPO/cuPHY/src/cuphy/$tu" ]; then
    echo "      跳过编译：$(basename "$dst") 已存在且比源新（FORCE=1 可强制重编）"
  else
    sh "$cc"
  fi
  [ -s "$dst" ] || { echo "mk_allreg126: $dst 没产出（看 $cc）" >&2; exit 3; }
  OBJS+=( "$dst" )
done
[ "${#OBJS[@]}" -eq "${#TUS[@]}" ] || { echo "mk_allreg126: 编译对象数不对（${#OBJS[@]} ≠ ${#TUS[@]}）" >&2; exit 3; }

echo "=== [2/3] 用同一棵树的 link.txt 重链，只替换那枚 -o 输出 + 那两枚 .o ==="
# ⚠ link.txt 里**没有** "cd <dir> && " 前缀 —— 12-22 实测它直接以 /usr/bin/g++ 开头。
# 别照 build.make 的经验照抄：CMake 对**编译 recipe** 才把 "cd <dir> && " 写进命令文本，
# 对**链接**是在 cmake_link_script.cmake 里用 execute_process(WORKING_DIRECTORY <target 的 bin 目录>)
# 做的，所以 link.txt 只有裸命令。⇒ 工作目录取 $LDPC_DIR，link.txt 里的相对对象路径才解析得了。
linkline="$(cat "$LINK_TXT")"
orig_linkline="$linkline"
for tu in "${TUS[@]}"; do
  obj="${tu%.cu}.cu.o"
  old="CMakeFiles/cuphy_ldpc.dir/$obj"
  new="$OUT/$(basename "${obj%.o}")_cu126.o"     # 必须与上面 dst 的算法逐字一致
  case "$linkline" in
    *"$old"*) linkline="${linkline//$old/$new}" ;;
    *) echo "mk_allreg126: link.txt 里没有 $old ⇒ 这棵树的目标清单和预期不符，停" >&2; exit 3 ;;
  esac
done
# 产物名改到 $OUT 里，绝不覆盖树内那份（交付/基准 libcuphy_ldpc.so 谁都不许碰）。
OUTLIB="$OUT/libcuphy_ldpc.so"
case "$linkline" in *" -o libcuphy_ldpc.so "*) ;; *) echo "mk_allreg126: 没在 link.txt 里找到 '-o libcuphy_ldpc.so' 输出段" >&2; exit 3 ;; esac
linkline="${linkline/-o libcuphy_ldpc.so /-o $OUTLIB }"
# 原样落盘再执行（同 [1/3] 的理由：这行本来就是给 /bin/sh 的，拆成变量再 eval 会把转义改坏）。
printf '#!/bin/sh\nset -e\ncd %s\n%s\n' "$LDPC_DIR" "$linkline" > "$OUT/link.sh"
echo "    链接脚本落盘 $OUT/link.sh（cd $LDPC_DIR + link.txt 改写行）"
_split() { tr ' ' '\n' <<<"$1" | grep -vE '^$'; }
echo "    只在 link.txt 上改了这些 token（期望恰好 3 处：2 枚 .o + 1 枚输出名）："
{ diff <(_split "$orig_linkline") <(_split "$linkline") || true; } | { grep -E '^[<>]' || true; } | sed 's/^/      /'
NCH="$({ diff <(_split "$orig_linkline") <(_split "$linkline") || true; } | { grep -cE '^<' || true; })"
[ "$NCH" = "3" ] || echo "    WARN: 改动 token 数 = $NCH（预期 3）。去 $OUT/link.sh 复核再采信。" >&2
# 链接前的自检：两枚替换对象必须真的存在且非空，否则 ld 只会给出看不懂的缺符号错误。
for o in "${OBJS[@]}"; do
  [ -s "$o" ] || { echo "mk_allreg126: 缺编译对象 $o，不链接" >&2; exit 3; }
done
sh "$OUT/link.sh"
[ -s "$OUTLIB" ] || { echo "mk_allreg126: 链接没产出 $OUTLIB（看上面的 ld 报错）" >&2; exit 3; }
md5sum "$OUTLIB" "$LIB" | sed 's#^#    #'

echo "=== [3/3] 普查门：新产物自身核数 + （可选）对交付逐核 ==="
CUOBJ="${CUDA_CUOBJDUMP:-/usr/local/cuda-12.8/bin/cuobjdump}"
[ -x "$CUOBJ" ] || CUOBJ="$(command -v cuobjdump || true)"
if [ -n "$CUOBJ" ]; then
  CUDA_CUOBJDUMP="$CUOBJ" python3 "$REPO/opt/tools/sassmulti.py" "$OUT/libcuphy_ldpc.so" | tail -n 1
  if [ -n "${DELIVERED_LDPC:-}" ] && [ -f "$DELIVERED_LDPC" ]; then
    echo "    对交付：$DELIVERED_LDPC"
    echo "    期望 **differing=1**，且唯一那条是 crcDownlinkPdschCodeBlocksKernel 1120→1472（有意的 sp4）"
    CUDA_CUOBJDUMP="$CUOBJ" python3 "$REPO/opt/tools/sassmulti.py" "$DELIVERED_LDPC" "$OUT/libcuphy_ldpc.so" | tail -n 6
  else
    echo "    NOTE: 未设 DELIVERED_LDPC，跳过对交付那一门"
  fi
else
  echo "    NOTE: 找不到 cuobjdump，跳过普查（可用 CUDA_CUOBJDUMP=<路径> 指定）"
fi
echo "产物：$OUT/libcuphy_ldpc.so（拿去做 A/B 时记得与默认 12.8 构建同窗交错，且过板上 ref_check）"
