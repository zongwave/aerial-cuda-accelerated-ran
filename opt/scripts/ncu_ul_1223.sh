#!/bin/bash
# ncu_ul_1223.sh —— 给 `eqMmseSoftDemapKernel` 做一次定点 roofline（12-23）
#
# 为什么是它：从 K=50 的 nsys 档 `runs31/prof_k50_r2/prof.sqlite` 剔掉探针类 kernel 之后，
# 上行链的 SM·µs 需求（用 block·µs 作代理）构成是
#   eqMmseSoftDemap 62.9% / 信道估计组(chEst+coefComp+noiseIntf+filter) 29.8% / **ldpc2 只有 2.3%** / 其余 5%
# ⇒ "26% 上行 SM·µs"这种量级的缺口**只有这一个地方放得下**（其余全部加起来才 37%）。
# 而这个 kernel 在 .31 上**从来没有过 roofline 档案**（全树 `find -name '*.ncu-rep'` 为空）。
#
# 三条不可省口径：
#  1) `--clock-control none`：ncu 默认会自己锁频，那样测出来的"计算/带宽占比"就不是
#     交付口径的时钟了。本脚本自己按 CMCC yaml 的 freq 锁 1980，再让 ncu 别碰。
#  2) 必须走 flock（独立进程非阻塞探测），否则和容量轮并跑 ⇒ 两边全废（12-23 08:43 血案）。
#  3) `--launch-count 2 --kill 1`：ncu 的 kernel replay 会把每次 launch 重放很多遍，
#     按真实 launch 全采会吃掉整个板窗；采够 2 次直接掐掉 target。
#     bench 侧 `-w/-u` **保持母本轮（prof_k50_r2）原值 200/5**，不为省时间改小——
#     改小等于换问题规模，采出来的占比就不能和 62.9% 那份结论对齐。
#
# 已知偏差（不影响"受限类型"判定，但记下来免得日后误用这组绝对数）：
#   容量轮外壳是 `CUDA_MPS_PIPE_DIRECTORY=. … numactl --cpunodebind=4 --membind=4 bench …`，
#   本脚本没套 numactl——CPU/内存亲和不改 device 侧计数器；且板上当前**没有** MPS 守护
#   （`pgrep -af mps` 为空），那个环境变量是空转。
#   vectors 已核：E2/acar 与 acar 两份 `vectors-50.yaml` md5 相同（a7473e84…），不存在选错目录。
set -uo pipefail
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
YAML=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
PERM=${VECROOT:-$P/E2/acar/testBenches/perf}   # 与 prof_k50_r2 的 cwd/vectors 同口径
# VECTORS_K 可换档：`ncu_both_1223.sh` 第二棒要采**交付档**（探针实测最高 PASS 那一档），
# 因为卡点通道只在接近上限时才有意义；第一棒保持 50 不动，是为了和 §5.5 那份占比账可比。
VK=${VECTORS_K:-50}
BD=$P/bench_clone; LIB=$P/libs/E
PW=$(cat $HOME/.sudo_pw)
KNAME=${KNAME:-eqMmseSoftDemap}
NCU=$(command -v ncu || echo /usr/local/cuda/bin/ncu)
LOCKF=/tmp/gpu${GPU_ID}.flock
# OUT_DIR 可覆盖：同一支脚本要能跑**下行**那一组 kernel（`ncu_both_1223.sh` 第二棒），
# 两棒的产物必须分开落盘，否则第二棒 -f 覆盖第一棒的 sol.ncu-rep，前一棒的数据就没了。
OUT=${OUT_DIR:-$P/runs31/ncu_ul_1223}; mkdir -p "$OUT"
nv() { printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi "$@" >/dev/null 2>&1; }
# 时钟守卫（12-23 抓到 zE50lk_r8 被越权 -rgc 打成 boost 口径）：见 clock_guard_1223.sh 头部说明
source "$(dirname "${BASH_SOURCE[0]}")/clock_guard_1223.sh" \
  || { echo "缺 clock_guard_1223.sh ⇒ 不许动时钟（宁停不脏）"; exit 7; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
FREQ=$(awk '/^[[:space:]]*freq:/{gsub(/[^0-9]/,"",$2); print $2; exit}' "$YAML")
trap '{ nv_clock -rgc; echo "$(date -u +%T) trap 还原 clocks.sm=$(q)MHz"; }' EXIT

flock -n "$LOCKF" -c true || { echo "GPU#$GPU_ID 被别的测试链占着 ⇒ 不起跑"; exit 4; }
[ -x "$NCU" ] || { echo "找不到 ncu"; exit 2; }
[ -f "$PERM/vectors-$VK.yaml" ] || { echo "缺 $PERM/vectors-$VK.yaml"; exit 2; }
BM=$(md5sum "$BD/cubb_gpu_test_bench/cubb_gpu_test_bench" | cut -c1-8)
[ "$BM" = "82f41c66" ] || { echo "bench 身份 $BM ≠ 82f41c66（容量臂那颗）⇒ 不起跑"; exit 5; }

nv_clock -lgc "$FREQ"; sleep 2
echo "锁频 clocks.sm=$(q)MHz（yaml freq=$FREQ） ncu=$NCU  过滤 kernel~$KNAME"
# 库路径**照抄 prof_k50_r2/prof_provenance.txt 里那一轮实际用的值**（逐段对齐），不要凭记忆拼：
# 之前这里引用了一个本脚本里根本没定义的 $BV，在 `set -u` 下会让脚本在 export 那行当场死掉。
ACAR=$HOME/acar-prefix
export LD_LIBRARY_PATH=$LIB:$ACAR/usr/lib/aarch64-linux-gnu:$ACAR/usr/lib/aarch64-linux-gnu/hdf5/serial/lib:$ACAR/lib:$HOME/acar-prefix-trt/usr/lib/aarch64-linux-gnu:$P/cuda128/lib
export CUDA_VISIBLE_DEVICES=$GPU_ID CUDA_DEVICE_MAX_CONNECTIONS=16
# ⚠ **采的是哪几枚 launch，必须自己说清楚**（12-23 复盘出来的坑）：
#   bench 侧是 `-w ${WARM:-200} -r 1` ⇒ 前 200 次迭代是 warmup；而 --launch-count 没有 skip 时
#   取的是**最先命中的 N 枚** ⇒ 采到的其实是 **warmup 段的 launch**。
#   "两枚 launch 尺寸逐条相同"≠"这是稳态"——warmup 段本来就在重复同一个形状。
#   要拿稳态段就传 SKIP（≥ WARM 的枚数；一帧发射几枚要看 nsys，别拍脑袋），
#   否则就把结论限定在"warmup 形状"上，别拿它的 µs 去乘帧。
COMMON=(--clock-control none --replay-mode kernel --kernel-name "regex:$KNAME"
        --launch-skip "${SKIP:-0}" --launch-count "${LC:-2}" --kill 1
        --section SpeedOfLight --section MemoryWorkloadAnalysis
        --section Occupancy --section WarpStateStats -f -o "$OUT/sol")
# --kill 1：采够 --launch-count 就把 target 掐掉。没有它，ncu 采完之后 bench 还会
# 按容量轮的节奏跑到底（约 37 分钟白等）；有了它才敢把 bench 侧 -w/-u 保持母本原值。
cd "$PERM" || exit 9
echo "== 先试免 sudo =="
"$NCU" "${COMMON[@]}" "$BD/cubb_gpu_test_bench/cubb_gpu_test_bench" \
  -i "$PERM/vectors-$VK.yaml" -r 1 -w "${WARM:-200}" -u 5 -d 0 -m 1 -B -K 1 --P --G --b --g \
  --M 8,42,42 -L --R -n --U --D > "$OUT/ncu_run.log" 2>&1
RC=$?
if grep -q "ERR_NVGPUCTRPERM\|permission" "$OUT/ncu_run.log"; then
  echo "== 计数器权限不足 ⇒ 带 sudo 重试 =="
  printf '%s\n' "$PW" | sudo -S -p '' "$NCU" "${COMMON[@]}" env LD_LIBRARY_PATH="$LD_LIBRARY_PATH" \
    CUDA_VISIBLE_DEVICES=$GPU_ID CUDA_DEVICE_MAX_CONNECTIONS=16 \
    "$BD/cubb_gpu_test_bench/cubb_gpu_test_bench" -i "$PERM/vectors-$VK.yaml" \
    -r 1 -w "${WARM:-200}" -u 5 -d 0 -m 1 -B -K 1 --P --G --b --g --M 8,42,42 -L --R -n --U --D \
    >> "$OUT/ncu_run.log" 2>&1
  RC=$?
fi
nv_clock -rgc
echo "== 收摊 rc=$RC；出表 =="
"$NCU" --import "$OUT/sol.ncu-rep" --page details 2>/dev/null | head -80 || tail -20 "$OUT/ncu_run.log"
# 再落一份机器可读的 raw CSV：判"计算受限/带宽受限"要看具体计数器
# （sm__throughput / gpu__compute_memory_throughput / dram__throughput / 达成占用率），
# 从 details 文本里扒数字容易看串行；raw 页一 kernel 一行，直接 pandas/awk 对齐。
"$NCU" --import "$OUT/sol.ncu-rep" --csv --page raw > "$OUT/sol_raw.csv" 2> "$OUT/sol_raw.err" \
  || { echo "raw CSV 导出失败"; tail -5 "$OUT/sol_raw.err"; }
echo "== 关键计数器（没有则说明本轮没采到，别拿空表下结论）=="
KEYRE='sm__throughput\.avg\.pct_of_peak_sustained_elapsed|gpu__compute_memory_throughput|dram__throughput\.avg\.pct|sm__warps_active\.avg\.pct_of_peak_sustained_active'
head -1 "$OUT/sol_raw.csv" 2>/dev/null | tr ',' '\n' | grep -n -E "$KEYRE" | head -20 || true
echo "DIAGNOSTIC：本轮只用于判 kernel 的受限类型，per-slot 时序不可用，不进 --need 计数" \
  > "$OUT/DIAGNOSTIC_DO_NOT_SCORE.txt"
exit $RC
