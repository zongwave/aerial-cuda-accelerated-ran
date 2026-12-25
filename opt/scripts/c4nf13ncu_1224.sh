#!/bin/bash
# =============================================================================
# c4nf13ncu_1224.sh —— 候选 4 的**修正归因门**：增量式扰码 vs **当前交付支（已含 F1 的 F13）**
#
# 【为什么必须另起这一棒（不是重复劳动，是换基线）】
#   c4ncu_1224.sh 的基线是 **E 交付件 @grid=(152,39,1)**，那一版里扰码段还是原始逐字 gold32()。
#   但 F1（以块内常量 a 为键的 8x16 nibble 表）已随组合臂 F13 进了交付支 tip（4333d24，
#   K=50 boost 六轮 6/6 + K=39 锁频六轮 6/6，报告 §11 表 74 / §10.1 表 73）。
#   而 F1 与候选 4 改的是**同一条语句**（`fused_dl_rm_and_modulation` 里的内联扰码段），
#   合流支 opt/cmcc-l20-c4onf13 里它们被 #if CUPHY_INCR_SCRAMBLING 分成互斥两臂：
#       #if 1 → compute_pdsch_scrambling_seq_incremental(...)   候选 4：段头 jump 一次，逐字推 LFSR
#       #if 0 → gold_nibble_build + gold32_tab(...)              F13 现写法（交付态）
#   ⇒ 候选 4 的**真实对手是 F1，不是原始 gold32**。c4ncu 的 rc=0 只说明"增量式比原始逐字省"，
#     那份收益 F1 已经拿过一遍；**不许**拿 c4ncu 的 rc 去论证"候选 4 可以替换 F1"。
#
# 【预登记判据 —— 出数前写死，跑完不许改字（12-24 15:3x UTC，此刻两臂都还没上板）】
#   基线 = libs/F13（交付态，逐指令 = 板上跑分那两枚：libcuphy 81814e3a / libcuphy_ldpc fb83ddf9）
#   候选 = libs/C4onf13（c4onf13 树 + CUPHY_INCR_SCRAMBLING=1 + SEQ_THREADS=32）
#   两侧同一枚核 fused_dl_rm_and_modulation<0>、同一 VECTORS_K=50 ⇒ grid=(152,50,1)、同一 lgc1980 口径。
#     H1 同 grid —— 不同 grid 由 ncu_gate_1224.py 直接 rc=4，不许换算蒙混
#     H2 inst_executed 比 ≤ **0.95**
#        （为什么不是 0.94/0.99：F1 是**已在交付态且过了 12 轮**的写法，换它要花一次位级 golden +
#          ≥6 轮容量（≥4h 板时）并改变并行度 ⇒ 打平或 1~2% 不构成换的理由，取"至少再削 5%"）
#     H3 gpu__time_duration 比 ≤ **1.00** —— 变慢即死（并行度被收到 32 线程的代价若盖过省下的指令，省多少都没用）
#     H4 pipe_lsu < 85%（F1 那一臂是查表 = LDS 密，这一门同时是在量**现交付件**离 LSU 墙还有多远）
#     H5 局部溢出请求 = 0
#     H6 每侧 launch 数 ≥ 5（不足 ⇒ rc=5 不可判定，**不是过**）
#   信息性（**不参与判定**，但必须落档，因为用户点名的就是这一项）：
#     Achieved Occupancy、launch__registers_per_thread、WarpStateStats 的 stall 组成
#     —— ncu_ul_1223.sh 本来就带 --section Occupancy --section WarpStateStats，档案在 sol.ncu-rep 里。
#     判定只走 ncu_gate_1224.py 的退出码；这几项只作"换写法值不值"的旁证，不在这棒里当门槛。
#   预测（写死在出数前）：**两侧各有不利项，方向不确定**——
#     候选 4：每 block 扰码 ≈ (N/32)×[273 + (chunk−1)×116]，N=32、chunk=9 ⇒ ≈1201 条/block，
#              但只有 1/9 的 warp 在算，其余 8 枚 warp 在 barrier 上等；
#     F1    ：每字 8 次 shared 读 + 7 次 XOR（外加每 CTA 建表 31 步递推），288 线程全在算。
#     ⇒ 这一棒的**目的**就是把这个不确定变成数；不要用静态条数代替（§5.5.19 已两次"静态与热路径反号"）。
#
# 用法：setsid nohup bash opt/scripts/c4nf13ncu_1224.sh >>runs31/c4nf13ncu_1224.log 2>&1 </dev/null &
#       UPSTREAM="<pid> ..."  MAXWAIT_H=14   K=50   KNAME=fused_dl_rm_and_modulation
# 只读 libs/F13，绝不写它；下游 c4onboard_1224.sh 只认 runs31/ncu_dl_c4onf13/GATE_VERDICT 的 rc=0。
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/waitmark_1224.sh"
WAIT_ID=c4nf13
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
VK=${K:-50}
KNAME=${KNAME:-fused_dl_rm_and_modulation}
LC=${LC:-6}
BASE_LIB=$P/libs/F13
CAND_LIB=$P/libs/C4onf13
BASE_OUT=$P/runs31/ncu_dl_c4f13base
CAND_OUT=$P/runs31/ncu_dl_c4onf13
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c4nf13ncu_1224.log
UPSTREAM=${UPSTREAM:-}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-14} * 3600 ))
PATT_BUSY='f1gate2_1224\.sh|f13k50_1224\.sh|c4ncu_1224\.sh|c4onboard_1224\.sh|c6ncu_1224\.sh|ncu_dl_attr_1224\.sh|cap_repoN_1223\.sh|lkqueue2_1223\.sh|f13chain_1224\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [C4F13] $*" | tee -a "$OUTLOG"; }

wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起"; return 3; }
    waitmark_touch "waiting:[$UPSTREAM]"
    for pid in $UPSTREAM; do kill -0 "$pid" 2>/dev/null && { sleep 60; continue 2; }; done
    others_busy_marked "$PATT_BUSY" && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
    [ "$ok" = 1 ] && return 0
    sleep 30
  done
}

[ -f "$BASE_LIB/libcuphy_ldpc.so" ] || { echo "缺基线臂 $BASE_LIB ⇒ 不起（没有基线就没有归因门）"; exit 2; }
[ -f "$CAND_LIB/libcuphy_ldpc.so" ] || { echo "缺候选臂 $CAND_LIB ⇒ 不起（先把 c4onf13 的 INCR=1 臂放到 libs/C4onf13/）"; exit 2; }
log "开跑：基线=libs/F13($(md5sum $BASE_LIB/libcuphy_ldpc.so|cut -c1-8)) 候选=libs/C4onf13($(md5sum $CAND_LIB/libcuphy_ldpc.so|cut -c1-8)) K=$VK"
log "预登记门 H1 同grid / H2 inst≤0.95 / H3 dur≤1.00 / H4 lsu<85 / H5 无溢出 / H6 launch≥5（判据只在 ncu_gate_1224.py 一处）"

for SPEC in "base:$BASE_LIB:$BASE_OUT" "cand:$CAND_LIB:$CAND_OUT"; do
  TAG=${SPEC%%:*}; R=${SPEC#*:}; LIB=${R%%:*}; OUT=${R#*:}
  wait_window || { log "$TAG：等不到空窗 ⇒ 不起"; exit 3; }
  mkdir -p "$OUT"
  log "$TAG：ncu 采集 LIB=$LIB K=$VK LC=$LC ⇒ $OUT"
  flock "$LOCKF" -c "HOLDS_LOCK=1 LIBDIR=$LIB KNAME=$KNAME LC=$LC OUT_DIR=$OUT GPU_ID=$GPU_ID VECTORS_K=$VK bash $P/tools/ncu_ul_1223.sh" 2>&1 | tee -a "$OUTLOG"
  [ -f "$OUT/sol_raw.csv" ] || { log "$TAG：没采到 sol_raw.csv ⇒ 不可判定，整棒终止"; exit 3; }
done

wait_window || { log "判定时等不到空窗（门不占卡，但别让档案半开）"; }
mkdir -p "$CAND_OUT"
python3 "$P/tools/ncu_gate_1224.py" --base "$BASE_OUT/sol_raw.csv" --cand "$CAND_OUT" --kernel "$KNAME" \
    --max-inst-ratio 0.95 --max-lsu 85 --max-dur-ratio 1.00 --require-no-spill --min-launch 5 \
    --json 2>&1 | tee "$CAND_OUT/gate_stdout.txt" | tee -a "$OUTLOG"
RC=${PIPESTATUS[0]}
case "$RC" in
  0) VERDICT="PASS_比F13再省≥5%_可谈替换" ;;
  5) VERDICT="INCONCLUSIVE_launch不足_补LC=8重采" ;;
  8) VERDICT="NO_DATA_采集没出数_重采_不是候选判死" ;;
  9) VERDICT="TOOL_ERROR_门脚本用法错_不是候选判死" ;;
  *) VERDICT="DEAD_不替换F1" ;;
esac
{ echo "ts=$(date -u +%FT%TZ)"
  echo "arm=c4onf13"
  echo "lib=$CAND_LIB"
  echo "lib_ldpc_md5=$(md5sum "$CAND_LIB/libcuphy_ldpc.so" 2>/dev/null | cut -d" " -f1)"
  echo "baseline_lib=$BASE_LIB"
  echo "baseline_ldpc_md5=$(md5sum "$BASE_LIB/libcuphy_ldpc.so" 2>/dev/null | cut -d" " -f1)"
  echo "gate=ncu_gate_1224.py"
  echo "gate_md5=$(md5sum "$P/tools/ncu_gate_1224.py" 2>/dev/null | cut -d" " -f1)"
  echo "base=$BASE_OUT/sol_raw.csv"
  echo "cand=$CAND_OUT"
  echo "kernel=$KNAME"
  echo "vectors_k=$VK"
  echo "args=--max-inst-ratio 0.95 --max-lsu 85 --max-dur-ratio 1.00 --require-no-spill --min-launch 5"
  echo "rc=$RC"
  echo "verdict=$VERDICT"
  grep "^JSON " "$CAND_OUT/gate_stdout.txt" 2>/dev/null | head -1
} > "$CAND_OUT/GATE_VERDICT" 2>&1
log "判定落档 $CAND_OUT/GATE_VERDICT（rc=$RC verdict=$VERDICT）"
case "$RC" in
  0) log "**候选 4 在『已含 F1 的交付支』上仍再省 ≥5% ⇒ 值得让 c4onboard 花板时（位级+容量）**" ;;
  5) log "launch 不足 ⇒ 不可判定（不是过）：LC=8 重采再判" ;;
  8) log "没料（rc=8）⇒ 采集没起或采空（多半是抢锁 rc=4）：重采再判，与候选无关，也不是门用错" ;;
  9) log "门脚本用法错（rc=9）⇒ 工具问题，先同步 tools/ncu_gate 再重判" ;;
  *) log "候选 4 没跑赢 F13 ⇒ **不换**：F1 留在交付支，候选 4 到此为止，不占容量轮板时" ;;
esac
log "收摊"
