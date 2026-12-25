#!/bin/bash
# =============================================================================
# k49repro_1225.sh —— **交付档 K=49 在当前臂 / 当前壳 / 当前判分器下的当代容量档案**（F13 ×2 轮）
#
# 为什么要这一棒（两个理由，第二个更要紧）：
#  1) 验收缺口：交付档写的是 K=49(boost)，但 `.31` 上 K=49 只有 12-23 那一枚
#     `cloneRepo_k49_r1`（`so=639ca66a+e5db91ea`、`cfg_eff=36b728c0` 用的是 `cmcc_k49.yaml`），
#     **既不是现交付臂 `libs/F13`=81814e3a+fb83ddf9，也不是这批一直在用的冻结件**
#     （`pp54_…K50_qH.yaml`=109695bd/有效 d50a4ff0，K 由命令行给）。
#     ⇒ "K=49 交付档在当前栈上仍然成立"这句话目前**没有当代档案**，只有口述。
#  2) 方法论缺口：现在 F13 同臂同壳只有 K=50 与 K=51 两个点，而 §5.5.44 已经实测到
#     **"斜率不是常数"**（换一批 K=50 档案，PUSCH1 斜率 +46.0→+38.9，18%）。
#     再加一个 K=49 ⇒ 同臂同壳同 yaml 得到**两段斜率**（49→50 与 50→51）⇒
#     "K≈52" 这种外推才有资格从"探针靶心"升级或降级。这直接服务目标里的"甚至更高"。
#
# 预登记判据（**此刻落盘，出数后不许改字**；判据一条都不在这里复制，全部转调仓内脚本）：
#   Q0 口径 = **boost**：每轮起跑前 `-rgc` 还原默认调频（与 K=49 历史档、K=50/K=51 全部证据同汇率）。
#      yaml = 冻结件 `pp54_a103_pool92_x_q56s36K50_qH.yaml`(109695bd) **逐字节不动**，K 由命令行给
#      （与 K=51/K=52 各腿同一做法 ⇒ 不与 CMCC 测试配置口径冲突）。
#   Q1 每轮硬条件 = `score_run.py` 内建门槛，一条不复制、不放宽、不在这里重写。
#   Q2 判定 = `score_run.py --need 2` 的 rc（两轮都达标且**同一指纹**才算数）。
#   Q3 位级：本腿**只补容量账**，不重跑 golden。F13 的位级由 `zG50f13_g1` 对**同一枚 .so** 背书；
#      历史 K=49 位级 `cloneE2_golden_k49` 是**旧库**背的书 ⇒ 引用时必须带着这句。
#   Q4 预言（写在看到任何"当前臂 @K=49"的数之前；基线 = F13 同壳 K=50 池化 max 减一段斜率，
#      斜率取 §5.5.44 两套口径的两端；**12-23 那枚旧库档案的数不作基线**，只是独立先验）：
#        PDSCH  max ≈339（带 **330~348**）      PUSCH1 max ≈1128（带 **1105~1150**）
#        PUSCH2 max ≈1068（带 **1035~1100**）  PRACH  max ≈304（带 **275~335**）
#      binding 预测 = **下行 PDSCH**，最差余量 ≈ +27~+45µs（K=50 实测 +25.8~+28.9，低一档小区理应更松）。
#   Q5 通过条件：**两轮都 PASS 且同指纹**（rc=0）。任一轮 FAIL ⇒ **立刻停**，
#      结论写"当前臂在 K=49 上没有复现交付档"（交付档理应比 K=50 松，FAIL 就是回归信号），
#      不许用"再跑一轮挑好的"来解释。
#   Q6 斜率一致性（这条是本棒的真正产出）：把 49→50 与 50→51 两段逐通道斜率并列。
#      任一通道两差相差 **>30%** ⇒ 记"斜率不稳"⇒ **K≥52 一律只认实测点，不许再外推**；
#      四条链两差都 ≤30% ⇒ 外推 K≈52 从"靶心"升为"可用的上限估计"。
#   Q7 本腿**不是**上限探针也不是换臂证据：只回答"交付档在当前栈上还在不在" + "斜率稳不稳"。
#
# 用法（.31；板窗一条 FIFO，加棒一律走 enqueue_1224.sh 接力，不插队）：
#   UPSTREAM="<队尾 pid>" MAXWAIT_H=12 ENQ_CMD="bash tools/k49repro_1225.sh" \
#     setsid nohup bash tools/enqueue_1224.sh >>runs31/enqueue_1224.log 2>&1 </dev/null &
#   演习（0 板窗、不碰锁不碰卡）：DRY=1 bash tools/k49repro_1225.sh
#   全流程演习：MOCK=1 bash tools/k49repro_1225.sh   # 走完轮次/判分/落 VERDICT，只是不起 bench
# 板时预算：2 × ~40min ≈ 80 分钟
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
LIB=${LIB:-$P/libs/F13}
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}
K=${K:-49}
ROUNDS=${ROUNDS:-2}
PFX=${PFX:-zK49f13}
WANT_SO=${WANT_SO:-81814e3a+fb83ddf9}
BENCHDIR=${BENCHDIR:-$P/bench_clone}
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/k49repro_1225.log
VERD=$P/runs31/k49repro_1225/VERDICT
PW=$(cat $HOME/.sudo_pw 2>/dev/null || echo "")
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-12} * 3600 ))
SETTLE=${SETTLE:-10}
# 待命者心跳 + 启动器降噪：见 waitmark_1224.sh 头部（12-24 三链互等 / 12-25 队列入口壳互等各一次）
# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/waitmark_1224.sh"
# ⚠ 名单里**不许**出现本脚本自己的名字 k49repro_1225.sh（pgrep -af 匹配整条 cmdline ⇒ 自匹配＝互等成环）
# ⚠ 同理也**别**指望名单里的名字只属于真在跑卡的人：下一棒的队列入口壳 cmdline 里带着 ENQ_CMD 全文
#    （12-25 就是被 `cap_repoN_1223.sh` 这个名字咬死的）⇒ others_busy 必须走 waitmark 的降噪版。
PATT_BUSY='c69k50cap_1225\.sh|k52probe_1225\.sh|k53probe_1225\.sh|cap_repoN_1223\.sh|k51chain_1225\.sh|f13k50_1224\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
MOCK=${MOCK:-0}
DRY=${DRY:-0}
log() { echo "$(date -u +%FT%TZ) [K49] $*" | tee -a "$OUTLOG"; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
others_busy() { others_busy_marked "$PATT_BUSY"; }   # 降噪版：跳过我的祖先前缀 / 启动器壳 / 新鲜心跳的待命者
rgc() { printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1; echo $?; }
md5_() { md5sum "$1" 2>/dev/null | awk '{print substr($1,1,8)}'; }

[ -s "$YAML" ] || { echo "缺冻结配置 $YAML ⇒ 不起"; exit 2; }
[ -f "$P/tools/run31.sh" ] || { echo "缺 $P/tools/run31.sh ⇒ 不起"; exit 2; }
[ -f "$LIB/libcuphy.so" ] && [ -f "$LIB/libcuphy_ldpc.so" ] || { echo "缺 $LIB ⇒ 不起"; exit 2; }
WANT_UUID=${WANT_UUID:-GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648}
HAVE_UUID=$(nvidia-smi -i "$GPU_ID" --query-gpu=uuid --format=csv,noheader 2>/dev/null | tr -d " ")
if [ "${HAVE_UUID:-}" != "$WANT_UUID" ]; then
  echo "GPU#$GPU_ID uuid=[${HAVE_UUID:-读不到}] ≠ [$WANT_UUID] ⇒ **不起**（锁键护不到真卡 = 绕开板窗互斥）"; exit 2
fi
CUR_A=$(md5_ "$LIB/libcuphy.so"); CUR_B=$(md5_ "$LIB/libcuphy_ldpc.so")
if [ "$CUR_A+$CUR_B" != "$WANT_SO" ] && [ "${FORCE:-0}" != 1 ]; then
  echo "$LIB 实测 so=$CUR_A+$CUR_B ≠ 期望交付臂 $WANT_SO ⇒ **不起**（换臂的数不可与交付档混比；确要跑请 FORCE=1 并写理由）"
  exit 2
fi

if [ "$DRY" = 1 ]; then
  echo "[DRY] 臂 $(basename "$LIB")=$CUR_A+$CUR_B K=$K 轮=$ROUNDS tag=${PFX}_r1..r${ROUNDS} yaml=$(basename "$YAML")($(md5_ "$YAML"))"
  echo "[DRY] 会等空窗（DEADLINE=+${MAXWAIT_H:-12}h）→ -rgc 还原 boost → 每轮 flock 跑 run31.sh cap → score_run.py --need $ROUNDS → 落 $VERD"
  echo "[DRY] 预登记 Q0~Q7 见脚本头部注释（出数后不改字）；预言 Q4：PDSCH 330~348 / PUSCH1 1105~1150 / PUSCH2 1035~1100 / PRACH 275~335"
  exit 0
fi

mkdir -p "$P/runs31/k49repro_1225"
log "计划：臂 $(basename "$LIB")=$CUR_A+$CUR_B  K=$K  轮=$ROUNDS  tag=${PFX}_r1..r${ROUNDS}  口径=boost"
log "      yaml=$(basename "$YAML")($(md5_ "$YAML")) 壳=run31.sh($(md5_ "$P/tools/run31.sh")) 判分=score_run.py($(md5_ "$P/tools/score_run.py"))"
log "      预登记判据 Q0~Q7 见脚本头（此刻已落盘，出数后不许改字）"
log "      Q4 预言：PDSCH 330~348 / PUSCH1 1105~1150 / PUSCH2 1035~1100 / PRACH 275~335；binding 预测=下行 PDSCH"

wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起（宁可不测也不抢卡）"; return 3; }
    others_busy && { sleep 30; continue; }
    lok=1
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { lok=0; break; }; sleep "$SETTLE"; done
    [ "$lok" = 1 ] && return 0
    log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
  done
}
unlock() {
  if [ "$MOCK" = 1 ]; then log "MOCK=1 ⇒ 不取锁、不碰调频（只给自检走全流程用）"; return 0; fi
  wait_window || return 3
  local now=$(q) r=$(rgc); sleep "$SETTLE"; local after=$(q)
  if [ "$r" = 0 ]; then log "还原默认调频（-rgc）rc=0；clocks.sm=${now}MHz → ${after}MHz（boost 口径）"
  else log "⚠ -rgc rc=$r ⇒ 可能不在 boost 上；判分器的时钟实测硬门会拆穿，别手改判据"; fi
  return 0
}
round() {
  local tag=$1
  if [ -s "$P/runs31/$tag/summary.txt" ]; then log "$tag 已有 summary.txt ⇒ **拒绝覆盖已到手档案**（换 tag 续跑）"; return 7; fi
  if [ "$MOCK" = 1 ]; then log "MOCK=1 ⇒ 本轮不起 bench"; return 0; fi
  flock "$LOCKF" -c "BENCHDIR=$BENCHDIR GPU_ID=$GPU_ID bash $P/tools/run31.sh cap $YAML $K $tag $LIB" 2>&1 | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}
# readout <tag> —— 四链 max/余量 + binding（Q4/Q5 都按这条读数判；读数崩 ≠ 不过，见 lessons ⑭）
readout() {
  python3 - "$P/runs31/$1" <<'PY' 2>&1 | tee -a "$OUTLOG"
import json, os, sys
BUD = {"PDSCH": 375.0, "PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0}
N = {"PDSCH": 28, "PUSCH1": 4, "PUSCH2": 4, "PRACH": 4}
BAND = {"PDSCH": (330.0, 348.0), "PUSCH1": (1105.0, 1150.0),
        "PUSCH2": (1035.0, 1100.0), "PRACH": (275.0, 335.0)}
d = sys.argv[1]
try:
    j = json.load(open(os.path.join(d, "result.json")))
except Exception as e:
    print("[Q4] %s: result.json 读不了（%s）⇒ 该轮无读数（**读数崩 ≠ 数值不达标**）"
          % (os.path.basename(d), e)); raise SystemExit(0)
keys = [k for k in j if k not in ("testConfig", "constraints") and isinstance(j[k], dict)]
merged = {}
for k in keys:
    for ch, v in j[k].items():
        if ch in BUD and isinstance(v, list):
            merged.setdefault(ch, []).extend([x for x in v if isinstance(x, (int, float))])
parts, worst = [], None
for ch in ("PDSCH", "PUSCH1", "PUSCH2", "PRACH"):
    a = [x for x in merged.get(ch, []) if x <= 1e5]
    if len(a) != N[ch]:
        parts.append("%s n=%d!=%d" % (ch, len(a), N[ch])); continue
    mx = max(a); mg = BUD[ch] - mx
    lo, hi = BAND[ch]
    inb = "在带内" if lo <= mx <= hi else "**出带**"
    parts.append("%s max=%.1f 余量%+.1f（预言带 %g~%g：%s）" % (ch, mx, mg, lo, hi, inb))
    if worst is None or mg < worst[1]:
        worst = (ch, mg)
print("[Q4] %s: %s" % (os.path.basename(d), " | ".join(parts)))
if worst:
    side = "上行" if worst[0].startswith("PUSCH") else ("下行" if worst[0] == "PDSCH" else "PRACH")
    print("[Q4] %s: binding = %s(%s) 最差余量 %+.1fµs（门槛 +15µs）"
          % (os.path.basename(d), worst[0], side, worst[1]))
PY
}

# ---- Q5：两轮容量 + 判分 ----
RC_RUN=0
unlock || { log "等不到空窗 ⇒ 不起（rc=3）"; exit 3; }
DONE=0
for i in $(seq 1 "$ROUNDS"); do
  tag="${PFX}_r$i"
  log "第 $i/$ROUNDS 轮 $tag（K=$K）起跑"
  round "$tag"; r=$?
  if [ "$r" = 7 ]; then log "$tag 已在档 ⇒ 计入"; DONE=$((DONE+1)); readout "$tag"; continue; fi
  if [ "$r" != 0 ]; then log "$tag rc=$r ⇒ 该轮没料，继续下一轮（不把工装失败念成判定）"; RC_RUN=1; continue; fi
  DONE=$((DONE+1)); readout "$tag"
done

TAGS=(); for i in $(seq 1 "$ROUNDS"); do TAGS+=("$P/runs31/${PFX}_r$i"); done
RF="$P/runs31/k49repro_1225/readout_verdict.txt"
python3 "$P/tools/score_run.py" --need "$ROUNDS" "${TAGS[@]}" >"$RF" 2>&1
VRC=$?
tee -a "$OUTLOG" <"$RF"
if [ "$VRC" = 0 ]; then
  log "Q5 判定：$(basename "${TAGS[0]}")..r$ROUNDS **$ROUNDS/$ROUNDS 同指纹 PASS** ⇒ 交付档 K=49 在当前臂/当前壳有当代容量档案"
else
  log "Q5 判定：**不达标**（score_run --need $ROUNDS rc=$VRC）⇒ 按 Q5：这是回归信号，停下报人，不许重跑挑好的"
fi
log "Q7 本腿只回答'交付档还在不在' + '斜率稳不稳'（Q6 的两段斜率对照在本地用 pdsch_pos_1225.py 算，不在这台机器上算）"
{ echo "k49repro_1225 verdict_rc=$VRC rounds=$DONE/$ROUNDS so=$CUR_A+$CUR_B K=$K yaml_md5=$(md5_ "$YAML") harness=$(md5_ "$P/tools/run31.sh") MOCK=$MOCK run_rc=$RC_RUN"
  echo "Q4 预言（出数前写）：PDSCH 330~348 / PUSCH1 1105~1150 / PUSCH2 1035~1100 / PRACH 275~335；binding=下行 PDSCH"
  echo "Q6（出数后在本地算）：两段斜率任一通道相差 >30% ⇒ 记斜率不稳 ⇒ K>=52 只认实测点"
} | tee "$VERD" | tee -a "$OUTLOG"
exit "$VRC"
