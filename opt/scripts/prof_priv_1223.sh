#!/bin/bash
# prof_priv_1223.sh —— K=50 的 nsys **per-kernel 诊断轮**（只为归因，绝不进容量记账）。
#
# 排查记录（12-23，三枚空轨迹换来的结论，别再重复踩）：
#   1) prof_k50_r2（普通用户，-K 1 --G）：21 分钟只有 552 条 kernel 记录、时长中位 51ms（整图折叠）。
#   2) profng_r1（普通用户，-K 0 --G）：整张 CUPTI_ACTIVITY_KIND_KERNEL 表都没有。
#   3) profpriv_r1（**sudo**，-K 1 --G）：照样只有 23 条 RUNTIME、没有 KERNEL 表
#      ⇒ **不是权限问题**（/proc/driver/nvidia/params 的 RmProfilingAdminOnly 虽然 =1，但实测
#         /tmp/triv_1223.cu 这种普通上下文的 kernel，普通用户 sudo 都收得到 50/50 条）。
#   4) 拦路的是 **--G（绿上下文 / use_green_contexts）**：带 --G 的 bench CUPTI 一条 kernel 都看不见。
#      ⇒ 想要 per-kernel 账就得 **GCFLAG=0**（不带 --G）。
#
# ⚠ 口径声明（务必读）：
#   * GCFLAG=1 + GRAPHFLAG=1 = 交付口径（绿上下文 + CUDA 图），但**这种配置下没有 per-kernel 数据**；
#   * GCFLAG=0 = 关掉绿上下文 ⇒ 没有"每链一份 SM 配额"（交付档 PDSCH 只占 56/92 SM），
#     单 kernel 时长与交付档必有出入 ⇒ 这份轨迹只能回答"DL 链由哪些 kernel 串成、各自多久、谁等谁"，
#     **不能**用来主张墙钟/余量/位次差；
#   * 本支也不锁频、不经 MPS（绿上下文模式下上游本来就把 MPS 停了，实测板上也没有 mps 守护进程）；
#   * 目录里 DIAGNOSTIC_DO_NOT_SCORE.txt，且不落 result.json/summary.txt ⇒ score_run.py 天然认不到。
#
# 用法（.31，口令从 stdin；不锁频时随便给个空行也行——sudo 只在收摊 chown 时用）：
#   GCFLAG=0 GRAPHFLAG=1 W=60 TAG=profnogc_r1 TO_TIMEOUT=600 bash tools/prof_priv_1223.sh < ~/.sudo_pw
set -uo pipefail
P=${P:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
NSYS=${NSYS:-/usr/local/cuda-13.0/bin/nsys}
BENCH=${BENCH:-$P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench}
LIBDIR=${LIBDIR:-$P/libs/E}
PERFDIR=${PERFDIR:-$P/E2/acar/testBenches/perf}
W=${W:-60}; R=${R:-1}
GRAPHFLAG=${GRAPHFLAG:-1}      # -K 1 = CUDA 图（交付口径）
GCFLAG=${GCFLAG:-1}            # --G  = 绿上下文（交付口径）；0 = 关掉，只为让 CUPTI 看得见 kernel
TAG=${TAG:-profpriv_r1}
OUT=$P/runs31/$TAG
DRY=${DRY:-0}
log() { echo "$(date -u "+%F %T") [PROFPRIV] $*" >&2; }
PW=$(cat - 2>/dev/null | head -1)
GCARG=()
[ "$GCFLAG" = 1 ] && GCARG=(--G)
BENCH_ARGV=(-i "$PERFDIR/vectors-50.yaml" -r "$R" -w "$W" -u 5 -d 0 -m 1 -B -K "$GRAPHFLAG"
            --P "${GCARG[@]}" --b --g --M 8,42,42 -L --R -n --U --D)
LD_PATH="$LIBDIR:/home/ft/acar-prefix/usr/lib/aarch64-linux-gnu:/home/ft/acar-prefix/usr/lib/aarch64-linux-gnu/hdf5/serial/lib:/home/ft/acar-prefix/lib:/home/ft/acar-prefix-trt/usr/lib/aarch64-linux-gnu:$P/cuda128/lib"
[ -f "$P/tools/capgate_1223.sh" ] && . "$P/tools/capgate_1223.sh"
type gate >/dev/null 2>&1 || { log "缺 gate()：capgate_1223.sh 没部署 ⇒ 不开门就不跑"; exit 2; }
[ -x "$NSYS" ] || { log "nsys 不可执行：$NSYS"; exit 2; }
[ -x "$BENCH" ] || { log "bench 不存在：$BENCH"; exit 2; }
if [ "$DRY" = 1 ]; then echo "DRY: nsys -> $OUT/prof.sqlite   bench argv: ${BENCH_ARGV[*]}"; exit 0; fi
for i in $(seq 1 40); do
  qn=$(pgrep -f "capq1222[a-z]*\.sh|capqE_more_1223\.sh|cap_repoN_1223\.sh|lockqueue_[1]223|lockr[3]_1223" 2>/dev/null | tr "\n" " ")
  bn=$(pgrep -f cubb_gpu_test_bench 2>/dev/null | grep -v "^$$\$" | tr "\n" " ")
  g=$(gate) || { log "gate 未过（$g）"; sleep 60; continue; }
  [ -n "${qn// /}" ] && { log "有队列在跑（$qn）⇒ 等"; sleep 60; continue; }
  [ -n "${bn// /}" ] && { log "有 bench 在跑（$bn）⇒ 等"; sleep 60; continue; }
  exec 8>"/tmp/gpu${GPU_ID}.flock"; flock -n 8 || { log "卡 #$GPU_ID 被 flock 占着 ⇒ 等"; sleep 30; continue; }
  break
done
[ -s "$OUT/result.json" ] && { log "$OUT 已有 result.json ⇒ 拒绝往真档案里写"; exit 7; }
mkdir -p "$OUT" "$P/tmpnsys"
{ echo "tag=$TAG  started_utc=$(date -u "+%F %T")  **DIAGNOSTIC：nsys 轨迹；墙钟/余量不作证据，不进 --need 计数**"
  echo "GCFLAG=$GCFLAG(1=绿上下文=交付口径但拿不到 per-kernel；0=关掉绿上下文只为让 CUPTI 看得见) GRAPHFLAG=$GRAPHFLAG -w=$W -r=$R"
  echo "no_green_contexts_caveat=没有每链 SM 配额(交付档 PDSCH 只占 56/92 SM) ⇒ 单 kernel 时长与交付档有出入"
  echo "nsys=$($NSYS --version 2>/dev/null | head -1)"
  echo "bench_argv=$(printf "%q " "$BENCH" "${BENCH_ARGV[@]}")"
  echo "cwd=$PERFDIR  LD_LIBRARY_PATH=$LD_PATH  CUDA_VISIBLE_DEVICES=$GPU_ID  CUDA_DEVICE_MAX_CONNECTIONS=16  MPS=未启用"
  echo "clocks.sm_at_start=$(nvidia-smi -i $GPU_ID --query-gpu=clocks.sm --format=csv,noheader)  （本支不锁频）"
  md5sum "$BENCH" "$LIBDIR"/libcuphy*.so 2>/dev/null
} > "$OUT/prof_provenance.txt"
echo "nsys per-kernel 诊断轮：只作归因；不参与 PASS/FAIL、不参与任何 --need 计数。" > "$OUT/DIAGNOSTIC_DO_NOT_SCORE.txt"
log "START $TAG W=$W R=$R -K $GRAPHFLAG GCFLAG=$GCFLAG"
( cd "$PERFDIR" && env LD_LIBRARY_PATH="$LD_PATH" CUDA_VISIBLE_DEVICES="$GPU_ID" TMPDIR="$P/tmpnsys" \
    CUDA_DEVICE_MAX_CONNECTIONS=16 \
    timeout -s INT -k 180 "${TO_TIMEOUT:-600}" "$NSYS" profile \
      --resolve-symbols=false -t cuda,nvtx --cuda-graph-trace node --export=sqlite --force-overwrite=true \
      -o "$OUT/prof" "$BENCH" "${BENCH_ARGV[@]}" ) > "$OUT/prof_run.log" 2>&1
RC=$?
[ -n "${PW// /}" ] && printf "%s\n" "$PW" | sudo -S -p "" chown -R "$(id -u):$(id -g)" "$P/tmpnsys" 2>/dev/null
log "END $TAG rc=$RC out=$(ls -la "$OUT" 2>/dev/null | awk "{print \$5,\$9}" | tr "\n" " ")"
exit $RC
