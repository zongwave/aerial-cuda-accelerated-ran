#!/bin/bash
# f1arm_1223.sh —— 候选 1（F1 臂 = E + gold32 nibble 表）上板的**一条串行队列**：golden → ncu 复采 → 容量凑 6 轮。
#
# 为什么又写一支而不复用 dlarm1980：那支把 lib 目录写死成 libs/E（交付臂），
# 而候选 1 的产物在 libs/F1；两边判分口径必须逐字相同 ⇒ 只改 lib 目录这一个自由度，
# 起轮仍走 lkqueue2/lockrun（锁频 + bench 身份守卫 + flock + 亲和性取证），
# 判定仍走 score_run.py / check_golden_run.py（本脚本**不复制任何门**）。
#
# 四条纪律：
#  1) **只排队列，不并行**：等 UPSTREAM_PID（qchain）退场 + 场上无编排/bench/ncu + 锁连击 3 次。
#     等待者不常驻成环（12-23 19:3x 三棒互等烧掉 2.5h 的教训）。
#  2) **位级先于性能**：golden 不过 ⇒ 直接退出，**不烧容量轮**（错二进制的容量数一个都不留）。
#  3) **凑够才叫交付**：容量按 `score_run --need 6 --require-clock-audit` 的 rc 决定停不停；
#     最多 CAPCAP 轮；凑不齐就照实写"N 测 M 过 + 最差值"，不粉饰。
#  4) **不覆盖 E**：F1 只往 runs31/zE${K}f1_* 写档案；libs/E 一个字节都不动。
set -uo pipefail
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
K=${F1K:-39}
LIBF1=${LIBF1:-$P/libs/F1}
UPSTREAM=${UPSTREAM_PID:?必须传上游（qchain_diag_1223.sh）的真实 pid}
STAGES=${STAGES:-golden ncu cap}          # 可单独点：STAGES=golden
NEED=${NEED:-6}
CAPCAP=${CAPCAP:-8}                       # 容量轮上限（含补测）
PW=$(cat $HOME/.sudo_pw)
YAML=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/f1arm_1223.log
EXPECT_CLOCK=${EXPECT_CLOCK:-lgc1980}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-14} * 3600 ))
# ⚠ 名单里**不许**出现 f1arm 自己的名字（pgrep 会自匹配，12-23 踩过三次）
PATT='lkfinal2_1223\.sh|lkqueue2_1223\.sh|probe1980_1223\.sh|ncu_ul_1223\.sh|lockrun_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
PATT_BUSY="$PATT|goldlk_122[3]\.sh|ncu_both_122[3]\.sh|dlarm1980_122[3]\.sh|qchain_diag_122[3]\.sh"
log() { echo "$(date -u +%FT%TZ) [F1ARM] $*" | tee -a "$OUTLOG"; }
others_busy() { pgrep -af "$PATT_BUSY" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -q .; }
wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起这一棒（宁可不测也不抢卡）"; return 3; }
    [ "$UPSTREAM" != none ] && kill -0 "$UPSTREAM" 2>/dev/null && { sleep 30; continue; }
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
    [ "$ok" = 1 ] && return 0
    log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
  done
}
[ -f "$LIBF1/libcuphy_ldpc.so" ] || { log "F1 产物不在 $LIBF1 ⇒ 不起跑"; exit 2; }
log "F1 身份：$(md5sum $LIBF1/*.so | awk '{print substr($1,1,8)"="$(basename $2)}' | paste -sd' ')"

if [[ " $STAGES " == *" golden "* ]]; then
  wait_window || exit $?
  TAG=zG${K}tab_g2
  log "起 F1 golden（位级门槛，tag=$TAG，约 70~100min；lib=$LIBF1）"
  KEEP_LOCK=0 GPU_ID=$GPU_ID bash "$P/tools/lockrun_1223.sh" golden "$YAML" "$K" "$TAG" "$LIBF1" <<<"$PW"
  RC=$?
  V=$(python3 "$P/tools/check_golden_run.py" "$P/runs31/$TAG" --expect-clock "$EXPECT_CLOCK" 2>&1); VR=$?
  { echo "---- $(date -u +%FT%TZ) tag=$TAG K=$K run_rc=$RC verdict_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
  log "golden run_rc=$RC verdict_rc=$VR"
  if [ "$VR" != 0 ]; then
    log "**位级不过 ⇒ 候选 1 判死，不烧容量轮**（下面两棒全部跳过）"; exit 7
  fi
fi

if [[ " $STAGES " == *" ncu "* ]]; then
  wait_window || exit $?
  log "F1 ncu 复采同一枚核（KNAME=fused_dl_rm_and_modulation LC=1）⇒ runs31/ncu_dl_f1"
  # 与 E 基线（runs31/ncu_dl_1223/fused_dl_rm_and_modulation，inst_executed=64330656）**同一枚采集脚本**
  # ⇒ SKIP/LC/矩阵全同，才允许比 inst_executed。E 那档 SKIP=0（warmup 段），这里也保持 0。
  LIBDIR=$LIBF1 KNAME='fused_dl_rm_and_modulation' LC=1 OUT_DIR=$P/runs31/ncu_dl_f1 GPU_ID=$GPU_ID \
    bash "$P/tools/ncu_ul_1223.sh" 2>&1 | tee -a "$OUTLOG"
  log "ncu 收摊 ⇒ 比 inst_executed（预登记门槛 ≤5.6e7）与 **lsu 管道占比**（E=54.4%，候选 1 加了 8 次 shared 读，这条最可能被反噬）"
fi

if [[ " $STAGES " == *" cap "* ]]; then
  done_n=0
  while [ "$done_n" -lt "$CAPCAP" ]; do
    done_n=$((done_n+1)); TAG=zE${K}f1_d${done_n}
    wait_window || exit $?
    log "起 F1 容量第 $done_n 轮（tag=$TAG）"
    LIBDIR=$LIBF1 bash "$P/tools/lkqueue2_1223.sh" "$TAG" 2>&1 | tee -a "$OUTLOG"
    TAGS=(); for i in $(seq 1 "$done_n"); do TAGS+=("$P/runs31/zE${K}f1_d${i}"); done
    V=$(python3 "$P/tools/score_run.py" --need "$NEED" --require-clock-audit "${TAGS[@]}" 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) F1 cap 已跑 $done_n 轮 verdict_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    log "已跑 $done_n 轮 ⇒ verdict_rc=$VR（凑够 $NEED 轮同指纹 PASS 即停）"
    [ "$VR" = 0 ] && { log "**K=$K 在 lgc1980 + F1 下 $NEED/$NEED PASS ⇒ 可对外称交付**"; exit 0; }
  done
  log "$CAPCAP 轮仍未凑够 $NEED ⇒ 按『N 测 M 过 + 最差余量』口径写，不写交付"
  exit 8
fi
