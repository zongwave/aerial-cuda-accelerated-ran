#!/usr/bin/env bash
# =============================================================================
# c6k50cap_1224.sh —— 候选 6（RE 映射热路径运行期整除 → 预计算倒数）落在 **F13 交付态**上，
#                    打 **K=50 boost 容量轮**，回答一个具体问题：
#                    "下行 PDSCH 尾部（F13 归档 max 347.1~349.2µs）能不能再买回 ≥10µs？"
#
# ⚠ 前置硬条件（**写死在代码里，不靠人记得**）：`runs31/ncu_dl_c6onf13/GATE_VERDICT` 必须 rc=0。
#   19:24 实测已放行：inst 比 0.9489（≤0.97）/ 时长比 **0.9581**（≤0.98，245.280→235.008µs，两臂六枚不重叠）
#   / lsu 63.07→66.30（<85）/ regs 54→54 / spill 0 / grid 同 (152,50,1)。
#
# 事前预测（**容量数出来之前写在这里**，不是事后解释）：归因门的 10.27µs 是 **lgc1980 口径**下这颗核的省量；
#   换到本棒的 boost 口径（实测 SM 2475~2520MHz）按同一指令数缩放 ⇒ **预期 PDSCH max 只买回 ≈8µs**
#   （245.28×1980/2520≈192.6µs 基线，×(1−0.9581)≈8.1µs）。⇒ **K3（≥10µs）很可能判"改善不足"**。
#   这不是门槛要挪的理由：K3 是"换臂值不值"的自设守卫，**交付判定始终以脚本门为准**
#   （G 位级 rc=0 + C `score_run --need 6` rc=0）。两件事都要原样报出去，不许择优。
#   归因门（H1~H6）没过 = 指令/时长层面根本没有收益 ⇒ 烧 5 小时板时去跑容量轮就是白烧
#   （候选 4 就是这么判死的：指令只省 0.84% 而时长慢 2.26%，§5.5.27）。
#
# 口径（出数前写死，跑之后不许改字）：
#   * **boost**：与 K=49 交付档、F13 K=50 那六轮（runs31/zE50f13_b{1..6}）同口径。
#     拿锁频数比容量 = 拿 ×1.27 的汇率差冒充 kernel 收益（§5.5.16 判过的错账）。
#   * 跑分壳 = tools/run31.sh（自述 `[gpu-config] apply=False`），**不走 lockrun_1223.sh**。
#   * 判定只走脚本门：`check_golden_run.py`（位级）+ `score_run.py --need 6`（容量）。
#     收益的算术在 `opt/tools/pdsch_gain_1224.py`（K3/K4 在那枚里预登记，这里不复制门槛）。
#
# 四关与顺序（位级先于性能；上一关不过 ⇒ 后面的不跑）：
#   G  位级：libs/C6onf13 @K=50 golden ⇒ `check_golden_run.py` rc=0。不过 ⇒ 判死，exit 1。
#   C  容量：libs/C6onf13 @K=50 boost 连续 6 轮 ⇒ `score_run.py --need 6` 的 rc
#      （内含 ≥15µs 最差余量 / 28·4·4·4 样本 / 守卫 other=[] / 同指纹 6 轮，一条不复制不放宽）。
#   T  对照：**同一窗口尾端**再跑 1 轮 libs/F13（K4 漂移界的原料；不重跑六轮是省板时，
#      基线分布用归档那六轮，对照只负责"这两个小时的窗口有没有漂"）。
#   M  算术：pdsch_gain_1224.py 出 Δ 与 |Δc| ⇒ 落 `runs31/c6k50cap_1224/VERDICT`。
#
# 用法：setsid nohup bash opt/scripts/c6k50cap_1224.sh >>runs31/c6k50cap_1224.log 2>&1 </dev/null &
#       UPSTREAM="<pid> <pid>"  前序编排（都收摊才起）；STAGES 可裁剪（g50 c50 ctrl cmp）
# 板时预算：golden ≈15min + 6×~38min + 1×~38min ≈ **5.2h**（一晚一段，别白天插）
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
LIBC6=${LIBC6:-$P/libs/C6onf13}
LIBF13=${LIBF13:-$P/libs/F13}
GATE=${GATE:-$P/runs31/ncu_dl_c6onf13/GATE_VERDICT}   # 12-24 19:3x 实测真身：候选臂落在 ncu_dl_c6onf13（不是 ncu_dl_c6f13）
UPSTREAM=${UPSTREAM:-}
STAGES=${STAGES:-"g50 c50 ctrl cmp"}
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c6k50cap_1224.log
PW=$(cat $HOME/.sudo_pw)
ROUNDS=${ROUNDS:-6}
PGAIN=${PGAIN:-$P/tools/pdsch_gain_1224.py}
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-10} * 3600 ))
BASE_TAGS=${BASE_TAGS:-"zE50f13_b1 zE50f13_b2 zE50f13_b3 zE50f13_b4 zE50f13_b5 zE50f13_b6"}
# ⚠ 名单里不许出现本脚本自己的名字（pgrep 自匹配，12-23 踩过三次）
PATT_BUSY='lkqueue2_1223\.sh|f13chain_1224\.sh|f13k50_1224\.sh|f1gate2_1224\.sh|goldlk_122[3]\.sh|dlarm1980_122[3]\.sh|qchain_diag_122[3]\.sh|f1arm_1223\.sh|f1gate_1223\.sh|e38arm_1223\.sh|prof50lk_1224\.sh|c[46]nf13ncu_1224\.sh|ncu_dl_attr_1224\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [C6CAP] $*" | tee -a "$OUTLOG"; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
others_busy() { pgrep -af "$PATT_BUSY" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -q .; }

wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起（宁可不测也不抢卡）"; return 3; }
    for pid in $UPSTREAM; do kill -0 "$pid" 2>/dev/null && { sleep 60; continue 2; }; done
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
    [ "$ok" = 1 ] && return 0
    log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
  done
}
unlock() {   # boost 口径的前提：把别人留下的锁解掉
  wait_window || return 3
  local now=$(q)
  printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
  sleep 3
  log "已请求还原默认调频（-rgc）；clocks.sm=${now}MHz → $(q)MHz（boost 口径）"
}
round() { # round <golden|cap> <K> <tag> <libdir>
  flock "$LOCKF" -c "BENCHDIR=$P/bench_clone GPU_ID=$GPU_ID bash $P/tools/run31.sh $1 $YAML $2 $3 $4" 2>&1 \
    | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}

# ---- 前置硬条件：归因门必须已经放行 ----
[ -f "$GATE" ] || { echo "缺 $GATE ⇒ 不起：候选 6 的归因门还没出数，先跑 c6nf13ncu_1224.sh"; exit 2; }
GRCT=$(sed -n 's/^rc=\([0-9]*\).*/\1/p' "$GATE" | tail -1)
[ "${GRCT:-x}" = 0 ] || { echo "$GATE 的 rc=${GRCT:-读不出} ≠0 ⇒ 候选 6 没资格上容量轮（判据只在 ncu_gate_1224.py 一处）"; exit 2; }
for d in "$LIBC6" "$LIBF13"; do [ -f "$d/libcuphy_ldpc.so" ] || { echo "缺 $d ⇒ 不起"; exit 2; }
done
[ -f "$YAML" ] || { echo "缺 $YAML ⇒ 不起（K=50 配置必须与归档六轮同一份，别自己渲染）"; exit 2; }
mkdir -p "$P/runs31/c6k50cap_1224"
VERD=$P/runs31/c6k50cap_1224/VERDICT
log "开跑：候选=$(md5sum $LIBC6/libcuphy*.so | awk '{print substr($1,1,8)}' | paste -sd+) 基线臂=F13  K=50  口径=boost  归因门 rc=0 已核"

if [[ " $STAGES " == *" g50 "* ]]; then
  unlock || exit 3
  round golden 50 zG50c6_g1 "$LIBC6" || log "S-G run31.sh rc=$?（非 0 也继续判分：判分器看档案）"
  python3 "$P/tools/check_golden_run.py" "$P/runs31/zG50c6_g1" 2>&1 | tail -12 | tee -a "$OUTLOG"
  if [ "${PIPESTATUS[0]}" != 0 ]; then
    log "**S-G 位级不过 ⇒ 候选 6 在 K=50 判死，容量轮不跑**（位级先于性能；闭式证明不能替代板上对拍）"
    printf 'rc=1 verdict=DEAD_位级不过 gate_rc=%s\n' "$GRCT" > "$VERD"; exit 1
  fi
  log "S-G 位级 PASS ⇒ 进容量轮"
fi

if [[ " $STAGES " == *" c50 "* ]]; then
  n=0
  while [ "$n" -lt "$ROUNDS" ]; do
    n=$((n+1)); TAG=zE50c6_b${n}
    unlock || { log "S-C 放弃：等不到空窗"; break; }
    log "S-C 第 $n/$ROUNDS 轮 $TAG 起跑"
    round cap 50 "$TAG" "$LIBC6" | cat >/dev/null
    TAGS=(); for i in $(seq 1 "$n"); do TAGS+=("$P/runs31/zE50c6_b${i}"); done
    V=$(python3 "$P/tools/score_run.py" --need "$ROUNDS" "${TAGS[@]}" 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) S-C K=50 候选 6 已跑 $n 轮 verdict_rc=$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    log "S-C 已跑 $n 轮 ⇒ verdict_rc=$VR"
    [ "$n" -ge "$ROUNDS" ] && break
  done
  log "S-C 收摊（$n/$ROUNDS 轮；不足 ROUNDS 轮 ⇒ 后面 K3 会按'样本不足'拒判，不写交付）"
fi

if [[ " $STAGES " == *" ctrl "* ]]; then
  unlock || exit 3
  log "S-T 对照轮（F13，同一窗口尾端）zE50f13_ctl1224 起跑"
  round cap 50 zE50f13_ctl1224 "$LIBF13" | cat >/dev/null
fi

if [[ " $STAGES " == *" cmp "* ]]; then
  C6T=(); for i in $(seq 1 "$ROUNDS"); do C6T+=("$P/runs31/zE50c6_b${i}"); done
  F13T=(); for t in $BASE_TAGS; do F13T+=("$P/runs31/$t"); done
  { echo "== $(date -u +%FT%TZ) K3/K4 算术（门槛在 pdsch_gain_1224.py 里预登记，不在此复制）=="
    python3 "${PGAIN:-$P/tools/pdsch_gain_1224.py}" --c6 "${C6T[@]}" --f13 "${F13T[@]}" \
      --ctrl "$P/runs31/zE50f13_ctl1224" 2>&1
    echo "rc=$?"
  } | tee -a "$OUTLOG" | tee "$VERD"
  log "S-M 判定落档 $VERD（**容量门 score_run 与收益门 K3 都要过才谈换臂**）"
fi
printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
log "收摊：已 -rgc，clocks.sm=$(q)MHz"
