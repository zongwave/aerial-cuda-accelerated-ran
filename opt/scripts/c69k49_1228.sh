#!/bin/bash
# =============================================================================
# c69k49_1228.sh —— **候选臂 C69 @K=49（交付档）×6 轮 + 交付臂 F13 @K=49 同窗对照 ×2 发**
#   口径 = boost，单张 L20 / .31 GPU#4
#
# ⚠ **默认不起跑**：本脚本缺省在 START_ACK 那道门前退出。
#   预登记 = opt/notes/c69k49_prereg_1228.md §0：**只有用户裁定 C（换臂 C69）或明确点头才准起跑**。
#   要起必须显式给 START_ACK=C，否则脚本自己拒绝（防止在没人点头的情况下把 4.7h 板窗花掉）。
#
# 预登记要回答的两件事（§1）：
#   ① 交付档 K=49 在候选臂 C69 上有没有当代实测（档案里这一格现在是空的，K=49 只有 F13 两轮）；
#   ② 换臂的全部理由「整条读数下移 14.4µs」目前只在 K=50 一个点量到 ⇒ 换个 K 再量一次（§4 的 Δ 那一行）。
#
# 轮序（§3，同窗对照是这批的形状，不是可选项）：
#   zF49c69_b1 zF49c69_b2 zF49c69_b3 [zF49f13_a1] zF49c69_b4 zF49c69_b5 zF49c69_b6 [zF49f13_a2]
#   C69 跑满 6 轮不中途收摊；F13 两发散在中段/尾段 ⇒ 位置差不必跨窗比。
#   两臂两组指纹各自成组，**绝不合并凑 --need**。
#
# 四道身份门（两臂各自核，任一不符 ⇒ 不起）：
#   C69 so = 89e1ff7c+7206838a（libs_arm/C69onf13，**别拿 libs_arm/_probe_broken_1226 那份同 md5 诱饵**）
#   F13 so = 81814e3a+fb83ddf9（libs/F13，现交付臂）
#   YAML = 109695bd（同一份冻结件，K=49 由命令行给，不新建配置）｜
#   harness tools/run31.sh = 35c1b051（**不许改**）｜ bench = 82f41c66
#   golden 不在本批内（§7 单列，要单独点头）；判定权唯一在 tools/score_run.py。
#
# 用法（在 .31 上跑）：
#   DRY=1 bash tools/c69k49_1228.sh                                        # 只看将做什么（不碰 GPU）
#   setsid nohup env START_ACK=C bash tools/c69k49_1228.sh >>runs31/c69k49_1228.log 2>&1 </dev/null &
#   板时预算：8 轮 × ~35min ≈ 4.7h 纯跑 + 等窗
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
ARM_C69=${ARM_C69:-$P/libs_arm/C69onf13}
ARM_F13=${ARM_F13:-$P/libs/F13}
WANT_C69=${WANT_C69:-89e1ff7c+7206838a}
WANT_F13=${WANT_F13:-81814e3a+fb83ddf9}
WANT_CFG=${WANT_CFG:-109695bd}
WANT_HARNESS=${WANT_HARNESS:-35c1b051}
WANT_BENCH=${WANT_BENCH:-82f41c66}
K=${K:-49}
ROUNDS=${ROUNDS:-6}                 # C69 主角轮数（预登记 §3 = 6，跑满不收摊）
PROBE=${PROBE:-1}
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}   # CMCC 冻结件，**一字不改**，K 由命令行给
HARNESS=$P/tools/run31.sh
BENCH=$P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c69k49_1228.log
PW=$(cat $HOME/.sudo_pw)
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-18} * 3600 ))
# ⚠ 名单里不许出现本脚本自己的名字 c69k49_1228.sh（pgrep 自匹配，已踩过）；但**必须**列出在跑的在册编排。
PATT_BUSY='lkqueue2_1223\.sh|f13chain_1224\.sh|f13k50_1224\.sh|f13k50quiet_1226\.sh|c69k50pow_1227\.sh|c69k50n30_1227\.sh|k50swg_1227\.sh|cap_repoN|ab_shell_1226|f13k50xsh_1226|c69k51xsh_1226|c16k50_1226|c16xsh_1226|k49repro_1225|k51chain_1225|k52probe_1225|c69k50cap_1225|nsys_f13_d6_1226|enqueue_1224|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu |/nsys '
log() { echo "$(date -u +%FT%TZ) [K49C69] $*" | tee -a "$OUTLOG"; }
# 12-28 新增：时钟门（-rgc 之后必须回查策略，读不出来就不起）；缺这个文件 ⇒ 不起批次
[ -f "$P/tools/clock_gate_1228.sh" ] || { echo "缺 $P/tools/clock_gate_1228.sh ⇒ 不起（时钟门不能没有）"; exit 2; }
. "$P/tools/clock_gate_1228.sh"

q()    { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
md5_() { md5sum "$1" 2>/dev/null | awk '{print substr($1,1,8)}'; }
others_busy() { pgrep -af "$PATT_BUSY" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -q .; }

wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起（宁可不测也不抢卡）"; return 3; }
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
    [ "$ok" = 1 ] && return 0
    log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
  done
}

unlock() {
  # 12-28 按时钟门修（issue #1 §3/§4）：旧写法把 -rgc 的 rc 丢进 /dev/null 且无条件 return 0，
  # 于是"上一批留的锁频没解开"也能起下一轮，而日志写着"已还原（boost 口径）"。
  wait_window || return 3
  clock_gate || return $?
}

probe_start() { # probe_start <tag>
  # ⚠ bash 5.1：local 的整串赋值词**先展开后赋值** ⇒ 分两行写
  local tag=$1
  local od="$PROBE_ROOT/${tag}_probe1s"
  [ "$PROBE" = 1 ] || return 0
  [ -f "$P/tools/inwindow_probe_1226.py" ] || { log "缺 tools/inwindow_probe_1226.py ⇒ 本轮不挂探针（不影响判分）"; return 1; }
  mkdir -p "$od"
  setsid nohup taskset -c 0,1 python3 "$P/tools/inwindow_probe_1226.py" \
    --gpu "$GPU_ID" --out "$od" --dur 3600 --interval 1 </dev/null >"$od/probe.stderr" 2>&1 &
  sleep 2
  if pgrep -f "inwindow_probe_1226\.py --gpu $GPU_ID --out $od" >/dev/null; then
    log "探针已起（taskset 0,1；out=${tag}_probe1s）"
  else
    log "⚠ 探针没起来（查 ${tag}_probe1s/probe.stderr）"
  fi
}
probe_stop() { # probe_stop <tag>
  local tag=$1
  local od="$PROBE_ROOT/${tag}_probe1s"
  local n fr
  [ "$PROBE" = 1 ] || return 0
  pkill -f "inwindow_probe_1226\.py --gpu $GPU_ID --out $od" 2>/dev/null
  sleep 1
  n=$(grep -vc '^#' "$od/window_probe1s.txt" 2>/dev/null); n=${n:-0}
  fr=$(awk '/foreign=[1-9]/' "$od/window_probe1s.txt" 2>/dev/null | wc -l)
  log "探针收摊：$n 拍，foreign>0 的拍数=$fr（**只记录不判分**，不据此作废任何轮）"
}

round() { # round <mode> <K> <tag> <libdir>
  flock "$LOCKF" -c "BENCHDIR=$P/bench_clone GPU_ID=$GPU_ID bash $HARNESS $1 $YAML $2 $3 $4" 2>&1 \
    | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}

# 单独判一发对照（不与主角轮合并 ⇒ 两组指纹各自成组）
verdict_one() { # verdict_one <tag>
  python3 "$P/tools/score_run.py" --need 1 "$P/runs31/$1" 2>&1; return $?
}

PROBE_ROOT=${PROBE_ROOT:-$P/runs31}   # SMOKE=1 时指到 /tmp，别在 runs31 里留影子目录

# ── 身份门（两臂各自核）──────────────────────────────────────────────────────
[ -f "$ARM_C69/libcuphy.so" ] && [ -f "$ARM_C69/libcuphy_ldpc.so" ] || { echo "缺 $ARM_C69 的两颗 so ⇒ 不起"; exit 2; }
[ -f "$ARM_F13/libcuphy.so" ] && [ -f "$ARM_F13/libcuphy_ldpc.so" ] || { echo "缺 $ARM_F13 的两颗 so ⇒ 不起"; exit 2; }
[ -f "$YAML" ]    || { echo "缺冻结 YAML $YAML ⇒ 不起（绝不新建配置）"; exit 2; }
[ -f "$HARNESS" ] || { echo "缺壳 $HARNESS ⇒ 不起"; exit 2; }
CUR_C69="$(md5_ "$ARM_C69/libcuphy.so")+$(md5_ "$ARM_C69/libcuphy_ldpc.so")"
CUR_F13="$(md5_ "$ARM_F13/libcuphy.so")+$(md5_ "$ARM_F13/libcuphy_ldpc.so")"
CUR_CFG=$(md5_ "$YAML"); CUR_H=$(md5_ "$HARNESS"); CUR_B=$(md5_ "$BENCH")
bad=0
[ "$CUR_C69" = "$WANT_C69" ] || { echo "C69 实测 $CUR_C69 ≠ 在册 $WANT_C69（注意别拿到 _probe_broken_1226 那份诱饵）"; bad=1; }
[ "$CUR_F13" = "$WANT_F13" ] || { echo "F13 实测 $CUR_F13 ≠ 在册 $WANT_F13"; bad=1; }
[ "$CUR_CFG" = "$WANT_CFG" ] || { echo "YAML 实测 $CUR_CFG ≠ 在册 $WANT_CFG"; bad=1; }
[ "$CUR_H"   = "$WANT_HARNESS" ] || { echo "harness 实测 $CUR_H ≠ 在册 $WANT_HARNESS ⇒ 壳被改过 = 第二把尺"; bad=1; }
[ "$CUR_B"   = "$WANT_BENCH"  ] || { echo "bench 实测 $CUR_B ≠ 在册 $WANT_BENCH"; bad=1; }
if [ "$bad" = 1 ] && [ "${FORCE:-0}" != 1 ]; then
  echo "身份门不过 ⇒ 不起。真要跑另一把尺 = 换判据 ⇒ 另写预登记（FORCE=1 只留给调试，别拿它出结论）"; exit 2
fi

PLAN="C69:b1 C69:b2 C69:b3 F13:a1 C69:b4 C69:b5 C69:b6 F13:a2"
if [ "${DRY:-0}" = 1 ]; then
  echo "[DRY] 臂 C69 $ARM_C69($CUR_C69) ｜ 臂 F13 $ARM_F13($CUR_F13) ｜ K=$K 口径=boost"
  echo "[DRY] cfg=$(basename "$YAML")($CUR_CFG) 壳=$CUR_H bench=$CUR_B 卡=GPU#$GPU_ID aff=numa$GPU_ID"
  echo "[DRY] 轮序 $PLAN"
  echo "[DRY] 轮名 zF49c69_b1..b${ROUNDS} / zF49f13_a1..a2（在册 zK49f13_r1..r2 与全部 K=50 档案一字不动）"
  if [ "$PROBE" = 1 ]; then echo "[DRY] 每轮旁挂 1s 探针 → runs31/<tag>_probe1s（taskset 0,1，不进 rundir）"; else echo "[DRY] 探针关闭"; fi
  echo "[DRY] 判定 = python3 tools/score_run.py --need 6 <C69 六轮>；两发 F13 对照各自 --need 1（两组指纹不合并）"
  echo "[DRY] golden 不跑（预登记 §7 单列，要单独点头）"
  echo "[DRY] 起跑仍需 START_ACK=C（预登记 §0：用户裁定 C 才准起）"
  exit 0
fi
if [ "${SMOKE:-0}" = 1 ]; then
  OUTLOG=${OUTLOG_SMOKE:-/tmp/c69k49_smoke_1228.log}
  PROBE_ROOT=${PROBE_ROOT_SMOKE:-/tmp}
  log "SMOKE：只验探针旁挂/收摊这一小段（不跑 bench、不动 GPU 频率）"
  probe_start smokek49; sleep 6; probe_stop smokek49
  if [ -s "$PROBE_ROOT/smokek49_probe1s/window_probe1s.txt" ]; then
    log "SMOKE PASS：探针档案有内容（$(grep -vc '^#' "$PROBE_ROOT/smokek49_probe1s/window_probe1s.txt") 拍）"
    exit 0
  fi
  log "SMOKE FAIL：探针档案缺失 ⇒ 别起正式轮，先查 $PROBE_ROOT/smokek49_probe1s/probe.stderr"
  exit 1
fi

# ── 起跑门：预登记 §0 的"用户裁定 C"必须显式给到脚本 ──────────────────────────
if [ "${START_ACK:-}" != "C" ]; then
  echo "预登记 opt/notes/c69k49_prereg_1228.md §0：这批只有用户裁定 C（换臂 C69）或明确点头才准起跑。"
  echo "当前 START_ACK=${START_ACK:-<未给>} ⇒ 拒绝起跑（身份门已过，随时可用 START_ACK=C 起）。"
  exit 3
fi

log "开跑：C69=$CUR_C69（$ARM_C69）F13=$CUR_F13（$ARM_F13）K=$K 口径=boost 探针=$PROBE 判据=score_run（预登记 c69k49_prereg_1228.md）"

n=0; a=0; seen=0
for step in $PLAN; do
  case "$step" in
    C69:*)
      n=$((n+1)); seen=$n; TAG=zF49c69_b${n}; ARM=$ARM_C69
      unlock || { log "放弃：等不到空窗（C69 已完成 $((n-1)) 轮）"; n=$((n-1)); break; }
      log "第 $n/$ROUNDS 轮 $TAG（C69）起跑（load5=$(awk '{print $2}' /proc/loadavg)）"
      ;;
    F13:*)
      a=$((a+1)); TAG=zF49f13_a${a}; ARM=$ARM_F13
      unlock || { log "放弃：等不到空窗（F13 对照只完成 $((a-1)) 发 ⇒ §4 的 Δ 那一行不出口）"; break; }
      log "对照第 $a/2 发 $TAG（F13）起跑（load5=$(awk '{print $2}' /proc/loadavg)）"
      ;;
    *) log "轮序里的未知步骤 $step ⇒ 跳过（不猜）"; continue ;;
  esac
  probe_start "$TAG"
  round cap "$K" "$TAG" "$ARM" | cat >/dev/null
  RC=${PIPESTATUS[0]}
  probe_stop "$TAG"
  [ "$RC" != 0 ] && log "⚠ run31.sh rc=$RC（判分器看档案不看壳退出码 ⇒ 继续判分）"
  if [ "$step" = "F13:a2" ] || [ "$step" = "F13:a1" ]; then
    V=$(verdict_one "$TAG"); VR=$?
    { echo "---- $(date -u +%FT%TZ) K=$K/F13 对照 $TAG verdict(--need 1)=rc$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    log "对照 $TAG ⇒ verdict_rc=$VR；行: $(printf '%s\n' "$V" | grep -F "$TAG" | head -1)"
  else
    TAGS=(); for i in $(seq 1 "$n"); do TAGS+=("$P/runs31/zF49c69_b${i}"); done
    V=$(python3 "$P/tools/score_run.py" --need 6 "${TAGS[@]}" 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) K=$K/C69 已跑 $n 轮 verdict(--need 6)=rc$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    NP=$(printf '%s\n' "$V" | awk '$2=="PASS"{c++} END{print c+0}')
    NF=$(printf '%s\n' "$V" | awk '$2=="FAIL"{c++} END{print c+0}')
    log "已跑 $n 轮 ⇒ verdict_rc=$VR PASS行=$NP FAIL行=$NF"
    [ "${NF:-0}" -ge 1 ] && log "已 $NF 轮 FAIL ⇒ 按 §4 落在『候选臂在交付档上出现交付臂没有的失败』那一行；但 §3 要求跑满 ⇒ **继续把分布跑完**"
  fi
done
log "收摊（C69 $n/$ROUNDS 轮 + F13 对照 $a/2 发）。**判读按预登记 §4 那张表下结论，脚本不代替人下结论**"
log "特别提醒：§4 的 Δ = median(C69 $n 轮) − median(F13 $a 发)；对照不足 2 发 ⇒ Δ 那一行不出口"
printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
log "已 -rgc，clocks.sm=$(q)MHz"
