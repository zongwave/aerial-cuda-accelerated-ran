#!/bin/bash
# goldlk_1223.sh —— 在 **lgc1980 口径**下补一次位级 golden（`--enable_ref_check`），并自动判定。
#
# 为什么必须补这一枚（12-23 15:4x）：主口径当天从 boost 切到 CMCC yaml 自带的 `freq: 1980`
# （用户批准："可以按照 cmcc 测试配置里锁定频率"）。而盘上**全部** golden 档案
# （cloneE_k50_rc / cloneE2_golden_k50 / cloneE2_golden_k49）都是 `lock_clocks=0` 的 boost 轮。
# 数值上锁频不改 kernel 的确定性输出，所以那批 PASS 在**算术上**仍然成立；但"位级一致"这句话
# 现在靠的是**推断**而不是主口径下的**档案**——交付评审要的是后者。
# 顺带把位级判定从"某只 shell 里的一条 grep"升级成 `check_golden_run.py`（单一事实源 + 14 例自检）。
#
# 三条纪律：
#  1) **不抢卡**：等窗条件和 ncu_watch_1223.sh 一样——主链 pid 退 + 场上无编排/bench/ncu 残留
#     + flock 连击 3 次（每次隔 10s，排掉"锁余温"）。12-23 08:43 那次双跑把两边都废了。
#  2) **档位不拍脑袋**：K 取探针实测的最高通过档（probe1980_1223.tsv 里 PASS 的最大 K），
#     一个 PASS 锚点都没有 ⇒ 不起 golden（拿一个已知跑不过的档做位级验收没有意义，
#     而且 golden 单轮 ~70min，占的是别人做容量轮的板窗）。人工指定用 GOLDK= 覆盖。
#  3) **判定不自己发明**：起轮走 lockrun_1223.sh（锁频 + bench 身份守卫 + flock + 亲和性取证），
#     判定走 check_golden_run.py（G1..G5，含硬门 D 的两条腿）。
set -uo pipefail
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
MAIN_PID=${MAIN_PID:-3911140}        # lkfinal2 主链；它退了才轮到探针/ncu 收尾
NCU_PID=${NCU_PID:-4068687}          # ncu_watch_1223.sh：必须等它**连同 ncu 一起收摊**再动
                                  # ⚠ 只等主链会撞车：主链一退，ncu_watch 正处在
                                  # "flock 连击 3 次⇒立刻起 ncu"的节奏里，两个 watcher
                                  # 在同一把锁的间隙里抢，谁赢都可能把对方测脏。
LOCKF=/tmp/gpu${GPU_ID}.flock
TSV=$P/runs31/probe1980_1223.tsv
YAML=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
OUTLOG=$P/runs31/goldlk_1223.log
PW=$(cat $HOME/.sudo_pw)
EXPECT_CLOCK=${EXPECT_CLOCK:-lgc1980}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-10} * 3600 ))
# 场上"别人"的形状。⚠ 这里**不能**出现本脚本自己的文件名，否则 pgrep 会把自己算成忙碌
# （同一个坑在 pkill/pgrep 上踩过三次）；goldlk 由下面 grep -v 单独排除。
PATT='lkfinal2_1223\.sh|lkqueue2_1223\.sh|probe1980_1223\.sh|ncu_ul_1223\.sh|lockrun_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
# 交付容量臂也算"别人"（同上：字面量与正则不同形，不会自匹配）
# ⚠ 只算**上游**（ncu 那一棒）；**不能**把下游的 dlarm 算进来——dlarm 天生在等 goldlk，
#    算进来就是"下游把上游堵死"的环（12-23 16:5x 三棒互等整晚的成因）。
PATT_BUSY="$PATT|ncu_both_122[3]\.sh"

log() { echo "$(date -u +%FT%TZ) [GOLDLK] $*"; }
others_busy() {
  pgrep -af "$PATT_BUSY" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -v 'goldlk_1223' | grep -q .
}
pick_k() {     # 探针实测最高 PASS 档；没有 PASS 锚点 ⇒ 空
  [ -f "$TSV" ] || { echo ""; return; }
  awk -F'\t' '{gsub(/[^0-9]/,"",$2); st=$3; if (st ~ /PASS/ && $2+0>k) k=$2+0} END{if (k>0) print k}' "$TSV"
}

log "待命：等主链 pid=$MAIN_PID + ncu_watch pid=$NCU_PID 双双退场 + 场上无编排/bench/ncu + 锁连击 3 次（上限 ${MAXWAIT_H:-10}h）"
while :; do
  [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起 golden（宁可不测也不抢卡）"; exit 3; }
  kill -0 "$MAIN_PID" 2>/dev/null && { sleep 30; continue; }
  kill -0 "$NCU_PID" 2>/dev/null && { sleep 30; continue; }
  others_busy && { sleep 30; continue; }
  ok=1
  for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
  [ "$ok" = 1 ] && break
  log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
done

K=${GOLDK:-$(pick_k)}
if [ -z "$K" ]; then
  log "探针还没有**实测 PASS 锚点**（$TSV 里没有 PASS 行）⇒ 不起 golden。"
  log "  要么等探针出锚点，要么人工指定：GOLDK=<档位> bash $0"
  exit 6
fi
TAG=${TAG:-zG${K}lk_g1}
log "板窗空出来了 ⇒ 起 K=$K 的 lgc1980 golden（tag=$TAG，约 70~100min：ref_check 每 slot 多 ~3.6s）"
KEEP_LOCK=0 GPU_ID=$GPU_ID bash "$P/tools/lockrun_1223.sh" golden "$YAML" "$K" "$TAG" "$P/libs/E" <<<"$PW"
RC=$?
log "golden 收摊 rc=$RC ⇒ 判定（判据只在 check_golden_run.py 里，本脚本不复制任何门）"
# 只判一次：跑两遍等于给同一枚档案两个可能互相矛盾的结论（clock_audit 的教训，12-23 14:4x）
V=$(python3 "$P/tools/check_golden_run.py" "$P/runs31/$TAG" --expect-clock "$EXPECT_CLOCK" 2>&1)
VR=$?
{ echo "---- $(date -u +%FT%TZ) tag=$TAG K=$K run_rc=$RC verdict_rc=$VR"
  printf '%s\n' "$V"
} >> "$OUTLOG"
printf '%s\n' "$V"
log "完成 ⇒ 档案在 $P/runs31/$TAG；判定日志 $OUTLOG（verdict_rc=0 才是主口径位级通过）"
exit $VR
