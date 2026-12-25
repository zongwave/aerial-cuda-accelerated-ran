#!/bin/bash
# prof_k50_1223.sh —— K=50 的**诊断轮**：用 nsys 抓 per-kernel 轨迹（sqlite），只为归因，**绝不进容量记账**。
#
# 为什么要有这一支（12-23 07:2x 的结论逼出来的）：
#   E 臂 9 轮 K=50 的 PDSCH **轮均**只差 2.0µs，但轮内 **max 差 15.4µs** ⇒ 掉余量的是"单根 slot 的孤立尖刺"。
#   而现有全部容量档案只有 28 个 per-slot 数，**没有 per-kernel**（op_k*.sqlite 随 .12 下线），
#   ⇒ 再猜 kernel 就是空转。这一支把 bench 原样跑在 nsys 下，出 sqlite 交给 kprof_top_1223.py。
#
# ⚠ 三条硬规矩：
#   1) **诊断轮不判分**：产物目录不落 result.json/summary.txt，score_run.py 认不到它 ⇒ 天然不进 --need 计数；
#      目录里另放 `DIAGNOSTIC_DO_NOT_SCORE.txt` 提醒后来人（带 nsys 的墙钟不可与容量轮比）。
#   2) **bench 与库一个字节都不换**：argv 从真跑中的轮子 /proc/<pid>/cmdline 抄（见 BENCH_ARGV），
#      LD_LIBRARY_PATH / CUDA_VISIBLE_DEVICES / CUDA_DEVICE_MAX_CONNECTIONS 也照抄；
#      唯一动的是 `-w`（预热次数，默认 200）与 `-r`（重复，默认 1）——只为把轨迹缩到能看，
#      **这属于诊断参数，不许反过来当成"容量轮的参数"**。
#   3) **开门才跑**：与容量轮同一道 gate，且**任何队列/别人的 bench 在跑就不起跑**
#      （诊断数据在被污染的机上照样会被误读成 kernel 慢）。
#
# 用法（.31）：
#   W=200 NOTLATER=$(date -u -d '+40 min' +%s) bash tools/prof_k50_1223.sh
#   bash tools/prof_k50_1223.sh --gate     # 只查一次门
#   DRY=1 bash tools/prof_k50_1223.sh      # 只打印将要执行的命令，不落 GPU
set -uo pipefail
P=${P:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
NSYS=${NSYS:-/usr/local/cuda-13.0/bin/nsys}          # 不在 PATH 里（which nsys 空手 ≠ 没装）
BENCH=${BENCH:-$P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench}
LIBDIR=${LIBDIR:-$P/libs/E}
PERFDIR=${PERFDIR:-$P/E2/acar/testBenches/perf}      # 真轮子的 cwd（vectors-50.yaml 在这儿）
W=${W:-200}                                          # 预热次数：诊断用 200，容量轮是 10000
R=${R:-1}
TAG=${TAG:-prof_k50_r1}
OUT=$P/runs31/$TAG
NOTLATER=${NOTLATER:-$(( $(date +%s) + 1800 ))}
DRY=${DRY:-0}
log() { echo "$(date -u '+%F %T') [PROF] $*" >&2; }

# 真轮子的 argv（12-23 07:24 UTC 从 /proc/1552944/cmdline 原样抄，只把 -w/-r 参数化）
BENCH_ARGV=(-i "$PERFDIR/vectors-50.yaml" -r "$R" -w "$W" -u 5 -d 0 -m 1 -B -K 1
            --P --G --b --g --M 8,42,42 -L --R -n --U --D)
LD_PATH="$LIBDIR:/home/ft/acar-prefix/usr/lib/aarch64-linux-gnu:/home/ft/acar-prefix/usr/lib/aarch64-linux-gnu/hdf5/serial/lib:/home/ft/acar-prefix/lib:/home/ft/acar-prefix-trt/usr/lib/aarch64-linux-gnu:$P/cuda128/lib"

[ -f "$P/tools/capgate_1223.sh" ] && . "$P/tools/capgate_1223.sh"
type gate >/dev/null 2>&1 || { log "缺 gate()：capgate_1223.sh 没部署 ⇒ 不开门就不跑"; exit 2; }
if [ "${1:-}" = "--gate" ]; then g=$(gate); rc=$?; echo "GATE rc=$rc out=[$g]"; exit $rc; fi

[ -x "$NSYS" ] || { log "nsys 不可执行：$NSYS"; exit 2; }
[ -x "$BENCH" ] || { log "bench 不存在：$BENCH"; exit 2; }
[ -f "$PERFDIR/vectors-50.yaml" ] || { log "缺 vectors-50.yaml"; exit 2; }
if [ "$DRY" = 1 ]; then
  echo "DRY: cd $PERFDIR && LD_LIBRARY_PATH=$LD_PATH CUDA_VISIBLE_DEVICES=$GPU_ID $NSYS profile \\"
  echo "       -t cuda,nvtx --cuda-graph-trace=node --export=sqlite --force-overwrite=true \\"
  echo "       -o $OUT/prof '$BENCH' ${BENCH_ARGV[*]}"
  exit 0
fi

# 起跑前：队列/别人的 bench 必须都不在
for i in $(seq 1 60); do
  now=$(date +%s); [ "$now" -ge "$NOTLATER" ] && { log "等不到安静窗口 ⇒ 放弃（诊断数据宁缺毋滥）"; exit 8; }
  qn=$(pgrep -f "capq1222[a-z]*\.sh|capqE_more_1223\.sh|cap_repoN_1223\.sh" 2>/dev/null | tr '\n' ' ')
  bn=$(pgrep -f cubb_gpu_test_bench 2>/dev/null | grep -v "^$$\$" | tr '\n' ' ')
  g=$(gate) || { log "gate 未过（$g）"; sleep 60; continue; }
  [ -n "${qn// /}" ] && { log "有队列在跑（$qn）⇒ 等"; sleep 60; continue; }
  [ -n "${bn// /}" ] && { log "有 bench 在跑（$bn）⇒ 等"; sleep 60; continue; }
  # 光看 pgrep 有时间窗（12-23 08:19 差 15 秒就让两个 bench 并跑 23 分钟）⇒ 拿不到 flock 不算开门
  exec 8>"/tmp/gpu${GPU_ID}.flock"
  flock -n 8 || { log "卡 #$GPU_ID 被别的链 flock 占着 ⇒ 等它收摊"; sleep 30; continue; }
  break
done
[ -s "$OUT/result.json" ] && { log "$OUT 已有 result.json ⇒ 拒绝往真实档案里写东西"; exit 7; }
mkdir -p "$OUT"

{ echo "tag=$TAG  started_utc=$(date -u '+%F %T')  **DIAGNOSTIC：带 nsys，墙钟不可与容量轮比，不进 --need 计数**"
  echo "nsys=$($NSYS --version 2>/dev/null | head -1)"
  echo "bench_argv=$(printf '%q ' "$BENCH" "${BENCH_ARGV[@]}")"
  echo "cwd=$PERFDIR  LD_LIBRARY_PATH=$LD_PATH  CUDA_VISIBLE_DEVICES=$GPU_ID  CUDA_DEVICE_MAX_CONNECTIONS=16"
  md5sum "$BENCH" "$LIBDIR"/libcuphy*.so 2>/dev/null
} > "$OUT/prof_provenance.txt"
echo "这一轮是 nsys 诊断轮：per-slot 时序不可用、不参与 PASS/FAIL、不参与任何 --need 计数。" \
  > "$OUT/DIAGNOSTIC_DO_NOT_SCORE.txt"

log "START $TAG W=$W R=$R（诊断轮）"
# nsys 要写 /tmp/nvidia/nsight_systems —— 共享机上那目录常被别的用户先建走（12-23 08:06 就是这么挂的，rc=1），
# 报错只有一句 Permission denied。给它一个自己的 TMPDIR，别去改 /tmp 的属主。
mkdir -p "$P/tmpnsys"
( cd "$PERFDIR" && env LD_LIBRARY_PATH="$LD_PATH" CUDA_VISIBLE_DEVICES="$GPU_ID" TMPDIR="$P/tmpnsys" \
    CUDA_DEVICE_MAX_CONNECTIONS=16 \
    timeout -k 60 "${TO_TIMEOUT:-1800}" "$NSYS" profile \
      -t cuda,nvtx --cuda-graph-trace=node --export=sqlite --force-overwrite=true \
      -o "$OUT/prof" "$BENCH" "${BENCH_ARGV[@]}" ) > "$OUT/prof_run.log" 2>&1
RC=$?
log "END $TAG rc=$RC out=$(ls -la "$OUT" 2>/dev/null | awk '{print $5,$9}' | tr '\n' ' ')"
[ -f "$OUT/prof.sqlite" ] && log "sqlite 已出：$OUT/prof.sqlite（下一步 tools/kprof_top_1223.py $OUT/prof.sqlite）"
exit $RC
