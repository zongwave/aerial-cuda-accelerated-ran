#!/bin/bash
# =============================================================================
# c9ncu_1224.sh —— 候选 9（CB 装配循环拆四区域 + 按字搬/按字清零）的归因门
#                 基线 = **当前交付支 F13**（与 c6nf13ncu_1224.sh 同口径的孪生棒）
#
# 【打的是谁（§5.5.32 表 B 第 2 贵，逐 SASS 行动态归因，不是猜）】
#   crcDownlinkPdschCodeBlocksKernel：77.3µs/枚、541µs/帧、占载荷 9.0%、
#   co-limited（Compute 81.25 / Mem Pipes 81.25、issue 71.0、**lsu 81.3**、occ 92.8、grid (152,50,1)）。
#   老代码 crc.cu:920-935 那条**逐字节**装配循环 = 全核动态 warp 指令的 **18.3%**（145 instr/warp），
#   而 LDS.U8+STS.U8 只有 790,400 = 3.27% ⇒ 贵在每个字节陪跑的 4 次界比较 + 2 条谓词副作用。
#
# 【A/B 有根（出数前已在 .30 离线判死噪声，0 板窗）】
#   opt/tools/so_sass_equal_1224.py 逐指令比 build-c9crc vs libs/F13 副本：
#     libcuphy_ldpc.so   共有核=361  **逐指令不同=1**  且那一颗就是
#       crcDownlinkPdschCodeBlocksKernel   A(候选9)=1568 / B(F13)=1472
#     ⇒ 其余 360 颗全同（没有"编译器顺手改了别的"这种噪声）
#   ⚠ 静态 1472→1568 是 **+6.5%，比基线更差**，这是**预期内**的（一条循环拆四段必然多出
#     BRA/BSSY/BSYNC/IADD3），**静态比在本候选上不是门**——账全在动态侧（§5.5.19/§5.5.21
#     已经两次"静态与热路径反号"，这里更进一步：静态方向直接相反）。位级那一关由
#     opt/tools/crcasm_equiv_1224.py 穷举 1,527,040 例 0 反例在离线过掉，不占板窗。
#
# 【预登记判据 —— 出数前写死，跑完不许改字（12-24 21:2x UTC，此刻 C9onf13 还没被 ncu 看过一眼）】
#   基线 = libs/F13（libcuphy 81814e3a / libcuphy_ldpc fb83ddf9 = K=50 六轮跑分那两枚）
#   候选 = libs/C9onf13（5625043：libcuphy 76229470 / libcuphy_ldpc 70f46d1e）
#   两臂**背对背**采集，同一 VECTORS_K=50 ⇒ grid=(152,50,1)、同一 lgc1980。
#     K1 淘汰门：inst_executed 比 ≤ **0.93**
#        预测（写死）：**0.90 ± 0.01**。算术根据：老循环 145 instr/warp（=18.3%x24,180,300/30400）；
#        新代码按实测平均 CB_data_byte_size≈768、blockDim=128 估
#        (A) crcCopyStagedBytes ≈45~50 + (B) crcZeroStagedBytes ≈20 + (C)/(A') ≈8 ⇒ 73±8
#        ⇒ 省 65~80 instr/warp = 全核 8.1~9.9% ⇒ 0.90~0.92。地板放 0.93 而不是 0.90：
#        预测区间下沿本身就有 ±0.01 的模型误差，但**落进 0.93~1.00 就是判死**，不解释、不复议。
#     K2 承重墙：gpu__time_duration 比 ≤ **0.94**
#        为什么放 0.94（候选 6 是 0.98）：候选 6 只删 XU 侧那条除法（静态 −3.9% ⇒ 实测 −4.19% 时长），
#        本候选砍的是**发射口 + LSU 波前**（老循环占全核 shared 波前 ~60%），换算效率按候选 6
#        实测 0.82 折算 9% 指令 ⇒ −7.4% 时长 ⇒ 0.94 是留了模型误差的可兑现线。
#        到不了 = LATENT（§5.5.21 那种"指令少了时间没变"），判死不冤，不配 1.5h 位级 + 6 轮容量。
#     K3 lsu < **95** —— ⚠ 这一条与候选 6 的 85 **不同，是有意放宽，写清理由免得被当成放水**：
#        基线本核实测 pipe_lsu = **81.3%**，离 85 只有 3.7 个点；时长降 7% 时"该管道忙百分比"
#        会**机械上升**（候选 6 就亲眼见 lsu 63.01→66.28，而它明明更快）。拿 85 卡在这里会把
#        真收益误杀成"撞 LSU 墙"。所以本棒把"是否撞墙"这件事**交给 K2 时长门**（撞墙必然表现为
#        时长不降），K3 只用来拦"彻底堵死"这种病态档案（≥95%）。
#     K4 局部溢出请求 = 0（--require-no-spill）
#     K5 每侧 launch 数 ≥ 5（不足 ⇒ rc=5 **不可判定**，不是过）
#   信息性（**不参与判定**，但必须落档，出数后在 CPU 端从 sol.ncu-rep 的 source page 读，0 额外板时）：
#     LDS.U8+STS.U8 执行数 相对基线 790,400 应降到 ≤0.5x；Achieved Occupancy /
#     launch__registers_per_thread / barrier 数 必须不动（候选 4 死于 barrier +80%，这条是它的尸检教训）。
#   下游：判定只认 runs31/ncu_dl_c9onf13/GATE_VERDICT 的 rc=0；**本棒不自动上 golden/容量轮**。
#
# 用法：setsid nohup bash tools/c9ncu_1224.sh >>runs31/c9ncu_1224.log 2>&1 </dev/null &
#       UPSTREAM="<前置 pid>"  MAXWAIT_H=16  K=50  LC=6
# 只读 libs/F13，绝不写它。
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/waitmark_1224.sh"
WAIT_ID=c9ncu
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
VK=${K:-50}
KNAME=${KNAME:-crcDownlinkPdschCodeBlocksKernel}
LC=${LC:-6}
BASE_LIB=${BASE_LIB:-$P/libs/F13}
CAND_LIB=${CAND_LIB:-$P/libs/C9onf13}
BASE_OUT=$P/runs31/ncu_dl_c9f13base
CAND_OUT=$P/runs31/ncu_dl_c9onf13
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c9ncu_1224.log
UPSTREAM=${UPSTREAM:-}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-16} * 3600 ))
# ⚠ 名单里不许出现本棒自己的名字 c9ncu_1224（pgrep 自匹配，12-23 踩过三次）
PATT_BUSY=${PATT_BUSY:-}
[ -n "$PATT_BUSY" ] || PATT_BUSY='c6k50cap_1224\.sh|c6nf13ncu_1224\.sh|c6ncu_1224\.sh|f1gate2_1224\.sh|f13k50_1224\.sh|f13chain_1224\.sh|c4ncu_1224\.sh|c4nf13ncu_1224\.sh|c4onboard_1224\.sh|ncu_dl_attr_1224\.sh|cap_repoN_1223\.sh|lkqueue2_1223\.sh|ncu_ul_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [C9NCU] $*" | tee -a "$OUTLOG"; }

wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起"; return 3; }
    waitmark_touch "waiting:[$UPSTREAM]"
    for pid in $UPSTREAM; do kill -0 "$pid" 2>/dev/null && { sleep 60; continue 2; }; done
    others_busy_marked "$PATT_BUSY" && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep ${WIN_SLACK:-10}; done
    [ "$ok" = 1 ] && return 0
    sleep 30
  done
}

for NEED in "$BASE_LIB" "$CAND_LIB"; do
  [ -f "$NEED/libcuphy_ldpc.so" ] || { echo "缺臂 $NEED ⇒ 不起（没有对照就没有归因）"; exit 2; }
done
log "开跑：基线=libs/F13($(md5sum $BASE_LIB/libcuphy_ldpc.so|cut -c1-8)) 候选=C9onf13($(md5sum $CAND_LIB/libcuphy_ldpc.so|cut -c1-8)) K=$VK 核=$KNAME"
log "预登记门 K1 inst≤0.93（预测 0.90±0.01）/ K2 dur≤0.94（承重墙）/ K3 lsu<95（基线已 81.3，见头部理由）/ K4 无溢出 / K5 launch≥5；静态 +6.5% **不是门**"

# ---- 基线臂：新采（K2 是时长比 ⇒ 两臂必须背对背、同一档时钟）----
wait_window || { log "base：等不到空窗 ⇒ 不起"; exit 3; }
mkdir -p "$BASE_OUT"
log "base：ncu 采集 LIB=$BASE_LIB K=$VK LC=$LC ⇒ $BASE_OUT"
flock "$LOCKF" -c "HOLDS_LOCK=1 LIBDIR=$BASE_LIB KNAME=$KNAME LC=$LC OUT_DIR=$BASE_OUT GPU_ID=$GPU_ID VECTORS_K=$VK bash $P/tools/ncu_ul_1223.sh" 2>&1 | tee -a "$OUTLOG"
[ -f "$BASE_OUT/sol_raw.csv" ] || { log "base：没采到 sol_raw.csv ⇒ 不可判定，整棒终止（不是候选的问题）"; exit 3; }

# ---- 候选臂 ----
wait_window || { log "cand：等不到空窗 ⇒ 不起"; exit 3; }
mkdir -p "$CAND_OUT"
log "cand：ncu 采集 LIB=$CAND_LIB K=$VK LC=$LC ⇒ $CAND_OUT"
flock "$LOCKF" -c "HOLDS_LOCK=1 LIBDIR=$CAND_LIB KNAME=$KNAME LC=$LC OUT_DIR=$CAND_OUT GPU_ID=$GPU_ID VECTORS_K=$VK bash $P/tools/ncu_ul_1223.sh" 2>&1 | tee -a "$OUTLOG"
[ -f "$CAND_OUT/sol_raw.csv" ] || { log "cand：没采到 sol_raw.csv ⇒ 不可判定（与候选无关）"; exit 3; }

# ---- 判定：只走脚本门，本文件不复制任何阈值 ----
wait_window || { log "判定时等不到空窗（门不占卡，但别让档案半开）"; }
python3 "$P/tools/ncu_gate_1224.py" --base "$BASE_OUT/sol_raw.csv" --cand "$CAND_OUT" --kernel "$KNAME" \
    --max-inst-ratio 0.93 --max-lsu 95 --max-dur-ratio 0.94 --require-no-spill --min-launch 5 \
    --json 2>&1 | tee "$CAND_OUT/gate_stdout.txt" | tee -a "$OUTLOG"
RC=${PIPESTATUS[0]}
case "$RC" in
  0) VERDICT="PASS_比F13再省≥7%指令且快≥6%_可谈替换" ;;
  5) VERDICT="INCONCLUSIVE_launch不足_补LC=8重采" ;;
  8) VERDICT="NO_DATA_采集没出数_重采_不是候选判死" ;;
  9) VERDICT="TOOL_ERROR_门脚本用法错_不是候选判死" ;;
  *) VERDICT="DEAD_不替换F13" ;;
esac
{ echo "ts=$(date -u +%FT%TZ)"
  echo "arm=c9onf13"
  echo "src_branch=opt/cmcc-l20-c9crcasm@5625043"
  echo "bitexact_gate=crcasm_equiv_1224.py coupled_reachable cases=1351680 mismatch=0 skipped=0"
  echo "bitexact_gate_free_sweep=crcasm_equiv_1224.py cases=1527040 mismatch=0 skipped_racy_unreachable=60160"
  echo "lib=$CAND_LIB"
  echo "lib_ldpc_md5=$(md5sum "$CAND_LIB/libcuphy_ldpc.so" 2>/dev/null | cut -d" " -f1)"
  echo "lib_cuphy_md5=$(md5sum "$CAND_LIB/libcuphy.so" 2>/dev/null | cut -d" " -f1)"
  echo "baseline_lib=$BASE_LIB"
  echo "baseline_ldpc_md5=$(md5sum "$BASE_LIB/libcuphy_ldpc.so" 2>/dev/null | cut -d" " -f1)"
  echo "baseline_cuphy_md5=$(md5sum "$BASE_LIB/libcuphy.so" 2>/dev/null | cut -d" " -f1)"
  echo "gate=ncu_gate_1224.py"
  echo "gate_md5=$(md5sum "$P/tools/ncu_gate_1224.py" 2>/dev/null | cut -d" " -f1)"
  echo "sass_ab=ldpc:361核不同1(crcDownlinkPdschCodeBlocksKernel 1568/1472)静态+6.5%非门"
  echo "base=$BASE_OUT/sol_raw.csv"
  echo "cand=$CAND_OUT"
  echo "kernel=$KNAME"
  echo "vectors_k=$VK"
  echo "args=--max-inst-ratio 0.93 --max-lsu 95 --max-dur-ratio 0.94 --require-no-spill --min-launch 5"
  echo "predicted_inst_ratio=0.90+-0.01"
  echo "baseline_LDS_U8_plus_STS_U8_executed=790400"
  echo "rc=$RC"
  echo "verdict=$VERDICT"
  grep "^JSON " "$CAND_OUT/gate_stdout.txt" 2>/dev/null | head -1
} > "$CAND_OUT/GATE_VERDICT" 2>&1
log "判定落档 $CAND_OUT/GATE_VERDICT（rc=$RC verdict=$VERDICT）"
case "$RC" in
  0) log "**候选 9 在交付态 F13 上仍再省 ≥7% 指令且快 ≥6% ⇒ 下一棒才准花板时（位级 zG50c9 + 容量轮）**" ;;
  5) log "launch 不足 ⇒ 不可判定（不是过）：LC=8 重采再判" ;;
  8) log "没料（rc=8）⇒ 采集没起或采空（多半是抢锁）：重采再判，与候选无关" ;;
  9) log "门脚本用法错（rc=9）⇒ 工具问题，先同步 tools/ncu_gate 再重判" ;;
  *) log "候选 9 没跑赢 F13 ⇒ **就地判死**：交付支保持 F13 不动，不占 golden/容量板时" ;;
esac
log "收摊"
