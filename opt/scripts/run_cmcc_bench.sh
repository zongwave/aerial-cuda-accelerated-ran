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
#   * CMCC 测试配置冻结：配置来自 opt/configs/cmcc_tdd_k50.yaml（K=50 判据档，PDSCH[36,56]）
#     或 CONFIG=opt/configs/cmcc_tdd_k49.yaml（**K=49 交付档**，PDSCH[32,59]），只渲染四个机器相关
#     占位，小区数只通过 --start/--cap 传，不碰 yaml 里任何其它字段。
#   * 物理卡有运行期断言：measure.py 的 --gpu 只喂 nvidia-smi，bench 落在哪张卡只由
#     CUDA_VISIBLE_DEVICES 决定（fork 6c5adf6 才修好 MPS 分支这一枚）。每 5s 采一次
#     --query-compute-apps 比对目标卡 uuid，不一致就在结果里标 GPU_GUARD_FAIL 作废。
#
# 可覆盖的环境变量（都不是优化开关）：
#   GPU=0                        目标 GPU（单张 L20 ⇒ 0）
#   NUMA=auto                    该 GPU 的本地 NUMA 节点（auto = 从 nvidia-smi topo -m 取）
#   BENCH=<build>/testBenches    cubb_gpu_test_bench 所在目录的父目录
#   VECTORS=<dir>                测试向量目录（PEAK54_REF_*_gNB_CUPHY_s0p0.h5）
#   PYTHON=python3               measure.py 解释器。要带 yaml/numpy/h5py/cuda-python
#                                （进门 1 秒 preflight，缺 ⇒ 退出码 9，见坑表第 14 格）
#   BUILD=<repo>/build-repro     构建树
#   CONFIG=<repo>/opt/configs/cmcc_tdd_k50.yaml
#                                测试配置。**交付档 K=49 用 cmcc_tdd_k49.yaml**（只差 SM 配额）
#   LOCK=/tmp/gpu$GPU.lock       同卡互斥锁
#   LOCK_CLOCKS=0                默认 0 ⇒ 给 measure.py 传 --no_gpu_config：**不碰** -lgc/-pl/-pm
#                                （交付档的数就是不锁频测出来的，且共享机上没有 root）
#                                =1 走上游严格路径：锁不上就整轮失败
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
# 库搜索路径：**调用方给的排前面**，构建树里存在的目录只追加在后面。
# bench 的 RUNPATH 是编译时的绝对路径 ⇒ 二进制一旦离开构建树就找不到 libcuphy/libcuphy_ldpc，
# 而"一台机器编译、另一台机器计时"正是我们的常规做法。
for _d in "$BUILD/cuPHY/src/cuphy" "$BUILD/cuPHY/util/aerial_utils" \
          "$BUILD/cuPHY/nvlog" "$BUILD/_acar_fmtlog"; do
    [ -d "$_d" ] || continue
    LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}$_d"
done
export LD_LIBRARY_PATH
CONFIG=${CONFIG:-$REPO/opt/configs/cmcc_tdd_k50.yaml}
[ -f "$CONFIG" ] || { echo "FAIL: 找不到配置 $CONFIG" >&2; exit 3; }
[ -x "$BEXE" ] || { echo "FAIL: 找不到 bench：$BEXE（先跑 opt/scripts/build_repro.sh bench）" >&2; exit 3; }
[ -f "$PERM/measure.py" ] || { echo "FAIL: 找不到 $PERM/measure.py（sparse-checkout 要带上 testBenches）" >&2; exit 3; }
# 向量身份门（12-22）：bit-exact 结论的前提是"参考输出出自**同一批** CMCC 向量"。
# 三条期望指纹与 opt/BUILD_REPRO.md 的表同源（12-22 拿 .31 上真实在用的三份重新 sha256sum 复核过）。
# 缺文件或指纹不符就停在这里 —— 而不是跑完 40 分钟后 ref_check FAIL，再花半天去猜
# "是代码变了还是数据换了"。三张 .h5 两种模式都要（yaml 的 override_test_vectors 三条全指 VECTORS）。
# 确实要拿自己的数据包测（结论就不能再和本文对表）：VECTORS_CHECK=0。
VECTORS_CHECK=${VECTORS_CHECK:-1}
V_EXPECT="e7354c06e55a9ffe PEAK54_REF_DL_PDSCH_gNB_CUPHY_s0p0.h5
75a47541c71ec0fd PEAK54_REF_UL_PUSCH_gNB_CUPHY_s0p0.h5
1969aa20496b3343 TVnr_ULMIX_4417_PRACH_gNB_CUPHY_s0p0.h5"
VSUM=""; VBAD=0
while read -r want name; do
    [ -n "${name:-}" ] || continue
    f="$VECTORS/$name"
    if [ ! -f "$f" ]; then
        echo "FAIL: 缺测试向量 $f —— 三份 .h5 由 CMCC 提供、不入库，取法与指纹见 opt/BUILD_REPRO.md" >&2
        VBAD=1; continue
    fi
    got=$(sha256sum "$f" | cut -c1-16)
    VSUM="${VSUM}${name}=${got}"$'\n'
    if [ "$got" != "$want" ]; then
        echo "FAIL: $name 实测 sha256/16=$got，本文全部结论的前提是 $want" >&2
        echo "      数据不同 ⇒ ref_check 与时序数字都不可比。确认要测自己的包：VECTORS_CHECK=0 重跑" >&2
        VBAD=1
    fi
done <<< "$V_EXPECT"
if [ "$VBAD" != 0 ] && [ "$VECTORS_CHECK" = "1" ]; then exit 8; fi
[ "$VBAD" = 0 ] || echo "WARN: 向量指纹与本文不同（VECTORS_CHECK=$VECTORS_CHECK 放行）—— 本轮数字**不许**与 BUILD_REPRO.md 对表" >&2

# python 运行期依赖门（12-22）：measure.py 顶层 import h5py/yaml/numpy，
# measure/nomig.py 顶层 from cuda.bindings import runtime。缺了它**不是少个功能**，而是
# MPS 配好、bench 起来之后才在 traceback 里死 ⇒ 几十分钟的窗口白等（12-22 .30 真撞过）。
# 1 秒的 preflight 换掉一次这种浪费。
if ! "$PYTHON" -c 'import yaml,numpy,h5py' >/dev/null 2>&1; then
    echo "FAIL: $PYTHON 缺 yaml/numpy/h5py 之一 ⇒ measure.py 根本起不来。装：$PYTHON -m pip install pyyaml numpy h5py" >&2
    exit 9
fi
if ! "$PYTHON" -c 'from cuda.bindings import runtime' >/dev/null 2>&1; then
    echo "FAIL: $PYTHON 没有 cuda-python（measure/nomig.py 顶层要 from cuda.bindings import runtime）" >&2
    echo "      装：$PYTHON -m pip install cuda-python。注意跑分用的是 PYTHON，不是构建用的 PYBIN（pybind11）" >&2
    exit 9
fi

N_PDBG=$(strings "$BEXE" | grep -c 'PDBG]' || true)
[ "$N_PDBG" = "0" ] || { echo "FAIL: bench 里还有 $N_PDBG 处 [PDBG] 调试打印（PUSCH 关键路径上每 slot 三次 stderr），本轮数字不可用" >&2; exit 7; }

GPU_UUID=$(nvidia-smi --query-gpu=uuid --format=csv,noheader -i "$GPU" | tr -d ' ')
CLK_BEFORE=$(nvidia-smi --query-gpu=clocks.sm --format=csv,noheader -i "$GPU" | tr -dc '0-9')
[ -n "$GPU_UUID" ] || { echo "FAIL: 取不到 GPU$GPU 的 uuid" >&2; exit 3; }
if [ "$NUMA" = "auto" ]; then
    # nvidia-smi topo -m 每行第一列是设备名，末列是 "CPU_affinity NUMA..."；取该行第一个纯数字列
    NUMA=$(nvidia-smi topo -m 2>/dev/null | awk -v g="GPU$GPU" '$1==g{for(i=2;i<=NF;i++) if($i ~ /^[0-9]+$/){print $i; exit}}')
    [ -n "$NUMA" ] || { echo "WARN: topo -m 没给出 NUMA 节点，退回 0" >&2; NUMA=0; }
fi

mkdir -p "$OUT"
printf '%s\n' "$VSUM" | sed '/^$/d' > "$OUT/vectors.sha256"
sed -e "s|__TESTBENCH_DIR__|$BENCH|g" \
    -e "s|__TESTVECTORS_DIR__|$VECTORS|g" \
    -e "s|__GPU__|$GPU|g" \
    -e "s|__NUMA__|$NUMA|g" \
    "$CONFIG" > "$OUT/cmcc_k$K.yaml"
grep -q "__" "$OUT/cmcc_k$K.yaml" && { echo "FAIL: yaml 还有未渲染的占位" >&2; exit 3; }

EXTRA=""
[ "$MODE" = "golden" ] && EXTRA="--enable_ref_check"
# 频率口径必须和交付测量一致：不锁频。上游 measure.py 无条件 `sudo nvidia-smi -lgc <freq>`
# 且 check=True ⇒ 没有 root 的机器上裸 clone 照文档跑，会在 bench 启动**之前**抛
# CalledProcessError 直接死掉（12-22 在 .30 用假 nvidia-smi 钉死：strict 分支
# `sudo nvidia-smi -i 0 -lgc 1980` 退出码 1、整轮未开始；--no_gpu_config 分支一次都没碰配置）。
LOCK_CLOCKS=${LOCK_CLOCKS:-0}
[ "$LOCK_CLOCKS" = "1" ] || EXTRA="$EXTRA --no_gpu_config"

touch "$OUT/.stamp"
LOCK=${LOCK:-/tmp/gpu$GPU.lock}
WATCH=$OUT/gpu_watch.txt; : > "$WATCH"
# ⚠ 只 grep 进程名会把同机**别人的** bench（或你在别的 cwd 起的探针）一起算进 other=[...]。
# ⚠⚠ 但也**不能**写成 `-i $VECTORS`：bench 的 -i 参数不是向量目录，而是 measure.py 现生成在
#   cwd 里的 `<PERM>/vectors-<K>.yaml`。12-22 在 .31 拿活着的 bench 实测过：
#     `cubb_gpu_test_bench -i <VECTORS>` 命中 0    `cubb_gpu_test_bench -i <PERM>/vectors` 命中 2
#   ⇒ 旧写法让 SEEN 恒 0，每一轮都被自己盖成 GPU_GUARD_FAIL —— 照文档复现的人第一眼看到的
#     是"我这轮作废了"，而这不是任何真信息。
#   ⇒ 认**绝对 exe 路径 + `-i`**：既锁定本轮那颗二进制（别人的 bench 路径不同、别的臂也不同），
#     又天然要求它真在跑这条 sweep。
MINE="$BEXE -i"
( for i in $(seq 1 1440); do sleep 5
    for p in $(pgrep -f "$MINE" 2>/dev/null); do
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
CLK_AFTER=$(nvidia-smi --query-gpu=clocks.sm --format=csv,noheader -i "$GPU" | tr -dc '0-9')
SEEN=$(sort -u "$WATCH" | awk -F', ' -v u="$GPU_UUID" '$2==u{c++} END{print c+0}')
OTHER=$(sort -u "$WATCH" | awk -F', ' -v u="$GPU_UUID" '$2!=u{print $2}' | sort -u | tr '\n' ' ')
{
  echo "rc=$RC mode=$MODE K=$K gpu=$GPU($GPU_UUID) numa=$NUMA bench=$(md5sum "$BEXE" | cut -c1-8)"
  echo "vectors sha256/16: $(tr '\n' ' ' < "$OUT/vectors.sha256")(check=$VECTORS_CHECK)"
  echo "clocks_sm: before=${CLK_BEFORE:-?}MHz after=${CLK_AFTER:-?}MHz  lock_clocks=$LOCK_CLOCKS (0=交付口径不锁频)"
  echo "gpu_guard on_target=${SEEN:-0} other=[$OTHER]"
  { [ "${SEEN:-0}" -ge 1 ] && [ -z "${OTHER// /}" ]; } || echo "!!! GPU_GUARD_FAIL 有进程不在 GPU$GPU 上，本轮作废"
  grep -ihE "ref_check|mismatch|undefined symbol|slots run" "$OUT/run.log" | head -6
} | tee "$OUT/summary.txt"
# 取数：结果真名 = <前缀>_sweep_graphs_<uc>_<pattern>.json（"sweep" 不在词首，见
#   measure/TDD/run.py:747）⇒ `cp sweep_*.json` 这种写法**永远抓不到**，轮跑完了产物被静默丢掉。
#   ⇒ 用 mtime 标记认本轮新产物；顺带把 bench 的原始 stdout buffer-<K>.txt 一起留档
#     （yaml 里 save_buffers: true 才有；measure.py 读完默认 os.remove）——判定要能脱离解析器复算。
for f in $(find "$PERM" -maxdepth 1 -name '*.json' -newer "$OUT/.stamp" 2>/dev/null \
           | grep -E 'sweep|power|error'); do
  base=$(basename "$f")
  case "$base" in *sweep*) cp -f "$f" "$OUT/result.json" ;; esac
  mv -f "$f" "$OUT/$base"     # 从仓库树里拿走，避免下一轮把上一轮的产物当成本轮的
done
for f in "$PERM"/buffer-*.txt; do [ -f "$f" ] && mv -f "$f" "$OUT/"; done
[ -f "$OUT/result.json" ] || echo "⚠ 没抓到 result.json —— 本轮没有可复算的原始数据，别按 PASS 记账" >&2
[ "$RC" = "0" ] || echo "见 $OUT/run.log" >&2
# 结论由**冻结判据**算出来，不靠人眼扫 40 个浮点数（cap 模式才判；golden 轮带 ref_check，时序不可用）。
# 软调用：打分本身失败不该把跑分的 rc 盖掉 —— 真正的 rc 在上面那行已经打出来了。
if [ "$MODE" = "cap" ] && [ -f "$OUT/result.json" ]; then
    "${PYTHON:-python3}" "$REPO/opt/scripts/score_run.py" "$OUT" >&2 || true
fi

# 实跑口径**自证**：把 bench 自己打印的三件抄进 summary.txt —— 口径由 bench 说了算，
# 不由谁的环境变量或 yaml 的"应该值"说了算（12-22 实测：K=50 判据档 split_start 36/SM 56、
# K=49 交付档 32/59；CUDA_DEVICE_MAX_CONNECTIONS 是 configure.py 现算的 16，不是 launcher 导出的 8）。
# 必须在搬 buffer 之后做：save_buffers 的原始 stdout 已经落在 $OUT 里。
ATT=$(grep -hE "CUDA_DEVICE_MAX_CONNECTIONS is|split_start: .*SM count:|total SMs allocated across" \
        "$OUT"/buffer-*.txt 2>/dev/null \
      | sed -E 's/^[0-9:.]+ [^ ]+ [A-Z]+\[[0-9]+\] //; s/^ +//' | sort -u | head -8)
if [ -n "$ATT" ]; then
    { echo "--- 实跑口径自证（bench 原始 stdout，非 yaml 转述）---"; echo "$ATT"; } >> "$OUT/summary.txt"
    echo "$ATT" >&2
fi
