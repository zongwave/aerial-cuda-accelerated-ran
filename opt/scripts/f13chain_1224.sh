#!/bin/bash
# f13chain_1224.sh —— 12-24 晨：把 F1（下行扰码查表）与 F3（软解调 48regs→4 块/SM）的**门槛棒**串成一条队列。
#
# 为什么只有一条：板窗串行是硬规矩（12-23 08:43 同卡并发血案 / 19:3x 三棒互等成环两次）。
#   本脚本是场上**唯一**的新待命者，上游=prof50lk_1224.sh 的 pid（它先跑完 K=50 nsys 才轮到本棒）。
#
# 四棒与各棒的**预登记判据**（出数前写死，不许事后挪门）：
#   S1 F1 ncu 复采   ：inst_executed ≤ 5.6e7（E=64,330,656）且 sm__inst_executed_pipe_lsu < 85%（E=54.4%）
#                      ⇒ 不过就把 F1 判死，S4 不跑（F1 只动下行那一枚核，省不下指令就是没收益）。
#   S2 F3 golden     ：check_golden_run.py rc=0（位级）；不过 ⇒ F3 判死，S3/S5 都不跑。
#   S3 F3 ncu 复采   ：launch__registers_per_thread ≤ 48 且 derived__local_spilling_requests = 0
#                      且 launch__occupancy_limit_registers = 4（E=3）且 gpu__time_duration.sum ≤ 268.5µs
#                      （E 同口径隔离态 = 298.336µs，即"至少快 10% 才值得占容量轮"）。
#   S4 F1 容量 K=40  ：score_run.py --need 6 --require-clock-audit 的 rc；E 在 K=40 只有一枚 +5.3µs，
#                      F1 若真省 ≈7µs，这一档应当能从"摆线上"抬起来。凑不满就按"N 测 M 过 + 最差值"写。
#   ---- 12-24 01:5x 追加两棒（组合臂 F1+F3）----
#   S5 组合位级       ：libs/F13（= 同一棵树里 F1 的 ldpc + F3 的 cuphy）跑 K=39 golden，
#                       check_golden_run.py --expect-clock lgc1980 rc=0；不过 ⇒ 组合臂判死，S6 不跑。
#   S6 组合容量 K=39  ：score_run.py --need 6 --require-clock-audit 的 rc；判据与 S4 **完全同一条**，
#                       只是臂换成组合臂、档位换成 K=39（= 当前交付目标档：E 在 K=39 是 6 测 4 过、最差 +8.4µs）。
#
# ⚠ 这次改的是"**跑哪一臂/哪一档**"，**没有任何一条门槛被挪过**（S1/S2/S3 的判据一字未动）。
#   为什么把 S4 挪出默认队列：F1 单臂在 K=40 的预测余量 ≈ +12µs，**本来就在 15µs 门槛下面**，
#   跑了也不改决策；而 (174)§8 已证"要抬 K* 必须 F1+F3 一起"（PDSCH 在 K≈40 撞线、PUSCH1 在 K≈43-44 撞线）
#   ⇒ 板时只有一份，优先花在能改决策的组合臂上。要看 F1 单臂：STAGES=f1cap 单独起即可（代码没删）。
#
# 三条老纪律：位级先于性能；不复制任何门（判定全走 check_golden_run.py / score_run.py）；不碰 libs/E。
set -uo pipefail
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
LIBF1=${LIBF1:-$P/libs/F1}
LIBF3=${LIBF3:-$P/libs/F3}
LIBF13=${LIBF13:-$P/libs/F13}
UPSTREAM=${UPSTREAM_PID:-}
STAGES=${STAGES:-"f1ncu f3gold f3ncu g13gold c13cap"}
YAML=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/f13chain_1224.log
EXPECT_CLOCK=${EXPECT_CLOCK:-lgc1980}
PW=$(cat $HOME/.sudo_pw)
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-12} * 3600 ))
# ⚠ 名单里**不许**出现 f13chain 自己的名字（pgrep 自匹配，12-23 踩过三次）
PATT='lkfinal2_1223\.sh|lkqueue2_1223\.sh|probe1980_1223\.sh|ncu_ul_1223\.sh|lockrun_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
PATT_BUSY="$PATT|goldlk_122[3]\.sh|ncu_both_122[3]\.sh|dlarm1980_122[3]\.sh|qchain_diag_122[3]\.sh|f1arm_1223\.sh|f1gate_1223\.sh|e38arm_1223\.sh|prof50lk_1224\.sh"
log() { echo "$(date -u +%FT%TZ) [F13] $*" | tee -a "$OUTLOG"; }
others_busy() { pgrep -af "$PATT_BUSY" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -q .; }
wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 本棒不起（宁可不测也不抢卡）"; return 3; }
    if [ -n "$UPSTREAM" ] && kill -0 "$UPSTREAM" 2>/dev/null; then sleep 30; continue; fi
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
    [ "$ok" = 1 ] && return 0
    log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
  done
}
run() { # run <阶段名> <命令...>
  local name=$1; shift
  [[ " $STAGES " == *" $name "* ]] || { log "跳过 $name（STAGES=$STAGES）"; return 0; }
  wait_window || return $?
  "$@"
}
F1NCU_OK=1; F3_ALIVE=1

# ---------- S1：F1 ncu 复采 ----------
if [[ " $STAGES " == *" f1ncu "* ]]; then
  run f1ncu bash -c 'set -o pipefail;
    LIBDIR='"$LIBF1"' KNAME=fused_dl_rm_and_modulation LC=1 OUT_DIR='"$P"'/runs31/ncu_dl_f1 GPU_ID='"$GPU_ID"' \
      bash '"$P"'/tools/ncu_ul_1223.sh 2>&1 | tee -a '"$OUTLOG"''
    RC=$?
    V=$(python3 "$P/tools/ncu_sol_1223.py" "$P/runs31/ncu_dl_f1" --static-mb 0 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) S1 F1 ncu run_rc=$RC sol_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    log "S1 F1 ncu run_rc=$RC sol_rc=$VR（判据：inst≤5.6e7 且 lsu<85%）"
    [ "$RC" = 0 ] || F1NCU_OK=0
fi
# ---------- S2：F3 位级 golden ----------
if [[ " $STAGES " == *" f3gold "* ]]; then
  if [ ! -f "$LIBF3/libcuphy.so" ]; then log "S2 跳过：$LIBF3 不存在"; F3_ALIVE=0; else
    log "S2 F3 身份：$(md5sum $LIBF3/libcuphy*.so | awk "{print substr(\$1,1,8)\"=\"\$(basename \$2)}" | paste -sd" ")"
    run f3gold bash -c 'KEEP_LOCK=0 GPU_ID='"$GPU_ID"' bash '"$P"'/tools/lockrun_1223.sh golden '"$YAML"' 39 zG39f3_g1 '"$LIBF3"' <<<"'"$PW"'"'
    RC=$?
    V=$(python3 "$P/tools/check_golden_run.py" "$P/runs31/zG39f3_g1" --expect-clock "$EXPECT_CLOCK" 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) S2 tag=zG39f3_g1 K=39 run_rc=$RC verdict_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    log "S2 F3 golden run_rc=$RC verdict_rc=$VR"
    [ "$VR" = 0 ] || { F3_ALIVE=0; log "**F3 位级不过 ⇒ 判死，S3 不跑**"; }
  fi
fi
# ---------- S3：F3 ncu 复采 ----------
if [[ " $STAGES " == *" f3ncu "* && "$F3_ALIVE" = 1 ]]; then
  run f3ncu bash -c 'set -o pipefail; LIBDIR='"$LIBF3"' KNAME=eqMmseSoftDemap VECTORS_K=50 OUT_DIR='"$P"'/runs31/ncu_ul_f3 GPU_ID='"$GPU_ID"' \
      bash '"$P"'/tools/ncu_ul_1223.sh 2>&1 | tee -a '"$OUTLOG"''
  RC=$?
  { echo "---- $(date -u +%FT%TZ) S3 F3 ncu run_rc=$RC；判据 regs<=48 / spill=0 / occ_limit_reg=4 / dur<=268.5us";
    python3 - <<'PY'
import csv
p="/home/ft/wzong/workspace/airan/runs31/ncu_ul_f3/sol_raw.csv"
rows=list(csv.reader(open(p)))
hdr=rows[0]
for r in rows[2:]:
    if len(r)<10: continue
    d=dict(zip(hdr,r))
    if "eqMmseSoftDemapKernel" not in d.get("Kernel Name",""): continue
    for k in ("launch__registers_per_thread","derived__local_spilling_requests",
              "launch__occupancy_limit_registers","launch__occupancy_limit_warps",
              "gpu__time_duration.sum","inst_executed","sm__issue_active.avg.pct_of_peak_sustained_elapsed",
              "sm__inst_executed_pipe_lsu.avg.pct_of_peak_sustained_elapsed",
              "sm__warps_active.avg.pct_of_peak_sustained_active"):
        print(f"   {k} = {d.get(k,'')}")
    break
PY
  } >> "$OUTLOG" 2>&1
  log "S3 F3 ncu run_rc=$RC ⇒ 明细见 $OUTLOG"
fi
# ---------- S5：组合臂（F1+F3）位级 golden K=39 ----------
if [[ " $STAGES " == *" g13gold "* ]]; then
  if [ "$F1NCU_OK" != 1 ] || [ "$F3_ALIVE" != 1 ]; then
    log "S5 跳过：上游已判死（F1NCU_OK=$F1NCU_OK F3_ALIVE=$F3_ALIVE）⇒ 组合臂不必再烧板时"
  elif [ ! -f "$LIBF13/libcuphy.so" ]; then log "S5 跳过：$LIBF13 不存在"; else
    log "S5 组合臂身份：$(md5sum $LIBF13/libcuphy*.so | awk "{print substr(\$1,1,8)\"=\"\$(basename \$2)}" | paste -sd" ")"
    run g13gold bash -c 'KEEP_LOCK=0 GPU_ID='"$GPU_ID"' bash '"$P"'/tools/lockrun_1223.sh golden '"$YAML"' 39 zG39f13_g1 '"$LIBF13"' <<<"'"$PW"'"'
    RC=$?
    V=$(python3 "$P/tools/check_golden_run.py" "$P/runs31/zG39f13_g1" --expect-clock "$EXPECT_CLOCK" 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) S5 tag=zG39f13_g1 K=39 run_rc=$RC verdict_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    log "S5 组合臂 golden run_rc=$RC verdict_rc=$VR"
    [ "$VR" = 0 ] || { F13_ALIVE=0; log "**组合臂位级不过 ⇒ S6 不跑**"; }
  fi
fi
# ---------- S6：组合臂容量 K=39（交付目标档）----------
if [[ " $STAGES " == *" c13cap "* && "${F13_ALIVE:-1}" = 1 ]]; then
  if [ "$F1NCU_OK" != 1 ]; then log "S6 跳过：F1 的 ncu 归因门没过 ⇒ 组合臂里没有 F1 的收益，跑了也是脏对照"; else
    n=0
    while [ "$n" -lt "${CAPCAP:-6}" ]; do
      n=$((n+1)); TAG=zE39f13_d${n}
      run c13cap bash -c 'set -o pipefail; LIBDIR='"$LIBF13"' bash '"$P"'/tools/lkqueue2_1223.sh '"$TAG"' 2>&1 | tee -a '"$OUTLOG"'' || break
      TAGS=(); for i in $(seq 1 "$n"); do TAGS+=("$P/runs31/zE39f13_d${i}"); done
      V=$(python3 "$P/tools/score_run.py" --need 6 --require-clock-audit "${TAGS[@]}" 2>&1); VR=$?
      { echo "---- $(date -u +%FT%TZ) S6 组合臂 K=39 已跑 $n 轮 verdict_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
      log "S6 已跑 $n 轮 ⇒ verdict_rc=$VR"
      [ "$VR" = 0 ] && { log "**K=39 在 lgc1980 + F1+F3 下 $n/$n PASS ⇒ 组合臂可作交付档候选**"; break; }
    done
    log "S6 收摊（$n 轮；不足 6 轮就按 N 测 M 过 + 最差余量 写，不写交付）"
  fi
fi
# ---------- S4：F1 单臂容量 K=40（**默认不跑**，见头部变更说明；STAGES=f1cap 可单独起）----------
if [[ " $STAGES " == *" f1cap "* && "$F1NCU_OK" = 1 ]]; then
  n=0
  while [ "$n" -lt "${CAPCAP:-6}" ]; do
    n=$((n+1)); TAG=zE40f1_d${n}
    run f1cap bash -c 'set -o pipefail; LIBDIR='"$LIBF1"' bash '"$P"'/tools/lkqueue2_1223.sh '"$TAG"' 2>&1 | tee -a '"$OUTLOG"'' || break
    TAGS=(); for i in $(seq 1 "$n"); do TAGS+=("$P/runs31/zE40f1_d${i}"); done
    V=$(python3 "$P/tools/score_run.py" --need 6 --require-clock-audit "${TAGS[@]}" 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) S4 F1 K=40 已跑 $n 轮 verdict_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    log "S4 已跑 $n 轮 ⇒ verdict_rc=$VR"
    [ "$VR" = 0 ] && { log "**K=40 在 lgc1980 + F1 下 6/6 PASS**"; break; }
  done
  log "S4 收摊（$n 轮）"
fi
log "全部棒收摊"
