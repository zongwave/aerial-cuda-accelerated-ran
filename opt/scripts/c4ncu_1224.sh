#!/bin/bash
# =============================================================================
# c4ncu_1224.sh —— 候选 4（增量式 PDSCH 扰码）两臂的 **ncu 归因门**（同一枚核、同一 grid）
#
# 为什么先跑 ncu 而不是直接跑容量：§5.5.19 里静态与热路径**反号**
#   （静态 +160/+704，但扰码热循环体内 255→116 条 = 每迭代 −54.5%），
#   而普查与 resdiff **分不开 n32 与 n96**（静态完全相同）⇒ 只有 `inst_executed` 能判。
# 容量轮一份 ~30min，ncu 一份几分钟 ⇒ 先用便宜的门把明显不行的臂挡掉，别烧板窗。
#
# 【预登记判据 —— 出数前写死，跑完不许改字】
# 基线 = E 交付件 @grid=(152,39,1)：runs31/ncu_dl_1223/fused_dl_rm_and_modulation/sol_raw.csv
# 预测（算式写出来，第三方能重算；§5.5.17 经验教训 9）：
#   §5.5.13 实测 gold32 段 = 273 instr/warp、1×/warp、占该核 22.6%（该核合计 1205.8 instr/warp）
#   ⇒ 交付支每 block 扰码 = 9 warp × 273 = **2457** 条
#   候选每 block = (N/32) × [ 273 + (chunk−1)×116 ]，chunk = ceil(W/N)，W=rounded_Er_elements+1 ≤ 288
#     N=32  → chunk 9 → 1201 条  → 扰码段 −51% → **整核 ≈ −11.5%**（比 0.885）
#     N=96  → chunk 3 → 1515 条  → 扰码段 −38% → **整核 ≈ −8.7%** （比 0.913）
#     N=144 → chunk 2 → 1751 条  → 扰码段 −29% → **整核 ≈ −6.5%** （比 0.935）
#   （116 是**静态**体内条数，动态只会更小 ⇒ 上面是偏保守的估计；W 在比值里约掉，不敏感）
# 硬门（两臂同一条）：
#   H1 同 grid（152,39,1）——不同 grid 由 ncu_gate_1224.py 直接 rc=4，不许换算蒙混
#   H2 inst_executed 比 ≤ **0.94**（至少拿到预测收益的一半；等于 1.0 也算不过）
#   H3 gpu__time_duration 比 ≤ **1.00** ——**变慢即死**。这一臂的动机是"在帧内买回时间"，
#      并行度被砍到 N 线程的代价如果盖过省下的指令，省多少指令都没用（§5.5.13 的老教训反过来用）
#   H4 pipe_lsu < 85%；H5 局部溢出 = 0（cuobjdump 已证 LOCAL=0，这里再量一次运行期）
#   H6 每侧 launch 数 ≥ 5（不足 ⇒ rc=5 不可判定，**不是过**）
# ⚠ 核名过滤口径（12-24 核对）：基线档案里命中的是 `fused_dl_rm_and_modulation<0>`（2 枚 launch，
#   grid 都是 (152,39,1)）——CMCC 配置实际只发 `<0>` 这一枚实例。
#   `ncu_gate_1224.py` 用**子串**匹配且**两侧命中多枚不同实例 ⇒ rc=2**（不是判死，是"过滤词太宽"）；
#   真撞到就把 KNAME 收窄成 `fused_dl_rm_and_modulation<0>` 重采，**别把 rc=2 当成候选退化**。
# 信息性（不参与判定）：与 F1 单臂 ncu_dl_f1 的 --per-cell 对比。**grid 不同 = 干的活不同**，
#   只作方向，且输出里必须带 PERCELL 字样（ncu_gate_1224.py 自己会标）。
#
# 用法：setsid nohup bash opt/scripts/c4ncu_1224.sh >>runs31/c4ncu_1224.log 2>&1 </dev/null &
#       UPSTREAM="<pid> <pid>"   前序编排都收摊才起；ARMS="c4n32 c4n96"
# =============================================================================
set -uo pipefail
# 待命者心跳：见 waitmark_1224.sh 头部（12-24 三条链互等成环、K=50 睡了 14min 的教训）
source "$(dirname "${BASH_SOURCE[0]}")/waitmark_1224.sh"
WAIT_ID=c4ncu
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
ARMS=${ARMS:-"c4n32 c4n96"}
BASE=${BASE:-$P/runs31/ncu_dl_1223/fused_dl_rm_and_modulation/sol_raw.csv}
KNAME=${KNAME:-fused_dl_rm_and_modulation}
LC=${LC:-6}                      # 采几枚 launch（H6 要 ≥5）
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c4ncu_1224.log
UPSTREAM=${UPSTREAM:-}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-14} * 3600 ))
PATT_BUSY='lkqueue2_1223\.sh|lkfinal2_1223\.sh|f13chain_1224\.sh|f1gate2_1224\.sh|f13k50_1224\.sh|goldlk_122[3]\.sh|probe1980_1223\.sh|dlarm1980_122[3]\.sh|qchain_diag_122[3]\.sh|f1arm_1223\.sh|f1gate_1223\.sh|e38arm_1223\.sh|prof50lk_1224\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [C4] $*" | tee -a "$OUTLOG"; }
others_busy() { others_busy_marked "$PATT_BUSY"; }
wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起"; return 3; }
    for pid in $UPSTREAM; do kill -0 "$pid" 2>/dev/null && { sleep 60; continue 2; }; done
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
    [ "$ok" = 1 ] && return 0
    sleep 30
  done
}
[ -f "$BASE" ] || { echo "缺 E 基线档案 $BASE ⇒ 不起（没有基线就没有归因门，宁停不猜）"; exit 2; }
log "开跑：基线=$BASE  臂=$ARMS  预登记门 H1 同grid / H2 inst≤0.94 / H3 dur≤1.00 / H4 lsu<85 / H5 无溢出 / H6 launch≥5"

for A in $ARMS; do
  LIB=$P/libs/$(printf 'C4%s' "${A#c4}")
  [ -f "$LIB/libcuphy_ldpc.so" ] || { log "$A：缺 $LIB ⇒ 跳过"; continue; }
  wait_window || { log "$A：等不到空窗 ⇒ 不起"; break; }
  OUT=$P/runs31/ncu_dl_${A}
  log "$A：ncu 采集（臂指纹 $(md5sum $LIB/libcuphy_ldpc.so | cut -c1-8)，KNAME=$KNAME，LC=$LC）"
  flock "$LOCKF" -c "HOLDS_LOCK=1 LIBDIR=$LIB KNAME=$KNAME LC=$LC OUT_DIR=$OUT GPU_ID=$GPU_ID VECTORS_K=39 bash $P/tools/ncu_ul_1223.sh" 2>&1 | tee -a "$OUTLOG"
  # 判定只走这台门（判据不在本脚本里复制）
  mkdir -p "$OUT"
  python3 "$P/tools/ncu_gate_1224.py" --base "$BASE" --cand "$OUT" --kernel "$KNAME" \
      --max-inst-ratio 0.94 --max-lsu 85 --max-dur-ratio 1.00 --require-no-spill --min-launch 5 \
      --json 2>&1 | tee "$OUT/gate_stdout.txt" | tee -a "$OUTLOG"
  RC=${PIPESTATUS[0]}
  case "$RC" in
    0) VERDICT="PASS" ;;
    5) VERDICT="INCONCLUSIVE_launch不足" ;;
    8) VERDICT="NO_DATA_采集没出数_重采_不是候选判死" ;;
    9) VERDICT="TOOL_ERROR_门脚本用法错_不是候选判死" ;;
    *) VERDICT="DEAD" ;;
  esac
  # 机器可读判定 ⇒ 下游棒只读这一个文件（12-24 复审的教训：接力棒去 grep 人读的日志，
  # 等于把判据的第二份副本藏进字符串匹配里；rc=5"不可判定"尤其容易被读成"过"）。
  { echo "ts=$(date -u +%FT%TZ)"
    echo "arm=$A"
    echo "lib=$LIB"
    echo "lib_ldpc_md5=$(md5sum "$LIB/libcuphy_ldpc.so" 2>/dev/null | cut -d" " -f1)"
    echo "gate=ncu_gate_1224.py"
    echo "gate_md5=$(md5sum "$P/tools/ncu_gate_1224.py" 2>/dev/null | cut -d" " -f1)"
    echo "base=$BASE"
    echo "cand=$OUT"
    echo "kernel=$KNAME"
    echo "args=--max-inst-ratio 0.94 --max-lsu 85 --max-dur-ratio 1.00 --require-no-spill --min-launch 5"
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
