#!/bin/bash
# =============================================================================
# f13k50_1224.sh —— 把组合臂 F1+F3 打到 **K=50**，口径 = **boost**（与 K=49 交付档同口径）
#
# 为什么是这一档、这个口径（出数前写死，不许事后挪）：
#   * 目标就是 K=50（交付档 K=49 之上的那一档）。
#   * 口径必须是 **boost**：K=49 的交付证据、以及 K=50 那 30 轮 E 臂证据，全部是 boost
#     （`[gpu-config] apply=False`，SM 自跑到 2475~2520）。拿 F13 的**锁频**数去跟 E 的**boost** 数
#     比容量 = 拿 ×1.27 的汇率差冒充 kernel 收益，那是 §5.5.16/§(176) 反复判过的错账。
#   * 锁频档（lgc1980）的 K=50 是**另一件事**：E 臂实测 PUSCH1 med 1523 / max 1531（余量 −281µs），
#     F1+F3 买回的 ~25µs 只占缺口的 9% ⇒ 锁频档要 K=50 得先把上行链砍 20%+，不在本棒射程内。
#   * E 臂同口径参照（表 70/§6）：K=50 boost 最差余量只有个位数，两轮 <15µs ⇒ 一直没敢交。
#     F13 若真能整体买回 ~25µs，K=50 的最差余量应当抬到 +25~30µs ⇒ **够不够 15µs 门，这一棒直接见分晓**。
#
# 两棒与**预登记判据**（跑之前写死，跑之后不许改字）：
#   G  位级先行：libs/F13 @K=50 golden，判据 = `check_golden_run.py` **rc=0**。
#      不过 ⇒ 直接判死，C 不跑（位级先于性能，老规矩）。
#   C  容量：libs/F13 @K=50 boost 连续 6 轮，判据 = `score_run.py --need 6` 的 rc
#      （内含 ≥15µs 最差余量 / 28·4·4·4 样本 / 守卫 other=[] / 同指纹 6 轮，**一条不复制、不放宽**）。
#      不传 `--require-clock-audit`：boost 轮的实测下沉按 §4 只 NOTE（传了会把 boost 轮 NA 掉）。
#
# 三条老纪律：位级先于性能；判定只走脚本门（这里只有两支判分器）；**不碰 libs/E**；
#   同卡串行（flock + 等前序 pid 收摊），宁等不测脏数。
#
# 用法：setsid nohup bash opt/scripts/f13k50_1224.sh >>runs31/f13k50_1224.log 2>&1 </dev/null &
#       UPSTREAM="135689 955045"  前序编排 pid（都收摊才起）
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
LIBF13=${LIBF13:-$P/libs/F13}
UPSTREAM=${UPSTREAM:-}
STAGES=${STAGES:-"g50 c50"}
YAML=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/f13k50_1224.log
PW=$(cat $HOME/.sudo_pw)
ROUNDS=${ROUNDS:-6}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-14} * 3600 ))
# ⚠ 名单里不许出现本脚本自己的名字（pgrep 自匹配，12-23 踩过三次）
PATT_BUSY='lkqueue2_1223\.sh|lkfinal2_1223\.sh|f13chain_1224\.sh|f1gate2_1224\.sh|probe1980_1223\.sh|goldlk_122[3]\.sh|dlarm1980_122[3]\.sh|qchain_diag_122[3]\.sh|f1arm_1223\.sh|f1gate_1223\.sh|e38arm_1223\.sh|prof50lk_1224\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [K50] $*" | tee -a "$OUTLOG"; }
nv() { printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi "$@" >/dev/null 2>&1; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
others_busy() { pgrep -af "$PATT_BUSY" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -q .; }

wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起（宁可不测也不抢卡）"; return 3; }
    for pid in $UPSTREAM; do kill -0 "$pid" 2>/dev/null && { sleep 60; continue 2; }; done
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
    [ "$ok" = 1 ] && return 0
    log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
  done
}

# boost 口径的前提：把别人留下的锁**解掉**。留在 1980 上跑出来的数会被硬门 D 判成串口径，整批白烧。
unlock() {
  wait_window || return 3
  local now=$(q)
  printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
  sleep 3
  log "已请求还原默认调频（-rgc）；clocks.sm=${now}MHz → $(q)MHz（boost 口径：让 SM 自己跑）"
  return 0
}

# 容量/位级轮**直接用 run31.sh**，不走 lockrun_1223.sh：
#   lockrun 的存在意义就是在外面 `-lgc` 锁频 ⇒ 用它 = 自动变成 lgc1980 口径，与本棒的口径自相矛盾。
#   run31.sh 自己从不锁（档案里那行 `[gpu-config] apply=False … --freq NOT applied` 就是它的自述），
#   与 K=49 交付证据、E 臂 K=50 那 30 轮**同一只壳、同一口径**。
#   密码不进 argv（sudo 只在本脚本 unlock 里用一次）。
round() { # round <golden|cap> <K> <tag>
  local mode=$1 k=$2 tag=$3
  flock "$LOCKF" -c "BENCHDIR=$P/bench_clone GPU_ID=$GPU_ID bash $P/tools/run31.sh $mode $YAML $k $tag $LIBF13" 2>&1 \
    | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}

[ -f "$LIBF13/libcuphy.so" ] || { echo "缺 $LIBF13 ⇒ 不起（组合臂的库没就位）"; exit 2; }
log "开跑：臂=$(md5sum $LIBF13/libcuphy*.so | awk '{print substr($1,1,8)"="$(basename $2)}' | paste -sd' +')  K=50  口径=boost  判据=check_golden_run rc=0 + score_run --need $ROUNDS"

if [[ " $STAGES " == *" g50 "* ]]; then
  unlock || { log "S-G 放弃：等不到空窗"; exit 3; }
  round golden 50 zG50f13_g1 || log "S-G run31.sh rc=$?（非 0 也继续判分：判分器看档案，不看壳的退出码）"
  python3 "$P/tools/check_golden_run.py" "$P/runs31/zG50f13_g1" 2>&1 | tail -12 | tee -a "$OUTLOG"
  if [ "${PIPESTATUS[0]}" != 0 ]; then
    log "**S-G 位级不过 ⇒ F13 在 K=50 判死，容量轮不跑**（位级先于性能）"
    exit 1
  fi
  log "S-G 位级 PASS ⇒ 进容量轮"
fi

if [[ " $STAGES " == *" c50 "* ]]; then
  n=0
  while [ "$n" -lt "$ROUNDS" ]; do
    n=$((n+1)); TAG=zE50f13_b${n}
    unlock || { log "S-C 放弃：等不到空窗"; break; }
    log "S-C 第 $n/$ROUNDS 轮 $TAG 起跑"
    round cap 50 "$TAG" | cat >/dev/null   # 输出已由 tee 进看板，这里只取 rc
    TAGS=(); for i in $(seq 1 "$n"); do TAGS+=("$P/runs31/zE50f13_b${i}"); done
    V=$(python3 "$P/tools/score_run.py" --need "$ROUNDS" "${TAGS[@]}" 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) S-C K=50 已跑 $n 轮 verdict_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    log "S-C 已跑 $n 轮 ⇒ verdict_rc=$VR"
    [ "$VR" = 0 ] && { log "**K=50 在 boost 口径 + F1+F3 下 $n/$n PASS ⇒ 具备升交付档的证据（仍需与 E 臂 30 轮并排 + 报告更新）**"; break; }
  done
  log "S-C 收摊（$n 轮；不足 $ROUNDS 轮就按 N 测 M 过 + 最差余量 写，不写交付）"
fi
# 收尾：别把锁留在卡上（下一个编排会以为自己是 boost 口径）
printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
log "收摊：已 -rgc，clocks.sm=$(q)MHz"
