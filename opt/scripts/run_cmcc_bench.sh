#!/bin/bash
# run_cmcc_bench.sh —— 用**仓库默认值**跑 CMCC 的 golden / cap，一行命令。
#
#   用法: bash opt/scripts/run_cmcc_bench.sh <golden|cap> <K> [tag]
#   例:   bash opt/scripts/run_cmcc_bench.sh golden 50 g_k50
#         bash opt/scripts/run_cmcc_bench.sh cap    50 c_k50
#
# 设计原则（复现门）：
#   * **不注入任何优化开关**。S2_FOLD / S2_THIN_GX1 / CRC_PREP_MIN / S2_NO_FUSE 已烤进源码
#     默认值，环境里再出现它们就说明你在测第二个真值 —— 下面直接拒绝。
#   * CMCC 测试配置冻结：配置来自 opt/configs/cmcc_tdd_k50.yaml，只渲染四个机器相关占位，
#     小区数只通过 --start/--cap 传，不碰 yaml 里任何字段。
#   * 物理卡有运行期断言：measure.py 的 --gpu 只喂 nvidia-smi，bench 落在哪张卡只由
#     CUDA_VISIBLE_DEVICES 决定（fork 6c5adf6 才修好 MPS 分支这一枚）。每 5s 采一次
#     --query-compute-apps 比对目标卡 uuid，不一致就在结果里标 GPU_GUARD_FAIL 作废。
#
# 可覆盖的环境变量（都不是优化开关）：
#   GPU=0                        目标 GPU（单张 L20 ⇒ 0）
#   NUMA=auto                    该 GPU 的本地 NUMA 节点（auto = 从 nvidia-smi topo -m 取）
#   BENCH=<build>/testBenches    cubb_gpu_test_bench 所在目录的父目录
#   VECTORS=<dir>                测试向量目录（PEAK54_REF_*_gNB_CUPHY_s0p0.h5）
#   PYTHON=python3               measure.py 解释器（要带 yaml/numpy）
#   BUILD=<repo>/build-repro     构建树
#   LOCK=/tmp/gpu$GPU.lock       同卡互斥锁
set -u

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
MODE=${1:?mode: golden|cap}
K=${2:?K: 小区数}
TAG=${3:-${MODE}_k${K}_$(date +%H%M%S)}

BUILD=${BUILD:-$REPO/build-repro}
BENCH=${BENCH:-$BUILD/testBenches}
VECTORS=${VECTORS:?请设 VECTORS=<测试向量目录>}
PYTHON=${PYTHON:-python3}
GPU=${GPU:-0}
NUMA=${NUMA:-auto}
PERM=$REPO/testBenches/perf
OUT=${OUT:-$PWD/runs/$TAG}

for v in S2_FOLD S2_THIN_GX1 CRC_PREP_MIN S2_NO_FUSE CUPHY_PUSCH_RX_PDBG; do
    if [ -n "${!v:-}" ]; then
        echo "FAIL: 环境里注入了优化开关 $v=${!v} —— 仓库默认值才是交付口径，请 unset 后重跑" >&2
        exit 6
    fi
done

BEXE=$BENCH/cubb_gpu_test_bench/cubb_gpu_test_bench
[ -x "$BEXE" ] || { echo "FAIL: 找不到 bench：$BEXE（先跑 opt/scripts/build_repro.sh bench）" >&2; exit 3; }
[ -f "$PERM/measure.py" ] || { echo "FAIL: 找不到 $PERM/measure.py（sparse-checkout 要带上 testBenches）" >&2; exit 3; }
N_PDBG=$(strings "$BEXE" | grep -c 'PDBG]' || true)
[ "$N_PDBG" = "0" ] || { echo "FAIL: bench 里还有 $N_PDBG 处 [PDBG] 调试打印（PUSCH 关键路径上每 slot 三次 stderr），本轮数字不可用" >&2; exit 7; }

GPU_UUID=$(nvidia-smi --query-gpu=uuid --format=csv,noheader -i "$GPU" | tr -d ' ')
[ -n "$GPU_UUID" ] || { echo "FAIL: 取不到 GPU$GPU 的 uuid" >&2; exit 3; }
if [ "$NUMA" = "auto" ]; then
    # nvidia-smi topo -m 每行第一列是设备名，末列是 "CPU_affinity NUMA..."；取该行第一个纯数字列
    NUMA=$(nvidia-smi topo -m 2>/dev/null | awk -v g="GPU$GPU" '$1==g{for(i=2;i<=NF;i++) if($i ~ /^[0-9]+$/){print $i; exit}}')
    [ -n "$NUMA" ] || { echo "WARN: topo -m 没给出 NUMA 节点，退回 0" >&2; NUMA=0; }
fi

mkdir -p "$OUT"
sed -e "s|__TESTBENCH_DIR__|$BENCH|g" \
    -e "s|__TESTVECTORS_DIR__|$VECTORS|g" \
    -e "s|__GPU__|$GPU|g" \
    -e "s|__NUMA__|$NUMA|g" \
    "$REPO/opt/configs/cmcc_tdd_k50.yaml" > "$OUT/cmcc_k$K.yaml"
grep -q "__" "$OUT/cmcc_k$K.yaml" && { echo "FAIL: yaml 还有未渲染的占位" >&2; exit 3; }

EXTRA=""
[ "$MODE" = "golden" ] && EXTRA="--enable_ref_check"

LOCK=${LOCK:-/tmp/gpu$GPU.lock}
WATCH=$OUT/gpu_watch.txt; : > "$WATCH"
( for i in $(seq 1 1200); do sleep 5
    for p in $(pgrep -f "cubb_gpu_test_bench -i" 2>/dev/null); do
      nvidia-smi --query-compute-apps=pid,gpu_uuid,used_memory --format=csv,noheader 2>/dev/null | grep "^$p,"
    done
  done > "$WATCH" 2>/dev/null ) &
WATCH_PID=$!

# CUDA_VISIBLE_DEVICES 必须导出：它才是"bench 落在哪张物理卡"的唯一真源
export CUDA_VISIBLE_DEVICES=$GPU
( cd "$PERM" || exit 9
  exec 9>"$LOCK" && flock -x 9
  "$PYTHON" measure.py --yaml "$OUT/cmcc_k$K.yaml" --cuphy "$BENCH" --vectors "$VECTORS" \
      --start "$K" --cap "$K" --gpu "$GPU" --numa "$NUMA" $EXTRA ) > "$OUT/run.log" 2>&1
RC=$?

sleep 2; kill "$WATCH_PID" 2>/dev/null
SEEN=$(sort -u "$WATCH" | awk -F', ' -v u="$GPU_UUID" '$2==u{c++} END{print c+0}')
OTHER=$(sort -u "$WATCH" | awk -F', ' -v u="$GPU_UUID" '$2!=u{print $2}' | sort -u | tr '\n' ' ')
{
  echo "rc=$RC mode=$MODE K=$K gpu=$GPU($GPU_UUID) numa=$NUMA bench=$(md5sum "$BEXE" | cut -c1-8)"
  echo "gpu_guard on_target=${SEEN:-0} other=[$OTHER]"
  { [ "${SEEN:-0}" -ge 1 ] && [ -z "${OTHER// /}" ]; } || echo "!!! GPU_GUARD_FAIL 有进程不在 GPU$GPU 上，本轮作废"
  grep -ihE "ref_check|mismatch|undefined symbol|slots run" "$OUT/run.log" | head -6
} | tee "$OUT/summary.txt"
cp -f "$PERM"/sweep_*.json "$OUT/result.json" 2>/dev/null
[ "$RC" = "0" ] || echo "见 $OUT/run.log" >&2
