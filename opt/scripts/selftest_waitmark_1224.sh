#!/bin/bash
# selftest_waitmark_1224.sh —— waitmark_1224.sh 的反例自检（毫秒级，不碰 GPU）
# 覆盖 12-24 那次"三条链互等成环、K=50 睡了 14 分钟"的四种边界：
#   新鲜标记 / 过期标记 / 坏标记 / 场上没人。
#
# ⚠ 两个必须记住的坑（都真踩过）：
# 12-25 加 ⑥b：队列入口壳（tools/enqueue_1224.sh 的 bash -c 包装）也算启动器——它的 cmdline 里
#   带着**下一棒**的脚本名，任何等空窗的棒次都会把它读成"有人在跑"，而它又在等那一棒退出 ⇒ 双向死等。
#
#   ① 假待命者的名字**运行时拼接**（FAKE_TOK="fake""w1224waiter"）：
#      写连续字面量的话，脚本里的 pkill 会顺带命中"正在生成/调用这个脚本的那条命令行"，把自己杀掉。
#   ② 上一世残留的假进程会让"新鲜标记"只盖住其中一枚 ⇒ 判成占卡 ⇒ 自检出**假 FAIL**。
#      ⇒ 每次开测前必须 pkill 清场。
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
WAITMARK_DIR=$(mktemp -d)/marks
export WAITMARK_DIR
# shellcheck disable=SC1091
source "$D/waitmark_1224.sh"
rc=0

FAKE_TOK="fake""w1224waiter"
PATT="$FAKE_TOK"
pkill -f "$FAKE_TOK" 2>/dev/null; sleep 0.4
setsid bash -c "exec -a 'bash tools/${FAKE_TOK}.sh' sleep 40" >/dev/null 2>&1 &
sleep 0.6
FAKE=$(pgrep -f "$FAKE_TOK" | head -1)
[ -n "${FAKE:-}" ] || { echo "FAIL 前提：造不出假待命者"; exit 1; }

t() { # t <名字> <期望 busy_rc>   （0=判占卡 / 1=判空窗）
  local name=$1 want=$2 got
  others_busy_marked "$PATT"; got=$?
  if [ "$got" = "$want" ]; then echo "PASS $name（busy_rc=$got）"
  else echo "FAIL $name：期望 busy_rc=$want 实得 $got"; rc=1; fi
}

# ① 旧行为对照：pgrep 只看"进程存在" ⇒ 一定看得见（这就是互等的根源）
pgrep -f "$PATT" >/dev/null && echo "PASS 前提：pgrep 看得见假待命者（旧 others_busy 必判占卡）" \
  || { echo "FAIL 前提"; rc=1; }
# ② 新鲜标记 = 它在睡觉 ⇒ 不许算占卡
printf '%s fresh\n' "$(date +%s)" > "$WAITMARK_DIR/pid-$FAKE.mark"
t "② 新鲜标记 ⇒ 不误判成占卡" 1
# ③ 标记过期 ⇒ 必须回到"判占卡"（宁肯多等，不许撞车）
printf '%s stale\n' "$(( $(date +%s) - WAITMARK_TTL - 50 ))" > "$WAITMARK_DIR/pid-$FAKE.mark"
t "③ 过期标记 ⇒ 仍判占卡" 0
# ④ 标记内容不是时间戳 ⇒ 最保守处理
printf 'not-a-timestamp\n' > "$WAITMARK_DIR/pid-$FAKE.mark"
t "④ 坏标记 ⇒ 按最保守判占卡" 0
# ⑤ 别的 pid 有新鲜标记，不影响对现存进程的判定
printf '%s ok\n' "$(date +%s)" > "$WAITMARK_DIR/pid-999999.mark"
t "⑤ 无关 pid 的标记不串味" 0
# ⑥ 标记 TTL 边界：正好 TTL 秒内算新鲜
printf '%s edge\n' "$(( $(date +%s) - WAITMARK_TTL + 5 ))" > "$WAITMARK_DIR/pid-$FAKE.mark"
t "⑥ TTL 之内 5 秒 ⇒ 仍算新鲜" 1
# ⑥b 队列入口壳：cmdline 里带着**别人家**的脚本名（ENQ_CMD 全文），自己一动不动在等上游 pid
#     ⇒ 它不碰 GPU（真互斥在 flock 上）。这条在 12-25 之前会判"有人在跑"，与上游互等到 MAXWAIT_H。
( exec -a "bash -c ENQ_CMD=bash_tools/${FAKE_TOK}.sh_nohup_bash_tools/enqueue_1224.sh" sleep 20 ) &
WRAP=$!
sleep 0.4
others_busy_marked "$FAKE_TOK"; got=$?
[ "$got" = 1 ] && echo "PASS ⑥b 队列入口壳（cmdline 带 enqueue_1224.sh）⇒ 不算占卡" \
  || { echo "FAIL ⑥b：busy_rc=$got ⇒ 队列入口壳又被读成有人在跑（互等成环的老坑复发）"; rc=1; }
kill $WRAP 2>/dev/null; sleep 0.3
# ⑦ 场上真没人 ⇒ 空窗
pkill -f "$FAKE_TOK" 2>/dev/null; sleep 0.6
t "⑦ 场上没人 ⇒ 判空窗" 1
# ⑧ 自己就是匹配者时不许自锁（待命者自己的 pid 要排除）
( exec -a "${FAKE_TOK}_self" sleep 3 ) &
SELF=$!
sleep 0.4
printf '%s self\n' "$(date +%s)" > "$WAITMARK_DIR/pid-$SELF.mark"
others_busy_marked "$FAKE_TOK"; got=$?
[ "$got" = 1 ] && echo "PASS ⑧ 待命中的自己 ⇒ 不自锁" || { echo "FAIL ⑧：busy_rc=$got"; rc=1; }
kill $SELF 2>/dev/null
pkill -f "$FAKE_TOK" 2>/dev/null
echo "----"
[ "$rc" = 0 ] && echo "selftest waitmark: 9/9 PASS" || echo "selftest waitmark: 有 FAIL"
exit $rc
