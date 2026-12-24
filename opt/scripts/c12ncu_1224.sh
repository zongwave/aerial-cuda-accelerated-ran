#!/bin/bash
# =============================================================================
# c12ncu_1224.sh —— 候选 12（TB 分段宽 CRC24A_SEG_WORDS 4→8/16/32）的 **ncu 归因门**
#   基线 = **当前交付支 F13**（与 c9ncu_1224.sh 同口径的孪生棒：两臂背对背新采，不拿旧档换算）
#
# 【打的是谁（§5.5.32 表 B 第 3 贵，逐 SASS 行动态归因，不是猜）】
#   crcDownlinkPdschTransportBlockKernel：30.7µs/枚、576.1 instr/warp、warps 15,800、
#   lsu 51.4%、issue 67.2%、occ 88.8%、barrier 0.52。
#   其中 **28.9% = 166.5 instr/warp** 落在 crc_seg24.cuh:171-172 那条**24 步串行环乘**（每段一次的收尾乘）。
#   分段化的结构本来就是"每段一次环乘" ⇒ **段宽翻倍 ⇒ 段数减半 ⇒ 环乘次数减半**，改动只是一行常量
#   （cuPHY/src/cuphy/crc/crc_seg24.cuh:31 的 CRC24A_SEG_WORDS）。
#   CB 核的分段宽是**另一个**旋钮 CUPHY_DL_CRC_CB_SEG，本候选**不动**它（CB ≤264 字，SEG=4 已只用 66/128 lane）。
#
# 【位级已穷尽证明（0 板窗，出数前已过）】
#   opt/tools/tbseg_inv_1224.py **rc=0**：354 个 tbSize × SEG{8,16,32,64} × DL-TB/UL-TB 两条核
#   ⇒ 全部逐位等于分段化之前的厂商逐字式（含 DL 末字特例 tabVal==1/归全局 lane 0、
#   两条核各自的 segEnd 裁剪；UL 下标是 segEnd-1，与 DL 差一）。
#   ⇒ 所以本棒**不测位级**（位在离线已经穷尽），只测"这刀值不值 1.5h 位级 + 6 轮容量"。
#
# 【A/B 有根（出数前必须先在 .30 离线做，0 板窗）】
#   opt/tools/so_sass_equal_1224.py 逐指令比 build-c12sNN vs libs/F13：
#   **要求**只有 crcDownlinkPdschTransportBlockKernel + crcUplinkPuschTransportBlockKernel 两颗核不同
#   （预期 libcuphy.so 全同、libcuphy_ldpc.so 恰差 2 颗）；否则这一臂的归因不成立，**不许排板**。
#   静态指令数**不是门**（§5.5.19/§5.5.21 两次"静态与热路径反号"）。
#
# 【预登记判据 —— 出数前写死（12-24 23:0x UTC，此刻三臂都还没被 ncu 看过一眼），跑完不许改字】
#   基线 = libs/F13（libcuphy 81814e3a / libcuphy_ldpc fb83ddf9 = K=50 六轮跑分那两枚）
#   候选 = libs_arm/C12s{16,8,32}（分支即臂：opt/cmcc-l20-c12s16 等，值写死在源码里）
#   两臂**背对背**采集，同一 VECTORS_K=50、同一 lgc1980、同一份 sol_raw 档案里同时含两枚核。
#   —— 先写死**指令模型**（第三方能重算）：每 warp = 62.6·N + 325.5 instr（N=段宽，24 步环乘摊到 N 字），
#      warps ∝ 1/N ⇒ 总指令比 SEG=8 = **0.72**、SEG=16 = **0.58**、SEG=32 = **0.51**；
#      warps 绝对数：SEG=4 实测 15,800 ⇒ SEG=8 7,900 / 16 3,950 / 32 1,975（148 SM ⇒ 53/43/21 warp/SM）
#      ⇒ **SEG=32 的风险写在脸上**：21 warp/SM 时延迟隐藏不足，时长可能不降反升；43 warp/SM（s16）安全。
#   DL-TB 硬门（这一枚是靶子）：
#     K1 淘汰门：inst_executed 比 ≤ **0.85**
#        为什么放 0.85 而不是预测的 0.58：候选 6 的换算效率实测是 0.82~1.07，但那是"删一条除法"；
#        本候选同时把**每段的查表/取词摊薄**，模型不确定度更大，取"至少拿到预测收益的一半"
#        （1−0.5×(1−0.58)=0.79）再放一档到 0.85。**落进 0.85~1.00 就是判死**，不解释、不复议。
#     K2 承重墙：gpu__time_duration 比 ≤ **0.90**
#        0.58 的指令比 × 候选 6 实测换算效率下沿 0.82 ⇒ −34%×0.82 ≈ −28% ⇒ 0.72；
#        放 0.90 是**已经给延迟隐藏不足（s32）和 LSU 波前抬高留了很大余量**，到不了就是 LATENT。
#     K3 lsu < **90** —— 基线本核 pipe_lsu 只有 **51.4%**，段宽翻倍会让每条 LSU 指令搬运更多连续字
#        ⇒ 波前数上升，"忙百分比"会机械抬高（候选 6 见过 lsu 63.01→66.28 而它明明更快）。
#        放 90 而不是候选 9 的 95：本核基线离 LSU 墙远，真撞墙就是设计失败，拦得住。
#     K4 运行期局部溢出请求 = 0（--require-no-spill）
#     K5 每侧 launch 数 ≥ 5（不足 ⇒ rc=5 **不可判定**，不是过）
#   UL-TB 门（**保护门，不是收益门**）：同一份档案里另一枚 crcUplinkPuschTransportBlockKernel
#     U1 时长比 ≤ **1.02**（同一行常量也改了它 ⇒ 必须证明没把它搞坏；变慢 >2% 就整臂作废）
#     U2 lsu < 90 / U3 无溢出 / U4 launch ≥ 5
#     U5 指令数**不设门**，显式 --inst-not-registered（UL 的 tbSize 分布与 DL 不同，模型没算过它，
#        编一个数出来就是凑判据）；门会在输出里打 UNREGISTERED，**绝不因为省了指令而冒充 PASS**。
#   合成：DL rc=0 且 UL rc=0 才 PASS；DL rc=0 而 UL rc=1 ⇒ **GUARD_FAIL_UL**（不得替换）；
#        DL rc∈{5,8} ⇒ 不可判定/没料（重采，与候选无关）；DL rc∈{2,3,4} ⇒ 工具或口径问题，**不是候选判死**。
#   信息性（**不参与判定**，必须落档，0 额外板时，CPU 端读同一份 sol_raw.csv）：
#     occ_stall_readout_1224.py 的 regs / achieved-occ / issue / lsu / barrier-stall top-6。
#     候选 4 死于 barrier +80% —— 段宽变大会不会引入新的同步？这里看得见。
#   下游：判定只认 runs31/ncu_tb_c12sNN/GATE_VERDICT 的 rc=0；**本棒不自动上 golden/容量轮**。
#
# 用法：setsid nohup bash tools/c12ncu_1224.sh >>runs31/c12ncu_1224.log 2>&1 </dev/null &
#       UPSTREAM="<前置 pid>"  MAXWAIT_H=16  K=50  LCAP=40  ARMS="16 8 32"
# 只读 libs/F13，绝不写它。GATE_* / MAXINST 之类环境变量**只用于自检**，交付判定用写死值。
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/waitmark_1224.sh"
WAIT_ID=c12ncu
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
VK=${K:-50}
# 采集枚数：一份档案要**同时**装下 DL-TB 与 UL-TB 两枚核 ⇒ 总数按两枚核里稀的那一侧留够 ≥5 枚
LCAP=${LCAP:-40}
KCAP=${KCAP:-TransportBlock}          # 全树只有两枚核名含 TransportBlock（grep cuPHY/src 已核）
K_DL=${K_DL:-crcDownlinkPdschTransportBlockKernel}
K_UL=${K_UL:-crcUplinkPuschTransportBlockKernel}
ARMS=${ARMS:-"16 8 32"}               # 出臂顺序=优先级：s16 最安全，s32 风险最大 ⇒ 先跑 s16
ARM_LIB_ROOT=${ARM_LIB_ROOT:-$P/libs_arm}
BASE_LIB=${BASE_LIB:-$P/libs/F13}
BASE_OUT=$P/runs31/ncu_tb_c12f13base
# ---- 预登记门（写死；自检要改就整体换掉这两个字符串，别在交付棒上拼）----
G_DL=${G_DL_ARGS:-"--max-inst-ratio 0.85 --max-lsu 90 --max-dur-ratio 0.90 --require-no-spill --min-launch 5"}
G_UL=${G_UL_ARGS:-"--max-dur-ratio 1.02 --max-lsu 90 --require-no-spill --min-launch 5 --inst-not-registered"}
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c12ncu_1224.log
UPSTREAM=${UPSTREAM:-}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-16} * 3600 ))
# ⚠ 名单里不许出现本棒自己的名字 c12ncu_1224（pgrep 自匹配，12-23 踩过三次）
PATT_BUSY=${PATT_BUSY:-}
[ -n "$PATT_BUSY" ] || PATT_BUSY='c6k50cap_1224\.sh|c9ncu_1224\.sh|c6nf13ncu_1224\.sh|c6ncu_1224\.sh|f1gate2_1224\.sh|f13k50_1224\.sh|f13chain_1224\.sh|c4ncu_1224\.sh|c4nf13ncu_1224\.sh|c4onboard_1224\.sh|ncu_dl_attr_1224\.sh|cap_repoN_1223\.sh|lkqueue2_1223\.sh|ncu_ul_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [C12] $*" | tee -a "$OUTLOG"; }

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

# ---- 入口硬门：两臂都没有就没有归因（宁停不猜）----
[ -f "$BASE_LIB/libcuphy_ldpc.so" ] || { echo "缺基线臂 $BASE_LIB ⇒ 不起（没有对照就没有归因）"; exit 2; }
for f in ncu_ul_1223.sh ncu_gate_1224.py; do
  [ -f "$P/tools/$f" ] || { echo "缺 tools/$f ⇒ 不起（工具不齐就跑=白烧板窗）"; exit 2; }
done
log "开跑：基线=libs/F13($(md5sum $BASE_LIB/libcuphy_ldpc.so|cut -c1-8)) 臂=$ARMS 根=$ARM_LIB_ROOT K=$VK 采集过滤~$KCAP（两枚核同档）LCAP=$LCAP"
log "预登记门 DL: K1 inst≤0.85（预测 s8=0.72/s16=0.58/s32=0.51）K2 dur≤0.90（承重墙）K3 lsu<90（基线 51.4）K4 无溢出 K5 launch≥5"
log "预登记门 UL: U1 dur≤1.02（保护门）U2 lsu<90 U3 无溢出 U4 launch≥5 U5 指令数 UNREGISTERED（没算过就不设门）"

# ---- 采集（LIBDIR / OUT_DIR / KNAME 由这里给，ncu_ul_1223.sh 自己锁频+走权限路线）----
capture() {   # capture <lib目录> <输出目录> <标签>
  local lib=$1 out=$2 tag=$3
  mkdir -p "$out"
  log "$tag：ncu 采集 LIB=$lib K~$KCAP LC=$LCAP ⇒ $out"
  flock "$LOCKF" -c "HOLDS_LOCK=1 LIBDIR=$lib KNAME=$KCAP LC=$LCAP OUT_DIR=$out GPU_ID=$GPU_ID VECTORS_K=$VK bash $P/tools/ncu_ul_1223.sh" 2>&1 | tee -a "$OUTLOG"
  [ -s "$out/sol_raw.csv" ] || { log "$tag：没采到 sol_raw.csv ⇒ 不可判定（与候选无关）"; return 3; }
  # 采空硬门（本棒自己的版本）：档案里必须**两枚核都在**，缺哪枚都是这份档案不够用
  grep -q "$K_DL" "$out/sol_raw.csv" || { log "$tag：档案里没有 $K_DL ⇒ 这份档案不够用（过滤词或采空问题，不是候选判死）"; return 3; }
  grep -q "$K_UL" "$out/sol_raw.csv" || { log "$tag：档案里没有 $K_UL ⇒ UL 保护门没有料（LCAP 不够或 launch 顺序问题）；重采，不是候选判死"; return 3; }
  return 0
}

# ---- 基线臂：新采一次，三臂共用（K2/U1 是时长比 ⇒ 必须与候选臂同一场次口径）----
wait_window || { log "base：等不到空窗 ⇒ 不起"; exit 3; }
capture "$BASE_LIB" "$BASE_OUT" base || { log "base 采集失败 ⇒ 整棒终止（不是候选的问题）"; exit 3; }

for A in $ARMS; do
  LIB=$ARM_LIB_ROOT/C12s$A
  if [ ! -f "$LIB/libcuphy_ldpc.so" ]; then
    log "s$A：缺 $LIB/libcuphy_ldpc.so ⇒ 跳过（臂库没上来就没得比）"
    continue
  fi
  PROV="无"
  [ -f "$LIB/PROVENANCE.txt" ] && PROV="$LIB/PROVENANCE.txt($(md5sum "$LIB/PROVENANCE.txt"|cut -c1-8))"
  OUT=$P/runs31/ncu_tb_c12s$A
  wait_window || { log "s$A：等不到空窗 ⇒ 不起（剩下的臂也不硬排）"; break; }
  capture "$LIB" "$OUT" "s$A" || { log "s$A：采集不可判定 ⇒ 不落 DEAD 判定，下一臂"; continue; }
  wait_window || { log "s$A：判定时等不到空窗（门不占卡，但别让档案半开）"; }

  # ---- 判定：只走脚本门，本文件不复制任何阈值 ----
  python3 "$P/tools/ncu_gate_1224.py" --base "$BASE_OUT/sol_raw.csv" --cand "$OUT" --kernel "$K_DL" \
      $G_DL --json 2>&1 | tee "$OUT/gate_dl.txt" | tee -a "$OUTLOG"
  RC_DL=${PIPESTATUS[0]}
  python3 "$P/tools/ncu_gate_1224.py" --base "$BASE_OUT/sol_raw.csv" --cand "$OUT" --kernel "$K_UL" \
      $G_UL --json 2>&1 | tee "$OUT/gate_ul.txt" | tee -a "$OUTLOG"
  RC_UL=${PIPESTATUS[0]}
  # ---- 信息性读数（0 板时，同一份档案；读不出来只记 rc，不参与判定）----
  python3 "$P/tools/occ_stall_readout_1224.py" "f13=$BASE_OUT/sol_raw.csv" "s$A=$OUT/sol_raw.csv" \
      > "$OUT/INFO_occ_stall.txt" 2>&1
  RC_INFO=$?
  [ "$RC_INFO" = 0 ] || log "s$A：信息性读数 rc=$RC_INFO（**不是判定**，只是这份档案不够读）"

  if   [ "$RC_DL" = 0 ] && [ "$RC_UL" = 0 ]; then RC=0; VERDICT="PASS_DL省≥15%且快≥10%_且UL未被搞坏_可谈替换"
  elif [ "$RC_DL" = 0 ] && [ "$RC_UL" = 1 ]; then RC=1; VERDICT="GUARD_FAIL_UL_另一枚核变慢>2%_不得替换"
  elif [ "$RC_DL" = 5 ]; then RC=5; VERDICT="INCONCLUSIVE_launch不足_提高LCAP重采"
  elif [ "$RC_DL" = 8 ]; then RC=8; VERDICT="NO_DATA_采集没出数_重采_不是候选判死"
  elif [ "$RC_DL" = 9 ]; then RC=9; VERDICT="TOOL_ERROR_门脚本用法错_不是候选判死"
  elif [ "$RC_DL" = 2 ] || [ "$RC_DL" = 3 ] || [ "$RC_DL" = 4 ]; then
       RC=$RC_DL; VERDICT="口径或工具问题_rc=${RC_DL}_不是候选判死"
  else RC=1; VERDICT="DEAD_不替换F13"
  fi
  { echo "ts=$(date -u +%FT%TZ)"
    echo "arm=c12s$A"
    echo "arm_lib=$LIB"
    echo "arm_cuphy_md5=$(md5sum "$LIB/libcuphy.so" 2>/dev/null | cut -d" " -f1)"
    echo "arm_ldpc_md5=$(md5sum "$LIB/libcuphy_ldpc.so" 2>/dev/null | cut -d" " -f1)"
    echo "arm_provenance=$PROV"
    echo "baseline_lib=$BASE_LIB"
    echo "baseline_cuphy_md5=$(md5sum "$BASE_LIB/libcuphy.so" 2>/dev/null | cut -d" " -f1)"
    echo "baseline_ldpc_md5=$(md5sum "$BASE_LIB/libcuphy_ldpc.so" 2>/dev/null | cut -d" " -f1)"
    echo "gate=ncu_gate_1224.py"
    echo "gate_md5=$(md5sum "$P/tools/ncu_gate_1224.py" 2>/dev/null | cut -d" " -f1)"
    echo "base=$BASE_OUT/sol_raw.csv"
    echo "cand=$OUT"
    echo "capture_filter=$KCAP  (两枚核同一份 sol_raw.csv，back-to-back 同一场次)"
    echo "kernel_dl=$K_DL"
    echo "kernel_ul=$K_UL"
    echo "args_dl=$G_DL"
    echo "args_ul=$G_UL"
    echo "predicted_inst_ratio=0.72(s8)/0.58(s16)/0.51(s32)  模型=每warp 62.6N+325.5, warps∝1/N"
    echo "predicted_warps=7900(s8)/3950(s16)/1975(s32)  基线实测15800"
    echo "baseline_instr_per_warp=576.1  baseline_lsu_pct=51.4  baseline_barrier=0.52"
    echo "bitexact_gate=tbseg_inv_1224.py rc=0 cases=354tbSize x SEG{8,16,32,64} x DL+UL mismatch=0"
    echo "sass_ab_precheck=so_sass_equal_1224.py 必须只报这 2 颗核不同(排板前离线做)"
    echo "info_readout=$OUT/INFO_occ_stall.txt rc_info=$RC_INFO"
    echo "rc_dl=$RC_DL"
    echo "rc_ul=$RC_UL"
    echo "rc=$RC"
    echo "verdict=$VERDICT"
    grep "^JSON " "$OUT/gate_dl.txt" 2>/dev/null | head -1 | sed 's/^/json_dl /'
    grep "^JSON " "$OUT/gate_ul.txt" 2>/dev/null | head -1 | sed 's/^/json_ul /'
  } > "$OUT/GATE_VERDICT" 2>&1
  log "s$A：判定落档 $OUT/GATE_VERDICT（rc=$RC rc_dl=$RC_DL rc_ul=$RC_UL verdict=$VERDICT）"
  case "$RC" in
    0) log "**候选 12 s$A 在交付态 F13 上仍再省 ≥15% 指令且快 ≥10% 且 UL-TB 没被搞坏 ⇒ 下一棒才准花板时（位级 zG50c12 + 容量轮）**" ;;
    1) case "$VERDICT" in
         GUARD_FAIL*) log "s$A：DL 有收益但 **UL-TB 变慢 >2%** ⇒ 同一行常量把另一颗搞坏了 ⇒ 不得替换（这正是要保护门的原因）" ;;
         *) log "s$A：没跑赢 F13 ⇒ **就地判死**：交付支保持 F13 不动，不占 golden/容量板时" ;;
       esac ;;
    5) log "s$A：launch 不足 ⇒ 不可判定（不是过）：LCAP 提高重采再判" ;;
    8) log "s$A：没料（rc=8）⇒ 采集没起或采空（多半是抢锁）：重采再判，与候选无关" ;;
    9) log "s$A：门脚本用法错（rc=9）⇒ 工具问题，先同步 tools/ncu_gate 再重判" ;;
    *) log "s$A：口径/工具问题（rc=$RC_DL）⇒ **不是候选判死**，先修口径" ;;
  esac
done
log "收摊"
