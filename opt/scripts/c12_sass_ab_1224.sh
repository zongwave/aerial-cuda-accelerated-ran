#!/usr/bin/env bash
# c12_sass_ab_1224.sh —— 候选 12 的**排板前离线 A/B**（0 板窗）：证明臂相对 F13 **只**改了该改的两颗核
# -------------------------------------------------------------------------------------
# 为什么必须先跑这一棒再排板：
#   候选 12 改的是一枚 constexpr 常量（CRC24A_SEG_WORDS），它同时被 **DL-TB 与 UL-TB 两颗核**、
#   以及**两处 launch grid 的推导**用到。如果 A/B 出来是"361 颗里有 7 颗不同"，那说明编译器顺手
#   改了别的东西 ⇒ 后面 ncu 看到的任何差异都归不到这刀上，跑分等于白烧。
#   跨目录 md5 **不能**当证据（.so 里嵌构建目录绝对路径）⇒ 只能逐指令比 SASS（教训写死在
#   opt/tools/so_sass_equal_1224.py 文件头）。
#
# 判据（写死，与 opt/scripts/c12ncu_1224.sh 头部的预登记同一条）：
#   libcuphy.so        逐指令不同 = **0**            （TB 两颗核都在 libcuphy_ldpc 里）
#   libcuphy_ldpc.so   逐指令不同 = **2** 且差异核名**恰好**是
#                      crcDownlinkPdschTransportBlockKernel + crcUplinkPuschTransportBlockKernel
#   任何一条不满足 ⇒ rc=1 ⇒ **不许排板**（不是候选判死，是"归因不成立，先去查为什么多改了"）
#
# 静态条数**不参与判定**（s16 实测两臂 848/848、648/648 条数相同但内容不同；§5.5.19/§5.5.21
# 已经两次"静态与热路径反号"，这里静态根本不动，账全在动态侧）。
#
# 用法：bash opt/scripts/c12_sass_ab_1224.sh [臂目录 ...]
#       F13_REF=<F13 镜像目录>  ARMS_ROOT=<libs_arm>  CUDA_CUOBJDUMP=<cuobjdump>
# 退出码：0=全部臂 A/B 成立 / 1=任一臂不成立 / 2=工具或档案缺失
set -uo pipefail
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
P=${AIRAN_ON_30:-$HOME/wzong/workspace/airan}
ARMS_ROOT=${ARMS_ROOT:-$P/libs_arm}
F13_REF=${F13_REF:-$P/offline_1224/libs_1224/F13}
TOOL="$REPO/opt/tools/so_sass_equal_1224.py"
DL_K=crcDownlinkPdschTransportBlockKernel
UL_K=crcUplinkPuschTransportBlockKernel
[ -f "$TOOL" ] || { echo "缺 $TOOL"; exit 2; }
[ -f "$F13_REF/libcuphy.so" ] && [ -f "$F13_REF/libcuphy_ldpc.so" ] \
  || { echo "缺 F13 镜像 $F13_REF（交付跑分态原件的副本）⇒ 没有基线就没有 A/B"; exit 2; }
ARMS=("$@")
if [ ${#ARMS[@]} = 0 ]; then
  for D in "$ARMS_ROOT"/C12s*; do [ -d "$D" ] && ARMS+=("$D"); done
fi
[ ${#ARMS[@]} -gt 0 ] || { echo "$ARMS_ROOT 下没有臂目录 ⇒ 先跑 opt/scripts/c12_build_arms_1224.sh"; exit 2; }
rc_all=0
for D in "${ARMS[@]}"; do
  NAME=$(basename "$D")
  OUT="$D/SASS_AB.txt"
  { echo "ts=$(date -u +%FT%TZ)"
    echo "arm=$NAME"
    echo "arm_dir=$D"
    echo "f13_ref=$F13_REF"
    echo "f13_md5_cuphy=$(md5sum "$F13_REF/libcuphy.so" | cut -d' ' -f1)"
    echo "f13_md5_ldpc=$(md5sum "$F13_REF/libcuphy_ldpc.so" | cut -d' ' -f1)"
    echo "arm_md5_cuphy=$(md5sum "$D/libcuphy.so" 2>/dev/null | cut -d' ' -f1)"
    echo "arm_md5_ldpc=$(md5sum "$D/libcuphy_ldpc.so" 2>/dev/null | cut -d' ' -f1)"
    echo "gate=so_sass_equal_1224.py（逐指令；构建目录路径串已归一）"
  } > "$OUT" 2>&1
  ok=1
  for L in libcuphy libcuphy_ldpc; do
    if [ ! -f "$D/$L.so" ]; then echo "$L.so: 臂里没有这枚 ⇒ A/B 不完整" >> "$OUT"; ok=0; continue; fi
    TXT=$(python3 "$TOOL" "$D/$L.so" "$F13_REF/$L.so" 2>&1)
    RC=$?
    ND=$(printf '%s\n' "$TXT" | sed -n 's/.*逐指令不同=\([0-9]*\).*/\1/p' | head -1)
    printf '%s\n' "$TXT" | grep -v '^     ' >> "$OUT"
    echo "check_$L: tool_rc=$RC differing=${ND:-读不出来}" >> "$OUT"
    if [ "$L" = libcuphy ]; then
      [ "${ND:-x}" = 0 ] || { echo "  ⇒ 不成立：libcuphy.so 应当**一颗都不变**（TB 两颗核在 ldpc 里）" >> "$OUT"; ok=0; }
    else
      [ "${ND:-x}" = 2 ] || { echo "  ⇒ 不成立：应当**恰好 2 颗**不同，实得 ${ND:-读不出来}" >> "$OUT"; ok=0; }
      NK=$(printf '%s\n' "$TXT" | sed -n 's/^---- \([^ ]*\).*/\1/p')
      H_DL=$(printf '%s\n' "$NK" | grep -c "$DL_K")
      H_UL=$(printf '%s\n' "$NK" | grep -c "$UL_K")
      TOT=$(printf '%s\n' "$NK" | grep -c .)
      echo "  diff_kernels: 总=$TOT DL=$H_DL UL=$H_UL" >> "$OUT"
      printf '%s\n' "$NK" | sed 's/^/  · /' >> "$OUT"
      { [ "${H_DL:-0}" = 1 ] && [ "${H_UL:-0}" = 1 ] && [ "${TOT:-0}" = 2 ]; } \
        || { echo "  ⇒ 不成立：差异核名集合不等于 {$DL_K, $UL_K} ⇒ **归因不成立，不许排板**" >> "$OUT"; ok=0; }
    fi
  done
  if [ "$ok" = 1 ]; then
    echo "VERDICT=OK 只有 DL-TB 与 UL-TB 两颗核变了 ⇒ 可以排归因门" >> "$OUT"
    echo "$NAME: A/B OK ⇒ $OUT"
  else
    echo "VERDICT=NOT_OK 归因不成立 ⇒ 不许排板，先查为什么多改了/少了改了" >> "$OUT"
    echo "$NAME: A/B **不成立** ⇒ $OUT"
    rc_all=1
  fi
done
exit $rc_all
