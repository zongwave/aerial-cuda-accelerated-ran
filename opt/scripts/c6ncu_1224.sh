#!/bin/bash
# =============================================================================
# c6ncu_1224.sh —— 候选 6（:400 运行期整除 → 预计算倒数）的 **ncu 归因门**（同一枚核、同一 grid）
#   源支 = fork `opt/cmcc-l20-cand6`（tip 见 git）；臂库 = $P/libs/C6（mode 2 出货形态）
#
# 为什么值得单独一棒（而不是直接跑容量）：候选 6 的收益主张是"**动态**少付一条 25 条 SASS 的除法"，
# 静态门只证到"109 处整除站点被换掉、REG/STACK 一个字节没涨"（§5.5.23），
# 而 §5.5.21 已经教过一次：占用率/延迟受限的核上**减指令不兑现**。只有 inst_executed 能判。
# 容量一份 ~30min，ncu 一份几分钟 ⇒ 便宜的门先把明显不行的挡掉，别烧板窗。
#
# 【预登记判据 —— 出数前写死，跑完不许改字】
# 基线 = E 交付件 @grid=(152,39,1)：runs31/ncu_dl_1223/fused_dl_rm_and_modulation/sol_raw.csv
# 预测（算式写出来，第三方能重算）：
#   §5.5.22 行号归因：dl_rate_matching.cu:400 = 该核动态 instr 的 **8.29%**（25 条/次 × fac 4.0，
#   该核合计 1205.8 instr/warp）；候选把每次换成 `__umulhi` + 1 次比较 + 1 次条件加 ≈ 4 条
#   ⇒ Δ ≈ 8.29% × (25−4)/25 ≈ **6.9%** ⇒ **instr 比 ≈ 0.931**
#   （:464 precoding 版本配置动态计数 0，不计入收益 ⇒ 这是偏保守的估法）
# 硬门（与候选 4 同一条"至少拿到预测收益的一半"的规则）：
#   H1 同 grid(152,39,1)（不同 grid 由 ncu_gate_1224.py 直接 rc=4，不许换算蒙混）
#   H2 inst_executed 比 ≤ **0.96**（= 1 − 0.5×(1−0.931) 再取严一档；等于 1.0 也算不过）
#   H3 gpu__time_duration 比 ≤ **1.00** —— 变慢即死
#   H4 pipe_lsu < 85%（§5.5.21 的 LSU 顶；这颗核本来就是 ISSUE 型，别把它推成 LSU 型）
#   H5 运行期局部溢出 = 0（cuobjdump 已证 STACK 160 与交付同，这里再量一次运行期）
#   H6 每侧 launch 数 ≥ 5（不足 ⇒ rc=5 **不可判定 ≠ 过**）
# ⚠ 核名过滤口径沿用 c4ncu：命中多枚不同实例 ⇒ rc=2 是"过滤词太宽"，收窄 KNAME 重采，别当候选退化。
#
# 用法：setsid nohup bash opt/scripts/c6ncu_1224.sh >>runs31/c6ncu_1224.log 2>&1 </dev/null &
#       UPSTREAM="<pid>"   前序编排都收摊才起；ARM=c6（LIB=$P/libs/C6）
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/waitmark_1224.sh"
WAIT_ID=c6ncu
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
ARMS=${ARMS:-"c6"}
LIBMAP=${LIBMAP:-"c6=C6"}                      # 臂名=库目录名（相对 $P/libs）
BASE=${BASE:-$P/runs31/ncu_dl_1223/fused_dl_rm_and_modulation/sol_raw.csv}
KNAME=${KNAME:-fused_dl_rm_and_modulation}
LC=${LC:-6}
MAXINST=${MAXINST:-0.96}                       # 预登记，改它等于改判据 ⇒ 只用于自检，不用于交付判定
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c6ncu_1224.log
UPSTREAM=${UPSTREAM:-}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-14} * 3600 ))
PATT_BUSY=${PATT_BUSY:-'lkqueue2_1223\.sh|lkfinal2_1223\.sh|f13chain_1224\.sh|f1gate2_1224\.sh|f13k50_1224\.sh|c4ncu_1224\.sh|c4onboard_1224\.sh|goldlk_122[3]\.sh|probe1980_1223\.sh|dlarm1980_122[3]\.sh|qchain_diag_122[3]\.sh|ncu_dl_attr_1224\.sh|f1arm_1223\.sh|f1gate_1223\.sh|e38arm_1223\.sh|prof50lk_1224\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '}
log() { echo "$(date -u +%FT%TZ) [C6] $*" | tee -a "$OUTLOG"; }
others_busy() { others_busy_marked "$PATT_BUSY"; }
lib_of() {
  local a="$1" kv
  for kv in $LIBMAP; do [ "${kv%%=*}" = "$a" ] && { echo "$P/libs/${kv#*=}"; return 0; }; done
  echo "$P/libs/$(printf '%s' "${a^^}")"
}
wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起"; return 3; }
    for pid in $UPSTREAM; do kill -0 "$pid" 2>/dev/null && { sleep 60; continue 2; }; done
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep ${WIN_SLACK:-10}; done
    [ "$ok" = 1 ] && return 0
    sleep 30
  done
}
[ -f "$BASE" ] || { echo "缺 E 基线档案 $BASE ⇒ 不起（没有基线就没有归因门，宁停不猜）"; exit 2; }
log "开跑：基线=$BASE  臂=$ARMS  预登记门 H1 同grid / H2 inst≤$MAXINST（预测 0.931）/ H3 dur≤1.00 / H4 lsu<85 / H5 无溢出 / H6 launch≥5"

for A in $ARMS; do
  LIB=$(lib_of "$A")
  [ -f "$LIB/libcuphy_ldpc.so" ] || { log "$A：缺 $LIB/libcuphy_ldpc.so ⇒ 跳过（先把臂库 scp 上来）"; continue; }
  wait_window || { log "$A：等不到空窗 ⇒ 不起"; break; }
  OUT=$P/runs31/ncu_dl_${A}
  log "$A：ncu 采集（臂指纹 cuphy=$(md5sum $LIB/libcuphy.so|cut -c1-8) ldpc=$(md5sum $LIB/libcuphy_ldpc.so|cut -c1-8)，KNAME=$KNAME，LC=$LC）"
  flock "$LOCKF" -c "HOLDS_LOCK=1 LIBDIR=$LIB KNAME=$KNAME LC=$LC OUT_DIR=$OUT GPU_ID=$GPU_ID VECTORS_K=39 bash $P/tools/ncu_ul_1223.sh" 2>&1 | tee -a "$OUTLOG"
  mkdir -p "$OUT"
  python3 "$P/tools/ncu_gate_1224.py" --base "$BASE" --cand "$OUT" --kernel "$KNAME" \
      --max-inst-ratio "$MAXINST" --max-lsu 85 --max-dur-ratio 1.00 --require-no-spill --min-launch 5 \
      --json 2>&1 | tee "$OUT/gate_stdout.txt" | tee -a "$OUTLOG"
  RC=${PIPESTATUS[0]}
  case "$RC" in
    0) VERDICT="PASS" ;;
    5) VERDICT="INCONCLUSIVE_launch不足" ;;
    8) VERDICT="NO_DATA_采集没出数_重采_不是候选判死" ;;
    9) VERDICT="TOOL_ERROR_门脚本用法错_不是候选判死" ;;
    *) VERDICT="DEAD" ;;
  esac
  { echo "ts=$(date -u +%FT%TZ)"
    echo "arm=$A"
    echo "lib=$LIB"
    echo "lib_cuphy_md5=$(md5sum "$LIB/libcuphy.so" 2>/dev/null | cut -d" " -f1)"
    echo "lib_ldpc_md5=$(md5sum "$LIB/libcuphy_ldpc.so" 2>/dev/null | cut -d" " -f1)"
    echo "gate=ncu_gate_1224.py"
    echo "gate_md5=$(md5sum "$P/tools/ncu_gate_1224.py" 2>/dev/null | cut -d" " -f1)"
    echo "base=$BASE"
    echo "cand=$OUT"
    echo "kernel=$KNAME"
    echo "args=--max-inst-ratio $MAXINST --max-lsu 85 --max-dur-ratio 1.00 --require-no-spill --min-launch 5"
    echo "pred_inst_ratio=0.931  # 8.29% x (25-4)/25，§5.5.22 行号归因"
    echo "rc=$RC"
    echo "verdict=$VERDICT"
    grep "^JSON " "$OUT/gate_stdout.txt" 2>/dev/null | head -1
  } > "$OUT/GATE_VERDICT" 2>&1
  log "$A：判定落档 $OUT/GATE_VERDICT（rc=$RC verdict=$VERDICT）"
  case "$RC" in
    0) log "**$A：归因门过 ⇒ 进位级 golden + 容量轮的排队名单**" ;;
    5) log "$A：launch 不足 ⇒ **不可判定**（不是过），补采 LC=8 再判" ;;
    8) log "$A：**没料（rc=8）⇒ 采集没起或采空（多半是抢锁 rc=4）：重采再判，与候选无关，也不是门用错**" ;;
    9) log "$A：**门脚本用法错（rc=9）⇒ 不可用**：这是工具问题不是候选问题，先把 tools/ncu_gate 与仓库同步再重判" ;;
    *) log "$A：归因门 rc=$RC ⇒ **判死**，不占容量轮板时（原因见上面逐条）" ;;
  esac
done
log "收摊"
