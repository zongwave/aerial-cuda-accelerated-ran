#!/bin/bash
# =============================================================================
# k50swg_1227.sh —— **K=50 同窗位级 golden**（两臂各一发 golden + 一发容量锚；口径 boost，单张 L20 / .31 GPU#4）
#
# 预登记 = opt/notes/k50_samewindow_golden_prereg_1227.md（出数**之前**落盘；本脚本只是执行它，一个字不改）：
#   要回答的问题：在册两份 K=50 位级 golden（12-24 / 12-25 的窗）能不能补成「与容量轮同一个窗」。
#   §2 轮序：zG50c69w_g1(golden·C69) → zE50c69w_a1(锚·C69) → zG50f13w_g1(golden·F13) → zE50f13w_a1(锚·F13)
#        golden 在前、容量锚在后 ⇒ 锚轮在窗尾更热，落带内才算可比（方向保守）。
#   §3 停跑线：第一发 golden 不过 ⇒ 立即停跑，不重试刷数。
#   §4 判读表出数前写死（G1 位级同窗 / G2 窗可比锚 / G3 取证 / G4 边界）；锚轮**只列不折**，
#        不进任何率统计分母，不构成 F13「6/6」口径的第三批。
#   §5 探针每发旁挂：输出写 runs31/<tag>_probe1s/，**不写进 rundir**；`taskset -c 0,1`；只记录不判分。
#   §6.1 **不改变交付口径**（交付仍 K=49 boost + 臂 F13）。
#
# 四道身份门（两臂各查一遍，任一不符 ⇒ 不起，免得裂成第二组指纹）：
#   臂 C69 = 89e1ff7c+7206838a ｜ 臂 F13 = 81814e3a+fb83ddf9 ｜
#   YAML = 109695bd（同一份冻结件，K 由命令行给）｜ harness tools/run31.sh = 35c1b051（**不许改**）｜ bench = 82f41c66
#   ⚠ C69 臂目录是 **libs_arm/C69onf13**（`libs/C69` 不存在）；同 md5 的 ldpc 还有一份在
#     `libs_arm/_probe_broken_1226/`（那是诱饵，**别用**）。
#
# 用法（在 .31 上跑）：
#   setsid nohup bash tools/k50swg_1227.sh >>runs31/k50swg_1227.log 2>&1 </dev/null &
#   DRY=1 只打印将做什么；SMOKE=1 只验探针旁挂；UPSTREAM="pid..." 前序收摊才起；PROBE=0 关探针
#   板时预算：2×4118s(golden) + 2×~2150s(cap) ≈ 3.7h（另加等窗）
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
UPSTREAM=${UPSTREAM:-}
PROBE=${PROBE:-1}
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}   # CMCC 冻结件，**一字不改**，K 由命令行给
CLOCKCSV=${CLOCKCSV:-$P/runs31/clocks/gpu4.csv}
PROBE_ROOT=${PROBE_ROOT:-$P/runs31}   # SMOKE=1 时指到 /tmp，别在 runs31 里留影子目录
HARNESS=$P/tools/run31.sh
BENCH=$P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/k50swg_1227.log
PW=$(cat $HOME/.sudo_pw)
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-12} * 3600 ))
# ⚠ 名单里不许出现本脚本自己的名字 k50swg_1227.sh（pgrep 自匹配，已踩过三次）；
#   但**必须**列出别的编排脚本（含上一批 c69k50pow_1227.sh），否则会和还在跑的批次抢卡。
PATT_BUSY='lkqueue2_1223\.sh|f13chain_1224\.sh|f13k50_1224\.sh|f13k50quiet_1226\.sh|cap_repoN|ab_shell_1226|f13k50xsh_1226|c69k51xsh_1226|c16k50_1226|c16xsh_1226|k49repro_1225|k51chain_1225|k52probe_1225|c69k50cap_1225|c69k50pow_1227\.sh|nsys_f13_d6_1226|enqueue_1224|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu |/nsys '
log() { echo "$(date -u +%FT%TZ) [K50SWG] $*" | tee -a "$OUTLOG"; }
# 12-28 新增：时钟门（-rgc 之后必须回查策略，读不出来就不起）；缺这个文件 ⇒ 不起批次
[ -f "$P/tools/clock_gate_1228.sh" ] || { echo "缺 $P/tools/clock_gate_1228.sh ⇒ 不起（时钟门不能没有）"; exit 2; }
. "$P/tools/clock_gate_1228.sh"
# 12-28 新增：golden 位级判据的**机械可判版**（缺这个文件 ⇒ 不起批次；旧的内联 `golden_verdict()`
# 用 `[ref_check .* cells]` 通配、不核三子通道、不核运行时 so ⇒ 已被本工装替换，见该文件头注释）
[ -f "$P/tools/golden_verdict_1228.sh" ] || { echo "缺 $P/tools/golden_verdict_1228.sh ⇒ 不起（位级判据不能是通配）"; exit 2; }
. "$P/tools/golden_verdict_1228.sh"

q()    { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
md5_() { md5sum "$1" 2>/dev/null | awk '{print substr($1,1,8)}'; }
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

unlock() {
  # 12-28 按时钟门修（issue #1 §3/§4）：旧写法把 -rgc 的 rc 丢进 /dev/null 且无条件 return 0，
  # 于是"上一批留的锁频没解开"也能起下一轮，而日志写着"已还原（boost 口径）"。
  wait_window || return 3
  clock_gate || return $?
}

probe_start() { # probe_start <tag>
  # ⚠ bash 5.1：local 的整串赋值词**先展开后赋值** ⇒ `local tag=$1 od=${tag}_…` 在 set -u 下必炸 ⇒ 分两行写
  local tag=$1
  local od="$PROBE_ROOT/${tag}_probe1s"
  [ "$PROBE" = 1 ] || return 0
  [ -f "$P/tools/inwindow_probe_1226.py" ] || { log "缺 tools/inwindow_probe_1226.py ⇒ 本轮不挂探针（不影响判分）"; return 1; }
  mkdir -p "$od"
  setsid nohup taskset -c 0,1 python3 "$P/tools/inwindow_probe_1226.py" \
    --gpu "$GPU_ID" --out "$od" --dur 5400 --interval 1 </dev/null >"$od/probe.stderr" 2>&1 &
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

# golden 位级判据 = opt/scripts/golden_verdict_1228.sh 的 golden_verdict <rundir> <臂指纹对> <K>
# （12-28 替换：原来这里是 8 行内联版，通配 + 只看 rc，被 issue #1 §4 点名为"能接受人工复核过的结果，
#   但壳自己没法强制 G1 契约"。现在四件齐才算位级过：rc/mode/K/tag、恰好 K 格 + 三子通道逐条 PASS、
#   运行时两颗 so = 本臂在册、守卫 on_target>=1 且 other=[]；读不出来一律不过。）


# ── 身份门（出数之前先把"是不是同一把尺"钉死；两臂各查一遍）─────────────────
[ -f "$ARM_C69/libcuphy.so" ] && [ -f "$ARM_C69/libcuphy_ldpc.so" ] || { echo "缺 $ARM_C69 的两颗 so ⇒ 不起"; exit 2; }
[ -f "$ARM_F13/libcuphy.so" ] && [ -f "$ARM_F13/libcuphy_ldpc.so" ] || { echo "缺 $ARM_F13 的两颗 so ⇒ 不起"; exit 2; }
[ -f "$YAML" ]    || { echo "缺冻结 YAML $YAML ⇒ 不起（绝不新建配置）"; exit 2; }
[ -f "$HARNESS" ] || { echo "缺壳 $HARNESS ⇒ 不起"; exit 2; }
CUR_C69="$(md5_ "$ARM_C69/libcuphy.so")+$(md5_ "$ARM_C69/libcuphy_ldpc.so")"
CUR_F13="$(md5_ "$ARM_F13/libcuphy.so")+$(md5_ "$ARM_F13/libcuphy_ldpc.so")"
CUR_CFG=$(md5_ "$YAML"); CUR_H=$(md5_ "$HARNESS"); CUR_B=$(md5_ "$BENCH")
bad=0
[ "$CUR_C69" = "$WANT_C69" ] || { echo "C69 臂实测 $CUR_C69 ≠ 在册 $WANT_C69（注意别拿到 _probe_broken_1226 那份诱饵）"; bad=1; }
[ "$CUR_F13" = "$WANT_F13" ] || { echo "F13 臂实测 $CUR_F13 ≠ 在册 $WANT_F13"; bad=1; }
[ "$CUR_CFG" = "$WANT_CFG" ] || { echo "YAML 实测 $CUR_CFG ≠ 在册 $WANT_CFG"; bad=1; }
[ "$CUR_H"   = "$WANT_HARNESS" ] || { echo "harness 实测 $CUR_H ≠ 在册 $WANT_HARNESS ⇒ 壳被改过 = 第二把尺"; bad=1; }
[ "$CUR_B"   = "$WANT_BENCH" ] || { echo "bench 实测 $CUR_B ≠ 在册 $WANT_BENCH"; bad=1; }
if [ "$bad" = 1 ] && [ "${FORCE:-0}" != 1 ]; then
  echo "身份门不过 ⇒ 不起。真要跑另一把尺 = 换判据 ⇒ 另写预登记（FORCE=1 只是留给调试，别拿它出结论）"; exit 2
fi
if [ "${DRY:-0}" = 1 ]; then
  echo "[DRY] 臂 C69 $ARM_C69($CUR_C69) ｜ 臂 F13 $ARM_F13($CUR_F13)"
  echo "[DRY] K=50 口径=boost cfg=$(basename "$YAML")($CUR_CFG) 壳=$CUR_H bench=$CUR_B 时钟流水=$CLOCKCSV"
  echo "[DRY] 轮序 zG50c69w_g1(golden·C69) → zE50c69w_a1(cap·C69) → zG50f13w_g1(golden·F13) → zE50f13w_a1(cap·F13)"
  if [ "$PROBE" = 1 ]; then echo "[DRY] 每发旁挂 1s 探针 → runs31/<tag>_probe1s/window_probe1s.txt（taskset 0,1，不进 rundir）"; else echo "[DRY] 探针关闭"; fi
  echo "[DRY] golden 证据 = golden_verdict_1228.sh 四件齐：rc=0 mode=golden K=50 tag=本轮 ｜ 恰好 [ref_check 50 cells] PASS 且 PDSCH/PUSCH/PRACH 逐条 PASS ｜ 运行时两颗 so=本臂在册 ｜ 守卫 on_target>=1 且 other=[]（§4 G1）"
  echo "[DRY] 容量锚判分 = python3 tools/score_run.py --need 1 --clocks-csv $CLOCKCSV --require-clock-audit <锚轮目录>（§4 G2；**只列不折**）"
  echo "[DRY] 预登记 §3：第一发 golden 不过 ⇒ 立即停跑；§4 判读表出数前定死"
  exit 0
fi
if [ "${SMOKE:-0}" = 1 ]; then
  OUTLOG=${OUTLOG_SMOKE:-/tmp/k50swg_smoke_1227.log}
  PROBE_ROOT=${PROBE_ROOT_SMOKE:-/tmp}
  log "SMOKE：只验探针旁挂/收摊这一小段（不跑 bench、不动 GPU 频率）"
  probe_start smokeswg; sleep 6; probe_stop smokeswg
  if [ -s "$PROBE_ROOT/smokeswg_probe1s/window_probe1s.txt" ]; then
    log "SMOKE PASS：探针档案有内容（$(grep -vc '^#' "$PROBE_ROOT/smokeswg_probe1s/window_probe1s.txt") 拍）⇒ 可以起正式 4 发"
    exit 0
  fi
  log "SMOKE FAIL：探针档案缺失 ⇒ 别起正式轮，先查 $PROBE_ROOT/smokeswg_probe1s/probe.stderr"
  exit 1
fi

log "开跑：C69=$CUR_C69（$ARM_C69）F13=$CUR_F13（$ARM_F13）K=50 口径=boost 探针=$PROBE 判据=score_run（预登记 k50_samewindow_golden_prereg_1227.md）"

MODES=(golden cap golden cap)
TAGS=(zG50c69w_g1 zE50c69w_a1 zG50f13w_g1 zE50f13w_a1)
ARMS=("$ARM_C69" "$ARM_C69" "$ARM_F13" "$ARM_F13")
PAIRS=("$WANT_C69" "$WANT_C69" "$WANT_F13" "$WANT_F13")   # 位级判据要按"这一发该是哪臂"来核 so

for i in 0 1 2 3; do
  M=${MODES[$i]}; T=${TAGS[$i]}; A=${ARMS[$i]}; W=${PAIRS[$i]}
  unlock || { log "放弃：等不到空窗（停在 $T 之前）"; break; }
  log "第 $((i+1))/4 发 $T（mode=$M 臂=$(basename "$A")）起跑（load5=$(awk '{print $2}' /proc/loadavg)）"
  probe_start "$T"
  round "$M" 50 "$T" "$A" | cat >/dev/null
  RC=${PIPESTATUS[0]}
  probe_stop "$T"
  [ "$RC" != 0 ] && log "⚠ run31.sh rc=$RC（按 §3 记「档案不合格」；档案保留不删）"
  if [ "$M" = golden ]; then
    log "$T ⇒ G1 取证（工装四项逐条打印，期望臂指纹 $W）："
    # trap: $? after a pipe is tee's code => store the function code in a var first
    GV=$(golden_verdict "$P/runs31/$T" "$W" 50 2>&1); GVR=$?
    printf '%s\n' "$GV" | tee -a "$OUTLOG"
    if [ "$GVR" != 0 ]; then
      if [ "$i" = 0 ]; then
        log "§3 停跑线：第一发 golden 不过 ⇒ **立即停跑，不重试刷数**（后面 3 发不起）"
        break
      fi
      log "§4 G1：$T 不满足三件 ⇒ 该臂同窗位级缺口**未闭**（继续把后一发锚跑完，顺序不改）"
    else
      log "§4 G1：$T 三件齐 ⇒ 该臂「位级 PASS 与容量锚同窗」待 G2 窗可比性确认"
    fi
  else
    V=$(python3 "$P/tools/score_run.py" --need 1 --clocks-csv "$CLOCKCSV" --require-clock-audit "$P/runs31/$T" 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) $T 容量锚 verdict(--need 1 + --require-clock-audit)=rc$VR"; printf '%s\n' "$V"; } >> "$OUTLOG"
    log "$T 容量锚 rc$VR：$(printf '%s\n' "$V" | grep -E "$T" | head -1)"
    log "§4 G2 由人工对照在册池带（C69 [330.8, 338.9]µs ／ F13 [344.1, 388.1]µs）＋ §4「只列不折」：本发不进任何率统计分母"
  fi
done

log "收摊。**判读按预登记 §4 的 G1/G2/G3/G4 下结论，脚本不代替人下结论**"
printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
log "已 -rgc，clocks.sm=$(q)MHz"
