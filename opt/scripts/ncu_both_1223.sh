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
    # 注意别写 `${c:-0}`：默认值只喂给了 case 的测试串，下一行 `[ "$c" -ge 1 ]`
    # 用的还是**空的** $c ⇒ `[: : 需要整数表达式`（12-23 DRY 干跑炸出来的，
    # 板上有 TSV 时 k 非空所以一直没露脸）。
    case "${c:-}" in ''|*[!0-9]*) continue ;; esac
    [ "$c" -ge 1 ] || continue
    for r in "$P/E2/acar/testBenches/perf" "$P/acar/testBenches/perf"; do
      [ -f "$r/vectors-$c.yaml" ] && { echo "$c $r"; return; }
    done
  done
  echo ""
}

if [ "${DRY:-0}" = 1 ]; then
  PV=$(pick_vec); KV=${PV%% *}
  echo "[DRY] UL 棒：$([ "${SKIP_UL:-0}" = 1 ] && echo 跳过（档案已有） || echo 'KNAME=eqMmseSoftDemap vectors=50 OUT=runs31/ncu_ul_1223')"
  echo "[DRY] DL 档：vectors-${KV:-无}"
  IFS='|' read -ra DRYL <<< "$DL_RE"
  n=0
  for k in "${DRYL[@]}"; do n=$((n+1)); echo "[DRY]   DL 2-$n：KNAME=^$k LC=${LC:-1} OUT=runs31/ncu_dl_1223/$k"; done
  echo "[DRY] 代价：实测 ≈18min/launch（14 passes）⇒ DL 合计 ≈ $(( n * ${LC:-1} * 18 ))min"
  echo "[DRY] 只打印计划，不起跑、不碰时钟、不碰锁"
  exit 0
fi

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

if [ "${SKIP_UL:-0}" = 1 ]; then
  # UL 那棒已经有档案（runs31/ncu_ul_1223，12-23 17:34）⇒ 补采下行时**不要**再花 ≈40min 重跑一遍。
  # 重跑不是"多一份数据"那么无害：它会把 sol.ncu-rep 原地 -f 覆盖掉，旧档就没了。
  RC1=0
  log "第 1 棒跳过（SKIP_UL=1）：UL 档已在 runs31/ncu_ul_1223，重跑只会原地覆盖同一份产物"
else
  log "板窗空出来 ⇒ 第 1 棒：上行 eqMmseSoftDemap（母本口径 vectors-50，与 §5.5 那份占比账对齐）"
  KNAME=${KNAME:-eqMmseSoftDemap} OUT_DIR=$P/runs31/ncu_ul_1223 GPU_ID=$GPU_ID SKIP=${SKIP:-0} bash "$P/tools/ncu_ul_1223.sh"
  RC1=$?
  log "第 1 棒收摊 rc=$RC1 ⇒ 判读："; python3 "$P/tools/ncu_sol_1223.py" "$P/runs31/ncu_ul_1223/sol_raw.csv" 2>&1 | tail -12
fi

PV=$(pick_vec)
KV=${PV%% *}; VROOT=${PV#* }
if [ -z "$KV" ]; then
  log "第 2 棒跳过：两个 vectors 根目录里都没有可用档（采一个不存在的档 = 白跑）"; RC2=2
else
  # ⚠ **必须一种核一棒**。`--launch-count N` 是 ncu 的**全局**上限，不是"每种核各 N 次"：
  #   12-23 17:34 那一棒用五枚核的正则 + `--launch-count 2`，ncu 采到最先命中的
  #   `fused_dl_rm_and_modulation` 两枚就 `--kill` 掐了 target，**另外四种一枚都没采到**
  #   （`ncu_run.log` 里只有两行 `Profiling "fused_dl_rm_and_modulation" ... 14 passes`）。
  #   那时判读器报"2 行"看着像"下行就这么多核"，其实是**采漏了**——
  #   漏采被读成"没问题"，是这类工具最贵的一种错。
  # 代价实测 ≈18min/launch（14 passes × 每 pass 重放到该核）⇒ **别五枚全采**，
  # 先用 nsys 的 SM·µs 占比挑前几名，用 DL_RE 传子集；LC 默认 1，要重复性证据再给 2。
  RC2=0; I=0
  IFS='|' read -ra DLS <<< "$DL_RE"
  ND=${#DLS[@]}
  for k in "${DLS[@]}"; do
    I=$((I + 1))
    log "  第 2-$I/$ND 棒：下行核 $k（LC=${LC:-1} ⇒ 约 $(( ${LC:-1} * 18 ))min，产物按核分目录）"
    KNAME="^${k}" OUT_DIR=$P/runs31/ncu_dl_1223/$k GPU_ID=$GPU_ID VECTORS_K="$KV" VECROOT="$VROOT" \
      LC=${LC:-1} SKIP=${SKIP:-0} bash "$P/tools/ncu_ul_1223.sh"
    rk=$?; [ "$rk" -ne 0 ] && RC2=$rk
    # --static-mb 0：默认那 184MB 是上行 eqMmseSoftDemap 的逻辑字节（§5.5.4），套下行核=假比值
    log "  第 2-$I 棒收摊 rc=$rk ⇒ 判读："; python3 "$P/tools/ncu_sol_1223.py" "$P/runs31/ncu_dl_1223/$k" --static-mb 0 2>&1 | tail -8
  done
fi
log "两棒结束（UL rc=$RC1 / DL rc=$RC2）⇒ 产物 runs31/ncu_ul_1223、runs31/ncu_dl_1223；下一棒交给 goldlk"
exit $RC1
