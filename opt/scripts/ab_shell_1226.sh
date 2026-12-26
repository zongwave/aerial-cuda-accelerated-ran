#!/bin/bash
# ab_shell_1226.sh —— **同窗一对一**分离"跑分壳"与"窗口"：自研壳 → 仓库壳 → 自研壳 → 仓库壳（四发串行）
#
# 预登记判据 D1~D7 + 口径：opt/notes/ab_shell_window_1226_prereg.md（12-26 10:2x UTC 落盘，出数前）
#   这一棒只回答一个问题：§5.5.58/§5.5.62/§5.5.63 三次抓到的"仓库壳读得更快"，
#   到底是**壳**的还是**窗**的。§5.5.63 已把两壳可离线核对的维度核到全同（含 CUDA 流并发数=16
#   由上游 measure/TDD/execute.py 现算、自研壳那枚 CUDA_DEVICE_MAX_CONNECTIONS=8 是被覆盖的死代码）
#   ⇒ 机制排空，只剩窗口。同窗交替是唯一能把两者分开的仪器。
#
# 三条硬纪律：臂必须是 F13（md5 不符直接 exit 2）；**不新建配置**（K 由命令行给）；**boost**（先 -rgc）。
# K=50 在 P5 之下 ⇒ 本棒不需要豁免任何门槛。
#
# 用法（.31；板窗 FIFO，加棒走 enqueue_1224.sh 接力，不插队）：
#   UPSTREAM="" MAXWAIT_H=8 ENQ_CMD="bash tools/ab_shell_1226.sh" \
#     setsid nohup bash tools/enqueue_1224.sh >>runs31/enqueue_1224.log 2>&1 </dev/null &
#   演习（不起轮）：DRY=1 bash tools/ab_shell_1226.sh
# 板时预算：4 × ~38min + 开门等待 ≈ 2.7~3.5 小时
set -uo pipefail
P=${P:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
K=${K:-50}
LIBF13=${LIBF13:-$P/libs/F13}
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}            # 自研壳六轮用的那份（有效指纹 d50a4ff0）
REPOCFG=${REPOCFG:-$P/E2/acar/opt/configs/cmcc_tdd_k50.yaml}          # 仓库既有冻结件，一字未改
WANT_SO=${WANT_SO:-81814e3a+fb83ddf9}
QMAX=${QMAX:-26}
DL=$(( $(date +%s) + ${MAXH:-8} * 3600 ))
LOGF=$P/runs31/ab_shell_1226.log
RUNDIR=$P/runs31/ab_shell_1226
CLKDIR=$RUNDIR/clocks
LOCKF=/tmp/gpu${GPU_ID}.flock
PW=$(cat "$HOME/.sudo_pw" 2>/dev/null || true)
md5_() { md5sum "$1" 2>/dev/null | awk '{print substr($1,1,8)}'; }
log() { echo "$(date -u '+%F %T') [AB] $*" | tee -a "$LOGF"; }

# ---- 起棒前的三道自证：臂 / 配置 / 频率口径 ----------------------------------------
[ -f "$YAML" ]     || { log "缺 $YAML ⇒ 不起"; exit 2; }
[ -f "$REPOCFG" ]  || { log "缺 $REPOCFG ⇒ 不起"; exit 2; }
CUR_A=$(md5_ "$LIBF13/libcuphy.so"); CUR_B=$(md5_ "$LIBF13/libcuphy_ldpc.so")
if [ "$CUR_A+$CUR_B" != "$WANT_SO" ]; then
  log "F13 实测 so=$CUR_A+$CUR_B ≠ $WANT_SO ⇒ 不起（串臂的数不可与交付档混比）"; exit 2
fi
[ "${DRY:-0}" = 1 ] && { log "[DRY] 臂 F13=$CUR_A+$CUR_B K=$K 自研壳 yaml=$(basename "$YAML")($(md5_ "$YAML")) 仓库壳 cfg=$(basename "$REPOCFG")($(md5_ "$REPOCFG"))"; log "[DRY] 棒形 zK50f13s_ab1 → cloneRepo_abB1_r1 → zK50f13s_ab2 → cloneRepo_abB2_r1；判据见 opt/notes/ab_shell_window_1226_prereg.md"; exit 0; }
mkdir -p "$RUNDIR" "$CLKDIR"
printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
sleep 3
SM0=$(nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits)
log "起棒：臂 F13=$CUR_A+$CUR_B K=$K 死线=$(date -u -d @$DL '+%m-%d %H:%M') UTC；已 -rgc（boost），当前 SM=${SM0}MHz"
log "预登记 = opt/notes/ab_shell_window_1226_prereg.md（D1~D7 出数后不改字）"

# ---- 逐秒流水（旁路，不参与评分，列头与既有 gpu4.csv 一致）-------------------------
echo "ts_utc,gpu,sm_clock_MHz,mem_clock_MHz,util_pct,power_W,temp_C,persistence" > "$CLKDIR/gpu4.csv"
( while :; do
    nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm,clocks.mem,utilization.gpu,power.draw,temperature.gpu,persistence_mode \
      --format=csv,noheader,nounits 2>/dev/null | tr -d ' ' | sed "s|^|$(date -u +%Y-%m-%dT%H:%M:%SZ),$GPU_ID,|" >> "$CLKDIR/gpu4.csv"
    sleep "${CLKINT:-15}"
  done ) &
CLKPID=$!
trap 'kill "$CLKPID" 2>/dev/null' EXIT

# ---- 开门：直接借仓库壳那道门（同一把尺，四发共用）--------------------------------
gate_wait() { # gate_wait ⇒ 0=开门（打印 band load5）
  local l5 m t0=$(( $(date +%s) ))
  while :; do
    [ "$(date +%s)" -ge "$DL" ] && { log "等到死线仍不开门 ⇒ 宁可不测"; return 3; }
    l5=$(awk '{print $1}' /proc/loadavg)
    m=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader -i "$GPU_ID" 2>/dev/null | tr -dc '0-9')
    local nb; nb=$(pgrep -f "cubb_gpu_test_bench" 2>/dev/null | wc -l)
    if [ "${m:-999999}" -ge 1000 ]; then log "gate: 目标卡显存 ${m:-?}MiB 未空 ⇒ 等 30s"; sleep 30; continue; fi
    if [ "${nb:-0}" -gt 0 ];          then log "gate: 同机有 $nb 个 bench ⇒ 等 30s"; sleep 30; continue; fi
    if ! awk -v l="$l5" -v q="$QMAX" 'BEGIN{exit !(l<q)}'; then log "gate: load5=$l5 >= $QMAX ⇒ 等 60s"; sleep 60; continue; fi
    log "gate 开：load5=$l5 显存=${m}MiB（等了 $(( ($(date +%s)-t0)/60 )) 分钟）"
    return 0
  done
}

# ---- 一发窗口内的环境统计（写进轮目录 ab_env.txt，事后能算）-----------------------
envstat_into() { # envstat_into <轮目录> <壳> <起始 epoch>
  local out=$1 shell=$2 t0=$3 t1=$(( $(date +%s) ))
  [ -d "$out" ] || { log "轮目录不存在：$out ⇒ ab_env.txt 不写"; return 1; }
  {
    echo "shell=$shell  tag=$(basename "$out")  K=$K  口径=boost（起棒前已 -rgc）"
    echo "start_utc=$(date -u -d @$t0 '+%F %T')  end_utc=$(date -u -d @$t1 '+%F %T')  板时$(( (t1-t0)/60 ))min"
    echo "so=libcuphy.so=$CUR_A+libcuphy_ldpc.so=$CUR_B  bench=82f41c66  gpu=GPU#$GPU_ID"
    A0=$(date -u -d @$t0 +%Y-%m-%dT%H:%M:%SZ); A1=$(date -u -d @$t1 +%Y-%m-%dT%H:%M:%SZ)
    awk -F, -v a0="$A0" -v a1="$A1" '
      NR>1 && $1>=a0 && $1<=a1 {
        n++; c=$3+0; s+=$3; if(mn==""||c<mn)mn=c; if(c>mx)mx=c; w+=$6; t+=$7; u+=$5 }
      END { if(n) printf "clock_stream: n=%d sm_avg=%.0f sm_min=%d sm_max=%d util_avg=%.0f%% W_avg=%.1f temp_avg=%.1f\n", n, s/n, mn, mx, u/n, w/n, t/n;
            else print "clock_stream: 该窗口没有采样（流水断了？照实写，别糊）" }' "$CLKDIR/gpu4.csv"
    awk -F, -v a0="$A0" -v a1="$A1" '
      NR>1 && $1>=a0 && $1<=a1 { if($3+0==0) z++; g++ } END { printf "clock_stream_zero_util=%d/%d\n", z+0, g }' "$CLKDIR/gpu4.csv"
    echo "load5_at_end=$(awk '{print $1}' /proc/loadavg)  （load5_at_start 见 runs31/ab_shell_1226.log 的 START 行与 loadprofile.txt）"
  } > "$out/ab_env.txt" 2>&1
  log "环境档案 → $out/ab_env.txt"
}

own_round() { # own_round <tag>
  local tag=$1 t0; t0=$(date +%s)
  gate_wait || return 3
  log "START $tag（自研壳 run31.sh）"
  flock "$LOCKF" -c "BENCHDIR=$P/bench_clone GPU_ID=$GPU_ID bash $P/tools/run31.sh cap $YAML $K $tag $LIBF13" >> "$LOGF" 2>&1
  local rc=$?
  log "END $tag rc=$rc（自研壳）"
  envstat_into "$P/runs31/$tag" own "$t0"
  return $rc
}
repo_round() { # repo_round <tag前缀>  ⇒ 轮目录 runs31/<tag前缀>_r1
  local tag=$1 t0; t0=$(date +%s)
  gate_wait || return 3
  log "START ${tag}_r1（仓库壳 run_cmcc_bench.sh）"
  K=$K LIBDIR=F13 RUNS=1 TAG=$tag CONFIG=$REPOCFG QMAX=$QMAX GPU_ID=$GPU_ID NUMA_ID=4 \
    NOTLATER=$DL WANT_SO=$WANT_SO TO=${TO:-2400} bash "$P/tools/cap_repoN_1223.sh" >> "$LOGF" 2>&1
  local rc=$?
  log "END ${tag}_r1 rc=$rc（仓库壳）"
  envstat_into "$P/runs31/${tag}_r1" repo "$t0"
  return $rc
}

RC_SUM=""
own_round  zK50f13s_ab1      ; RC_SUM="$RC_SUM own1=$?"
repo_round cloneRepo_abB1    ; RC_SUM="$RC_SUM repo1=$?"
own_round  zK50f13s_ab2      ; RC_SUM="$RC_SUM own2=$?"
repo_round cloneRepo_abB2    ; RC_SUM="$RC_SUM repo2=$?"
log "四发收摊 $RC_SUM；流水 $CLKDIR/gpu4.csv（$(wc -l < "$CLKDIR/gpu4.csv") 行）"
log "判读（0 板窗）：scp -p 四发到 .30 放同一 root，把流水放 <root>/clocks/gpu4.csv，按 D1~D6 出判决表"
log "AB_SHELL_DONE"
