#!/bin/bash
# dlarm1980_1223.sh —— 把探针定出来的 K\* 变成**交付档**：在 lgc1980 口径下连跑 N 轮容量臂并交付判分器。
#
# 为什么需要它（12-23 15:5x）：探针一枚只回答"这个 K 过不过"，**不构成交付**。
# 交付口径一直是 `cap 模式 + 四通道齐 + 逐 slot max + 最差余量 >=15us + 同一指纹 >=6 轮`
# （boost 口径那批就是这么记的）。主口径切到 `lgc1980` 之后，K\* 那一档同样要重新凑够 6 轮，
# 否则报告里只能写"探针单枚通过"，不能写"交付 K\* 小区"。
#
# 三条纪律：
#  1) **不抢卡**：等 goldlk（golden 轮）先收摊 —— 它前台跑 lockrun，pid 在 = 轮子还在跑；
#     再加"场上无编排/bench/ncu 残留"+"flock 连击 3 次"排掉锁余温。与 ncu_watch/goldlk 同一套条件，
#     区别只是等的前置 pid 不同（谁在我上游，就等谁）。
#  2) **档位不拍脑袋**：K 取探针**实测最高 PASS**（probe1980_1223.tsv）；人工覆盖用 DAK=。
#  3) **判定不自己发明**：起轮走 lkqueue2_1223.sh（它内部走 lockrun ⇒ 锁频 + bench 身份守卫 +
#     亲和性取证 + rc=4 退避重试），判分走 score_run.py（`--need N` 的"同一指纹分组"是它的硬门 C）。
set -uo pipefail
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
GOLD_PID=${GOLD_PID:-}              # goldlk_1223.sh 的 pid；空 ⇒ 只靠"场上无残留 + 锁连击"判窗
MAIN_PID=${MAIN_PID:-3911140}       # lkfinal2 主链（探针也在它子树里）
NCU_PID=${NCU_PID:-4068687}         # ncu_watch
LOCKF=/tmp/gpu${GPU_ID}.flock
TSV=$P/runs31/probe1980_1223.tsv
OUTLOG=$P/runs31/dlarm1980_1223.log
DARMS=${DARMS:-6}                   # 交付口径的连跑轮数（与 boost 臂一致）
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-14} * 3600 ))
PATT='lkfinal2_1223\.sh|lkqueue2_1223\.sh|probe1980_1223\.sh|ncu_ul_1223\.sh|lockrun_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
# ⚠ goldlk 必须算"别人"，而且**不能只靠 GOLD_PID**（忘了传 env 就会和 golden 同窗并跑，
# 那是把两枚档案一起作废）。这里用**字面量与正则不同形**的写法：真进程的命令行是
# `bash tools/goldlk_1223.sh` 能被匹配；而我这条 pgrep 自己的命令行里带的是方括号原样 ⇒ 不自匹配。
PATT_BUSY="$PATT|goldlk_122[3]\.sh|ncu_both_122[3]\.sh"
log() { echo "$(date -u +%FT%TZ) [DLARM] $*"; }
others_busy() {
  pgrep -af "$PATT_BUSY" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -v 'dlarm1980_1223' | grep -q .
}
pick_k() {
  [ -f "$TSV" ] || { echo ""; return; }
  awk -F'\t' '{gsub(/[^0-9]/,"",$2); if ($3 ~ /PASS/ && $2+0>k) k=$2+0} END{if (k>0) print k}' "$TSV"
}

log "待命：等主链($MAIN_PID)/ncu_watch($NCU_PID)${GOLD_PID:+/goldlk($GOLD_PID)} 全部退场 + 锁连击 3 次（上限 ${MAXWAIT_H:-14}h）"
while :; do
  [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起容量臂（宁可不测也不抢卡）"; exit 3; }
  for p in "$MAIN_PID" "$NCU_PID" $GOLD_PID; do
    [ -n "$p" ] && kill -0 "$p" 2>/dev/null && { BUSY=1; break; }
  done
  [ "${BUSY:-0}" = 1 ] && { BUSY=0; sleep 30; continue; }
  others_busy && { sleep 30; continue; }
  ok=1
  for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
  [ "$ok" = 1 ] && break
  log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
done

K=${DAK:-$(pick_k)}
[ -n "$K" ] || { log "探针没有**实测 PASS 锚点**且没给 DAK= ⇒ 不起臂（白烧 6×37min 板窗的事不做）"; exit 6; }
TAGS=()
for i in $(seq 1 "$DARMS"); do TAGS+=("zE${K}lk_d${i}"); done
log "板窗空出来 ⇒ 起 K=$K 的交付容量臂 ${DARMS} 轮：${TAGS[*]}（约 $(( DARMS * 37 ))min）"
bash "$P/tools/lkqueue2_1223.sh" "${TAGS[@]}" 2>&1 | tee -a "$OUTLOG"
log "容量臂收摊 ⇒ 交付判分（判据只在 score_run.py 里）"
V=$(python3 "$P/tools/score_run.py" --need "$DARMS" "${TAGS[@]/#/$P/runs31/}" 2>&1)
VR=$?
{ echo "---- $(date -u +%FT%TZ) K=$K arms=${DARMS} verdict_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
printf '%s\n' "$V"
log "完成 ⇒ 档案 runs31/zE${K}lk_d1..d${DARMS}；判定日志 $OUTLOG（verdict_rc=0 才可对外称交付 K=$K）"
exit $VR
