#!/bin/bash
# =============================================================================
# ncu_dl_attr_1224.sh —— 给"还没被 ncu 看过"的**下行核**补归因档案（P3，用户 12-24：看 DL 的实际指令成本）
#
# 为什么是这几颗（全部来自 dl_p3_census_1224.py 对 runs31/zP50lk_n1（K=50 lock）与
#   zP39lk_n3（K=39 lock）两份 nsys 档案的普查，见 §5.5.21）：
#   fused_dl_rm_and_modulation 257.1µs/槽 —— **已有** ncu（E=64.33M inst / issue 71.7% ⇒ ISSUE）
#   crcDownlinkPdschCodeBlocksKernel  77.3µs/槽 × 7 枚/帧  ← DL 第 2 贵，**从没被 ncu 看过**
#   ldpc::ldpc_encode_in_bit_kernel   42.6µs/槽 × 7                              ← 下行发射侧，同上
#   crcDownlinkPdschTransportBlock    34.6µs/槽 × 7                              ← 与第 2 颗同一 obj（定律 1）
#   ch_est::windowedChEstPreNoDftSOfdm 115.6µs/槽 × 2                            ← UL 里唯一没归因的大块
#
# ⚠ 这一棒**没有任何门槛**：它是**归因**（回答"贵在哪"），不是判据（判生死走 ncu_gate_1224.py）。
#   所以产物一律打 DIAGNOSTIC_DO_NOT_SCORE.txt —— 谁把这里的数据当成 PASS/FAIL 证据就是口径错。
#   基线 = **E 交付臂**（不动任何库；禁止指向候选库，候选的归因走 c4ncu_1224.sh）。
#
# 用法：setsid nohup bash opt/scripts/ncu_dl_attr_1224.sh >>runs31/ncu_dl_attr_1224.log 2>&1 </dev/null &
#       UPSTREAM="<pid>"  ARMS 用 KNAMES 覆盖
#
# ⚠ 档位与 vectors 文件的对应关系（12-24 18:1x 踩过：这一棒整棒空手，四个目录只有说明文件）：
#   缺省 `VECTORS_K=39` 指的是**另一份树**里的 `acar/testBenches/perf/vectors-39.yaml`
#   （`prof39lk_1223.sh:31` 就是显式指过去的），而 `ncu_ul_1223.sh` 的 VECROOT 缺省是
#   `E2/acar/testBenches/perf` —— **那份只有 49/50**。于是每次都在拿到板锁**之后**才
#   在 `ncu_ul_1223.sh:60` 报"缺 vectors-39.yaml" exit 2：白拿四次锁、白改四次时钟、四次空采。
#   ⇒ 现在缺省改成 **VECTORS_K=50**（与 §5.5.21 表 B 的普查口径、以及 c4/c6 归因门的
#     grid.y=50 同档），并在**抢锁之前**先做文件存在性预检。
#     要回到 39 档：`VECTORS_K=39 VECROOT=$P/acar/testBenches/perf` 两个一起给，缺一不可。
# =============================================================================
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/waitmark_1224.sh"
WAIT_ID=ncudlattr
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
LIBE=${LIBE:-$P/libs/E}
VK=${VECTORS_K:-50}
VECROOT=${VECROOT:-$P/E2/acar/testBenches/perf}
LC=${LC:-2}
# "空格分隔的 KNAME"；用 || 分隔是因为 KNAME 自己就带空格的情况这里没有，但核名里有 :: 和 <>
KNAMES=${KNAMES:-"crcDownlinkPdschCodeBlocksKernel ldpc_encode_in_bit_kernel crcDownlinkPdschTransportBlockKernel windowedChEstPreNoDftSOfdm"}
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/ncu_dl_attr_1224.log
UPSTREAM=${UPSTREAM:-}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-24} * 3600 ))
# ⚠ 名单里不许有本棒自己的名字（pgrep 自匹配）
PATT_BUSY='lkqueue2_1223\.sh|lkfinal2_1223\.sh|f13chain_1224\.sh|f1gate2_1224\.sh|f13k50_1224\.sh|c4ncu_1224\.sh|c4onboard_1224\.sh|goldlk_122[3]\.sh|probe1980_1223\.sh|dlarm1980_122[3]\.sh|qchain_diag_122[3]\.sh|lockrun_1223\.sh|ncu_ul_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [ATTR] $*" | tee -a "$OUTLOG"; }
others_busy() { others_busy_marked "$PATT_BUSY"; }
wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起"; return 3; }
    waitmark_self; waitmark_touch "$PATT_BUSY"
    for pid in $UPSTREAM; do kill -0 "$pid" 2>/dev/null && { sleep 60; continue 2; }; done
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
    [ "$ok" = 1 ] && return 0
    sleep 30
  done
}
[ -f "$LIBE/libcuphy_ldpc.so" ] || { echo "缺 $LIBE ⇒ 不起（归因必须钉在交付臂上）"; exit 2; }
# 抢锁**之前**的预检：vectors 不在就别去占板窗（12-24 那四次空采的直接修法）
[ -f "$VECROOT/vectors-$VK.yaml" ] || {
  echo "缺 $VECROOT/vectors-$VK.yaml ⇒ 不起。要么换 VECTORS_K（E2 那份只有 49/50），" \
       "要么把 VECROOT 指到含该文件的那份树（如 \$P/acar/testBenches/perf 含 36/38/39/40/50）"; exit 2; }
log "开跑：E 交付臂归因，K=$VK，LC=$LC，核名单=$KNAMES（**无门槛**，产物 DIAGNOSTIC_DO_NOT_SCORE）"
for K in $KNAMES; do
  wait_window || { log "$K：等不到空窗 ⇒ 不起"; break; }
  OUT=$P/runs31/ncu_attr_${K}
  log "$K：ncu 采集 → $OUT"
  flock "$LOCKF" -c "HOLDS_LOCK=1 LIBDIR=$LIBE KNAME=$K LC=$LC OUT_DIR=$OUT GPU_ID=$GPU_ID VECTORS_K=$VK VECROOT=$VECROOT bash $P/tools/ncu_ul_1223.sh" 2>&1 | tee -a "$OUTLOG"
  RC=${PIPESTATUS[0]}
  # 归因档案不是评分档案，明写出来，别让下游把它当分数读
  echo "补记（12-24 ncu_dl_attr）：E 交付臂归因采集 rc=$RC；本目录不参与任何 PASS/FAIL 判定" \
    >> "$OUT/DIAGNOSTIC_DO_NOT_SCORE.txt" 2>/dev/null
  log "$K：采集 rc=$RC"
done
log "收摊。下一步：把这些目录喂给 dl_p3_census_1224.py --ncu E_<核>=<目录>/sol_raw.csv[:核名]"
