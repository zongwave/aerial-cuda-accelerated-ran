# =============================================================================
# xpair_gate_1228.sh —— 同窗配对批次的"开门"口径（被 xshell_pair_1228.sh source）
#
# 为什么单独成件：这道门是**判据的一部分**（预登记 §1 的开门三件 + Q5 的 90 分钟相邻线），
# 不是随手写的 sleep 循环。单独成件才能被 selftest_xshell_gate_1228.sh 直接 source 单测
# （先例：tools/clock_gate_1228.sh / nbr_ctl_1228.sh 都是被 source 的门件）。
#
# 三条口径，一条都不能少：
#   ① 两壳同一道 load5 门：阈值 LOADMAX 与仓库壳 cap_repoN_1223.sh 的 QMAX 缺省同值（26）。
#      12-28 abort1228a 就是栽在"只有仓库壳有这道门"上 ⇒ own 在 35 起跑、repo 只能等 22 起跑，
#      配对差 Δ 会把宿主负载差读成壳差（正文 fork §5.5.107）。
#   ② 连续安静才算窗口：load5 本身是 5 分钟滑动平均，单次过线常常只是一次短暂下探；
#      四发要连跑约 2.5h，为一次下探起跑等于自己制造"第 2 发等不到门"的作废批。
#      故要求连续 QUIET_MIN 分钟都在阈值之下才开门，中途破线计数归零。QUIET_MIN 的缺省由实测分布定（见下）；
#      "别人在跑分"与"锁在别人手里"同样算扰动（quiet_reset），不许他们的收摊时刻直接变成我们的起跑时刻。
#   ③ Q5 相邻线：预登记写死相邻两发起跑间隔 >90min ⇒ 整批作废。既然破了就已经破了，
#      继续跑只是把板窗烧在注定作废的发数上 ⇒ 起跑前先量，破了直接放弃整批。
#
# 可测性：三个注入点 —— LOAD_SRC（打印一个 load 数的命令）、now_epoch（时间源）、
# gate_sleep（等待动作，单测里换成 no-op）。真机一律不设。
# =============================================================================
LOADMAX=${LOADMAX:-26}
# QUIET_MIN 的缺省值不是拍的，是量出来的（12-28 拉板端 33 支轮次的 loadprofile.txt 共 2406 个
# 约 30s 一格的 load5 样本统计：连续 <26 的段共 300 段，中位 0.5min，**最长 8.6min**，
# ≥2min 有 56 段、≥5min 只有 10 段、≥10min 一段都没有）。缺省写 10 的代价不是"严一点"，
# 而是**这道门永远不开**——12-28 15:0xZ 那一批就是这么卡住的，所以缺省回到 2min：
# 它足以挡掉"单次采样刚好掉线"的那种起跑，又落在这台机器实际给得出的范围里。
# 注意这批样本大多取自我方 bench 正在跑的时候（bench_self=1，我方 16 线程绑核本身会抬高 load5），
# 所以"安静时段实际能安静多久"只会比这张表更好，不会更差；42 个起跑前样本的中位是 23.96。
QUIET_MIN=${QUIET_MIN:-2}
Q5_ADJ_MIN=${Q5_ADJ_MIN:-90}
QUIET_SINCE=0

now_epoch() { date +%s; }
gate_sleep() { sleep "${1:-30}"; }

load5_now() {
  if [ -n "${LOAD_SRC:-}" ]; then "$LOAD_SRC"; else awk '{print $2}' /proc/loadavg; fi
}
# 严格小于：load5 恰等于 LOADMAX 也算不过（与 cap_repoN 的 `exit !(l<q)` 同一条式子）
load_ok() { awk -v l="$(load5_now)" -v q="$LOADMAX" 'BEGIN{exit !(l<q)}'; }

# quiet_reset：把"别人在跑分"或"锁在别人手里"也算成扰动，安静计数归零。
# 为什么要有这一条：QUIET_SINCE 只在 load5 破线时归零的话，别人连跑两小时分那一刻
# 计数还停在两小时之前 ⇒ 他一收摊我们就立刻开门，等于没等（与"连续安静"的本意相反）。
quiet_reset() { QUIET_SINCE=0; }

# quiet_ready ⇒ 0 = 已连续安静满 QUIET_MIN 分钟；回 1 时顺带说明现在在累计到几分
quiet_ready() {
  local now
  now=$(now_epoch)
  if ! load_ok; then
    [ "$QUIET_SINCE" != 0 ] && QUIET_SINCE=0
    return 1
  fi
  [ "$QUIET_SINCE" = 0 ] && QUIET_SINCE=$now
  awk -v n="$now" -v s="$QUIET_SINCE" -v m="$QUIET_MIN" 'BEGIN{exit !((n-s)>=m*60)}'
}
# 连续安静的分钟数（只为印话术，不参与判定）
quiet_minutes() {
  local now=$1
  [ "$QUIET_SINCE" = 0 ] && { echo "0"; return; }
  awk -v n="$now" -v s="$QUIET_SINCE" 'BEGIN{printf "%.1f",(n-s)/60}'
}
# q5_line_ok <上一发起跑 epoch>：还在 90 分钟线内 ⇒ 0；上一发传 0（第一发）⇒ 恒 0
q5_line_ok() {
  local prev=${1:-0}
  [ "$prev" = 0 ] && return 0
  awk -v p="$prev" -v n="$(now_epoch)" -v m="$Q5_ADJ_MIN" 'BEGIN{exit !((n-p)<=m*60)}'
}
q5_minutes_used() {
  local prev=${1:-0}
  [ "$prev" = 0 ] && { echo "0"; return; }
  awk -v p="$prev" -v n="$(now_epoch)" 'BEGIN{printf "%.1f",(n-p)/60}'
}
