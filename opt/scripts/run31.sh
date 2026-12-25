#!/bin/bash
# run31.sh —— .31(aic31)/GPU#4 上的 CMCC 跑分壳（替 .12 的 runD.sh）。
#   用法: run31.sh <golden|cap> <yaml文件名的绝对路径> <K> <tag> [libdir(缺 $P/libs/B)]
#   环境变量: BENCHDIR=$P/bench_nb 用干净 harness；GPU_ID/NUMA_ID 缺省 4/4。
#   与 .12 runD.sh 的等价口径：同 measure.py 参数、同 S2_FOLD/S2_THIN_GX1、同 vectors 目录；
#   两处**机器差异适配**（不是改 CMCC 测试配置）：--gpu 7→4、--numa 5→4（GPU#4 的本地 NUMA 节点=4）。
#   CUDA 运行库：.31 主机是 CUDA 13.0 ⇒ libcudart.so.12/libcupti.so.12 从 .30 铺到 $P/cuda128/lib（同 12.8 sbsa 版本，交付口径）。
#   锁频：.31 无 sudo ⇒ 与 .12 交付口径一致 = 锁频失败继续跑（boost），见 measure_nolock.py。
set -u
P=$HOME/wzong/workspace/airan
PERM=$P/acar/testBenches/perf
CM=$P/cmcc
# BENCHDIR 可指向 bench_nb（去掉 [PDBG] 调试打印的干净 harness）；缺省仍是带打印的那颗，便于同口径对照
BD=${BENCHDIR:-$P/benchdir}
PY=$HOME/wzong/venvs/oran31/bin/python3
BV=$P/build-1222u
MODE=${1:?mode}; YAML=${2:?yaml}; K=${3:?K}; TAG=${4:?tag}; LIBDIR=${5:-$P/libs/B}
OUT=$P/runs31/$TAG
mkdir -p "$OUT"
: > "$OUT/so_attr"
touch "$OUT/.stamp"     # 本轮产物用 mtime 认，别用文件名猜

# ---- 身份档案（12-23 复审硬门 C-2/C-3；缺这两份 ⇒ 轮子被自家评分器判 NA）----
# 起跑时就写，别等收摊：轮子中途挂了也要留下"读的哪份配置、用的哪一版壳"。
#   cfg      : 本轮实读的 yaml 逐字节 md5 + **原样拷一份进 $OUT**（仓库自带壳会把渲染后的
#              yaml 拷成 cmcc_k$K.yaml，自研壳以前不拷 ⇒ 跨壳/跨轮没法机械证明"同一份冻结配置"，
#              只能靠 cfg_provenance.txt 回溯 + 人眼比 mtime）。
#   harness  : 跑分壳自己的 md5 —— 壳决定 env/开门/守卫/buffer 口径，改了壳不留身份就是混臂。
#              ⚠ 改了本文件 ⇒ harness_md5 变 ⇒ 之后的轮**自成一组**，不许与 12-22 那批
#              harness=md5:10c6e315 的轮合并凑 --need（这是硬门 C-3 的目的，不是脚本坏了）。
{
  CFG_MD5_VAL=$(md5sum "$YAML" | awk "{print \$1}")
  cp -f "$YAML" "$OUT/cmcc_k$K.yaml" 2>/dev/null
  echo "cfg_md5=$CFG_MD5_VAL $YAML mtime=$(date -u -r "$YAML" +%Y-%m-%dT%H:%M:%SZ) 本轮实读并原样拷贝"
} > "$OUT/cfg_provenance.txt" 2>&1
SELF=$(readlink -f "${BASH_SOURCE[0]}")
# 12-23 06:2x 补：光钉壳脚本自己的 md5 **不够**。这一轮的测量驱动是 $PERM 里的 measure.py，
# 而 .31 那棵树曾长期带着三处**未提交**的手工编辑（详见 fork opt/BUILD_REPRO.md
# 「E 臂那 6 轮的 measure.py 到底是哪一份」+ opt/patches/Earm-harness-d53300d-local.patch）
# ⇒ 从现在起每轮自证：harness 树的 git_head、有没有脏文件、measure.py / cli.py 的 md5。
GH=$(git -C "$P/acar" rev-parse HEAD 2>/dev/null || echo 非git树)
GD=$(git -C "$P/acar" status --porcelain --untracked-files=no 2>/dev/null | tr "\n" ";" )
{
  echo "harness_md5=$(md5sum "$SELF" | awk "{print \$1}") $SELF mtime=$(date -u -r "$SELF" +%Y-%m-%dT%H:%M:%SZ) 本轮起跑时自算"
  echo "harness_argv=$MODE $(basename "$YAML") K=$K TAG=$TAG LIBDIR=$(basename "$LIBDIR")"
  echo "harness_tree=$P/acar git_head=$GH tracked_dirty=${GD:-none}"
  echo "measure_py_md5=$(md5sum "$PERM/measure.py" | awk "{print \$1}") $PERM/measure.py"
  echo "measure_cli_md5=$(md5sum "$PERM/measure/cli.py" | awk "{print \$1}") $PERM/measure/cli.py"
} > "$OUT/harness_provenance.txt" 2>&1
START_TS=$(date +%s)
md5sum "$LIBDIR"/libcuphy*.so 2>/dev/null | awk '{print substr($1,1,8), $2}' >> "$OUT/so_attr"
export LD_LIBRARY_PATH=$LIBDIR:$BV/_acar_fmtlog:$BV/cuPHY/util/aerial_utils:$BV/aerial_common/src:$BV/cuPHY/nvlog:$HOME/acar-prefix/usr/lib/aarch64-linux-gnu:$HOME/acar-prefix/usr/lib/aarch64-linux-gnu/hdf5/serial/lib:$HOME/acar-prefix/lib:$HOME/acar-prefix-trt/usr/lib/aarch64-linux-gnu:$P/cuda128/lib
EXTRA=""
[ "$MODE" = "golden" ] && EXTRA="--enable_ref_check"
GPU_ID=${GPU_ID:-4}
NUMA_ID=${NUMA_ID:-4}
# ⚠ 关键坑（12-22 在 .31 上实打实踩到）：measure.py 的 --gpu 只喂 nvidia-smi，bench 用哪张物理卡
#    只由 CUDA_VISIBLE_DEVICES 决定。仓库文本已修（fork 6c5adf6），这里再显式导出一次做双保险，
#    并下面用 --query-compute-apps 实测断言"我们的 bench 真的挂在目标卡上"。
GPU_UUID=$(nvidia-smi --query-gpu=uuid --format=csv,noheader -i "$GPU_ID" | tr -d ' ')
export CUDA_VISIBLE_DEVICES=$GPU_ID
WATCH=$OUT/gpu_watch.txt; : > "$WATCH"
# ---- AFF-HOOK-BEGIN（12-25 补：**生效**亲和性取证；opt/scripts/aff_capture_1225.sh 的调用方）----
# 以前六轮档案全是 aff=未记 —— 不是"跑了没记"，是**没有任何一方写过这份档案**（缺口的由来与
# 为什么 yaml 里的 numa: 不算证据，见 opt/BUILD_REPRO.md「跑分壳本体入库」一节末尾）。
# 纯 /proc 读，不加板时；最多 3 份样本；工装不在就静默退回旧行为（少一份证据，绝不编一份）。
AFF=$OUT/effective_affinity.txt
AFF_TOOL=${AFF_TOOL:-$P/tools/aff_capture_1225.sh}
AFF_N=0
# ---- AFF-HOOK-END ----
# ⚠ 认"我们的 bench"必须带上**本轮 cwd 的 vectors 路径**：只 grep 进程名会把同机别人的
#   或自己在别的 cwd 跑的 bench（例如管道探针）一起算进来，
#   12-22 就因此给一次完全正常的 golden 打成 GPU_GUARD_FAIL（其实是探针在 GPU#1/#2 上）。
MINE="cubb_gpu_test_bench -i $PERM/vectors"
( for i in $(seq 1 1440); do sleep 5
    for p in $(pgrep -f "$MINE" 2>/dev/null); do
      nvidia-smi --query-compute-apps=pid,gpu_uuid,used_memory --format=csv,noheader 2>/dev/null | grep "^$p,"
    done
    # ---- AFF-HOOK-BEGIN（生效亲和性取证；判据在工装里，这里只负责"找到 bench 本体"）----
    if [ "$AFF_N" -lt 3 ] && [ -r "$AFF_TOOL" ]; then
      for p in $(pgrep -f "$MINE" 2>/dev/null); do
        # 认 /proc/<pid>/exe，**别认 cmdline**：measure 那层 `sh -c` 的 cmdline 含同样的字样，
        # 拿它当 bench 会把壳/父层数成一次采样；而 numactl exec 掉自己之后，前缀恰恰只在父层。
        case "$(readlink /proc/$p/exe 2>/dev/null)" in
          */cubb_gpu_test_bench)
            # 计数算**尝试**而不是算成功：rc=3（这轮确实没绑核）也是有效结论，
            # 只认 0/3 就停手 ⇒ 否则没绑核的轮会每 5s 追加一段"未绑定"，1440 圈把档案写成日志。
            bash "$AFF_TOOL" "$p" "$AFF" >/dev/null 2>&1
            case $? in 0 | 3) AFF_N=$((AFF_N + 1)) ;; esac   # rc=4=进程刚走 ⇒ 这次不烧预算，下一圈再试
            break ;;
        esac
      done
    fi
    # ---- AFF-HOOK-END ----
  done > "$WATCH" 2>/dev/null ) &
WATCH_PID=$!
( cd "$PERM" || exit 9
  exec 8>/tmp/gpu4.lock && flock -x 8
  # 12-23：这三枚 env 里 S2_FOLD/S2_THIN_GX1 从 12-22 起**缺省即交付态**（源码默认），
  # 显式注入是空转；真正需要的是 `--no_gpu_config`（fork 57b68dd）：无 sudo 的板子上
  # 上游严格路径会在 bench 起跑前 abort。以前靠一棵**未提交**的本地树绕过，现在走 committed 路径。
  CUDA_DEVICE_MAX_CONNECTIONS=8 \
    "$PY" measure.py --yaml "$YAML" --cuphy "$BD" --vectors "$CM" \
      --start "$K" --cap "$K" --gpu "$GPU_ID" --numa "$NUMA_ID" --no_gpu_config $EXTRA ) > "$OUT/run.log" 2>&1
RC=$?
sleep 2; kill "$WATCH_PID" 2>/dev/null
SEEN=$(sort -u "$WATCH" | awk -F', ' -v u="$GPU_UUID" '$2==u{c++} END{print c+0}')
OTHER=$(sort -u "$WATCH" | awk -F', ' -v u="$GPU_UUID" '$2!=u{print $2}' | sort -u | tr '\n' ' ')
echo "gpu_guard uuid=$GPU_UUID on_target=$SEEN other=[$OTHER]" >> "$OUT/so_attr"
[ "${SEEN:-0}" -ge 1 ] && [ -z "${OTHER// /}" ] || echo "!!! GPU_GUARD_FAIL 有进程不在 GPU#$GPU_ID 上，本轮作废" >> "$OUT/so_attr"
# ---- 产物捕获（12-22 修，之前每轮都在这一步静默丢数据）--------------------------
# 旧口径 `cp -f $PERM/sweep_*.json` **永远匹配不上**：measure.py 把结果写在 cwd，
# 真名是 `<前缀>_sweep_graphs_<uc>_<pattern>.json`（实测 `008_042_042_gc_sweep_graphs_avg_F08.json`）
# —— `sweep_` 在中间不是前缀 ⇒ runs31/*/result.json 一直是 0 个，
# "K=50 只有报告表格、没有可复算原始数据"就是这么来的（不是没跑完）。
# 现在按 mtime 认本轮新产物：sweep/power/error json 全部收进 $OUT 并从仓库树里清走，
# 另存 bench 自己的原始 stdout（buffer-<K>.txt）⇒ 判定可脱离 measure.py 的解析器复算。
PRIMARY=""
for f in $(find "$PERM" -maxdepth 1 -name "*.json" -newer "$OUT/.stamp" 2>/dev/null | grep -E "sweep|power|error"); do
  b=$(basename "$f")
  cp -f "$f" "$OUT/$b" 2>/dev/null
  case "$b" in *sweep*) if [ -z "$PRIMARY" ]; then PRIMARY="$OUT/$b"; cp -f "$f" "$OUT/result.json"; fi;; esac
  rm -f "$f"
done
for f in "$PERM"/buffer-*.txt; do
  [ -f "$f" ] && [ "$f" -nt "$OUT/.stamp" ] && cp -f "$f" "$OUT/"
done
[ -n "$PRIMARY" ] || echo "!!! NO_SWEEP_JSON 本轮没有 result.json（看 run.log 是否 no successful run）" >> "$OUT/so_attr"
{
  echo "rc=$RC mode=$MODE K=$K tag=$TAG bench=$(md5sum $BD/cubb_gpu_test_bench/cubb_gpu_test_bench 2>/dev/null|cut -c1-8)"
  grep -ihE "ref_check|mismatch|undefined symbol|slots run" "$OUT/run.log" | head -6
  grep -icE "error|traceback" "$OUT/run.log" | sed 's/^/errlines=/'
} >> "$OUT/so_attr"
python3 "$P/tools/report31.py" --only "$TAG" > "$OUT/summary.txt" 2>/dev/null || true
cat "$OUT/summary.txt" >> "$OUT/so_attr" 2>/dev/null
echo "wall=$(date -u +%FT%TZ) dur=$(( $(date +%s) - START_TS ))s load5=$(awk '{print $1}' /proc/loadavg)" >> "$OUT/so_attr"
tail -8 "$OUT/so_attr"
