#!/bin/bash
# =============================================================================
# k51chain_1225.sh —— **K=51 上限探针**（F13 与候选 9 各 2 轮）+ 候选 9 位级先行
#
# 为什么是这一棒（用户目标已从"守住 K=50"改成"K=50 甚至更高"）：
#   * K=50 在交付臂 F13 上证据已齐（golden rc=0 + 6/6 PASS + 跨壳一致）⇒ "更高"的下一档只有 K=51，
#     而 `ls runs31/zK51_*` 全空 ⇒ **K=51 从来没跑过**，"上限=50"目前只是拟合外推。
#   * 候选 9（CRC-CB 内联 CLMUL）刚过 NCU 硬门 rc=0：inst 0.8557 / dur **0.8756**（77.5→67.9µs@1980）
#     / lsu 81.3→66.6 / 无溢出 / launch=6 ⇒ 按 §5.5「下行核省 1µs ≈ PDSCH 省 1µs」，
#     boost 口径约买回 **7~8µs**。这在 K=50 上大概率过不了 K3 的 10µs 换臂门，
#     但在 K=51 上是另一笔账 ⇒ 所以这棒**两臂都测 K=51**，而不是急着在 K=50 上换臂。
#
# 预登记判据（**出数后不许改字**，先落盘再看数）：
#   P0 口径 = **boost**（与 K=49 交付档、K=50 全部证据同汇率）：每轮起跑前 `-rgc` 还原默认调频；
#      yaml 仍是 K=50 那份冻结配置 `pp54_a103_pool92_x_q56s36K50_qH.yaml` **逐字节不动**
#      （`green_context_sm_alloc` 只跟通道有关、与小区数无关 ⇒ 不为 K=51 改它，避免重开 §7.23 已封线路）。
#   P1 每轮硬条件（沿用 score_run.py 的既有门槛，一条不复制不放宽）：
#      四链逐 slot max 的最差余量 ≥15µs；样本 28/4/4/4；GPU 守卫 on_target>0 且 other=[]。
#   P2 每臂 **N=2 轮**，判据 = `score_run.py --need 2` 的 rc（两轮都要达标且同指纹才算数）。
#   P3 ⚠ **这是上限探针，不是交付档**：rc=0 只能说"K=51 这两轮本身达标"，
#      **不等于 K=51 可交付**；交付要另凑 --need 6 + 更新报告 + 用户裁定。日志里每次判分都重复这句。
#   P4 位级先于性能：候选 9 必须先过 `check_golden_run.py rc=0`（K=50 golden，与 F13 同档可比）
#      才准用它跑任何 K=51 容量轮；不过 ⇒ k51_c9 整段跳过。
#   P5 上限探针的"断在哪条链"必须写进日志（PUSCH1 斜率最陡 +49µs/小区，预言它先断）。
#
# 用法（.31；板窗只有一条 FIFO，加棒一律走 enqueue_1224.sh 接力）：
#   UPSTREAM="<前序 pid>" MAXWAIT_H=8 \
#   ENQ_CMD="bash tools/k51chain_1225.sh" \
#   setsid nohup bash tools/enqueue_1224.sh >>runs31/enqueue_1224.log 2>&1 </dev/null &
#   分阶段重跑：STAGES="k51_f13" / "g50_c9 k51_c9" / "g50_c69 k51_c69" / 追加 c50_c9（候选 9 的 K=50 六轮，默认不跑）
#     / 追加 k50_f13s（交付臂 F13 在**当前壳**上的 K=50 六轮，见下面 P6）
#   P6（12-25 追加，写在本棒任何 K=50 新壳数据存在之前）：**k50_f13s** 存在的理由是一条交付欠账——
#      K=50 那 6/6 是在旧跑分壳（harness=23eb6347）上拿到的，而此后所有轮都走 `run31.sh`（35c1b051）。
#      "从 repo clone 出来能复现优化结果"这句话要成立，K=50 也得有**当前壳**的一轮账。
#      判据**一条不复制、不放宽**：仍是 P1（逐 slot max 最差余量 ≥15µs + 样本 28/4/4/4 + 守卫 other=[]）
#      + P2 的判分器（`score_run.py --need $ROUNDS50`，默认 6，同指纹凑数）；
#      臂 = `libs/F13`（= 现交付态，位级已由 `zG50*` 背书 ⇒ 本腿不重跑 golden，只补容量账）；
#      口径 = boost；tag 前缀 `zK50f13s`（s = 新壳），**不与旧证据 `zE50f13_b*` 混档**，两批各自独立成立。
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
LIBF13=${LIBF13:-$P/libs/F13}
LIBC9=${LIBC9:-$P/libs/C9onf13}
LIBC69=${LIBC69:-$P/libs_arm/C69onf13}   # 候选 6+9 叠加臂（.30 构建树 build-c69，两枚核串行 ⇒ 收益预期可加）
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/k51chain_1225.log
PW=$(cat $HOME/.sudo_pw)
K=${K:-51}
ROUNDS=${ROUNDS:-2}
STAGES=${STAGES:-"k51_f13 g50_c9 k51_c9"}
BENCHDIR=${BENCHDIR:-$P/bench_clone}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-6} * 3600 ))
# 测试缝（只在沙盒用）：空窗三连验/解锁后的稳定等待。真机一律不设 ⇒ 10s/3s 原口径。
SETTLE=${SETTLE:-10}
# ⚠ 名单里**不许**出现本脚本自己的名字 k51chain_1225.sh（pgrep -af 匹配整条 cmdline，自匹配＝互等成环）
PATT_BUSY='f13k50_1224\.sh|f13chain_1224\.sh|c9ncu_1224\.sh|c12ncu_1224\.sh|capqE_more_1223\.sh|cap_k51_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [K51] $*" | tee -a "$OUTLOG"; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
others_busy() { pgrep -af "$PATT_BUSY" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -q .; }

[ -s "$YAML" ] || { echo "缺冻结配置 $YAML ⇒ 不起"; exit 2; }
[ -f "$P/tools/run31.sh" ] || { echo "缺 $P/tools/run31.sh ⇒ 不起"; exit 2; }

wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起（宁可不测也不抢卡）"; return 3; }
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep "$SETTLE"; done
    [ "$ok" = 1 ] && return 0
    log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
  done
}

# boost 口径的前提：把别人（ncu 那几棒锁的 1980）解掉。留在 1980 上跑 = 串口径，整批白烧。
unlock() {
  wait_window || return 3
  local now=$(q)
  printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
  sleep "$SETTLE"
  log "已请求还原默认调频（-rgc）；clocks.sm=${now}MHz → $(q)MHz（boost 口径）"
  return 0
}

# round <golden|cap> <K> <tag> <libdir>
round() {
  local mode=$1 k=$2 tag=$3 lib=$4
  if [ -s "$P/runs31/$tag/summary.txt" ]; then
    log "$tag 已有 summary.txt ⇒ **拒绝覆盖已到手档案**（要续跑请换 tag）"; return 7
  fi
  flock "$LOCKF" -c "BENCHDIR=$BENCHDIR GPU_ID=$GPU_ID bash $P/tools/run31.sh $mode $YAML $k $tag $lib" 2>&1 \
    | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}

# arm_leg <臂名> <libdir> <tag前缀>：跑 ROUNDS 轮 K=$K 并逐轮判分
arm_leg() {
  local name=$1 lib=$2 pfx=$3
  [ -f "$lib/libcuphy.so" ] || { log "$name：缺 $lib ⇒ 跳过"; return 2; }
  local n=0 TAGS=() i rc=9
  while [ "$n" -lt "$ROUNDS" ]; do
    n=$((n+1)); TAG="${pfx}_r${n}"
    unlock || { log "$name：等不到空窗 ⇒ 收摊"; break; }
    log "$name：第 $n/$ROUNDS 轮 $TAG（K=$K）起跑"
    round cap "$K" "$TAG" "$lib" | cat >/dev/null
    TAGS=(); for i in $(seq 1 "$n"); do TAGS+=("$P/runs31/${pfx}_r${i}"); done
    V=$(python3 "$P/tools/score_run.py" --need "$ROUNDS" "${TAGS[@]}" 2>&1); rc=$?
    { echo "---- $(date -u +%FT%TZ) $name K=$K 已跑 $n 轮 verdict_rc=$rc（P3：上限探针，rc=0≠可交付）"
      printf '%s\n' "$V"; } >> "$OUTLOG"
    log "$name：已跑 $n 轮 ⇒ verdict_rc=$rc 〔P3：探针非交付档；rc 口径 0=两轮都达标 / 5=样本不足 / 8=没料 / 9=门用错 / 其余=没达标〕"
    [ "$rc" = 0 ] && { log "**$name 在 K=$K 连续 $n 轮达标**（最差余量见上表；升档另需 --need 6 + 报告 + 用户裁定）"; break; }
  done
    # P5：断在哪条链 —— 逐轮摘出四链的 max 与余量，F13 vs 候选 9 直接可比
  for _t in $(seq 1 "$n"); do
    python3 - "$P/runs31/${pfx}_r${_t}" <<'PY' 2>&1 | tee -a "$OUTLOG"
import re, sys, os
d = sys.argv[1]
p = os.path.join(d, "summary.txt")
if not os.path.isfile(p):
    print("[P5] %s: 无 summary.txt ⇒ 该轮没料，断点未知" % os.path.basename(d)); raise SystemExit(0)
txt = open(p, errors="ignore").read()
pat = re.compile(r"(PUSCH1|PUSCH2|PRACH|PDSCH)\s+n=(\d+)\s+med\s+([\d.]+)/max\s+([\d.]+)\(\+?(-?[\d.]+)\)")
got = pat.findall(txt)
worst = None
parts = []
for chain, nn, med, mx, marg in got:
    m = float(marg)
    parts.append("%s: n=%s max=%s 余量%+.1f" % (chain, nn, mx, m))
    if worst is None or m < worst[1]:
        worst = (chain, m)
print("[P5] %s: " % os.path.basename(d) + (" | ".join(parts) if parts else "没匹配到四链行（summary 版式变了？原样贴一行）"))
if not parts:
    print("     RAW: " + txt.strip().splitlines()[0][:300])
if worst:
    print("[P5] %s: 断点候选 = %s（最差余量 %+.1fµs，门槛 +15µs）" % (os.path.basename(d), worst[0], worst[1]))
PY
  done
  return "$rc"
}

log "开跑：STAGES=[$STAGES] K=$K 口径=boost ROUNDS=$ROUNDS yaml=$(basename "$YAML")"
log "臂：F13=$(md5sum $LIBF13/libcuphy*.so 2>/dev/null | awk '{print substr($1,1,8)}' | paste -sd+) 候选9=$(md5sum $LIBC9/libcuphy*.so 2>/dev/null | awk '{print substr($1,1,8)}' | paste -sd+)"
log "预登记判据 P0~P5 见脚本头部注释（出数后不改字）"

if [[ " $STAGES " == *" k51_f13 "* ]]; then
  arm_leg "F13" "$LIBF13" "zK51f13" || true
fi

# drop_stage <stage> —— 位级判死后把对应的容量腿从名单里摘掉
#   坑：老写法 ${STAGES// k51_c9 / } 要求两侧都有空格 ⇒ 名单**以它收尾**时替换落空，
#   于是"位级判死但容量轮照跑"，直接把 P4（位级先于性能）打穿。这里按 token 边界删。
drop_stage() { STAGES=$(printf ' %s ' $STAGES | sed "s/ $1 / /g"); log "STAGES 摘掉 $1 ⇒ 现为[$STAGES]"; }

golden_gate() { # golden_gate <臂名> <libdir> <tag>  ⇒ rc=0 位级过 / 非 0 判死
  local name=$1 lib=$2 tag=$3
  [ -f "$lib/libcuphy.so" ] || { log "$name：缺 $lib ⇒ 跳过位级"; return 2; }
  unlock || log "$name：位级轮等不到空窗"
  round golden 50 "$tag" "$lib" | cat >/dev/null
  python3 "$P/tools/check_golden_run.py" "$P/runs31/$tag" 2>&1 | tail -12 | tee -a "$OUTLOG"
  if [ "${PIPESTATUS[0]}" != 0 ]; then
    log "**$name 位级不过 ⇒ 判死，它的 K=$K 腿不跑**（P4：位级先于性能；叠加臂不许拿两枚单臂的位级结论拼接）"
    return 1
  fi
  log "$name：K=50 位级 PASS ⇒ 可用于 K=$K 容量轮"
  return 0
}

if [[ " $STAGES " == *" g50_c9 "* ]]; then
  golden_gate "候选9(C9onf13)" "$LIBC9" "zG50c9_g1" || drop_stage k51_c9
fi

if [[ " $STAGES " == *" k51_c9 "* ]]; then
  arm_leg "C9onf13" "$LIBC9" "zK51c9" || true
fi

if [[ " $STAGES " == *" g50_c69 "* ]]; then
  golden_gate "叠加臂(C69onf13)" "$LIBC69" "zG50c69_g1" || drop_stage k51_c69
fi

if [[ " $STAGES " == *" k51_c69 "* ]]; then
  arm_leg "C69onf13" "$LIBC69" "zK51c69" || true
fi

# run_at <K> <函数> [参数...] —— 临时改 K 跑一条腿，跑完还原。
#   为什么要有它：arm_leg/round 都用全局 $K，而 c50_* 这类"tag 写着 E50 实跑 51"的写法
#   一旦忘了在命令行设 K=50，就会**拿 K=51 的数去填 K=50 的档**，整批作废还看不出来。
run_at() {
  local _ksave=$K _rc
  K=$1; shift
  log "本腿临时把 K 定为 $K（外层默认 K=$_ksave）"
  "$@"; _rc=$?
  K=$_ksave
  return $_rc
}

if [[ " $STAGES " == *" c50_c9 "* ]]; then   # 候选 9 的 K=50 六轮：默认不跑，出数后按需追加
  ROUNDS=${ROUNDS50:-6}; export ROUNDS
  run_at 50 arm_leg "C9onf13@K50" "$LIBC9" "zE50c9" || true
fi

if [[ " $STAGES " == *" k50_f13s "* ]]; then   # P6：交付臂 F13 @K=50，**当前壳**六轮（交付欠账）
  ROUNDS=${ROUNDS50:-6}; export ROUNDS
  log "[P6] k50_f13s 起跑：臂 F13（$(md5sum $LIBF13/libcuphy*.so 2>/dev/null | awk '{print substr($1,1,8)}' | paste -sd+)）@K=50 boost，"
  log "[P6] 需 $ROUNDS 轮，判分器 score_run.py --need $ROUNDS（P1 门槛一条不动）；跑分壳 run31.sh=$(md5sum $P/tools/run31.sh | awk '{print substr($1,1,8)}')；tag=zK50f13s_r* 与旧证据 zE50f13_b* 分档"
  run_at 50 arm_leg "F13@K50(当前壳)" "$LIBF13" "zK50f13s" || true
fi

printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
log "收摊：已 -rgc，clocks.sm=$(q)MHz"
