#!/bin/bash
# ncu_both_1223.sh —— 接班 ncu_watch_1223.sh：等窗之后**连跑两棒 roofline**（上行一棒 + 下行一棒）。
#
# 为什么要加下行那一棒（12-23 15:5x，E4/E5 出来之后）：
#   `k_bound_1223.py --locked-pair`（K=36 实测 PASS vs K=50 实测 FAIL，**同为 lgc1980 口径**）给出
#     PDSCH +8.92µs/小区、PUSCH1 +40.54µs/小区 ⇒ 区间 K*∈[39,41] 的**卡点通道是 PDSCH，不是 PUSCH1**。
#   而现成的 nsys 档 `runs31/prof_k50_r2/prof.sqlite` 里**根本没有 PDSCH 侧的 kernel**
#   （整份只有 UL 链 + 工装 convert_kernel）⇒ "eqMmseSoftDemap 占 62.9%"那个占比是在
#   **只采到上行**的样本里算的，它不能回答"下行 PDSCH 尾部那 358µs 里谁在吃时间"。
#   ⇒ 要给下行定靶子，必须自己采一次下行。
#
# 三棒分工不变：这一棒跑完（本进程退出）才轮到 `goldlk_1223.sh`（golden）→ `dlarm1980_1223.sh`（交付臂）。
# 等窗条件与 ncu_watch 完全一致（主链 pid 退 + 场上无编排/bench/ncu 残留 + flock 连击 3 次排掉锁余温）。
set -uo pipefail
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
MAIN_PID=${MAIN_PID:-3911140}
LOCKF=/tmp/gpu${GPU_ID}.flock
TSV=$P/runs31/probe1980_1223.tsv
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-8} * 3600 ))
# ⚠ **只列"真在动卡的东西"**，绝不列 goldlk/dlarm 这两棒的名字（12-23 16:5x 实测的死锁）：
#   ncu_both 等 goldlk+dlarm、goldlk 等 ncu_both+dlarm、dlarm 等 ncu_both+goldlk ⇒ **三棒互等，整晚一棒都没跑**。
#   排在他后面的人是**等待者不是占用者**；顺序由显式 pid 依赖负责（goldlk 等 NCU_PID、dlarm 等 NCU_PID+GOLD_PID）。
PATT='lkfinal2_1223\.sh|lkqueue2_1223\.sh|probe1980_1223\.sh|lockrun_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
# 下行侧 kernel 名单（取自仓库源码 cuPHY/src/cuphy/{dl_rate_matching,descrambling,bfc}，不是猜的）
DL_RE=${DL_RE:-'fused_dl_rm_and_modulation|fused_post_rm_scrambling|restructure_rate_matching_output|descrambleKernel|bfwMmseCoefComp'}
log() { echo "$(date -u +%FT%TZ) [NCUB] $*"; }
others_busy() {
  pgrep -af "$PATT" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -v 'ncu_both_1223' | grep -v 'ncu_watch_1223' | grep -q .
}
pick_vec() {   # 采哪一档：探针实测最高 PASS 优先，退到已有 vectors 文件。打印 "<K> <vectors 根目录>"
  # ⚠ 两个 vectors 根目录**内容不一样**：`E2/acar`（裸 clone 复现用）只有 49/50，
  # `acar` 那份才有探针现生成的 36/39 ⇒ 只查一个根目录会误判"没有档"，反之会挑到不存在的文件。
  local k="" c r
  [ -f "$TSV" ] && k=$(awk -F'\t' '{gsub(/[^0-9]/,"",$2); if ($3 ~ /PASS/ && $2+0>k) k=$2+0} END{print k+0}' "$TSV")
  for c in "$k" 39 36 50; do
    case "${c:-0}" in ''|*[!0-9]*) continue ;; esac
    [ "$c" -ge 1 ] || continue
    for r in "$P/E2/acar/testBenches/perf" "$P/acar/testBenches/perf"; do
      [ -f "$r/vectors-$c.yaml" ] && { echo "$c $r"; return; }
    done
  done
  echo ""
}

log "待命（两棒：UL=eqMmseSoftDemap / DL=$DL_RE）：等主链 pid=$MAIN_PID 退场 + 锁连击 3 次"
while :; do
  [ "$(date +%s)" -ge "$DEADLINE" ] && { log "超过等待上限 ⇒ 不采（板窗没空出来就别抢）"; exit 3; }
  kill -0 "$MAIN_PID" 2>/dev/null && { sleep 30; continue; }
  others_busy && { sleep 30; continue; }
  ok=1
  for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
  [ "$ok" = 1 ] && break
  log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
done

log "板窗空出来 ⇒ 第 1 棒：上行 eqMmseSoftDemap（母本口径 vectors-50，与 §5.5 那份占比账对齐）"
KNAME=${KNAME:-eqMmseSoftDemap} OUT_DIR=$P/runs31/ncu_ul_1223 GPU_ID=$GPU_ID bash "$P/tools/ncu_ul_1223.sh"
RC1=$?
log "第 1 棒收摊 rc=$RC1 ⇒ 判读："; python3 "$P/tools/ncu_sol_1223.py" "$P/runs31/ncu_ul_1223/sol_raw.csv" 2>&1 | tail -12

PV=$(pick_vec)
KV=${PV%% *}; VROOT=${PV#* }
if [ -z "$KV" ]; then
  log "第 2 棒跳过：两个 vectors 根目录里都没有可用档（采一个不存在的档 = 白跑）"; RC2=2
else
  log "第 2 棒：**下行 PDSCH 侧**（vectors-$KV @ $VROOT = 探针实测档；卡点通道就在这条链上）"
  KNAME="$DL_RE" OUT_DIR=$P/runs31/ncu_dl_1223 GPU_ID=$GPU_ID VECTORS_K="$KV" VECROOT="$VROOT" \
    bash "$P/tools/ncu_ul_1223.sh"
  RC2=$?
  log "第 2 棒收摊 rc=$RC2 ⇒ 判读："; python3 "$P/tools/ncu_sol_1223.py" "$P/runs31/ncu_dl_1223/sol_raw.csv" 2>&1 | tail -12
fi
log "两棒结束（UL rc=$RC1 / DL rc=$RC2）⇒ 产物 runs31/ncu_ul_1223、runs31/ncu_dl_1223；下一棒交给 goldlk"
exit $RC1
