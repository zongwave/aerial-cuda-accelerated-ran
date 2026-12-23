#!/bin/bash
# ncu_watch_1223.sh —— 等 1223 容量链让出板窗，再接着跑一次上行 roofline（12-23）
#
# 为什么需要它：ncu_ul_1223.sh 用 `flock -n` 非阻塞探测，板窗被占时直接 exit 4；
# 而 lkfinal2 那条链要跑到容量臂结束 + 二分结束（~17:00 UTC）。人肉守着交接点
# 最容易犯的错是在"两枚之间约 20s 的锁余温"里抢进去 ⇒ 和刚起的容量轮双输
# （12-23 08:43 血案就是这么来的）。所以这里等三个条件**同时**成立才起：
#   1) 主链 pid 已退出；
#   2) 场上没有任何 1223 编排壳 / bench / profiler 残留
#      （必须用 `pgrep -af`：comm 截断到 15 字符 ⇒ `pgrep -c` 恒 0，不可信）；
#   3) flock 连击 3 次、每次隔 10s 都拿得到 ⇒ 把"锁余温"那段排除掉。
# 起法（**别照抄普通 & 起法**，否则 ssh 挂住 + 把 flock 的 fd 一起带走）：
#   setsid bash $P/tools/ncu_watch_1223.sh < /dev/null > $P/runs31/ncu_watch.log 2>&1 8>&- 9>&- &
set -uo pipefail
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
MAIN_PID=${MAIN_PID:-3911140}
LOCKF=/tmp/gpu${GPU_ID}.flock
OUT=$P/runs31/ncu_ul_1223
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-8} * 3600 ))
PATT='lkfinal2_1223\.sh|lkqueue2_1223\.sh|probe1980_1223\.sh|ncu_ul_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '

log() { echo "$(date -u +%FT%TZ) $*"; }

others_busy() {
  pgrep -af "$PATT" 2>/dev/null \
    | awk -v me=$$ '$1 != me' \
    | grep -v 'ncu_watch_1223' | grep -v 'pgrep -af' | grep -q .
}

log "watch 起（主链 pid=$MAIN_PID GPU#$GPU_ID，截止 ${MAXWAIT_H:-8}h 后）"
while :; do
  if [ "$(date +%s)" -ge "$DEADLINE" ]; then log "超过等待上限 ⇒ 放弃，不起 ncu（板窗没空出来就别抢）"; exit 3; fi
  if kill -0 "$MAIN_PID" 2>/dev/null; then sleep 30; continue; fi
  if others_busy; then sleep 30; continue; fi
  ok=1
  for _ in 1 2 3; do
    flock -n "$LOCKF" -c true || { ok=0; break; }
    sleep 10
  done
  [ "$ok" = 1 ] && break
  log "锁还在别人手里（或余温未散）⇒ 再等 30s"
  sleep 30
done

log "板窗空出来了 ⇒ 交棒 ncu_ul_1223.sh"
for try in 1 2 3; do
  bash "$P/tools/ncu_ul_1223.sh"; RC=$?
  [ "$RC" != 4 ] && break
  log "ncu 脚本说锁被占（rc=4）⇒ 第 $try 次重试，等 60s"; sleep 60
done
log "ncu 收摊 rc=$RC；产物在 $OUT"
exit $RC
