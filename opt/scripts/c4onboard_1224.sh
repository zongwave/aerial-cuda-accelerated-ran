#!/bin/bash
# =============================================================================
# c4onboard_1224.sh —— 候选 4（增量式 PDSCH 扰码）的**板上两关**：②位级 golden、④容量轮
#
# 背景：候选 4 的第①关（离线逐位对拍 cand2_idx_identity 那套口径）已过；第③关（ncu 归因门）
#   由 c4ncu_1224.sh 跑并把判定落成 runs31/ncu_dl_<arm>/GATE_VERDICT。**本棒只读那个文件**，
#   绝不去 grep 人读的日志（判据的第二份副本 = 12-24 复审抓到的老毛病）。
#
# 【预登记判据 —— 出数前写死，跑完不许改字】
#   准入门：runs31/ncu_dl_<arm>/GATE_VERDICT 里 `rc=0` 才准入。
#     没有文件 / rc=5（样本不足=不可判定）/ rc≠0 ⇒ 一律不准入。**无一准入 ⇒ 直接退出，0 板时**。
#   (b) 位级：libs/<arm> @**K=50 boost** golden，判据 = `check_golden_run.py` **rc=0**（不传 --expect-clock，
#       boost 口径）。为什么拿 K=50 打位级：golden 只看数值不看时间，K 越大覆盖的 MCS/带宽组合越全，
#       一次烧板把最强覆盖拿到；且与 F13 那一棒（f13k50_1224.sh）**同壳同口径**，便于并排。
#       不过 ⇒ 该臂判死，(c) 不跑（位级先于性能，老规矩）。
#   (c) 容量：libs/<arm> @**K=40 / lgc1980** 连续 6 轮，判据 = `score_run.py --need 6 --require-clock-audit`
#       **rc=0**（内含 ≥15µs 最差余量 / 28·4·4·4 样本 / 守卫 other=[] / 同指纹 6 轮，一条不复制不放宽）。
#     为什么是 K=40 锁频而不是 K=50 boost：E 臂在 **K=40 lock 实测 FAIL −9.7µs**（zE40lk_p3），
#       这是"差一点就能抬一档"的位置 ⇒ 候选 4 若真把 PDSCH 尾部买回来，**这一档最能分辨有/无收益**；
#       而在 K=50 boost 上 E 臂本来就过，多花 3 小时板时不改任何决策。
#     分支（同样出数前写死）：
#       PASS6 ⇒ 续跑 **K=41 lock 六轮**（同一条判据，抬锁频档位；不过就照实写"上限仍在 40 与 41 之间"）；
#       FAIL  ⇒ 改跑 **K=39 lock 三轮**，**只做余量增益定价、不做档位**——打分**仍用 --need 6**，
#               让它在数学上不可能打印 PASS，只取逐轮最差余量与 E 臂同档（6 测 4 过、最差 +8.4µs）并排。
#   板时预算：位级允许两条臂各试一次（各 ~1.5h），**容量轮默认只给第一条活臂**（3~6h/条），
#     因为两条臂的静态完全相同、只有并行度不同，容量轮不该 ×2（要第二条：CAP_ARMS_MAX=2 显式抬）。
#
# 三条老纪律：位级先于性能；判定只走脚本门（本文件里没有任何数值阈值）；**不碰 libs/E**；
#   同卡串行（flock + 等前序 pid + 待命心跳 waitmark，见 waitmark_1224.sh 头部）。
#   禁止注入 S2_FOLD / S2_THIN_GX1 / CRC_PREP_MIN / S2_NO_FUSE（它们已烤进源码，注入=非交付态）。
#
# 用法：setsid nohup bash opt/scripts/c4onboard_1224.sh >>runs31/c4onboard_1224.log 2>&1 </dev/null &
#       UPSTREAM="<pid>"（前序编排收摊才起）  ARMS="c4n32 c4n96"  STAGES="gate gold cap"
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/waitmark_1224.sh"
WAIT_ID=c4onb
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
ARMS=${ARMS:-"c4n32 c4n96"}
CAP_ARMS_MAX=${CAP_ARMS_MAX:-1}
GOLD_MAX=${GOLD_MAX:-2}
STAGES=${STAGES:-"gate gold cap"}
YAML=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c4onboard_1224.log
PW=$(cat $HOME/.sudo_pw)
ROUNDS=${ROUNDS:-6}
UPSTREAM=${UPSTREAM:-}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-16} * 3600 ))
# ⚠ 名单里不许出现本脚本自己的名字（pgrep 自匹配，12-23 踩过三次）
PATT_BUSY='lkqueue2_1223\.sh|lkfinal2_1223\.sh|f13chain_1224\.sh|f1gate2_1224\.sh|f13k50_1224\.sh|goldlk_122[3]\.sh|probe1980_1223\.sh|dlarm1980_122[3]\.sh|qchain_diag_122[3]\.sh|f1arm_1223\.sh|f1gate_1223\.sh|e38arm_1223\.sh|c4ncu_1224\.sh|lockrun_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [C4B] $*" | tee -a "$OUTLOG"; }
nv() { printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi "$@" >/dev/null 2>&1; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
others_busy() { others_busy_marked "$PATT_BUSY"; }
wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起（宁可不测也不抢卡）"; return 3; }
    waitmark_self; waitmark_touch "$PATT_BUSY"
    for pid in $UPSTREAM; do kill -0 "$pid" 2>/dev/null && { sleep 60; continue 2; }; done
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
    [ "$ok" = 1 ] && return 0
    log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
  done
}
unlock() {   # boost 口径的前提：把别人留下的锁解掉（golden 用）
  wait_window || return 3
  local now=$(q)
  nv -i "$GPU_ID" -rgc; sleep 3
  log "已还原默认调频（-rgc）；clocks.sm=${now}MHz → $(q)MHz（golden 走 boost 口径）"
  return 0
}
# 与 f13k50_1224.sh / f13chain_1224.sh **完全相同**的两条调用口径，照抄不发明
golden_round() { # golden_round <tag>
  flock "$LOCKF" -c "BENCHDIR=$P/bench_clone GPU_ID=$GPU_ID bash $P/tools/run31.sh golden $YAML 50 $1 $LIB" 2>&1 \
    | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}
lock_round() {   # lock_round <tag> —— 走 lkqueue2 ⇒ 内部 lockrun_1223.sh 负责 -lgc 1980
  LIBDIR="$LIB" GPU_ID=$GPU_ID bash "$P/tools/lkqueue2_1223.sh" "$1" 2>&1 | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}
# 六轮容量：跑到凑够 ROUNDS 轮或中断；打分只在**本函数里**做一次，rc 由调用方按预登记分支处理
cap_block() {    # cap_block <K> <tag前缀> [跑几轮，默认 $ROUNDS] → 返回打分 rc
  # ⚠ 打分**永远**用 --need $ROUNDS（预登记的那一条），第三参数只改"跑几轮"，
  #    所以定价轮（跑 3 轮）在数学上不可能打出 PASS —— 这正是"只定价不抬档"的实现方式。
  local K=$1 TAGP=$2 N=${3:-$ROUNDS} n=0 VR=9 TAGS=() V=""
  while [ "$n" -lt "$N" ]; do
    n=$((n+1)); local TAG=${TAGP}${n}
    wait_window || { log "$TAG 起跑前等不到空窗 ⇒ 中断（已跑 $n-1 轮）"; n=$((n-1)); break; }
    log "容量轮 $TAG（K=$K lock）起跑"
    lock_round "$TAG" | cat >/dev/null
    TAGS=(); for i in $(seq 1 "$n"); do TAGS+=("$P/runs31/${TAGP}${i}"); done
    V=$(python3 "$P/tools/score_run.py" --need "$ROUNDS" --require-clock-audit "${TAGS[@]}" 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) K=$K 已跑 $n 轮 verdict_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    log "K=$K 已跑 $n 轮 ⇒ verdict_rc=$VR"
    [ "$VR" = 0 ] && break
  done
  { echo "ts=$(date -u +%FT%TZ)"; echo "K=$K rounds=$n score_rc=$VR score_need=$ROUNDS"
    printf '%s\n' "$V" | tail -30
  } >> "$VD" 2>&1
  return "$VR"
}

# ---- 0) 交付态卫生检查：注入了负对照开关就别上板（会烧出一份没人能复用的档案）----
for v in S2_FOLD S2_THIN_GX1 CRC_PREP_MIN S2_NO_FUSE; do
  if [ -n "${!v:-}" ]; then
    echo "环境变量 $v=${!v} 被注入 ⇒ 不起（这不是交付态；负对照请另开棒并在记录里写明）"; exit 2
  fi
done
[ -f "$YAML" ] || { echo "缺 $YAML ⇒ 不起"; exit 2; }

# ---- 1) 准入门：只认 GATE_VERDICT rc=0 ----
ADMIT=""
if [[ " $STAGES " == *" gate "* ]]; then
  for A in $ARMS; do
    GV=$P/runs31/ncu_dl_${A}/GATE_VERDICT
    LIBX=$P/libs/$(printf 'C4%s' "${A#c4}")
    if [ ! -f "$GV" ]; then log "$A：没有 $GV ⇒ 不归因门通过名单（还没跑 / 跑飞了）"; continue; fi
    RC=$(sed -n 's/^rc=\([0-9]\{1,\}\)$/\1/p' "$GV" | head -1)
    if [ "$RC" != 0 ]; then
      EXTRA=""; [ "$RC" = 5 ] && EXTRA="（样本不足 = **不可判定**，不是过）"
      log "$A：GATE_VERDICT rc=${RC:-缺失} ⇒ 不准入$EXTRA"; continue
    fi
    if [ ! -f "$LIBX/libcuphy_ldpc.so" ]; then log "$A：rc=0 但缺 $LIBX ⇒ 不准入（档案与库必须配对）"; continue; fi
    log "$A：准入 ⇒ $(grep -E '^(ts|lib_ldpc_md5|verdict)=' "$GV" | paste -sd' ')"
    ADMIT="$ADMIT $A"
  done
fi
ADMIT=${ADMIT# }
if [ -z "$ADMIT" ]; then
  log "没有任何臂过归因门 ⇒ **不上一板**（省下 1.5h 位级 + 3~6h 容量）；先看 runs31/ncu_dl_*/GATE_VERDICT"
  exit 0
fi
log "准入名单：$ADMIT  位级最多试 $GOLD_MAX 臂，容量轮最多给 $CAP_ARMS_MAX 臂"

NGOLD=0; NCAP=0
for A in $ADMIT; do
  LIB=$P/libs/$(printf 'C4%s' "${A#c4}")
  VD=$P/runs31/c4onboard_${A}/VERDICT
  mkdir -p "$P/runs31/c4onboard_${A}"
  { echo "ts=$(date -u +%FT%TZ)"; echo "arm=$A"; echo "lib=$LIB"
    echo "libs_md5=$(md5sum $LIB/libcuphy*.so | awk '{print substr($1,1,8)}' | paste -sd+)"
    echo "admit=$(cat $P/runs31/ncu_dl_${A}/GATE_VERDICT | tr '\n' ' ')"
  } > "$VD" 2>&1
  [ "$LIB" = "$P/libs/E" ] && { log "拒绝：目标库指向 libs/E"; exit 2; }

  # ---- (b) 位级 golden K=50 boost ----
  GOLD_RC=NA
  if [[ " $STAGES " == *" gold "* ]]; then
    if [ "$NGOLD" -ge "$GOLD_MAX" ]; then
      log "$A：位级试跑名额（$GOLD_MAX）用完 ⇒ 跳过（板时预算见头部）"
    else
      NGOLD=$((NGOLD+1))
      unlock || { log "$A：位级等不到空窗 ⇒ 本臂收摊"; continue; }
      golden_round "zG50${A}_g1" || log "$A：run31.sh golden rc=$?（非 0 也继续判分：判分器看档案）"
      python3 "$P/tools/check_golden_run.py" "$P/runs31/zG50${A}_g1" 2>&1 | tail -14 | tee -a "$OUTLOG"
      GOLD_RC=${PIPESTATUS[0]}
      echo "gold_K50_boost_rc=$GOLD_RC tag=zG50${A}_g1" >> "$VD"
      if [ "$GOLD_RC" != 0 ]; then
        log "**$A：K=50 位级不过（rc=$GOLD_RC）⇒ 判死，容量轮不跑**（位级先于性能）"
        echo "cap=DEAD_at_gold" >> "$VD"; continue
      fi
      log "$A：位级 PASS ⇒ 进容量关"
    fi
  fi

  # ---- (c) 容量 K=40 lock 六轮 ----
  if [[ " $STAGES " == *" cap "* ]]; then
    if [ "$GOLD_RC" != 0 ]; then log "$A：本轮没拿到位级 PASS（STAGES=$STAGES 或名额未中）⇒ 不跑容量"; continue; fi
    if [ "$NCAP" -ge "$CAP_ARMS_MAX" ]; then
      log "$A：容量轮名额（$CAP_ARMS_MAX）已用完 ⇒ 只到位级为止（要两条臂都跑：CAP_ARMS_MAX=2 重起）"
      echo "cap=SKIPPED_budget" >> "$VD"; continue
    fi
    NCAP=$((NCAP+1))
    log "$A：容量关起跑。参照：E 臂 K=40 lock **FAIL −9.7µs**（zE40lk_p3）；E 臂 K=39 lock 6 测 4 过、最差 +8.4µs"
    cap_block 40 "zE40${A}_d"
    C40=$?
    echo "cap40_lock_rc=$C40" >> "$VD"
    if [ "$C40" = 0 ]; then
      log "**$A：K=40 lock 6/6 PASS ⇒ 按预登记续跑 K=41 lock 六轮（抬档位）**"
      cap_block 41 "zE41${A}_d"; echo "cap41_lock_rc=$?" >> "$VD"
    else
      log "$A：K=40 lock 未过 ⇒ 按预登记改跑 **K=39 三轮只定价不抬档**（打分仍 --need $ROUNDS，数学上不可能 PASS）"
      cap_block 39 "zE39${A}_p" 3; echo "price39_rc=$?" >> "$VD"
    fi
  fi
done

nv -i "$GPU_ID" -rgc >/dev/null 2>&1
log "收摊：已 -rgc，clocks.sm=$(q)MHz；逐臂判定见 runs31/c4onboard_<arm>/VERDICT"
