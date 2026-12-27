#!/bin/bash
# =============================================================================
# c69k50n30_1227.sh —— **C69 臂 @K=50** 自研壳**再加 12 轮到 30**（口径 = boost，单张 L20 / .31 GPU#4）
#
# 预登记 = opt/notes/c69k50n30_prereg_1227.md（出数**之前**落盘；本脚本只是执行它，一个字不改）：
#   要回答的问题：把 C69@K=50 的**越线率**从一个抓不住东西的界收到能放进交付讨论的界。
#   §1 精度账（现算，同一把尺 clopper_pearson）：在册 18 轮 0 越线 ⇒ CP 95% 上界 18.5%
#        ⇒ P(同指纹 6 连过) 下界只有 29%（松到不能承重）；池到 **30 轮** ⇒ 上界 **11.6%** ⇒ 下界 **47.8%**；
#        顺带尖刺功效 73.7% → 89.2%。**买不到什么也写死了**：要下界 ≥90% 需 ~170 轮，本批不承诺。
#   §3 轮数：**跑满 12 轮不中途收摊**；例外 = 档案不合格（守卫 NA / 指纹 NA / harness rc≠0）。
#   §2 判定权只在 `score_run.py`（≥15µs / 28·4·4·4 / other=[] / 同指纹），本脚本不自算余量。
#   §2 新轮必须落进在册 18 轮**同一组指纹**，否则本批作废重来（作废判据也写在出数前）。
#   §4 判读表出数前定死：0 / 1 / ≥2 越线三档 + 尖刺 + 帧2槽7(j5) 二值观测 + 安静度嫌疑，互不覆盖。
#   §5 每轮旁挂 1s 探针：写 runs31/<tag>_probe1s/，**不写进 rundir**；`taskset -c 0,1`；只记录不判分。
#   §6.1 本批**不是** F13「6/6」口径的第三批；§6.2 **不改变交付口径**（交付仍 K=49 boost + F13）。
#
# 与在册 C69 轮（zK50c69_r1..r6 + zE50c69p_b1..b12）"同一把尺"的四道身份门（任一不符 ⇒ 不起）：
#   臂 so = 89e1ff7c+7206838a ｜ YAML = 109695bd（同一份冻结件，K 由 CLI 给）｜
#   harness tools/run31.sh = 35c1b051（**不许改**）｜ bench = 82f41c66
#   ⚠ 臂目录是 **libs_arm/C69onf13**；同 md5 的 ldpc 还有一份在 `libs_arm/_probe_broken_1226/`（诱饵，**别用**）。
#
# 用法（在 .31 上跑）：
#   setsid nohup bash tools/c69k50n30_1227.sh >>runs31/c69k50n30_1227.log 2>&1 </dev/null &
#   DRY=1 只打印将做什么；SMOKE=1 只验探针旁挂；UPSTREAM="pid..." 前序收摊才起；PROBE=0 关探针
#   板时预算：12 轮 × ~37.3min ≈ 7.5h（golden 不重跑：位级在册 zG50c69_g1 + 同窗 zG50c69w_g1）
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
LIBARM=${LIBARM:-$P/libs_arm/C69onf13}
WANT_SO=${WANT_SO:-89e1ff7c+7206838a}
WANT_CFG=${WANT_CFG:-109695bd}
WANT_HARNESS=${WANT_HARNESS:-35c1b051}
WANT_BENCH=${WANT_BENCH:-82f41c66}
UPSTREAM=${UPSTREAM:-}
ROUNDS=${ROUNDS:-12}
PROBE=${PROBE:-1}
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}   # CMCC 冻结件，**一字不改**，K 由命令行给
CAPPFX=${CAPPFX:-zE50c69n}
PROBE_ROOT=${PROBE_ROOT:-$P/runs31}   # SMOKE=1 时指到 /tmp，别在 runs31 里留影子目录
HARNESS=$P/tools/run31.sh
BENCH=$P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c69k50n30_1227.log
PW=$(cat $HOME/.sudo_pw)
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-18} * 3600 ))
# ⚠ 名单里不许出现本脚本自己的名字 c69k50n30_1227.sh（pgrep 自匹配，已踩过三次）；
#   但**必须**列出别的编排脚本，否则会和还在跑的 F13 批次抢卡。
PATT_BUSY='lkqueue2_1223\.sh|f13chain_1224\.sh|f13k50_1224\.sh|f13k50quiet_1226\.sh|c69k50pow_1227\.sh|k50swg_1227\.sh|cap_repoN|ab_shell_1226|f13k50xsh_1226|c69k51xsh_1226|c16k50_1226|c16xsh_1226|k49repro_1225|k51chain_1225|k52probe_1225|c69k50cap_1225|nsys_f13_d6_1226|enqueue_1224|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu |/nsys '
log() { echo "$(date -u +%FT%TZ) [C69N] $*" | tee -a "$OUTLOG"; }
q()    { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
md5_() { md5sum "$1" 2>/dev/null | awk '{print substr($1,1,8)}'; }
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
  log "已请求还原默认调频（-rgc）；clocks.sm=${now}MHz → $(q)MHz（boost 口径）"
  return 0
}

probe_start() { # probe_start <tag>
  # ⚠ bash 5.1：local 的整串赋值词**先展开后赋值** ⇒ `local tag=$1 od=${tag}_…` 在 set -u 下必炸 ⇒ 分两行写
  local tag=$1
  local od="$PROBE_ROOT/${tag}_probe1s"
  [ "$PROBE" = 1 ] || return 0
  [ -f "$P/tools/inwindow_probe_1226.py" ] || { log "缺 tools/inwindow_probe_1226.py ⇒ 本轮不挂探针（不影响判分）"; return 1; }
  mkdir -p "$od"
  setsid nohup taskset -c 0,1 python3 "$P/tools/inwindow_probe_1226.py" \
    --gpu "$GPU_ID" --out "$od" --dur 3600 --interval 1 </dev/null >"$od/probe.stderr" 2>&1 &
  sleep 2
  if pgrep -f "inwindow_probe_1226\.py --gpu $GPU_ID --out $od" >/dev/null; then
    log "探针已起（taskset 0,1；out=${tag}_probe1s）"
  else
    log "⚠ 探针没起来（查 ${tag}_probe1s/probe.stderr）"
  fi
}
probe_stop() { # probe_stop <tag>
  local tag=$1
  local od="$PROBE_ROOT/${tag}_probe1s"
  local n fr
  [ "$PROBE" = 1 ] || return 0
  pkill -f "inwindow_probe_1226\.py --gpu $GPU_ID --out $od" 2>/dev/null
  sleep 1
  n=$(grep -vc '^#' "$od/window_probe1s.txt" 2>/dev/null); n=${n:-0}
  fr=$(awk '/foreign=[1-9]/' "$od/window_probe1s.txt" 2>/dev/null | wc -l)
  log "探针收摊：$n 拍，foreign>0 的拍数=$fr（**只记录不判分**，不据此作废任何轮）"
}

round() { # round <mode> <K> <tag>
  flock "$LOCKF" -c "BENCHDIR=$P/bench_clone GPU_ID=$GPU_ID bash $HARNESS $1 $YAML $2 $3 $LIBARM" 2>&1 \
    | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}

# ── 身份门（出数之前先把"是不是同一把尺"钉死）────────────────────────────────
[ -f "$LIBARM/libcuphy.so" ] && [ -f "$LIBARM/libcuphy_ldpc.so" ] || { echo "缺 $LIBARM 的两颗 so ⇒ 不起"; exit 2; }
[ -f "$YAML" ]    || { echo "缺冻结 YAML $YAML ⇒ 不起（绝不新建配置）"; exit 2; }
[ -f "$HARNESS" ] || { echo "缺壳 $HARNESS ⇒ 不起"; exit 2; }
CUR_SO="$(md5_ "$LIBARM/libcuphy.so")+$(md5_ "$LIBARM/libcuphy_ldpc.so")"
CUR_CFG=$(md5_ "$YAML"); CUR_H=$(md5_ "$HARNESS"); CUR_B=$(md5_ "$BENCH")
bad=0
[ "$CUR_SO"  = "$WANT_SO" ]     || { echo "臂 so 实测 $CUR_SO ≠ 在册 C69 $WANT_SO（注意别拿到 _probe_broken_1226 那份诱饵）"; bad=1; }
[ "$CUR_CFG" = "$WANT_CFG" ]    || { echo "YAML 实测 $CUR_CFG ≠ 在册 $WANT_CFG"; bad=1; }
[ "$CUR_H"   = "$WANT_HARNESS" ] || { echo "harness 实测 $CUR_H ≠ 在册 $WANT_HARNESS ⇒ 壳被改过 = 第二把尺"; bad=1; }
[ "$CUR_B"   = "$WANT_BENCH" ]  || { echo "bench 实测 $CUR_B ≠ 在册 $WANT_BENCH"; bad=1; }
if [ "$bad" = 1 ] && [ "${FORCE:-0}" != 1 ]; then
  echo "身份门不过 ⇒ 不起。真要跑另一把尺 = 换判据 ⇒ 另写预登记（FORCE=1 只是留给调试，别拿它出结论）"; exit 2
fi
if [ "${DRY:-0}" = 1 ]; then
  echo "[DRY] 臂 $LIBARM($CUR_SO) K=50 口径=boost cfg=$(basename "$YAML")($CUR_CFG) 壳=$CUR_H bench=$CUR_B"
  echo "[DRY] 轮次 ${CAPPFX}_b1..${CAPPFX}_b${ROUNDS}（在册 18 轮 zK50c69_r1..r6 + zE50c69p_b1..b12 不动；golden 不重跑）"
  if [ "$PROBE" = 1 ]; then echo "[DRY] 每轮旁挂 1s 探针 → runs31/<tag>_probe1s/window_probe1s.txt（taskset 0,1，不进 rundir）"; else echo "[DRY] 探针关闭"; fi
  echo "[DRY] 判定 = python3 tools/score_run.py --need 6 <已跑各轮目录>（收尾另读 --need 12）"
  echo "[DRY] 预登记 §3：跑满 $ROUNDS 轮不中途中断；§4 判读表出数前定死（0/1/≥2 三档 + 位置二值观测）"
  exit 0
fi
if [ "${SMOKE:-0}" = 1 ]; then
  OUTLOG=${OUTLOG_SMOKE:-/tmp/c69k50n30_smoke_1227.log}
  PROBE_ROOT=${PROBE_ROOT_SMOKE:-/tmp}
  log "SMOKE：只验探针旁挂/收摊这一小段（不跑 bench、不动 GPU 频率）"
  probe_start smokec69; sleep 6; probe_stop smokec69
  if [ -s "$PROBE_ROOT/smokec69_probe1s/window_probe1s.txt" ]; then
    log "SMOKE PASS：探针档案有内容（$(grep -vc '^#' "$PROBE_ROOT/smokec69_probe1s/window_probe1s.txt") 拍）⇒ 可以起正式 12 轮"
    exit 0
  fi
  log "SMOKE FAIL：探针档案缺失 ⇒ 别起正式轮，先查 $PROBE_ROOT/smokec69_probe1s/probe.stderr"
  exit 1
fi

log "开跑：臂 C69=$CUR_SO（$LIBARM）K=50 口径=boost 探针=$PROBE 判据=score_run（预登记 c69k50n30_prereg_1227.md）"

n=0
while [ "$n" -lt "$ROUNDS" ]; do
  n=$((n+1)); TAG=${CAPPFX}_b${n}
  unlock || { log "放弃：等不到空窗（已完成 $((n-1)) 轮）"; n=$((n-1)); break; }
  log "第 $n/$ROUNDS 轮 $TAG 起跑（load5=$(awk '{print $2}' /proc/loadavg)）"
  probe_start "$TAG"
  round cap 50 "$TAG" | cat >/dev/null
  RC=${PIPESTATUS[0]}
  probe_stop "$TAG"
  [ "$RC" != 0 ] && log "⚠ run31.sh rc=$RC（判分器看档案不看壳退出码 ⇒ 继续判分）"
  TAGS=(); for i in $(seq 1 "$n"); do TAGS+=("$P/runs31/${CAPPFX}_b${i}"); done
  V=$(python3 "$P/tools/score_run.py" --need 6 "${TAGS[@]}" 2>&1); VR=$?
  { echo "---- $(date -u +%FT%TZ) K=50/C69 已跑 $n 轮 verdict(--need 6)=rc$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
  NP=$(printf '%s\n' "$V" | awk '$2=="PASS"{c++} END{print c+0}')
  NF=$(printf '%s\n' "$V" | awk '$2=="FAIL"{c++} END{print c+0}')
  log "已跑 $n 轮 ⇒ verdict_rc=$VR PASS行=$NP FAIL行=$NF"
  if [ "${NF:-0}" -ge 1 ]; then
    log "已 $NF 轮 FAIL ⇒ 按 §4 这落在『换臂买不到免疫』或『被否证』那一档；但 §3 要求跑满 ⇒ **继续把分布跑完**（不追轮数也不省轮数）"
  fi
done
log "收摊（$n/$ROUNDS 轮）。**判读按预登记 §4 的三档判读表下结论，脚本不代替人下结论**"
printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
log "已 -rgc，clocks.sm=$(q)MHz"
