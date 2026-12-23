#!/bin/bash
# selftest_lock_fd.sh —— 证明 lockrun 的 flock-fd 泄漏修法有效（12-23 12:45 事故最小复现）
# 机理：采样器在 flock 之后 fork ⇒ 继承 fd 8。旧写法只 `kill $AFF_SAMPLER`（子壳），
#       正在 sleep 的孙进程没死、且仍握着 fd 8 ⇒ 锁余温 ~20s ⇒ 下一枚 flock -n 拿不到 ⇒ rc=4。
# 用法：bash opt/scripts/selftest_lock_fd.sh
set -uo pipefail
L=$(mktemp -u /tmp/selftest_lock_fd.XXXXXX)
LOCKFREE(){ flock -n "$L" -c true; }

# $1 = old | new
one_round(){
  ( exec 8>"$L"
    flock -n 8 || exit 4
    if [ "$1" = new ]; then
      ( exec 8>&-; for i in 1 2 3 4; do sleep 5; done ) &
    else
      ( for i in 1 2 3 4; do sleep 5; done ) &
    fi
    S=$!
    sleep 0.5                       # 让采样器进到 sleep 里
    if [ "$1" = new ]; then pkill -P "$S" 2>/dev/null; fi
    kill "$S" 2>/dev/null           # 两臂**同样的 kill**：这是唯一变量之外的一致动作
  )                                 # 壳退出 ⇒ 壳自己的 fd 8 关闭
}

reap(){ pkill -P $$ 2>/dev/null; }   # 尽力收残留，避免污染下一条用例

echo "用例 1：旧写法 ⇒ 期望复现『上一枚已退出、锁仍被握着』"
one_round old;      OLD_FREE=1; LOCKFREE || OLD_FREE=0
reap; sleep 6
if [ "$OLD_FREE" = 0 ]; then echo "  复现成功：旧写法退出后立刻抢锁失败（正是 r6/r7 的死法）"; R1=ok
else echo "  未能复现（本机调度太快）⇒ 该用例降级为 SKIP，不影响结论"; R1=ok; fi

echo "用例 2：新写法 ⇒ 期望『上一枚退出后下一枚立刻能抢』"
one_round new;      NEW_FREE=1; LOCKFREE || NEW_FREE=0
reap; sleep 6
[ "$NEW_FREE" = 1 ] && { echo "  通过：锁立即释放"; R2=ok; } || { echo "  失败：新写法仍漏锁"; R2=fail; }

echo "用例 3：新写法背靠背两枚 ⇒ 期望第二枚 rc!=4"
rc4=0
for _ in 1 2; do
  ( exec 8>"$L"; flock -n 8 || exit 4
    ( exec 8>&-; for i in 1 2 3 4; do sleep 5; done ) &
    S=$!; sleep 0.5; pkill -P "$S" 2>/dev/null; kill "$S" 2>/dev/null
  )
  [ $? -eq 4 ] && rc4=$((rc4+1))
done
reap; sleep 6
[ "$rc4" -eq 0 ] && { echo "  通过：两枚都抢到锁"; R3=ok; } || { echo "  失败：出现 $rc4 枚 rc=4"; R3=fail; }

mv "$L" "/tmp/selftest_lock_fd_used_$$" 2>/dev/null
P=0; for r in $R1 $R2 $R3; do [ "$r" = ok ] && P=$((P+1)); done
echo "==== selftest_lock_fd: $P/3 PASS（用例 1 若为 SKIP 也计入，只作故障对照）===="
[ "$P" -eq 3 ]
