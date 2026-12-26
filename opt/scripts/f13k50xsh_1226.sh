#!/bin/bash
# f13k50xsh_1226.sh —— 起 **交付臂 F13 @K=50 跨跑分壳第 2、3 发**（仓库自带壳）
#   预登记判据 P1~P7：opt/notes/f13_k50_xshell_prereg_1226.md（12-26 07:3x UTC 落盘，出数前）
#
# 为什么只补两发：K=50 交付臂在册档案里唯一薄的一格是"④跨壳只有 n=1"
#   （容量六轮 6/6 PASS + 位级 + aff 都在，见那份预登记 §0 的现跑账）。
#   候选臂 C69@K=50 已有 n=3，交付臂停在 n=1 ⇒ 把 n 补齐，不多烧板窗。
#
# 与 c69k51xsh_1226.sh 同一个坑同一个防法：`cap_repoN_1223.sh` 的 CONFIG 缺省是
#   `cmcc_tdd_k$K.yaml`，仓库里只有 k49/k50 两份 ⇒ 这里**显式指认既有那份冻结件**，K 由命令行给；
#   **绝不新建配置文件**（那是动 CMCC 测试配置）。
#
# 用法（.31；板窗 FIFO，加棒走 enqueue_1224.sh 接力，不插队）：
#   UPSTREAM="<队尾 pid>" MAXWAIT_H=8 ENQ_CMD="bash tools/f13k50xsh_1226.sh" \
#     setsid nohup bash tools/enqueue_1224.sh >>runs31/enqueue_1224.log 2>&1 </dev/null &
#   演习（不起轮，只看门与臂自足性）：DRY=1 bash tools/f13k50xsh_1226.sh
# 板时预算：2 × ~40min ≈ 80 分钟
set -uo pipefail
P=${P:-$HOME/wzong/workspace/airan}
export K=${K:-50}
export LIBDIR=${LIBDIR:-F13}                              # cap_repoN 拼的是 $P/libs/$LIBDIR ⇒ 交付臂 F13（81814e3a + fb83ddf9）
export RUNS=${RUNS:-2}
export TAG=${TAG:-cloneRepo_f13e_k50}
export CONFIG=${CONFIG:-$P/E2/acar/opt/configs/cmcc_tdd_k50.yaml}   # 既有冻结件，一字未改
export QMAX=${QMAX:-26} GPU_ID=${GPU_ID:-4} NUMA_ID=${NUMA_ID:-4}
export NOTLATER=${NOTLATER:-$(date -d "+5 hours" +%s)}
WANT_SO=${WANT_SO:-81814e3a+fb83ddf9}
[ -f "$CONFIG" ] || { echo "缺 $CONFIG ⇒ 不起" >&2; exit 2; }
cd "$P" || exit 2
md5_() { md5sum "$1" 2>/dev/null | awk '{print substr($1,1,8)}'; }
CUR_A=$(md5_ "$P/libs/${LIBDIR}/libcuphy.so"); CUR_B=$(md5_ "$P/libs/${LIBDIR}/libcuphy_ldpc.so")
if [ "$CUR_A+$CUR_B" != "$WANT_SO" ] && [ "${FORCE:-0}" != 1 ]; then
  echo "$LIBDIR 实测 so=$CUR_A+$CUR_B ≠ 交付臂 $WANT_SO ⇒ **不起**（换臂的数不可与交付档混比；确要跑请 FORCE=1 并写理由）"
  exit 2
fi
if [ "${DRY:-0}" = 1 ]; then
  echo "[DRY] 臂 $LIBDIR=$CUR_A+$CUR_B K=$K RUNS=$RUNS TAG=$TAG yaml=$(basename "$CONFIG")($(md5_ "$CONFIG"))"
  echo "[DRY] 会走 tools/cap_repoN_1223.sh 逐轮开门（boost）；预登记 P1~P7 出数后不改字"
  bash tools/cap_repoN_1223.sh --gate
  exit $?
fi
echo "$(date -u '+%F %T') [LAUNCH] 臂=$LIBDIR($CUR_A+$CUR_B) CONFIG=$CONFIG($(md5sum "$CONFIG" | cut -c1-8)) K=$K RUNS=$RUNS TAG=$TAG 死线=$(date -u -d @$NOTLATER '+%m-%d %H:%M') UTC ⇒ 预登记见 opt/notes/f13_k50_xshell_prereg_1226.md"
exec bash tools/cap_repoN_1223.sh
