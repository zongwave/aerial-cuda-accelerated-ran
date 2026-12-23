#!/bin/bash
# lkqueue_1223.sh —— 锁频容量臂凑数队列（12-23）：r3 已合法 1 枚，这里补 r5..r9 → 目标"同时钟 6 枚"。
# 口径：CMCC yaml 自带 freq:1980（用户 12-23 批准"按 cmcc 测试配置里锁定频率"）。
# 三条保险：①开跑先 -rgc 回默认（防止上一轮残留把别人坑了）；②trap 里必 -rgc 还原；
#          ③每枚仍走 lockrun_1223.sh 的 flock + bench md5 守卫，任何一枚 rc!=0 不中断记账（FAIL 也是数据）。
set -uo pipefail
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
YAML=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
PW=$(cat $HOME/.sudo_pw)
nv() { printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi "$@" >/dev/null 2>&1; }
# 时钟守卫（12-23 抓到 zE50lk_r8 被越权 -rgc 打成 boost 口径）：见 clock_guard_1223.sh 头部说明
source "$(dirname "${BASH_SOURCE[0]}")/clock_guard_1223.sh" \
  || { echo "缺 clock_guard_1223.sh ⇒ 不许动时钟（宁停不脏）"; exit 7; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
trap '{ nv_clock -rgc; echo "$(date -u +%T) trap 还原 clocks.sm=$(q)MHz"; } ' EXIT

echo "==== 队列开始 $(date -u '+%F %T') UTC ===="
nv_clock -rgc; sleep 2; echo "开跑前还原到默认：clocks.sm=$(q)MHz"
for i in 5 6 7 8 9; do
  TAG=zE50lk_r$i
  echo "---- $TAG 起跑 $(date -u '+%F %T') clocks.sm=$(q)MHz ----"
  START=$(date -u +%FT%TZ)
  KEEP_LOCK=1 GPU_ID=$GPU_ID bash $P/tools/lockrun_1223.sh cap "$YAML" 50 "$TAG" "$P/libs/E" <<<"$PW"
  RC=$?
  echo "---- $TAG 收摊 $(date -u '+%F %T') rc=$RC ----"
  printf '%s\t%s\tstart=%s\trc=%s\n' "$TAG" "$(date -u +%FT%TZ)" "$START" "$RC" >> $P/runs31/lkqueue_1223.tsv
done
nv_clock -rgc; sleep 2
echo "==== 队列结束 $(date -u '+%F %T') 已还原 clocks.sm=$(q)MHz ===="
