#!/bin/bash
# lkfinal2_1223.sh —— 接替 lkfinal_1223.sh 的总收尾（12-23 13:4x）
# 与 v1 收尾的唯一差别：**把最后那枚写死的 K=43 探针换成 probe1980_1223.sh 的二分**。
# 换点理由与证据见 probe1980_1223.sh 头部注释（K=43 在实测外推区间 [32,40] 之外，只会 FAIL，
# 而"更高的点 FAIL"定不了上限）。v1 收尾当时正在 `while pgrep` 等待循环里，直接换掉不丢任何已完成步骤。
# 起法必须 setsid + 关闭继承 fd，否则会握着 gpu4.flock 走人（12-23 12:45 事故）。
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

echo "==== 收尾 v2 启动 $(date -u '+%F %T')：等 v1 lkqueue 退出 ===="
while pgrep -f "bash tools/lkqueue_1223.sh" >/dev/null 2>&1; do sleep 60; done
sleep 10                                     # 等 v1 最后那枚的采样器余温沉降

WANT="zE50lk_r6 zE50lk_r7 zE50lk_r8 zE50lk_r9"
MISS=""
for t in $WANT; do
  if [ -s "$P/runs31/$t/result.json" ]; then echo "  有结果  $t"
  else
    [ -d "$P/runs31/$t" ] && mv "$P/runs31/$t" "$P/runs31/${t}.empty_rc4_1223" 2>/dev/null
    echo "  缺结果  $t"; MISS="$MISS $t"
  fi
done
if [ -n "$MISS" ]; then
  echo "==== $(date -u '+%F %T') v2 补跑:$MISS ===="
  bash $P/tools/lkqueue2_1223.sh $MISS
fi
echo "==== $(date -u '+%F %T') 容量臂齐了，转二分定位 lgc1980 上限 ===="
LO=${LO:-32} HI=${HI:-40} MAXPROBE=${MAXPROBE:-3} bash $P/tools/probe1980_1223.sh
nv_clock -rgc; sleep 2
echo "==== 全部结束 $(date -u '+%F %T') clocks.sm=$(q)MHz ===="
