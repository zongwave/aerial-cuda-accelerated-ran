#!/bin/bash
# lkqueue2_1223.sh —— 锁频容量臂补数队列 v2（12-23 12:5x）
# 修的是 v1 实测踩到的锁交接竞态：lockrun 里 `( … sleep 20 ) &` 采样器只能 kill 子壳，
# 正在 sleep 的**孙进程继承了 flock 的 fd 8** ⇒ 上一枚退出后锁还被握着 ~20s，
# 下一枚 lockrun `flock -n` 抢不到 ⇒ rc=4 秒退（12-23 的 r6/r7 就是这么丢的）。
# v2 三条改动：①起跑前**等锁真的空出来**；②rc=4 自动重试（最多 3 次）；
#             ③新起的探针/监视器一律 setsid + 关闭继承 fd，杜绝再把锁带走。
set -uo pipefail
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
YAML=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
PW=$(cat $HOME/.sudo_pw)
LOCKF=/tmp/gpu${GPU_ID}.flock
nv() { printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi "$@" >/dev/null 2>&1; }
# 时钟守卫（12-23 抓到 zE50lk_r8 被越权 -rgc 打成 boost 口径）：见 clock_guard_1223.sh 头部说明
source "$(dirname "${BASH_SOURCE[0]}")/clock_guard_1223.sh" \
  || { echo "缺 clock_guard_1223.sh ⇒ 不许动时钟（宁停不脏）"; exit 7; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
lock_free() { flock -n "$LOCKF" -c true; }          # 独立进程非阻塞探测（唯一可信口径）
trap '{ nv_clock -rgc; echo "$(date -u +%T) trap 还原 clocks.sm=$(q)MHz"; }' EXIT

wait_lock() {  # 等锁空出来；最多等 $1 秒
  local n=${1:-90} i=0
  while ! lock_free; do
    i=$((i+1)); [ $i -gt $n ] && { echo "  等锁 ${n}s 仍未空 ⇒ 放弃本轮（不硬闯）"; return 1; }
    sleep 1
  done
  [ $i -gt 0 ] && echo "  等锁沉降 ${i}s 后才空（v1 就是死在这里）"
  return 0
}

echo "==== v2 队列开始 $(date -u '+%F %T') UTC ===="
nv_clock -rgc; sleep 2; echo "开跑前还原默认：clocks.sm=$(q)MHz"
for TAG in "$@"; do
  # K 从 tag 前缀 zE<NN> 解析。**旧写法**是"匹配不到就 K=50"，而 `zE50lk_*` 里根本没有大写字母 K ⇒ 永远走缺省，一旦把 K43 探针也交给 v2 就会静默跑成 K50。改成解析不出就拒跑。
K=$(printf '%s' "$TAG" | sed -n 's/^zE\([0-9]\{2\}\).*/\1/p')
[ -n "$K" ] || { echo "  tag=$TAG 解析不出 K ⇒ 不起跑（不猜数）"; break; }
  for try in 1 2 3; do
    wait_lock 90 || break
    echo "---- $TAG 起跑 $(date -u '+%F %T') try=$try clocks.sm=$(q)MHz ----"
    START=$(date -u +%FT%TZ)
    KEEP_LOCK=1 GPU_ID=$GPU_ID bash $P/tools/lockrun_1223.sh cap "$YAML" "$K" "$TAG" "${LIBDIR:-$P/libs/E}" <<<"$PW"
    RC=$?
    echo "---- $TAG 收摊 $(date -u '+%F %T') rc=$RC ----"
    printf '%s\t%s\tstart=%s\trc=%s\ttry=%s\n' "$TAG" "$(date -u +%FT%TZ)" "$START" "$RC" "$try" \
      >> $P/runs31/lkqueue_1223.tsv
    [ $RC -eq 4 ] && { echo "  rc=4（锁被上一枚的采样器余温握着）⇒ 退避重试"; sleep 25; continue; }
    break
  done
done
nv_clock -rgc; sleep 2
echo "==== v2 队列结束 $(date -u '+%F %T') 已还原 clocks.sm=$(q)MHz ===="
