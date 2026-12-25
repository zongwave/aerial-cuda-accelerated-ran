#!/bin/bash
# repro_build_sass_1225.sh —— "从这个仓库 clone 出来编译，能不能复现板上正在跑分的那枚交付库"（0 板窗，CPU 密集）
#
# 为什么要有它（12-25）：⑤ 构建侧继承一直是**按继承成立**——`repro_anchor_check_1225.sh` 只证明
# "影响构建树的路径自锚点起一个字没动"，逐指令比对只在锚点那一次做过（§5.5.25）。
# 继承会在下面这些情况下悄悄失效：编译器版本变了 / 依赖（HDF5、fmtlog、submodule 存在性）变了 /
# 有人改了 cmake 配方但没改 PATHS 清单。这三样 `git diff` 一个都看不见 —— 只有真编一次看得见。
#
# 判据为什么必须是 SASS 而不是 md5：.so 里嵌了构建目录绝对路径（RPATH + 上百条 /home/... 串），
# **换目录 md5 必不相同**（§「md5 在这里是假证据」）。所以 md5 只打印、不参与判定。
# 退出码：0 = 两枚 .so 逐指令全同 / 1 = 有指令差异 / 2 = 用法或前置条件不满足 / 3 = clone 失败 /
#        4 = 编译失败 / 5 = 比对口径不足一半（只比成一枚不算通过）
set -uo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
SASS=$REPO/opt/tools/so_sass_equal_1224.py
BRANCH=opt/cmcc-l20
SRC=${SRC:-file://$REPO}          # 缺省走本地（GitHub 直连实测 21~28KB/s，125MB 源码等不起；见 BUILD_REPRO）
REFDIR=""                          # 交付库所在目录（含 libcuphy.so / libcuphy_ldpc.so）；缺省从板上 scp -p
BOARD=${BOARD:-ft@10.9.11.31}
ARM_LIBS=${ARM_LIBS:-~/wzong/workspace/airan/libs/F13}
JOBS=${JOBS:-48}
CUDA=${CUDA:-/usr/local/cuda-12.8}
KEEP=0
say() { printf '%s\n' "$*"; }
while [ $# -gt 0 ]; do
  case "$1" in
    --branch) BRANCH=$2; shift 2 ;;
    --src)    SRC=$2; shift 2 ;;
    --ref-dir) REFDIR=$2; shift 2 ;;
    --jobs)   JOBS=$2; shift 2 ;;
    --keep)   KEEP=1; shift ;;
    *) say "未知参数：$1（可用 --branch/--src/--ref-dir/--jobs/--keep）"; exit 2 ;;
  esac
done
[ -x "$CUDA/bin/nvcc" ] || { say "没有 $CUDA/bin/nvcc（构建只能在 .30；.31 无 CUDA 12.8）"; exit 2; }
[ -f "$SASS" ] || { say "缺 $SASS"; exit 2; }

# 落盘目录带时间戳且**只由本次创建**：绝不复用、绝不删除既有目录
# （12-25 实测教训：git clone 被打断后失败退出会**递归删掉目标目录**，
#   如果那目录是别人重建的同名目录，就等于把别人的构建树删了 —— 目录名唯一 + 不 rmtree 才是安全形状）
TS=$(date -u +%m%d_%H%M%S)
# 分支名里的 "/" 必须换掉：opt/cmcc-l20-c69 直接拼进路径会在上层多造一个 repro_b_sass_opt/ 目录
# （能跑，但留一个谁都不认识的父目录，且第二次跑会撞进同一父目录）。
SAFE=${BRANCH//\//_}
WORK=${WORK:-$REPO/../repro_b_sass_${SAFE}_$TS}
WORK=$(python3 -c "import os,sys;print(os.path.normpath(sys.argv[1]))" "$WORK")
[ -e "$WORK" ] && { say "目录已存在：$WORK（本脚本不复用别人的目录）"; exit 2; }
mkdir -p "$WORK" || exit 2
LOG=$WORK/build.log

if [ -z "$REFDIR" ]; then
  REFDIR=$WORK/ref
  mkdir -p "$REFDIR"
  say "取交付库（scp -p）$BOARD:$ARM_LIBS"
  # shellcheck disable=SC2029
  scp -p -q "$BOARD:$ARM_LIBS/libcuphy.so" "$BOARD:$ARM_LIBS/libcuphy_ldpc.so" "$REFDIR/" \
    || { say "取不到板上交付库 ⇒ 没有比对基准"; exit 2; }
fi
for f in libcuphy.so libcuphy_ldpc.so; do
  [ -s "$REFDIR/$f" ] || { say "基准缺 $REFDIR/$f"; exit 2; }
done

say "clone $SRC ($BRANCH) → $WORK"
git clone -q --depth 1 --single-branch --branch "$BRANCH" "$SRC" "$WORK/src" || { say "clone 失败"; exit 3; }
HEAD_SHA=$(git -C "$WORK/src" rev-parse HEAD)
say "源码 tip = $HEAD_SHA"
say "编译（JOBS=$JOBS，约 15~25 分钟，日志 $LOG）"
( cd "$WORK/src" && CUDA=$CUDA BUILD=$WORK/src/build-check JOBS=$JOBS bash opt/scripts/build_repro.sh lib ) >"$LOG" 2>&1
RC=$?
[ $RC -eq 0 ] || { say "编译失败 rc=$RC ⇒ 看 $LOG"; tail -5 "$LOG" | sed 's/^/   | /'; exit 4; }

LIB=$WORK/src/build-check/cuPHY/src/cuphy
say ""; say "=== 产物 vs 交付库（md5 只打印，不参与判定）==="
md5sum "$LIB/libcuphy.so" "$LIB/libcuphy_ldpc.so" "$REFDIR/libcuphy.so" "$REFDIR/libcuphy_ldpc.so" 2>&1 | sed 's/^/   /'
say ""; say "=== 逐指令比对（判定只看这里）==="
python3 "$SASS" "$LIB/libcuphy.so"      "$REFDIR/libcuphy.so";      RC1=$?
python3 "$SASS" "$LIB/libcuphy_ldpc.so" "$REFDIR/libcuphy_ldpc.so"; RC2=$?
say ""; say "rc(libcuphy)=$RC1  rc(libcuphy_ldpc)=$RC2"
if [ $RC1 -eq 0 ] && [ $RC2 -eq 0 ]; then
  say "⇒ ✓ $BRANCH（$HEAD_SHA）clone 编译出来的 device 代码，与板上正在跑分的那枚**逐指令相同**"
  OUT=0
elif [ $RC1 -eq 0 ] || [ $RC2 -eq 0 ]; then
  say "⇒ ✗ 只比成一枚（口径不足一半不算通过）"; OUT=5
else
  say "⇒ ✗ 与交付库有指令差异 ⇒ 这一支不是交付库的来源，别引用它说'clone 能复现'"; OUT=1
fi
if [ $KEEP -eq 0 ] && [ $OUT -eq 0 ]; then
  say "（保留构建树供复查：$WORK；要清理请人工确认后再删 —— 本脚本不删目录）"
else
  say "构建树保留在 $WORK 供排查"
fi
exit $OUT
