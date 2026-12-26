#!/bin/bash
# cap_repoN_1223.sh —— 用**仓库自带壳**（零优化开关注入）复现某一档 K 的容量轮，并自带环境档案。
#
# 为什么要有这一支（12-22 21:1x 重写 v1 的理由，两条都是硬的）：
#   1) K=50 的容量轮全部出自自研壳 tools/run31.sh（注入 S2_FOLD=1 S2_THIN_GX1=1 CDMC=8），而照
#      README/BUILD_REPRO.md 复现的人走的是仓库壳 run_cmcc_bench.sh（见到 S2_* 直接 exit 6）。
#      三枚开关已在 fork opt/BUILD_REPRO.md 里逐枚对着源码判成空转，但那是**源码级**证据；
#      这一支要的是**墙钟级**确认：用户拿 fork 自己跑，能不能跑出我报的那个数。
#   2) v1 只在"队列收摊 + golden 落地"之后直接起轮，**没有逐轮开门**也不出 loadprofile.txt
#      ⇒ 要么跑了"高载墙钟"却无从证明，要么数字难看时分不清是壳的问题还是机器的问题。
#      "高 load 墙钟不采信"是本项目硬纪律（A 臂那几轮就是这么废的）⇒ 开门与采样必须在轮内。
#   判读不在这支里：由 cap_repo50_score_1223.sh（同一支 scorer report31.py + fork 官方 score_run.py）
#   在轮外补，两支不同时写 cross_shell.txt。
#
# 用法（缺省即跨壳那轮 K=50）：
#   K=50 NEED_FILES="<golden summary.txt>" TAG=cloneRepo_k50 bash tools/cap_repoN_1223.sh
#   K=49 NEED_FILES="<k50 那轮的 cross_shell.txt>" RUNS=2 TAG=cloneRepo_k49 TO=1800 ...
#   bash tools/cap_repoN_1223.sh --gate   ⇒ 只查一次门并打印结论（部署后先跑这个再挂）
# 测试缝：GATE_SRC=<file> 可覆盖 gate()/bench_count()（只在沙箱里用，真机一律不设）。
set -uo pipefail
P=${P:-$HOME/wzong/workspace/airan}
E2=${E2:-$P/E2/acar}
K=${K:?请设 K=49|50}
GPU_ID=${GPU_ID:-4}
# 跑分壳用哪一臂的库。**缺省仍是 E**（历史上那批跨壳档案就是 E，默认值一动就等于改历史）。
# 这一枚参数是 12-24 补的：脚本原先把 libs/E 写死，于是"跨壳复现"永远只能测 E ——
# 与 12-24 修掉的 ncu_ul_1223.sh（LIB 写死 libs/E 不认 LIBDIR）同一形状的洞：
# 谁照仓库跑，采到的都不是正在验收的那一臂，而档案看起来完全正常。
LIBDIR=${LIBDIR:-E}
NUMA_ID=${NUMA_ID:-4}
RUNS=${RUNS:-1}
TAGPFX=${TAG:-cloneRepo_k$K}
QMAX=${QMAX:-26}
GAP=${GAP:-120}
TO=${TO:-2400}
NEED_FILES=${NEED_FILES:-}
NEED_CAPQ_GONE=${NEED_CAPQ_GONE:-1}
LOGF=${LOGF:-$P/logs/capq1222f.log}
PY=${PY:-$HOME/wzong/venvs/oran31/bin/python3}
LOCK=${LOCK:-/tmp/gpu$GPU_ID.lock}
NOTLATER=${NOTLATER:?请设 NOTLATER=epoch（过点宁可空手，不起半截轮）}
log() { echo "$(date -u '+%F %T') [REPO$K] $*" >&2; }

bench_count() {
  local s=0 o=0 pid first ex
  for pid in $(pgrep -f "cubb_gpu_test_bench" 2>/dev/null); do
    first=$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | head -1)
    ex=$(readlink -f "/proc/$pid/exe" 2>/dev/null)
    if [ "${ex##*/}" = "cubb_gpu_test_bench" ] || [ "${first##*/}" = "cubb_gpu_test_bench" ]; then
      case "${ex:-$first}" in
        "$P/bench_nb/"*|"$P/bench_clone/"*) s=$((s+1)) ;;
        *) o=$((o+1)) ;;
      esac
    fi
  done
  echo "$s $o"
}
gate() {
  local l5 m band
  l5=$(awk '{print $1}' /proc/loadavg)
  m=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader -i "$GPU_ID" 2>/dev/null | tr -dc '0-9')
  set -- $(bench_count)
  NB_SELF=$1; NB_OTHER=$2
  if [ "${m:-999999}" -ge 1000 ]; then log "gate: 目标卡显存 ${m:-?}MiB 未空"; return 1; fi
  if [ "${NB_OTHER:-0}" -gt 0 ]; then log "gate: 同机还有 $NB_OTHER 个别人的 bench"; return 1; fi
  if [ "${NB_SELF:-0}" -gt 0 ]; then log "gate: 自家还有 $NB_SELF 个 bench 没收干净"; return 1; fi
  if ! awk -v l="$l5" -v q="$QMAX" 'BEGIN{exit !(l<q)}'; then log "gate: load5=$l5 >= $QMAX"; return 1; fi
  band=mid; awk -v l="$l5" -v q="${QIDEAL:-14}" 'BEGIN{exit !(l<q)}' && band=quiet
  echo "$band $l5"
}
[ -n "${GATE_SRC:-}" ] && [ -f "$GATE_SRC" ] && . "$GATE_SRC"

if [ "${1:-}" = "--gate" ]; then g=$(gate); rc=$?; echo "GATE rc=$rc out=[$g] QMAX=$QMAX GPU=$GPU_ID"; exit $rc; fi

needs_ok() {
  local f miss=0
  for f in $NEED_FILES; do
    if [ ! -f "$f" ]; then log "  待等：缺 $f"; miss=1; fi
  done
  if [ "$NEED_CAPQ_GONE" = 1 ] && pgrep -f "capq1222[a-z]*\.sh" >/dev/null 2>&1; then
    log "  待等：v3 队列还在跑（$(pgrep -f 'capq1222[a-z]*\.sh' | tr '\n' ' ')）"; miss=1
  fi
  return $miss
}

log "待命：RUNS=$RUNS TAG=$TAGPFX 死线 $(date -u -d @$NOTLATER '+%m-%d %H:%M') UTC"
log "  需要的前置：[${NEED_FILES:-（无）}]  等队列收摊=$NEED_CAPQ_GONE"
# ---- 臂自足性预检（12-26 加；放在**等窗之前**，成本 0）----
#   与 clone_repro_golden.sh 同一套库路径（bench 的 RUNPATH 指向 .30 构建树，.31 上不存在）
LD_PATH_CAND="$P/libs/$LIBDIR:$HOME/acar-prefix/usr/lib/aarch64-linux-gnu:\
$HOME/acar-prefix/usr/lib/aarch64-linux-gnu/hdf5/serial/lib:\
$HOME/acar-prefix/lib:$HOME/acar-prefix-trt/usr/lib/aarch64-linux-gnu:$P/cuda128/lib"
#   症状：臂目录只放两枚 cuphy 时，bench 一起来就 "libaerial_utils.so: cannot open shared object file"，
#         bench 没上卡 ⇒ gpu_guard on_target=0 ⇒ 整轮 GPU_GUARD_FAIL 作废
#         （12-26 00:28 那轮 C69@K50 跨壳就是这么白烧一次空窗。门判得对，坏的是臂目录）。
#   修法：把 helper .so（libaerial_utils / libfmtlog-shared / libnvlog）**硬链接**进臂目录；
#         **不要**图省事把 libs/F13 加到 LD 最前面——那会让 libcuphy 加载成别的臂，跨壳就白测了。
BEXE=$P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench
if [ -f "$BEXE" ]; then
  MISS=$(LD_LIBRARY_PATH="$LD_PATH_CAND" ldd "$BEXE" 2>/dev/null | awk '/not found/{print $1}' | sort -u | tr '\n' ' ')
  [ -z "$MISS" ] || { log "臂 $P/libs/$LIBDIR 不自足：bench 缺 $MISS ⇒ 不起（rc=8；补法见脚本头部注释）"; exit 8; }
  log "臂自足性预检：过（loader 用臂目录+系统路径能解析 bench 的全部依赖）"
fi
START=$(date +%s)
for i in $(seq 1 "$RUNS"); do
  OUT=$P/runs31/${TAGPFX}_r$i
  # ---- 1) 等前置（golden / 上一轮的判读 / 队列收摊）----
  while : ; do
    now=$(date +%s)
    if [ "$now" -ge "$NOTLATER" ]; then
      log "过死线仍未满足前置 ⇒ 放弃第 $i 轮，退出 8。缺的前置:"
      needs_ok
      exit 8
    fi
    needs_ok && break
    sleep 60
  done
  # ---- 2) 逐轮开门（与 capq1222f 同一道门，绝不与队列抢卡）----
  band=""
  while : ; do
    now=$(date +%s)
    if [ "$now" -ge "$NOTLATER" ]; then
      log "开门等到过死线 ⇒ 放弃第 $i 轮（宁可不跑也不跑高载轮），退出 8；最后一道门的结论:"
      g=$(gate) || true
      log "  gate=[$g]"
      exit 8
    fi
    g=$(gate) || { sleep "$GAP"; continue; }
    band=${g%% *}; L5=${g##* }; break
  done
  [ -f "$P/libs/$LIBDIR/libcuphy.so" ] || { log "缺 $P/libs/$LIBDIR/libcuphy.so ⇒ 不起（LIBDIR=$LIBDIR 拼错或臂没部署）"; exit 2; }
  [ -f "$E2/opt/scripts/run_cmcc_bench.sh" ] || { log "缺 $E2/opt/scripts/run_cmcc_bench.sh"; exit 2; }
  CONFIG=${CONFIG:-$E2/opt/configs/cmcc_tdd_k$K.yaml}
  [ -f "$CONFIG" ] || { log "缺仓库配置 $CONFIG"; exit 2; }
  mkdir -p "$OUT"
  export LD_LIBRARY_PATH=$LD_PATH_CAND        # ← 构造与预检都在轮次循环之前（等窗之前就该知道自己跑不了）
  { echo "tag=${TAGPFX}_r$i  K=$K  started_utc=$(date -u '+%F %T')  band=$band  load5_at_start=$L5"
    echo "repo_shell=$E2/opt/scripts/run_cmcc_bench.sh"
    echo "repo_head=$(git -C "$E2" rev-parse --short HEAD 2>/dev/null || echo '?')"
    echo "config=$CONFIG"
    echo "libdir=$LIBDIR"
    echo "env_注入=无（显式 env -u 掉 S2_FOLD S2_THIN_GX1 CRC_PREP_MIN S2_NO_FUSE CUPHY_PUSCH_RX_PDBG）"
    md5sum "$P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench" "$P/libs/$LIBDIR/libcuphy.so" "$P/libs/$LIBDIR/libcuphy_ldpc.so"
  } > "$OUT/repo_provenance.txt" 2>&1
  # ---- 3) 轮内环境档案（格式与 capq1222f 逐字相同 ⇒ report31.py 直接读）----
  ( for s in $(seq 1 900); do
      sleep 20
      set -- $(bench_count)
      printf "%s load5=%s gpu4util=%s gpu4mem=%s bench_self=%s bench_other=%s\n" "$(date -u +%H:%M:%S)" \
        "$(awk '{print $1}' /proc/loadavg)" \
        "$(nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader -i $GPU_ID 2>/dev/null | tr -dc '0-9')" \
        "$(nvidia-smi --query-gpu=memory.used --format=csv,noheader -i $GPU_ID 2>/dev/null | tr -dc '0-9')" \
        "$1" "$2"
    done > "$OUT/loadprofile.txt" 2>/dev/null ) &
  PROF=$!
  log "START ${TAGPFX}_r$i band=$band load5=$L5（等了 $(((now-START)/60)) 分钟）"
  env -u S2_FOLD -u S2_THIN_GX1 -u CRC_PREP_MIN -u S2_NO_FUSE -u CUPHY_PUSCH_RX_PDBG \
    BENCH=${BENCH:-$P/bench_clone} VECTORS=${VECTORS:-$P/cmcc} PYTHON="$PY" \
    GPU=$GPU_ID NUMA=$NUMA_ID CONFIG="$CONFIG" LOCK="$LOCK" OUT="$OUT" \
    timeout -k 60 "$TO" bash "$E2/opt/scripts/run_cmcc_bench.sh" cap "$K" "${TAGPFX}_r$i" \
    > "$OUT/shell.out" 2>&1
  RC=$?
  kill "$PROF" 2>/dev/null; wait "$PROF" 2>/dev/null
  awk -F'load5=' 'NF>1{split($2,a," "); v=a[1]; n++; s+=v; if(mn==""||v<mn)mn=v; if(v>mx)mx=v}
       END{if(n)printf "envband=%s load5 n=%d min=%.2f avg=%.2f max=%.2f\n","'"$band"'",n,mn,s/n,mx}' \
       "$OUT/loadprofile.txt" >> "$OUT/summary.txt" 2>/dev/null
  log "END ${TAGPFX}_r$i rc=$RC band=$band | $(tr '\n' ' ' < "$OUT/summary.txt" 2>/dev/null | cut -c1-300)"
  if [ "$RC" != 0 ]; then
    log "仓库壳 rc=$RC ⇒ 看 $OUT/shell.out（6=环境里有优化开关 8=向量指纹不符 9=跑分 python 缺件 124=超时）"
    exit "$RC"
  fi
done
log "全部 $RUNS 轮跑完，判读交给 cap_repo50_score_1223.sh（等 result.json 落定 + 本支收摊）"
