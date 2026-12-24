#!/bin/bash
# =============================================================================
# c6nf13ncu_1224.sh —— 候选 6（RE 映射热路径运行期整除→预计算倒数）的归因门
#                      基线 = **当前交付支 F13**，不是 E
#
# 【为什么必须换基线（口径 correction，不是重复劳动）】
#   旧棒 c6ncu_1224.sh 的基线是 **E@grid=(152,39,1)**。但交付支 tip 自 4333d24 起已含 F1，
#   F1 与候选 6 改的是**同一枚核的两段**：F1=扰码段，候选 6=RE 映射段的 `x / REs_per_OFDM_symbol`。
#   ⇒ 拿"比 E 省多少"论证"值得上板"会把 F1 已拿过的那份收益**重复记账**。
#   （候选 4 那边 12-24 已为同一件事另起 c4nf13ncu_1224.sh；本棒是它的孪生，不是它的替代。）
#
# 【A/B 有根（出数前已在 .30 离线判死噪声，0 板窗）】
#   opt/tools/so_sass_equal_1224.py 逐指令比 libs/C6onf13 vs libs/F13 副本：
#     libcuphy.so        RC=0 逐指令全同            ⇒ 候选 6 不在这枚
#     libcuphy_ldpc.so   共有核=361 **逐指令不同=4**  ⇒ 恰好是候选 6 的四个落点：
#       fused_dl_rm_and_modulation<0>   47072 / 49008 (A=候选 / B=F13)
#       fused_dl_rm_and_modulation<1>   47792 / 49624
#       fused_post_rm_scrambling<0>     45728 / 47624
#       fused_post_rm_scrambling<1>     46464 / 47688
#   ⇒ 静态 −3.9%，其余 357 颗全同（没有"编译器顺手改了别的"这种噪声）。
#   静态助记符普查（sass_fn_stats_1224.py，<0> 那枚）：浮点转换除法的三条指纹
#     I2F.RP 142→1、IABS 426→3、MUFU.RCP 155→46；IMAD.HI 180→180（替换本身用的 __umulhi 走别的形式）
#     ⇒ **编译器确实照做了**，但静态条数**不许**当收益（§5.5.19/§5.5.21 已两次"静态与热路径反号"）。
#
# 【预登记判据 —— 出数前写死，跑完不许改字（12-24 17:0x UTC，此刻 C6onf13 还没被 ncu 看过一眼）】
#   基线 = libs/F13（交付态：libcuphy 81814e3a / libcuphy_ldpc fb83ddf9，就是 K=50 六轮跑分那两枚）
#   候选 = libs/C6onf13（05c3bb5：libcuphy 26a15513 / libcuphy_ldpc 357f7bda）
#   两侧同一枚核 fused_dl_rm_and_modulation<0>、同一 VECTORS_K=50 ⇒ grid=(152,50,1)、同一 lgc1980，
#   并且**两臂背对背采集**（不复用别的会话的基线；H3 是时长比，跨会话比时长不给口径）。
#     H1 同 grid —— 不同 grid 由 ncu_gate_1224.py 直接 rc=4，不许换算蒙混
#     H2 inst_executed 比 ≤ **0.97**
#        预测（写死）：**0.93±0.02**。算术根据：那枚运行期整除的**动态指令占比 8.29%**（§5.5.22 实测），
#        25 条编成 4 条（__umulhi + 一次乘减比较修正）⇒ 理论上界省 ~7%；magic 每线程多算 1 次除法，
#        扣掉一点 ⇒ 0.93 附近。
#        为什么地板放 0.97 而候选 4 放 0.95（这不是放宽，是风险形状不同，写清楚）：
#          候选 4 改**并行度**（扰码从 288 线程全算收到 32 线程算 + barrier），尾部效应不可预测 ⇒ 要 ≥5% 才值；
#          候选 6 **不动线程映射、不动 launch、不加同步**，且第①关（位级）已由闭式证明 +
#          4.97e10 组全域穷举 0 反例在离线过掉 ⇒ 它的风险不在"行为变了"，只在"值不值板时"。
#          落进 0.97~1.00 意味着**预测的 8.29% 没兑现**（那枚除法不在热路径上）⇒ 照样不换。
#     H3 gpu__time_duration 比 ≤ **0.98** ← **本棒的承重墙**
#        为什么不是 ≤1.00：交付档的约束是**帧截止期**，K=50 六轮最差余量 +25.8~+27.9µs、门槛 15µs，
#        瓶颈全在 PDSCH（max 347~349 / 预算 375）。"指令少了但时间没变"在这个项目里已经出现过两次
#        （§5.5.21 LATENT），那种改动**不买回任何截止期余量**，不值得花 1 次位级(1.5h)+6 轮容量(3~6h)。
#        2% × 基线时长就是这一棒要买回的 µs；到不了就是 LATENT，判死不冤。
#     H4 pipe_lsu < 85%（同口径量**现交付件**离 LSU 墙还有多远）
#     H5 局部溢出请求 = 0
#     H6 每侧 launch 数 ≥ 5（不足 ⇒ rc=5 **不可判定**，不是过）
#   信息性（**不参与判定**，但落档）：Achieved Occupancy / launch__registers_per_thread /
#     WarpStateStats stall 组成 —— 都在 sol.ncu-rep 里（ncu_ul_1223.sh 自带这两个 section）。
#   ⚠ 本棒**只判** fused_dl_rm_and_modulation<0>。候选 6 还改了 fused_post_rm_scrambling 两颗，
#     那两颗不在这里定价（同一条热链上，收益会在容量轮里一起显形）；不许拿本棒的 rc 代替它们说话。
#   下游：判定只认 runs31/ncu_dl_c6onf13/GATE_VERDICT 的 rc=0；**本棒不自动上容量轮**
#     （候选 6 的容量档该是 K=50 boost 六轮与 F13 并排，那是要单独预登记的下一棒，不在这里偷跑）。
#
# 用法：setsid nohup bash tools/c6nf13ncu_1224.sh >>runs31/c6nf13ncu_1224.log 2>&1 </dev/null &
#       UPSTREAM="<pid> ..."  MAXWAIT_H=16  K=50  LC=6
#       REUSE_BASE_DIR=<已有 F13 基线目录>   # 板时极缺时的逃生口子；默认**空=新采**（H3 要背对背）
# 只读 libs/F13，绝不写它。
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/waitmark_1224.sh"
WAIT_ID=c6nf13
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
VK=${K:-50}
KNAME=${KNAME:-fused_dl_rm_and_modulation}
LC=${LC:-6}
BASE_LIB=$P/libs/F13
CAND_LIB=$P/libs/C6onf13
BASE_OUT=$P/runs31/ncu_dl_c6f13base
CAND_OUT=$P/runs31/ncu_dl_c6onf13
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c6nf13ncu_1224.log
UPSTREAM=${UPSTREAM:-}
REUSE_BASE_DIR=${REUSE_BASE_DIR:-}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-16} * 3600 ))
# ⚠ 名单里不许出现本棒自己的名字（pgrep 自匹配，12-23 踩过三次）
PATT_BUSY='f1gate2_1224\.sh|f13k50_1224\.sh|c4ncu_1224\.sh|c4nf13ncu_1224\.sh|c4onboard_1224\.sh|c6ncu_1224\.sh|ncu_dl_attr_1224\.sh|cap_repoN_1223\.sh|lkqueue2_1223\.sh|f13chain_1224\.sh|ncu_ul_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [C6F13] $*" | tee -a "$OUTLOG"; }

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

for NEED in "$BASE_LIB" "$CAND_LIB"; do
  [ -f "$NEED/libcuphy_ldpc.so" ] || { echo "缺臂 $NEED ⇒ 不起（没有对照就没有归因）"; exit 2; }
done
log "开跑：基线=libs/F13($(md5sum $BASE_LIB/libcuphy_ldpc.so|cut -c1-8)) 候选=libs/C6onf13($(md5sum $CAND_LIB/libcuphy_ldpc.so|cut -c1-8)) K=$VK"
log "预登记门 H1 同grid / H2 inst≤0.97（预测 0.93±0.02）/ H3 dur≤0.98（承重墙）/ H4 lsu<85 / H5 无溢出 / H6 launch≥5（判据只在 ncu_gate_1224.py 一处）"

# ---- 基线臂：默认新采（H3 是时长比 ⇒ 两臂要背对背、同一档时钟）----
BASE_OK=0
if [ -n "$REUSE_BASE_DIR" ] && [ -f "$REUSE_BASE_DIR/sol_raw.csv" ]; then
  BASE_OUT="$REUSE_BASE_DIR"; BASE_OK=1
  log "基线走逃生口子：复用 $BASE_OUT（**跨会话时长比**，H3 口径偏弱，档案里必须注明）"
fi
if [ "$BASE_OK" = 0 ]; then
  wait_window || { log "base：等不到空窗 ⇒ 不起"; exit 3; }
  mkdir -p "$BASE_OUT"
  log "base：ncu 采集 LIB=$BASE_LIB K=$VK LC=$LC ⇒ $BASE_OUT"
  flock "$LOCKF" -c "HOLDS_LOCK=1 LIBDIR=$BASE_LIB KNAME=$KNAME LC=$LC OUT_DIR=$BASE_OUT GPU_ID=$GPU_ID VECTORS_K=$VK bash $P/tools/ncu_ul_1223.sh" 2>&1 | tee -a "$OUTLOG"
  [ -f "$BASE_OUT/sol_raw.csv" ] || { log "base：没采到 sol_raw.csv ⇒ 不可判定，整棒终止（不是候选的问题）"; exit 3; }
fi

# ---- 候选臂 ----
wait_window || { log "cand：等不到空窗 ⇒ 不起"; exit 3; }
mkdir -p "$CAND_OUT"
log "cand：ncu 采集 LIB=$CAND_LIB K=$VK LC=$LC ⇒ $CAND_OUT"
flock "$LOCKF" -c "HOLDS_LOCK=1 LIBDIR=$CAND_LIB KNAME=$KNAME LC=$LC OUT_DIR=$CAND_OUT GPU_ID=$GPU_ID VECTORS_K=$VK bash $P/tools/ncu_ul_1223.sh" 2>&1 | tee -a "$OUTLOG"
[ -f "$CAND_OUT/sol_raw.csv" ] || { log "cand：没采到 sol_raw.csv ⇒ 不可判定（与候选无关）"; exit 3; }

# ---- 判定：只走脚本门，本文件不复制任何阈值 ----
wait_window || { log "判定时等不到空窗（门不占卡，但别让档案半开）"; }
python3 "$P/tools/ncu_gate_1224.py" --base "$BASE_OUT/sol_raw.csv" --cand "$CAND_OUT" --kernel "$KNAME" \
    --max-inst-ratio 0.97 --max-lsu 85 --max-dur-ratio 0.98 --require-no-spill --min-launch 5 \
    --json 2>&1 | tee "$CAND_OUT/gate_stdout.txt" | tee -a "$OUTLOG"
RC=${PIPESTATUS[0]}
case "$RC" in
  0) VERDICT="PASS_比F13再省≥3%且快≥2%_可谈替换" ;;
  5) VERDICT="INCONCLUSIVE_launch不足_补LC=8重采" ;;
  8) VERDICT="NO_DATA_采集没出数_重采_不是候选判死" ;;
  9) VERDICT="TOOL_ERROR_门脚本用法错_不是候选判死" ;;
  *) VERDICT="DEAD_不替换F13" ;;
esac
{ echo "ts=$(date -u +%FT%TZ)"
  echo "arm=c6onf13"
  echo "src_branch=opt/cmcc-l20-c6onf13@05c3bb5"
  echo "lib=$CAND_LIB"
  echo "lib_ldpc_md5=$(md5sum "$CAND_LIB/libcuphy_ldpc.so" 2>/dev/null | cut -d" " -f1)"
  echo "lib_cuphy_md5=$(md5sum "$CAND_LIB/libcuphy.so" 2>/dev/null | cut -d" " -f1)"
  echo "baseline_lib=$BASE_LIB"
  echo "baseline_ldpc_md5=$(md5sum "$BASE_LIB/libcuphy_ldpc.so" 2>/dev/null | cut -d" " -f1)"
  echo "baseline_cuphy_md5=$(md5sum "$BASE_LIB/libcuphy.so" 2>/dev/null | cut -d" " -f1)"
  echo "gate=ncu_gate_1224.py"
  echo "gate_md5=$(md5sum "$P/tools/ncu_gate_1224.py" 2>/dev/null | cut -d" " -f1)"
  echo "sass_ab=libcuphy:RC0/ldpc:361核不同4(恰为候选6落点)"
  echo "base=$BASE_OUT/sol_raw.csv"
  echo "base_reused=${REUSE_BASE_DIR:-none}"
  echo "cand=$CAND_OUT"
  echo "kernel=$KNAME"
  echo "vectors_k=$VK"
  echo "args=--max-inst-ratio 0.97 --max-lsu 85 --max-dur-ratio 0.98 --require-no-spill --min-launch 5"
  echo "predicted_inst_ratio=0.93+-0.02"
  echo "rc=$RC"
  echo "verdict=$VERDICT"
  grep "^JSON " "$CAND_OUT/gate_stdout.txt" 2>/dev/null | head -1
} > "$CAND_OUT/GATE_VERDICT" 2>&1
log "判定落档 $CAND_OUT/GATE_VERDICT（rc=$RC verdict=$VERDICT）"
case "$RC" in
  0) log "**候选 6 在交付态 F13 上仍再省 ≥3% 且快 ≥2% ⇒ 值得让下一棒花板时（位级 + K=50 boost 六轮与 F13 并排）**" ;;
  5) log "launch 不足 ⇒ 不可判定（不是过）：LC=8 重采再判" ;;
  8) log "没料（rc=8）⇒ 采集没起或采空（多半是抢锁）：重采再判，与候选无关" ;;
  9) log "门脚本用法错（rc=9）⇒ 工具问题，先同步 tools/ncu_gate 再重判" ;;
  *) log "候选 6 没跑赢 F13 ⇒ **不换**：交付支保持 F13 不动，不占容量轮板时（LATENT 也是结论）" ;;
esac
log "收摊"
