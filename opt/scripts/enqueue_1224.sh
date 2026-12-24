#!/bin/bash
# enqueue_1224.sh —— 板窗"接力棒"：等前面几条链收摊 + 空窗，然后 exec 下一条
# -------------------------------------------------------------------------------------
# 为什么要有它（12-24 真实事故）：三条链各自 nohup 起来互等 ⇒
#   f13k50 的避让名单里有 `f1gate2_1224.sh`，而我把 f1gate2 的 UPSTREAM 设成含 f13k50 ⇒
#   **互等成环**，K=50 那一串原地睡了 14 分钟没人动。
# 纪律的正确形状是**接力**而不是**互相观望**：一条链跑完，由它把下一棒**拉起来**，
# 或者由这个"只等待、不占卡"的棒次管理器拉起来。
#
# ⚠ 名字故意不叫 f1gate2/c4ncu：各链的避让名单里钉的是那些具体文件名，
#   管理器挂在那儿不会被误认成"有人在跑"（它自己也盖 waitmark 心跳，双保险）。
#
# 用法（命令走环境变量，接力两条棒）：
#   UPSTREAM="2676683" MAXWAIT_H=8 \
#   ENQ_CMD="bash tools/f1gate2_1224.sh; bash tools/c4ncu_1224.sh" \
#   setsid nohup bash opt/scripts/enqueue_1224.sh >>runs31/enqueue_1224.log 2>&1 </dev/null &
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
UPSTREAM=${UPSTREAM:-}
LOCKF=/tmp/gpu${GPU_ID}.flock
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-10} * 3600 ))
# ⚠ 命令**只从环境变量 ENQ_CMD 传**，别当位置参数传：
#   `enqueue_1224.sh "bash tools/f1gate2_1224.sh"` 会把 f1gate2 这个名字写进**自己的 cmdline**，
#   而 f13k50 那类链的避让名单是用 `pgrep -af` 匹配**整条 cmdline** 的 ⇒
#   接力棒本身会被误认成"有人在跑"，互等成环又回来了（12-24 同一个坑的第三种形态）。
#   /proc/<pid>/cmdline 不含环境 ⇒ ENQ_CMD 是隐形的。
CMD=${ENQ_CMD:?用法: ENQ_CMD="<要执行的命令>" bash enqueue_1224.sh（命令走环境，别走参数）}
source "$(dirname "${BASH_SOURCE[0]}")/waitmark_1224.sh"
WAIT_ID=enqueue-$$
log() { echo "$(date -u +%FT%TZ) [ENQ] $*"; }
log "接力棒就位：等 UPSTREAM=[$UPSTREAM] 全部收摊 + 空窗 ⇒ 然后执行：$CMD"
while :; do
  [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不交棒（宁停不抢）"; exit 3; }
  waitmark_touch "waiting:[$UPSTREAM]"
  _alive=0
  for pid in $UPSTREAM; do kill -0 "$pid" 2>/dev/null && _alive=1; done
  [ "$_alive" = 1 ] && { sleep 60; continue; }
  others_busy_marked "${PATT_BUSY:-cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu }" && { sleep 30; continue; }
  ok=1; for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
  [ "$ok" = 1 ] && break
  log "锁还在别人手里 ⇒ 再等 30s"; sleep 30
done
log "空窗到手 ⇒ 交棒：$CMD"
exec bash -c "$CMD"
