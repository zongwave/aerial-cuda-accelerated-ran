#!/bin/bash
# =============================================================================
# c16k50_1226.sh —— 把候选 16（下行融合核 launch 形状 256×5）打到 **K=50**，口径 = **boost**
#
# 预登记判据（出数前已落盘，本脚本只是执行它，一个字都不改）：
#   opt/notes/cand16_256x5_prereg_1226.md  的 G2 / G3 / G5
#   G2 位级先行：libs/c16 @K=50 golden ⇒ `check_golden_run.py` rc=0，且 gpu_guard 有记录、
#      on_target>0、**other=[]**（档案里带 GPU_GUARD_FAIL 或没有守卫记录 ⇒ 不算过）。
#      不过 ⇒ **候选 16 判死，容量轮不跑，也不许调参救**（位级先于性能，老规矩）。
#   G3 容量：libs/c16 @K=50 boost 连续 6 轮 ⇒ `score_run.py --need 6` 的 rc
#      （内含 ≥15µs 最差余量 / 28·4·4·4 样本 / other=[] / 同指纹 6 轮 ⇒ 一条不复制、不放宽）。
#      不传 --require-clock-audit：boost 轮的实测下沉按口径只 NOTE（传了会把 boost 轮 NA 掉）。
#   体量红线：瞄的是 j4/槽 7 那 +11.1µs（把 F13 在册 5/6 拉成 6/6），**不构成 K=51 空间**；
#      交付档仍是 **K=49 boost + 臂 F13**，升档 = 用户裁定。
#
# 口径与壳：与 K=49 交付证据、E 臂 K=50 那 30 轮、F13 那 8 轮**同一只自研壳 tools/run31.sh**
#   （它自己从不锁频，档案里 `[gpu-config] apply=False` 就是它的自述）；
#   起跑前先把别人留下的频率锁解掉（-rgc），否则数会被判成串口径，整批白烧。
#   跨壳（仓库壳）是 G4，**只有 G3 过了才跑**，走 tools/cap_repoN_1223.sh，不在本脚本里。
#
# 用法（在 .31 上跑）：
#   setsid nohup bash tools/c16k50_1226.sh >>runs31/c16k50_1226.log 2>&1 </dev/null &
#   UPSTREAM="135689 955045"  前序编排 pid（都收摊才起）；DRY=1 只打印将做什么
#   板时预算（预登记写死）：golden ≈70min + 6 轮 ×~40min ≈ 4.7h；中途两发 <15µs ⇒ 收摊不追轮数
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
LIBC16=${LIBC16:-$P/libs/c16}
WANT_SO=${WANT_SO:-48d6f9a5+TBD}          # 部署时填成 <libcuphy.so 8位>+<libcuphy_ldpc.so 8位>；不符 ⇒ 不起
UPSTREAM=${UPSTREAM:-}
STAGES=${STAGES:-"g50 c50"}
ROUNDS=${ROUNDS:-6}
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}   # CMCC 冻结件，**一字不改**，K 由命令行给
GTTAG=${GTTAG:-zG50c16_g1}
CAPPFX=${CAPPFX:-zE50c16}
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c16k50_1226.log
PW=$(cat $HOME/.sudo_pw)
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-14} * 3600 ))
# ⚠ 名单里不许出现本脚本自己的名字 c16k50_1226.sh（pgrep 自匹配，12-23 踩过三次）
PATT_BUSY='lkqueue2_1223\.sh|lkfinal2_1223\.sh|f13chain_1224\.sh|f1gate2_1224\.sh|f13k50_1224\.sh|probe1980_1223\.sh|goldlk_122[3]\.sh|dlarm1980_122[3]\.sh|qchain_diag_122[3]\.sh|f1arm_1223\.sh|f1gate_1223\.sh|e38arm_1223\.sh|prof50lk_1224\.sh|cap_repoN|ab_shell_1226|f13k50xsh_1226|c69k51xsh_1226|k49repro_1225|k51chain_1225|k52probe_1225|k53probe_1225|c69k50cap_1225|enqueue_1224|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu |/nsys '
log() { echo "$(date -u +%FT%TZ) [C16] $*" | tee -a "$OUTLOG"; }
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

unlock() {
  wait_window || return 3
  local now=$(q)
  printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
  sleep 3
  log "已请求还原默认调频（-rgc）；clocks.sm=${now}MHz → $(q)MHz（boost 口径：让 SM 自己跑）"
  return 0
}

round() { # round <golden|cap> <K> <tag>
  local mode=$1 k=$2 tag=$3
  flock "$LOCKF" -c "BENCHDIR=$P/bench_clone GPU_ID=$GPU_ID bash $P/tools/run31.sh $mode $YAML $k $tag $LIBC16" 2>&1 \
    | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}

md5_() { md5sum "$1" 2>/dev/null | awk '{print substr($1,1,8)}'; }
[ -f "$LIBC16/libcuphy.so" ] && [ -f "$LIBC16/libcuphy_ldpc.so" ] || { echo "缺 $LIBC16 的两颗 so ⇒ 不起"; exit 2; }
[ -f "$YAML" ] || { echo "缺冻结 YAML $YAML ⇒ 不起（绝不新建配置）"; exit 2; }
CUR_A=$(md5_ "$LIBC16/libcuphy.so"); CUR_B=$(md5_ "$LIBC16/libcuphy_ldpc.so")
if [ "$CUR_A+$CUR_B" != "$WANT_SO" ] && [ "${FORCE:-0}" != 1 ]; then
  echo "臂 c16 实测 so=$CUR_A+$CUR_B ≠ 预登记的 $WANT_SO ⇒ 不起（同臂多轮必须是同一组二进制）"; exit 2
fi
if [ "${DRY:-0}" = 1 ]; then
  echo "[DRY] 臂=$LIBC16($CUR_A+$CUR_B) K=50 口径=boost golden=$GTTAG cap=$CAPPFX{1..$ROUNDS} yaml=$(basename "$YAML")($(md5_ "$YAML"))"
  echo "[DRY] 判据 = check_golden_run.py rc=0 + score_run.py --need $ROUNDS；预登记 opt/notes/cand16_256x5_prereg_1226.md 不改字"
  exit 0
fi
log "开跑：臂=$(md5sum $LIBC16/libcuphy*.so | awk '{print substr($1,1,8)"="$(basename $2)}' | paste -sd' +')  K=50  口径=boost  判据=check_golden_run rc=0 + score_run --need $ROUNDS"

if [[ " $STAGES " == *" g50 "* ]]; then
  unlock || { log "S-G 放弃：等不到空窗"; exit 3; }
  round golden 50 "$GTTAG" || log "S-G run31.sh rc=$?（非 0 也继续判分：判分器看档案，不看壳的退出码）"
  python3 "$P/tools/check_golden_run.py" "$P/runs31/$GTTAG" 2>&1 | tail -12 | tee -a "$OUTLOG"
  if [ "${PIPESTATUS[0]}" != 0 ]; then
    log "**S-G 位级不过 ⇒ 候选 16 判死（不许调参救），容量轮不跑**"
    exit 1
  fi
  log "S-G 位级 PASS ⇒ 进容量轮"
fi

if [[ " $STAGES " == *" c50 "* ]]; then
  n=0
  while [ "$n" -lt "$ROUNDS" ]; do
    n=$((n+1)); TAG=${CAPPFX}_b${n}
    unlock || { log "S-C 放弃：等不到空窗"; break; }
    log "S-C 第 $n/$ROUNDS 轮 $TAG 起跑"
    round cap 50 "$TAG" | cat >/dev/null
    TAGS=(); for i in $(seq 1 "$n"); do TAGS+=("$P/runs31/${CAPPFX}_b${i}"); done
    V=$(python3 "$P/tools/score_run.py" --need "$ROUNDS" "${TAGS[@]}" 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) S-C K=50 已跑 $n 轮 verdict_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    log "S-C 已跑 $n 轮 ⇒ verdict_rc=$VR"
    [ "$VR" = 0 ] && { log "**K=50 在 boost 口径 + 候选 16 下 $n/$n PASS ⇒ 具备升档候选证据（升档仍是用户裁定；G4 跨壳另跑）**"; break; }
    # 预登记停跑线（G3 里写死的"中途两发 <15µs ⇒ 收摊不追轮数"）：数判分器打的 FAIL 行，
    # 不自己重算余量 —— 判定只走脚本门。FAIL 行形状 = "<tag> FAIL ... ⇒ 最差余量 +/-Xµs <判读>"
    NF=$(printf '%s\n' "$V" | awk '$2=="FAIL"{c++} END{print c+0}')
    log "本轮判分 FAIL 行数=$NF（NA 不计：golden/缺通道/守卫不合格/指纹不全）"
    [ "${NF:-0}" -ge 2 ] && { log "**停跑线触发：已 $NF 发 FAIL（余量不足或超预算）⇒ 收摊，按 N 测 M 过记账，不追轮数**"; break; }
  done
  log "S-C 收摊（$n 轮；不足 $ROUNDS 轮就按 N 测 M 过 + 最差余量 写，不写交付）"
fi
printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
log "收摊：已 -rgc，clocks.sm=$(q)MHz"
