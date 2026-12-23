#!/bin/bash
# qchain_diag_1223.sh —— 诊断棒的**串行队列**：交付臂退场 → nsys 一棒 → ncu 补采一棒，全程只有一条队列在场上。
#
# 为什么需要它（12-23 19:3x 实测死锁，烧掉 2.5h 板窗）：
#   并行起三枚"等窗 watchdog"时，三者的等待条件成了**环**：
#     dlarm.others_busy 里含 ncu_both → 等 ncu_both 退场
#     ncu_both.MAIN_PID = prof39lk    → 等 prof39lk 退场
#     prof39lk.UPSTREAM 含 dlarm      → 等 dlarm 退场
#   ⇒ 三枚 watchdog 都在 sleep 30 里活着，**没有一棒真的在跑卡**，却谁都过不了 others_busy。
#   ncu_both_1223.sh 头部注释早就写过同族事故（"三棒互等，整晚一棒都没跑"），
#   但 others_busy 这类"看场上有没有别人"的判据天生**把排队者也当成占用者**：
#   只要允许并行排队，环就可能重新长出来。
#   ⇒ 结构性修法：**只允许一条串行队列**。等待者不常驻场上 ⇒ others_busy 无从自锁；
#     顺序改由"父进程串行 fork/wait"表达，而不是由 pid 依赖表达。
#
# 三条纪律：
#  1) **不抢卡**：起跑前先等 DLARM_PID 退场；两棒之间靠 bash 前台串行，不并行。
#  2) **不改判据**：两棒子脚本内部的 freq 锁/clock_guard/flock/身份守卫一个都不动，
#     本脚本只负责"什么时候叫它们"。UPSTREAM/MAIN_PID 传**已退场**的 dlarm pid，
#     让子脚本的守卫快速短路而不是被绕过（守卫代码路径照跑）。
#  3) **顺序不许拍脑袋换**：交付臂（判分）> nsys（帧内时间线）> ncu（独占重放 roofline）。
#     ncu 独占重放会改时钟口径，放最后；且它答的是"单核 roofline"，不参与交付判分。
set -uo pipefail
P=${P:-$HOME/wzong/workspace/airan}
DLARM_PID=${DLARM_PID:?必须传交付臂 dlarm1980_1223.sh 的真实 pid}
MAXWAIT_H=${MAXWAIT_H:-16}
DEADLINE=$(( $(date +%s) + MAXWAIT_H * 3600 ))
K=${K:-39}
TAG=${TAG:-zP${K}lk_n1}
DL_RE=${DL_RE:-'fused_post_rm_scrambling|restructure_rate_matching_output|descrambleKernel|bfwMmseCoefComp'}
log() { echo "$(date -u +%FT%TZ) [QCHAIN] $*"; }

log "待命：等交付臂 pid=$DLARM_PID 退场（上限 ${MAXWAIT_H}h）。本脚本**不并发起第二棒**，避免 others_busy 成环。"
while kill -0 "$DLARM_PID" 2>/dev/null; do
  [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等交付臂超时 ⇒ 不采（板窗没空出来就别抢）"; exit 3; }
  sleep 30
done
log "交付臂已退场 ⇒ 第 1 棒 nsys（K=$K tag=$TAG；诊断轮不判分）"

UPSTREAM="$DLARM_PID" K="$K" TAG="$TAG" MAXWAIT_H=${MAXWAIT_H_CHILD:-6} \
  bash "$P/tools/prof39lk_1223.sh"
RC1=$?
log "第 1 棒 nsys 收摊 rc=$RC1 ⇒ 第 2 棒 ncu 补采其余下行核（SKIP_UL=1 LC=1，≈$(( 4 * 18 ))min）"

MAIN_PID="$DLARM_PID" SKIP_UL=1 LC=1 DL_RE="$DL_RE" MAXWAIT_H=${MAXWAIT_H_CHILD:-6} \
  bash "$P/tools/ncu_both_1223.sh"
RC2=$?
log "两棒结束（nsys rc=$RC1 / ncu rc=$RC2）⇒ 产物 runs31/$TAG/prof.sqlite、runs31/ncu_dl_1223/<核名>/"
exit $(( RC1 != 0 ? RC1 : RC2 ))
