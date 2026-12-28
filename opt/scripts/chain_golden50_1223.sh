#!/bin/bash
# chain_golden50_1223.sh —— 等 GPU#4 的计时队列收摊，然后自动补**那一次"干净的 K=50 golden"**。
#
# 为什么要这个脚本（不是偷懒，是排序问题）：
#   K=50 要成为交付档，位级门槛得有一份**自洽**的档案 —— 现在盘上那次 K=50 golden
#   （runs31/cloneE_k50_rc）写着 `[ref_check 50 cells] PASS`，同一份 so_attr 又写着
#   `!!! GPU_GUARD_FAIL … other=[两个别的 uuid]`。逐 PID 归因已经做完了（见
#   patches_mig31/cloneE_k50_golden/attribution.txt：那两个 PID 是我自己 13:36~14:07 在
#   index 2 / index 1 上起的两枚探针，本 run 自己的 bench 全程只有 PID 3357703 且在 index 4）
#   ⇒ **PASS 站得住**，但"作废"两个字留在档案里，交付评审时说不清。所以要重跑一次 `other=[]` 的。
#   而 golden 单轮 ≈70min，现役 v3 队列把**等锁也算进 timeout 预算** ⇒ 插队 = 白烧它一个安静窗口
#   （昨天 zA_r2 就是这么死的）⇒ 只能排在它后面。07:1x UTC 没人守着 ⇒ 写成脚本自动接。
#
# 纪律：这里**不复制任何门**。起 golden 前 clone_repro_golden.sh 自己还要过
#   三道断言（裸源树 / 输入指纹 / 不带优化开关）+ 插队守卫 + /tmp/gpu4.lock。
#   本脚本只干两件事：等"队列收摊"、叫 golden；被守卫挡住就隔 30min 再叫，绝不硬抢。
set -uo pipefail
P=$HOME/wzong/workspace/airan
LOG=${LOG:-$P/logs/capq1222f.log}
QPID=${QPID:-4173697}          # 现役 v3 队列主进程（ppid=1 那个；它 fork 的同名子 shell 不算）
K=${K:-50}
MAXH=${MAXH:-20}
end=$(( $(date +%s) + MAXH*3600 ))
log() { echo "$(date -u '+%F %T') [CHAIN50] $*" >&2; }
# 位级判据（12-28 收紧，见 opt/notes/golden_gate2_prereg_1228.md）：原来这里是
#   `has_pat "ref_check $K cells] PASS" && has_pat "other=[]"` —— 子通道与运行时 .so 一个字没核。
GVR=$P/tools/golden_verdict_repo_1228.sh
[ -f "$GVR" ] || { echo "缺 $GVR ⇒ 位级判据不能是通配，不起"; exit 2; }
. "$GVR"
queue_gone() {                 # 收摊 = 主进程没了 **且** 没有任何 capq 进程
  [ -d "/proc/$QPID" ] && return 1
  pgrep -f "capq1222[a-z]*\.sh" >/dev/null 2>&1 && return 1
  return 0
}
log "待命：等队列收摊（LOG=$(basename "$LOG") QPID=$QPID 上限 ${MAXH}h）；收摊后起 K=$K golden"
while [ "$(date +%s)" -lt "$end" ]; do
  if grep -qE "CAPQ1222[F-G]_(DONE|ABORTED)" "$LOG" 2>/dev/null; then
    log "日志里见到收摊标记：$(grep -hE 'CAPQ1222[F-G]_(DONE|ABORTED)' "$LOG" | tail -1)"
  fi
  queue_gone && { log "队列已收摊（进程消失且无 capq 进程）"; break; }
  sleep 60
done
queue_gone || { log "等到 ${MAXH}h 上限队列还没收摊 ⇒ 不起 golden，退出 9（宁可空手也不抢卡）"; exit 9; }

rc=7; n=0
while [ "$(date +%s)" -lt "$end" ]; do
  n=$((n+1))
  log "第 $n 次尝试：K=$K 干净 golden（约 70min，走仓库自带壳 + 仓库默认值）"
  TAG=cloneE2_golden_k$K K=$K bash "$P/tools/clone_repro_golden.sh" "$K"
  rc=$?
  [ "$rc" != 7 ] && break
  log "被插队守卫挡住（rc=7 ⇒ 有 capq 队列在跑）⇒ 30min 后再试，绝不硬抢"
  sleep 1800
done
log "golden RC=$rc —— 结论看 $P/runs31/cloneE2_golden_k$K/summary.txt"
[ -f "$P/runs31/cloneE2_golden_k$K/summary.txt" ] && sed 's/^/    /' "$P/runs31/cloneE2_golden_k$K/summary.txt" >&2
# 判定 = 机械六件 R1~R6（`golden_verdict_repo_1228.sh`）。原来这两行 has_pat 是前缀匹配 +
# 只看 other=[]，三条子通道和 provenance 里那两颗 .so 一个字都没核 ⇒ 已换掉，负控见
# opt/scripts/selftest_golden_verdict_repo_1228.sh（同一枚桩喂旧判据确实放行）。
D=$P/runs31/cloneE2_golden_k$K
if [ ! -d "$D" ]; then
  log "⚠ 轮目录压根不存在（$D）⇒ 没有档案可判，别报成功"; [ "$rc" = 0 ] && rc=8
else
GVR_RC=0
golden_verdict_repo "$D" "${WANT_CLONE_SO:--}" "$K" "${WANT_CLONE_HEAD:-}" "${WANT_CLONE_BENCH:-}" \
  >> "$D/verdict_golden.txt" 2>&1 || GVR_RC=$?
sed 's/^/    /' "$D/verdict_golden.txt" >&2
case $GVR_RC in
  0) log "✅ 这次是**自洽的** K=$K 位级档案（R1~R6 全过）⇒ 可以进交付包（记得把 $D 落进 silicraft，md+pdf 同 commit）" ;;
  6) log "⚠ 位级跑通但**身份未定**（没给 WANT_CLONE_SO）⇒ 别写进交付包，先补在册臂指纹再判一次" ;;
  *) log "⚠ 位级门不过（rc=$GVR_RC）⇒ 别当交付级证据，看 $D/verdict_golden.txt 与 $D/run.log"
     [ "$rc" = 0 ] && rc=8 ;;
esac
fi
exit $rc
