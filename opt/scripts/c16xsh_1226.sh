#!/bin/bash
# =============================================================================
# c16xsh_1226.sh —— 候选 16 的 **G4 跨壳**（仓库自带壳 cap_repoN_1223.sh），**只有 G3 过了才允许起**
#
# 预登记：opt/notes/cand16_256x5_prereg_1226.md 的 G4 —— 补 >=3 发，**无一发跌破 15µs** 才算过。
#   为什么这一格非补不可：交付臂 F13 在册最薄的一格正是跨壳（5 发 4/5，越线那发 **−4.9µs**）。
#   自研壳 6/6 而跨壳不稳 ⇒ 只能说"同壳有效、跨壳不稳"，不能升档。
#
# 与 f13k50xsh_1226.sh 同一个坑同一个防法：cap_repoN_1223.sh 的 CONFIG 缺省是 cmcc_tdd_k$K.yaml，
#   仓库里只有 k49/k50 两份 ⇒ 这里**显式指认既有那份冻结件**，K 由命令行给；**绝不新建配置文件**。
#
# 用法（.31）：
#   STAGES_OK=1 setsid nohup bash tools/c16xsh_1226.sh >>runs31/c16xsh_1226.log 2>&1 </dev/null &
#   DRY=1 bash tools/c16xsh_1226.sh            # 只看门与臂自足性，不起轮
#   ⚠ 必须先确认 G3 = score_run --need 6 rc=0，再把 STAGES_OK=1 传进来（缺省不起，防手滑抢跑）
# 板时预算：3 × ~40min ≈ 120 分钟
# =============================================================================
set -uo pipefail
P=${P:-$HOME/wzong/workspace/airan}
export K=${K:-50}
export LIBDIR=${LIBDIR:-c16}
export RUNS=${RUNS:-3}
export TAG=${TAG:-cloneRepo_c16_k50}
export CONFIG=${CONFIG:-$P/E2/acar/opt/configs/cmcc_tdd_k50.yaml}   # 既有冻结件，一字未改
export QMAX=${QMAX:-26} GPU_ID=${GPU_ID:-4} NUMA_ID=${NUMA_ID:-4}
export NOTLATER=${NOTLATER:-$(date -d "+6 hours" +%s)}
WANT_SO=${WANT_SO:-0c1ac0e3+f6731185}
[ "${STAGES_OK:-0}" = 1 ] || { echo "G3 未确认（须先 score_run.py --need 6 rc=0）⇒ 不起 G4。确认后再 STAGES_OK=1 起。"; exit 2; }
[ -f "$CONFIG" ] || { echo "缺 $CONFIG ⇒ 不起" >&2; exit 2; }
cd "$P" || exit 2
md5_() { md5sum "$1" 2>/dev/null | awk '{print substr($1,1,8)}'; }
CUR_A=$(md5_ "$P/libs/${LIBDIR}/libcuphy.so"); CUR_B=$(md5_ "$P/libs/${LIBDIR}/libcuphy_ldpc.so")
if [ "$CUR_A+$CUR_B" != "$WANT_SO" ] && [ "${FORCE:-0}" != 1 ]; then
  echo "$LIBDIR 实测 so=$CUR_A+$CUR_B ≠ 预登记的 $WANT_SO ⇒ 不起（跨壳必须与自研壳同一组二进制）"; exit 2
fi
if [ "${DRY:-0}" = 1 ]; then
  echo "[DRY] 臂 $LIBDIR=$CUR_A+$CUR_B K=$K RUNS=$RUNS TAG=$TAG yaml=$(basename "$CONFIG")($(md5_ "$CONFIG"))"
  echo "[DRY] 会走 tools/cap_repoN_1223.sh 逐轮开门（boost）；预登记 G4 出数后不改字"
  bash tools/cap_repoN_1223.sh --gate
  exit $?
fi
echo "$(date -u '+%F %T') [LAUNCH-G4] 臂=$LIBDIR($CUR_A+$CUR_B) CONFIG=$CONFIG($(md5_ "$CONFIG")) K=$K RUNS=$RUNS TAG=$TAG ⇒ 预登记 opt/notes/cand16_256x5_prereg_1226.md G4"
exec bash tools/cap_repoN_1223.sh
