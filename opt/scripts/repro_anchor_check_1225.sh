#!/bin/bash
# repro_anchor_check_1225.sh —— "clone tip 编译 == 交付库"这条等式现在**还成立吗**（2 秒，0 板窗）
#
# 背景：等式不是在每一个 commit 上重测的。它在一枚**锚点 commit** 上用逐指令比对测过
# （§5.5.25：`so_sass_equal_1224.py` RC=0，libcuphy 1082 核 / libcuphy_ldpc 361 核，
#  对的是板上正在跑分的 libs/F13 = 81814e3a + fb83ddf9）。此后只要**影响构建树的路径**
# 一个字没动，等式就按继承成立；动了一个字，等式立刻降级成"待重放"——不许凭"我只改了脚本"就宣称仍成立。
#
# 用法: bash opt/scripts/repro_anchor_check_1225.sh [锚点]     # 锚点缺省 F13merge=4333d24
# 退出码: 0 = 构建树与锚点逐字相同（等式按继承成立） / 1 = 有差异 ⇒ 去重放 §5.5.25 那次比对
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 2
# ⚠ 这里的缺省值是**比对基线**（F1+F3 并入交付支那一枚），不是"臂登记表锚点"，两者故意不同：
#   12-28 起 opt/notes/arm_registry_1228.tsv 里 F13 的 anchor 前移到 39b09ca（那枚在 .30 上真编过、
#   逐指令核过，见 opt/OPTIMIZATIONS.md §5.5.113），而本脚本缺省值**不前移** —— 前移就等于把
#   "自 4333d24 起 205 支提交影响构建树的路径 0 改动"这格证据自己扔掉（自己跟自己对齐必然绿）。
#   两个锚点各管什么，见 opt/BUILD_REPRO.md「锚点在哪一枚 commit」那节的 12-28 按语。
ANCHOR=${1:-4333d24}
# 影响产物的路径清单。**别漏 opt/scripts/build_repro.sh / configure_repro.sh**：
# 源码一个字不动、只改配置配方，编出来的 .so 照样变（§「坑不在编译参数里」一整节都是这个）。
PATHS=(cuPHY cuPHY-CP testBenches aerial_common cmake opt/cmake
       opt/scripts/build_repro.sh opt/scripts/configure_repro.sh opt/scripts/mk_allreg126.sh)
git rev-parse --verify -q "${ANCHOR}^{commit}" >/dev/null || { echo "锚点 ${ANCHOR} 不存在"; exit 2; }
echo "锚点 ${ANCHOR} = $(git log -1 --format='%h %ad %s' --date=short "$ANCHOR")"
echo "HEAD      = $(git log -1 --format='%h %ad %s' --date=short HEAD)"
D=$(git diff --stat "$ANCHOR" HEAD -- "${PATHS[@]}" | tail -1)
if [ -z "$D" ]; then
  echo "构建树差异：无（比对路径：${PATHS[*]}）"
  echo "⇒ 等式按继承成立：照本 tip clone 编译 = 锚点上逐指令核过的那份交付库（§5.5.25）"
  echo "⇒ 想自己再核一次：CUDA=/usr/local/cuda-12.8 BUILD=$PWD/build-check JOBS=24 bash opt/scripts/build_repro.sh lib"
  echo "   然后 python3 opt/tools/so_sass_equal_1224.py <新 lib> <libs/F13 同名 lib>（跨目录 md5 无意义，.so 嵌构建路径）"
  exit 0
fi
echo "构建树差异：$D"
echo "⇒ **等式已降级为待重放**：重跑 §5.5.25 的逐指令比对（并把新锚点写回本脚本缺省值与 BUILD_REPRO.md）"
exit 1
