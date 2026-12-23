#!/bin/bash
# lkfinal_1223.sh —— v1 队列退出后的总收尾（12-23 12:5x）
#   1) 把 rc=4 造成的**空档案目录**挪走（mv，不删）；2) 用 v2 补跑缺的那几枚；3) 跑 lgc1980 的 K=43 上限探针。
# 必须等 v1 的 lkqueue 进程消失再动手（v1 的 lockrun 仍会漏锁 20s，v2 靠 wait_lock 吸收）。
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
trap '{ nv_clock -rgc; echo "$(date -u +%T) trap 还原 clocks.sm=$(q)MHz"; }' EXIT

echo "==== 收尾监视器启动 $(date -u '+%F %T')：等 v1 lkqueue 退出 ===="
while pgrep -f "bash tools/lkqueue_1223.sh" >/dev/null 2>&1; do sleep 60; done
sleep 10

WANT="zE50lk_r6 zE50lk_r7 zE50lk_r8 zE50lk_r9"
MISS=""
for t in $WANT; do
  if [ -s "$P/runs31/$t/result.json" ]; then echo "  有结果  $t"
  else
    [ -d "$P/runs31/$t" ] && mv "$P/runs31/$t" "$P/runs31/${t}.empty_rc4_1223" 2>/dev/null
    echo "  缺结果  $t ${t}.empty_rc4_1223（如是 rc=4 空壳）"; MISS="$MISS $t"
  fi
done
if [ -n "$MISS" ]; then
  echo "==== $(date -u '+%F %T') v2 补跑:$MISS ===="
  bash $P/tools/lkqueue2_1223.sh $MISS
fi
echo "==== $(date -u '+%F %T') 容量臂齐了，跑 K=43 上限探针 zE43lk_r1 ===="
KEEP_LOCK=0 GPU_ID=$GPU_ID bash $P/tools/lockrun_1223.sh cap "$YAML" 43 zE43lk_r1 "$P/libs/E" <<<"$PW"
RC43=$?
echo "---- zE43lk_r1 rc=$RC43 $(date -u '+%F %T') ----"   # 修：原来写的是 $@（空）
nv_clock -rgc; sleep 2
echo "==== 全部结束 $(date -u '+%F %T') clocks.sm=$(q)MHz ===="
