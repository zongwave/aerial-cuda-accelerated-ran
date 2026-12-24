#!/bin/bash
# f1gate2_1224.sh —— 把 S1「F1 归因门」欠的那一次**同口径**复采补上，并用硬判器下结论。
#
# 起因（12-24 04:0x 复盘，全部有档案）：
#   ① 判据写的是绝对数 `inst_executed ≤ 5.6e7`，但基线档案 grid=(152,**39**,1)、
#      复采臂 `ncu_ul_1223.sh` 默认 `VECTORS_K=50` ⇒ 两侧小区数不同 = 干的活不同，**绝对数不可比**；
#   ② `f13chain_1224.sh` 的 S1 只看 ncu 的 shell rc，**从没把两个数比过**（F1NCU_OK 恒为 1）；
#   ③ 更早的 `f1gate_1223.sh` 因为按"第二行=数据"读 ncu csv（第二行其实是**单位行**），
#      打出 `inst_executed=NA` 就走了 ⇒ NA 被当成放行。
#   现在三处都由 `tools/ncu_gate_1224.py` 兜住（grid 不等 rc=4 / NA rc=3 / 数值不过 rc=1）。
#
# 为什么补 **E@K=50** 而不是补 F1@K=39：F1 那枚档案（`runs31/ncu_dl_f1`）本来就在 K=50 上采好了，
#   只补 E 一侧少烧一次 ncu；而且两侧都落在交付 yaml 的默认档上，以后每次复采都长同一个样子。
#
# 判据（**预登记**，出数前写死，不许事后挪）：
#   同一枚 `fused_dl_rm_and_modulation<0>`、同一 grid、`lgc1980`：
#     inst_executed(比) ≤ 0.8706（= 原 5.6e7 / 64,330,656 那条"至少削 12.9%"）
#     sm__inst_executed_pipe_lsu < 85%（反噬门）
#     局部溢出请求 = 0
#   ⇒ 判定**只认 `ncu_gate_1224.py` 的退出码**，本脚本内不复制、不改写任何门槛。
#   rc=0 ⇒ F1 归因门过（可进组合臂容量轮的干净对照）；rc≠0 ⇒ F1 到此为止，组合臂里那份"可能有的 F1 收益"必须按未知处理。
#
# 待命规矩（老三条）：板窗串行 —— 等 f13chain(pid 见 UPSTREAM) 收摊 + 场上没有别人的 bench/ncu
#   + 连续三次 flock 探空 ⇒ 才起跑；不常驻占锁。等到上限（默认 10h）就放弃，宁可不测也不抢卡。
set -uo pipefail
# 待命者心跳：见 waitmark_1224.sh 头部（12-24 三条链互等成环、K=50 睡了 14min 的教训）
source "$(dirname "${BASH_SOURCE[0]}")/waitmark_1224.sh"
WAIT_ID=f1gate2
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
UPSTREAM=${UPSTREAM_PID:-135689}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-10} * 3600 ))
LOCKF=/tmp/gpu${GPU_ID}.flock
OUT=$P/runs31/ncu_dl_e50
LOG=$P/runs31/f1gate2_1224.log
# ⚠ 名单里不许出现本脚本自己的名字（pgrep 自匹配踩过三次）
PATT='f13chain_1224\.sh|lkqueue2_1223\.sh|lkfinal2_1223\.sh|lockrun_1223\.sh|goldlk_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [F1G2] $*" | tee -a "$LOG"; }

busy() { others_busy_marked "$PATT"; }
log "待命：等上游 pid=[$UPSTREAM] 全部收摊 + 空窗（上限 ${MAXWAIT_H:-10}h）"
while :; do
  [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 放弃本棒（不抢卡）"; exit 3; }
  # 12-24 改：UPSTREAM 支持**多个 pid**（原来只认一个 ⇒ 场上第三条链 f13k50 起 bench、
  #   把时钟 -rgc 回 boost 时本脚本看不见它，会撞进别人正在跑的轮次里）。
  _up_alive=0
  for _pid in $UPSTREAM; do kill -0 "$_pid" 2>/dev/null && _up_alive=1; done
  waitmark_touch "upstream-alive:[$UPSTREAM]"
  [ "$_up_alive" = 1 ] && { sleep 30; continue; }
  waitmark_touch "waiting-window"
  busy && { sleep 30; continue; }
  ok=1; for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
  [ "$ok" = 1 ] && break
  log "锁还在别人手里 ⇒ 再等 30s"; sleep 30
done

log "起 E 臂 ncu 复采：K=50 / KNAME=fused_dl_rm_and_modulation / LC=2 ⇒ $OUT"
LIBDIR=$P/libs/E VECTORS_K=50 KNAME=fused_dl_rm_and_modulation LC=2 OUT_DIR="$OUT" GPU_ID="$GPU_ID" \
  bash $P/tools/ncu_ul_1223.sh >> "$LOG" 2>&1
RC=$?
log "E 臂复采 run_rc=$RC"
[ "$RC" = 0 ] || { log "复采不过 ⇒ 归因门维持未评定（不猜）"; exit 4; }

V=$(python3 $P/tools/ncu_gate_1224.py --base "$OUT" --cand "$P/runs31/ncu_dl_f1" \
      --kernel fused_dl_rm_and_modulation --max-inst-ratio 0.8706 --max-lsu 85 --require-no-spill 2>&1)
VR=$?
{ echo "---- $(date -u +%FT%TZ) S1' F1 归因门（同口径 K=50）gate_rc=$VR"; printf '%s\n' "$V"; } >> "$LOG"
printf '%s\n' "$V" | tee -a "$LOG"
if [ "$VR" = 0 ]; then
  log "**S1' 通过 ⇒ F1 的归因门在同口径下成立**（组合臂容量轮可作干净对照）"
else
  log "**S1' 不过（rc=$VR）⇒ F1 判死；已跑的 K=39 组合臂数字里 F1 的贡献按未知处理**"
fi
exit $VR
