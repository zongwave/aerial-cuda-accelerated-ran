#!/bin/bash
# =============================================================================
# xshell_pair_1228.sh —— **同窗配对跨壳**：own 壳(`run31.sh`) 与仓库壳(`run_cmcc_bench.sh`) 一对一交错四发
#
# 判据正本 = opt/notes/xshell_pair_prereg_1228.md（§1 口径 / §2 Q1~Q7 / §3 起跑前置）。
# 本脚本只做一件事：把那四发的**顺序、门、指纹、亲和性取证**按预登记钉住；判定权在
# tools/score_run.py（每轮）与 opt/scripts/xshell_pair_judread_1228.py（配对差），这里一个字都不判。
#
# ⚠ **缺省不起跑**：要起必须显式 START_ACK=C（预登记 §3 第 4 条 = 用户点头）。
#
# 用法（在 .31 上）：
#   ARM=C69 K=50 DRY=1 bash tools/xshell_pair_1228.sh                # 只看门与将做什么（不碰 GPU）
#   setsid nohup env ARM=C69 K=50 START_ACK=C bash tools/xshell_pair_1228.sh \
#       >>runs31/xpair_c69k50_1228.log 2>&1 </dev/null &
# 板时预算：4 发 × ~37min ≈ 2.5h 纯跑 + 等窗
#
# 为什么四发的顺序是 own→repo→own→repo（而不是先跑完两发 own）：
#   配对差 Δ=own−repo 只能消掉"慢漂移"（温度、邻居、缓存）——前提是一对此的两发**挨着**。
#   先跑完 own 再跑 repo = 又变回 §5.5.62 那种跨窗比较，整批白跑。
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}                       # = 用户口语 GPU5 = GPU-98ff209b…（.31 只读实测见 neighbor_watch_howto §6）
NUMA_ID=${NUMA_ID:-4}
CPU_SET=${CPU_SET:-64-79}                 # node4 的 16 个核；两壳**同一个绑定**才叫同一把尺
ARM=${ARM:-}                              # C69 | F13（预登记 §1：等 K=49 取证批判完再定）
K=${K:-50}
[ "$ARM" = C69 ] && ARMDIR=$P/libs_arm/C69onf13 && WANT_ARM=${WANT_ARM:-89e1ff7c+7206838a}
[ "$ARM" = F13 ] && ARMDIR=$P/libs/F13    && WANT_ARM=${WANT_ARM:-81814e3a+fb83ddf9}
[ -n "${ARMDIR:-}" ] || { echo "ARM 只能是 C69 或 F13（当前给的是 '${ARM:-<空>}'）⇒ 不起"; exit 2; }
LIBDIR_REL=${LIBDIR_REL:-../libs_arm/C69onf13}     # cap_repoN 的 LIBDIR 是相对 $P/libs/ 写的
[ "$ARM" = F13 ] && LIBDIR_REL=${LIBDIR_REL_F13:-F13}
WANT_CFG=${WANT_CFG:-109695bd}
WANT_HARNESS=${WANT_HARNESS:-35c1b051}    # run31.sh 一字不许改
WANT_BENCH=${WANT_BENCH:-82f41c66}
WANT_NBR_W=${WANT_NBR_W:-732cbcc3}        # neighbor_watch_1228.py（howto §5 第 2 条；12-28 17:5xZ：BDF→NUMA 拼法修好，旧拼法在 .31 上八张卡全读不到）
WANT_NBR_R=${WANT_NBR_R:-866b4ba3}        # neighbor_report_1228.py（12-28 17:5xZ：容 --out 目录形状）
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}   # 冻结件，K 由命令行给，绝不新建
HARNESS=$P/tools/run31.sh
BENCH=$P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench
REPO_E2=${REPO_E2:-$P/E2/acar}
LOCKF=/tmp/gpu${GPU_ID}.flock
TAGPFX=xpair_${ARM}_k${K}
OUTLOG=$P/runs31/${TAGPFX}_1228.log
PW=$(cat $HOME/.sudo_pw)
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-10} * 3600 ))
PLAN="own1 repo1 own2 repo2"
NBR=${NBR:-1}
PROBE=${PROBE:-1}
# ⚠ 名单里不许出现本脚本自己的名字（pgrep 自匹配踩过）；但必须列出在册编排，尤其别撞正在跑的批
PATT_BUSY='c69k49_1228\.sh|c69k50n30_1227\.sh|k50swg_1227\.sh|cap_repoN|f13k50xsh_1226|c69k51xsh_1226|k49repro_1225|nsys_f13_d6_1226|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu |/nsys '
log() { echo "$(date -u +%FT%TZ) [XPAIR] $*" | tee -a "$OUTLOG"; }
[ -f "$P/tools/clock_gate_1228.sh" ] || { echo "缺 $P/tools/clock_gate_1228.sh ⇒ 不起（时钟门不能没有）"; exit 2; }
. "$P/tools/clock_gate_1228.sh"
# 邻居取样器的**起跑时机/时长/覆盖率记账**单独成工装（issue #1 §5）；缺 ⇒ 不起，
# 因为"覆盖到底有没有"这件事不能靠人回忆，必须由 nbr_ctl 出话。
[ -f "$P/tools/nbr_ctl_1228.sh" ] || { echo "缺 $P/tools/nbr_ctl_1228.sh ⇒ 不起（邻居覆盖率的记账不能没有）"; exit 2; }
. "$P/tools/nbr_ctl_1228.sh"
md5_() { md5sum "$1" 2>/dev/null | awk '{print substr($1,1,8)}'; }
others_busy() { pgrep -af "$PATT_BUSY" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -q .; }
# ── 开门口径（12-28 起收进正本门件，这里只留结论与出处）────────────────────────
# 12-28 abort1228a 实测撞到：预登记 §1 的开门三件里 load5 门只长在仓库壳那条路（cap_repoN 的 QMAX=26），
# 自研壳那条路漏了 ⇒ own 在 load5=35 起跑、repo 只能等 22 起跑，配对差 Δ 会把**宿主负载差**读成**壳差**
# （正文 §5.5.107）。门件 xpair_gate_1228.sh 把两壳收成同一道门，并加两条：连续安静满 QUIET_MIN 分钟才开门
# （load5 是 5 分钟滑动平均，为一次短暂下探起跑等于自己制造"第 2 发等不到门"的作废批），
# 以及 Q5 的 90 分钟相邻线在起跑前先量——破了就整批放弃，不把板窗烧在注定作废的发数上。
[ -f "$P/tools/xpair_gate_1228.sh" ] || { echo "缺 $P/tools/xpair_gate_1228.sh ⇒ 不起（开门口径与 Q5 相邻线不能没有）"; exit 2; }
. "$P/tools/xpair_gate_1228.sh"
LOADSAY=0
# GATEONCE=1 ⇒ 只印一次门的结论然后退出（0=可开门，1=不开）；不跑分、不碰 GPU，供部署后自检
if [ "${GATEONCE:-0}" = 1 ]; then
  if others_busy; then echo "GATE 不开：在册编排仍在跑（others_busy 命中）"; exit 1; fi
  if ! load_ok; then echo "GATE 不开：load5=$(load5_now) >= LOADMAX=$LOADMAX"; exit 1; fi
  echo "GATE 单次判据过：load5=$(load5_now) < LOADMAX=$LOADMAX；正式开门还要连续安静满 ${QUIET_MIN}min（本模式只判单次）"
  if flock -n "$LOCKF" -c true; then echo "GATE 锁可得"; exit 0; fi
  echo "GATE 不开：$LOCKF 锁在别人手里"; exit 1
fi
wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起（宁可不测也不抢卡）"; return 3; }
    if others_busy; then                    # 别人在跑分 = 扰动 ⇒ 安静计数归零（别拿他的收摊当我们的起跑）
      if [ "$QUIET_SINCE" != 0 ]; then
        QUIET_SINCE=0
        LOADSAY=$((LOADSAY+1))
        [ $((LOADSAY % 10)) -eq 1 ] && log "在册编排仍在跑 ⇒ 安静计数清零（第 $LOADSAY 次等待）"
      fi
      sleep 30; continue
    fi
    if ! quiet_ready; then                  # 两壳同一道门 + 连续安静满 QUIET_MIN 分钟
      LOADSAY=$((LOADSAY+1))
      if [ $((LOADSAY % 10)) -eq 1 ]; then
        if load_ok; then
          log "load5=$(load5_now) < $LOADMAX 但只连续安静 $(quiet_minutes "$(now_epoch)")/${QUIET_MIN}min ⇒ 不开门（第 $LOADSAY 次等待）"
        else
          log "load5=$(load5_now) >= LOADMAX=$LOADMAX ⇒ 不开门（两壳同门，安静计数清零，第 $LOADSAY 次等待）"
        fi
      fi
      sleep 30; continue
    fi
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
    [ "$ok" = 1 ] && return 0
    quiet_reset                             # 锁不可得也算扰动：下一轮从此刻重新数安静
    log "锁还在别人手里（或余温未散）⇒ 安静计数清零，再等 30s"; sleep 30
  done
}
unlock() { wait_window || return 3; clock_gate || return $?; }

NBR_OD=$P/runs31/${TAGPFX}_nbr            # 整批一份，落在批目录旁边
nbr_note() { log "$*"; }
nbr_spawn() {   # 真正拉起来：taskset 0,1，绝不与跑分抢 node4 那 16 个核；时长由 nbr_ctl 给
  # ⚠ --out 是**目录**不是文件：取样器 makedirs(out) 后写 <out>/neighbor.txt。
  #   12-28 之前这里指的是 $NBR_OD/neighbor.txt ⇒ 真档案套成 neighbor.txt/neighbor.txt，
  #   而判读按文件读 ⇒ IsADirectoryError，整批邻居取证白烧（abort1228a 388 拍亲测）。
  local dur=${1:-3600}
  mkdir -p "$NBR_OD"
  setsid nohup taskset -c 0,1 python3 "$P/tools/neighbor_watch_1228.py" \
    --out "$NBR_OD" --duration "$dur" --interval 5 </dev/null >>"$NBR_OD/watch.stderr" 2>&1 &
  sleep 1
  pgrep -f "neighbor_watch_1228\.py --out $NBR_OD" >/dev/null \
    && log "取样器进程已确认在跑（out=${TAGPFX}_nbr）" \
    || { log "⚠ 取样器没起来（查 ${TAGPFX}_nbr/watch.stderr）"; return 1; }
}
nbr_probe() { pgrep -f "neighbor_watch_1228\.py --out $NBR_OD" >/dev/null; }

nbr_stop() {
  local od=$NBR_OD cov
  [ "$NBR" = 1 ] || return 0
  pkill -f "neighbor_watch_1228\.py --out $od" 2>/dev/null || true
  sleep 2
  mkdir -p "$od"
  {
    echo "# neighbor_coverage —— $(date -u +%FT%TZ)"
    echo "NBR=$NBR started=$NBR_STARTED start_ts=$NBR_START_TS lost=$NBR_LOST dur=${NBR_DUR:-<按截止线推>}"
    nbr_ctl_coverage 2>&1 | sed 's/^/  /'
    echo "判读口径：lost=1 或未起 ⇒ 本批 Q7 只能写**未取证**；没档案不等于整机干净（issue #1 §5 最后一句）"
  } > "$od/neighbor_coverage.txt" 2>&1
  cov=$(sed -n 's/.*邻居覆盖：//p' "$od/neighbor_coverage.txt" | head -1)
  log "邻居覆盖结论：${cov:-<空>}（详见 ${TAGPFX}_nbr/neighbor_coverage.txt）"
  [ -f "$P/tools/neighbor_report_1228.py" ] && \
    python3 "$P/tools/neighbor_report_1228.py" "$od" --json-out "$od/report.json" 2>&1 | tail -4 | sed 's/^/   /' | tee -a "$OUTLOG"
}

aff_capture_loop() {   # 给仓库壳补"生效亲和性"取证（它自己不写这件；run31.sh 有 AFF-HOOK）
  local tag=$1 out=$P/runs31/$1
  [ -f "$P/tools/aff_capture_1225.sh" ] || { log "缺 tools/aff_capture_1225.sh ⇒ 这一发 aff 仍无档案"; return 1; }
  local n=0
  while [ $n -lt 3 ] && [ $(( $(date +%s) - AFF_T0 )) -lt 3000 ]; do
    sleep 10
    for p in $(pgrep -f "cubb_gpu_test_bench" 2>/dev/null); do
      case "$(readlink /proc/$p/exe 2>/dev/null)" in
        */cubb_gpu_test_bench) bash "$P/tools/aff_capture_1225.sh" "$p" "$out/effective_affinity.txt" >/dev/null 2>&1
          case $? in 0|3) n=$((n+1)) ;; esac; break ;;
      esac
    done
  done
}

round_own() {  # round_own <tag>
  taskset -c "$CPU_SET" env BENCHDIR=$P/bench_clone GPU_ID=$GPU_ID NUMA_ID=$NUMA_ID \
    bash "$HARNESS" cap "$YAML" "$K" "$1" "$ARMDIR" 2>&1 | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}
round_repo() { # round_repo <tag>   ← 走 cap_repoN_1223.sh（门、臂自足性核对、repo_provenance 都在它里面）
  local tag=$1
  AFF_T0=$(date +%s)
  aff_capture_loop "$tag" & local affpid=$!
  ( cd "$P" && taskset -c "$CPU_SET" env K="$K" RUNS=1 TAG="$tag" LIBDIR="$LIBDIR_REL" \
      CONFIG="$REPO_E2/opt/configs/cmcc_tdd_k50.yaml" QMAX="$LOADMAX" GPU_ID=$GPU_ID NUMA_ID=$NUMA_ID \
      NOTLATER=$(( $(date +%s) + ${MAXWAIT_H:-10} * 3600 )) \
      bash tools/cap_repoN_1223.sh ) 2>&1 | tee -a "$OUTLOG"
  local rc=${PIPESTATUS[0]}
  wait $affpid 2>/dev/null
  return $rc
}

# ── 身份门（一条不过 ⇒ 不起）─────────────────────────────────────────────────
for f in "$ARMDIR/libcuphy.so" "$ARMDIR/libcuphy_ldpc.so" "$YAML" "$HARNESS" "$BENCH"; do
  [ -f "$f" ] || { echo "缺 $f ⇒ 不起"; exit 2; }
done
[ -f "$REPO_E2/opt/scripts/run_cmcc_bench.sh" ] || { echo "缺仓库壳 $REPO_E2/opt/scripts/run_cmcc_bench.sh ⇒ 不起（没有 B 臂就没有配对）"; exit 2; }
[ -f "$REPO_E2/opt/configs/cmcc_tdd_k50.yaml" ] || { echo "缺仓库侧既有配置 ⇒ 不起（绝不新建配置）"; exit 2; }
CUR_ARM="$(md5_ "$ARMDIR/libcuphy.so")+$(md5_ "$ARMDIR/libcuphy_ldpc.so")"
CUR_CFG=$(md5_ "$YAML"); CUR_H=$(md5_ "$HARNESS"); CUR_B=$(md5_ "$BENCH")
CUR_NW=$(md5_ "$P/tools/neighbor_watch_1228.py"); CUR_NR=$(md5_ "$P/tools/neighbor_report_1228.py")
bad=0
[ "$CUR_ARM" = "$WANT_ARM" ]   || { echo "$ARM 实测 $CUR_ARM ≠ 在册 $WANT_ARM（别拿到 _probe_broken_1226 那份诱饵）"; bad=1; }
[ "$CUR_CFG" = "$WANT_CFG" ]   || { echo "YAML 实测 $CUR_CFG ≠ 在册 $WANT_CFG"; bad=1; }
[ "$CUR_H"   = "$WANT_HARNESS" ] || { echo "run31.sh 实测 $CUR_H ≠ $WANT_HARNESS ⇒ 壳被改过 = 第二把尺"; bad=1; }
[ "$CUR_B"   = "$WANT_BENCH"  ] || { echo "bench 实测 $CUR_B ≠ 在册 $WANT_BENCH"; bad=1; }
if [ "$NBR" = 1 ]; then
  [ "$CUR_NW" = "$WANT_NBR_W" ] || { echo "neighbor_watch 实测 $CUR_NW ≠ $WANT_NBR_W ⇒ howto §5 第 2 条没过，先同步再起"; bad=1; }
  [ "$CUR_NR" = "$WANT_NBR_R" ] || { echo "neighbor_report 实测 $CUR_NR ≠ $WANT_NBR_R"; bad=1; }
fi
if [ "$bad" = 1 ]; then echo "身份门不过 ⇒ 不起（FORCE 这类口子本脚本故意不给：跨壳批的判据经不起第二把尺）"; exit 2; fi

if [ "${DRY:-0}" = 1 ]; then
  echo "[DRY] 臂 $ARM=$CUR_ARM（$ARMDIR）｜仓库壳 LIBDIR=$LIBDIR_REL｜K=$K 口径=boost"
  echo "[DRY] cfg=$(basename "$YAML")($CUR_CFG) run31=$CUR_H bench=$CUR_B 卡=GPU#$GPU_ID 绑定=taskset $CPU_SET（两壳同一个）"
  echo "[DRY] 邻居取样=$( [ "$NBR" = 1 ] && echo "开（$CUR_NW/$CUR_NR，taskset 0,1）" || echo 关 )"
  echo "[DRY]   起跑时机=第一次等到窗之后（幂等）；duration=${NBR_DUR:-$(nbr_ctl_default_dur)}s（截止线余量 ${NBR_MARGIN}s，不再写死 14400）"
  echo "[DRY]   收尾出 ${TAGPFX}_nbr/neighbor_coverage.txt：started/lost 一目了然，掉了就写未取证"
  echo "[DRY] 轮序 $PLAN ⇒ 标签 ${TAGPFX}_own1 ${TAGPFX}_repo1 ${TAGPFX}_own2 ${TAGPFX}_repo2"
  echo "[DRY] 注意 cap_repoN 会把仓库壳那两发落成 ${TAGPFX}_repo1_r1 / _repo2_r1（判读器认这个后缀）"
  echo "[DRY] 判定 = tools/score_run.py --need 2 两个指纹组分开（绝不合并）→ xshell_pair_judread_1228.py 出 Q2/Q3"
  echo "[DRY] 起跑仍需 START_ACK=C（预登记 §3 第 4 条）"
  exit 0
fi
[ "${START_ACK:-}" = "C" ] || { echo "预登记 §3：用户点头才准起。当前 START_ACK=${START_ACK:-<未给>} ⇒ 拒绝起跑。"; exit 3; }

log "开跑：$ARM=$CUR_ARM K=$K 绑定=$CPU_SET 邻居=$NBR 判据=score_run + 配对判读（xshell_pair_prereg_1228.md）"
# ⚠ 取样器**不在这里起**（12-28 issue #1 §5）：等窗可能远超任何固定时长，先起就会在第一发之前自己退出。
#   正确顺序 = unlock 拿到窗 ⇒ nbr_ctl_start（幂等，只起一次）⇒ nbr_ctl_ensure 确认还活着 ⇒ 才跑分。
PREV_START=0
for step in $PLAN; do
  TAG=${TAGPFX}_${step}
  if ! q5_line_ok "$PREV_START"; then
    log "放弃整批：距上一发起跑已 $(q5_minutes_used "$PREV_START")min > Q5 相邻线 ${Q5_ADJ_MIN}min ⇒ 按预登记 Q5 这批已作废，不再烧板窗（停在 $step 之前）"
    nbr_stop; exit 4
  fi
  unlock || { log "放弃：等不到空窗（停在 $step 之前）"; nbr_stop; exit 3; }
  if ! q5_line_ok "$PREV_START"; then      # 拿到窗也再量一次：等窗本身可能已经把这条线吃掉
    log "放弃整批：门是开了，但距上一发起跑已 $(q5_minutes_used "$PREV_START")min > Q5 相邻线 ${Q5_ADJ_MIN}min ⇒ 这一发起跑也救不回来，停在这里不烧板窗"
    nbr_stop; exit 4
  fi
  PREV_START=$(date +%s)
  nbr_ctl_start
  nbr_ctl_ensure "$step" || log "注意：$step 这一发将缺少邻居覆盖 ⇒ 判读时按未取证处理"
  log "第发 $step（$TAG，壳=$( [ "${step:0:3}" = own ] && echo own || echo repo )）起跑 load5=$(awk '{print $2}' /proc/loadavg)"
  if [ "${step:0:3}" = own ]; then round_own "$TAG"; else round_repo "$TAG"; fi
  rc=$?
  log "END $TAG rc=$rc | $(tr '\n' ' ' < "$P/runs31/$TAG/summary.txt" 2>/dev/null | cut -c1-200)"
  log "     （仓库壳那发的目录可能叫 ${TAG}_r1：$(ls -d "$P/runs31/${TAG}"*_r1 2>/dev/null | head -1)）"
done
nbr_stop
log "四发跑完 ⇒ 0 板窗的三步：score_run --need 2（两组指纹分开）→ xshell_pair_judread_1228.py → cross_shell_check 两口径全文入档"
