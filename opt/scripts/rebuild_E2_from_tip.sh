#!/bin/bash
# rebuild_E2_from_tip.sh —— 把 **E 臂（裸 clone 自产整栈）**钉到 fork tip，并跑一次
#                          **不注入任何优化开关**的 golden（fork 自带的 run_cmcc_bench.sh 口径）。
#
# ── 为什么要这支脚本（12-22 15:4x 把 E 臂的"出生证"查清了）────────────────
#   E 臂 = `.31:bench_clone/cubb_gpu_test_bench`(md5 82f41c66) == `.30:build-clone1222b/...` 的产物；
#   源树 = `.30:/home/ft/wzong/workspace/repro-clone1222-2`（GitHub 全新 clone，dirty=0），
#   构建机 = **.30**（nvcc V12.8.93）；**`.31` 编不了**：那台只有 /usr/local/cuda-13.0，
#   没有 12.8 也没有 12.6（`find / -name ptxas` 只有 13.0）⇒ 所有"从源码重建"都必须在 .30 做，
#   产物 scp 到 .31 计时。此前 `.31:acar` 只是 measure.py 的母本，**不是** E 臂的源树。
#
#   本次之前该源树停在 be7f5eb（落后 tip 2 个提交），而那 2 个提交（417343b 修取数 glob、
#   b6987df 入 k49 配置）**只动 opt/*.md、opt/scripts、opt/configs，零编译文件**
#   ⇒ 老 E 臂的行为已经等价于 tip；本脚本把源树 bump 到 tip 做**增量重编**，
#   用 "产物 md5 不变" 这件事把"tip 编译 == 这颗二进制"钉死，省掉一次全量重建。
#
# ── 还缺的那一条证据 ────────────────────────────────────────────────────
#   `.31/tools/run31.sh` 在命令行上显式给了 `S2_FOLD=1 S2_THIN_GX1=1`（第 47 行），
#   而 fork 的 `opt/scripts/run_cmcc_bench.sh` 看见这两个变量就 **exit 6**（仓库默认值才是交付口径）。
#   tip 里 S2 缺省已是交付态（470601b），所以 **golden 必须走 fork 那支脚本、env 全清空**，
#   才算"裸 clone 出来的人一条命令就能复现"。
#
# ── 用法（注意 build/ship 在 .30 跑，golden 在 .31 跑）──────────────────────
#   .30:  bash rebuild_E2_from_tip.sh bump     # clone 对齐 tip（git fetch+checkout，脏则拒）
#   .30:  bash rebuild_E2_from_tip.sh build    # 增量编译 + 验收门 + 打戳 + 与在跑产物比 md5
#   .30:  bash rebuild_E2_from_tip.sh ship     # md5 变了才 scp 到 .31（不变则说明 tip 同码）
#   .31:  bash rebuild_E2_from_tip.sh golden   # 用 fork 的 run_cmcc_bench.sh 跑 K=49 golden
#   各自机器上 `bash $0 all` 会跑到本机该做的步骤为止。
# ⚠ 编译是 CPU 重活；`.31` 是共享计时机（load5 门限 26）⇒ **绝不在 .31 编译**。
set -uo pipefail
SRC=${SRC:-/home/ft/wzong/workspace/repro-clone1222-2}      # GitHub 全新 clone（.30）
BUILD=${BUILD:-/home/ft/wzong/workspace/airan/build-clone1222b}
P31=${P31:-/home/ft/wzong/workspace/airan}
B31=${B31:-ft@10.9.11.31}
BRANCH=${BRANCH:-opt/cmcc-l20}
GPU_ID=${GPU_ID:-4}
NUMA_ID=${NUMA_ID:-4}
K_GOLDEN=${K_GOLDEN:-49}
JOBS=${JOBS:-32}
# 本次构建**真正用**的工具链。别用 PATH 上的 nvcc 做 provenance —— .30 默认 nvcc 是 V13.0.88，
# 而 CMakeCache 里钉的是 /usr/local/cuda-12.8/bin/nvcc；12-22 的 build_stamp.E.txt 就抄错过一次
# （档案写 nvcc=V13.0.88，后来的人据此判"六件 md5 出自 13.0"，方向整个反了）。
CUDA_USED=${CUDA_USED:-/usr/local/cuda-12.8}
STAMP=$BUILD/build_stamp.E.txt
LFS=(-c filter.lfs.process= -c filter.lfs.clean= -c filter.lfs.smudge= -c filter.lfs.required=false)
log() { echo "$(date -u +%H:%M:%S) [E] $*" >&2; }
bench_md5_30() { md5sum "$BUILD/testBenches/cubb_gpu_test_bench/cubb_gpu_test_bench" 2>/dev/null | cut -c1-8; }

bump() {
  [ -d "$SRC/.git" ] || { log "找不到 clone $SRC"; return 1; }
  [ -n "$(git -C "$SRC" status --porcelain | head -1)" ] && { log "⚠ $SRC 不干净，拒绝动它"; return 1; }
  local tip local_tip
  tip=$(timeout 90 git -C "$SRC" ls-remote origin "$BRANCH" 2>/dev/null | awk '{print $1}')
  [ -n "${tip:-}" ] || { log "取不到 GitHub tip（.30 的代理也挂了？）"; return 1; }
  timeout 180 git -C "$SRC" fetch -q origin "$BRANCH" || { log "fetch 失败"; return 1; }
  local_tip=$(git -C "$SRC" rev-parse FETCH_HEAD)
  [ "$local_tip" = "$tip" ] || { log "FETCH_HEAD=$local_tip != GitHub tip=$tip"; return 1; }
  GIT_LFS_SKIP_SMUDGE=1 git -C "$SRC" "${LFS[@]}" checkout -q --detach "$tip" || { log "checkout 失败"; return 1; }
  log "源树对齐 tip=${tip:0:7} dirty=$(git -C "$SRC" status --porcelain | grep -c . || true)"
  { echo "head=$tip"; echo "head_short=${tip:0:7}"
    echo "subject=$(git -C "$SRC" log -1 --format=%s)"
    echo "dirty=$(git -C "$SRC" status --porcelain | grep -c . || true)"
    echo "tip_source=git ls-remote origin $BRANCH（GitHub 侧）"
    echo "clone=$SRC"; echo "build_host=$(hostname)"; echo "build_tree=$BUILD"
  } > "$STAMP.tmp"
}

build() {
  bump || return 1
  cd "$SRC" || return 1
  nice -n 15 env JOBS=$JOBS BUILD="$BUILD" CUDA="$CUDA_USED" \
    bash opt/scripts/build_repro.sh bench > "$BUILD/../build_tip.log" 2>&1
  rc=$?
  [ $rc = 0 ] || { log "build_repro 失败 rc=$rc，见 $BUILD/../build_tip.log"; return 1; }
  local before=$(bench_md5_30)
  { [ -f "$STAMP.tmp" ] && cat "$STAMP.tmp"
    echo "bench_md5=$before"
    echo "ldpc_md5=$(md5sum "$BUILD/cuPHY/src/cuphy/libcuphy_ldpc.so" 2>/dev/null | cut -c1-8)"
    echo "cuphy_md5=$(md5sum "$BUILD/cuPHY/src/cuphy/libcuphy.so" 2>/dev/null | cut -c1-8)"
    echo "cuda_used=$CUDA_USED"
    echo "cmake_cuda_compiler=$(grep -m1 '^CMAKE_CUDA_COMPILER' "$BUILD/CMakeCache.txt" 2>/dev/null | cut -d= -f2-)"
    echo "nvcc=$("$CUDA_USED/bin/nvcc" --version 2>/dev/null | awk '/release/{print $NF}' | tr -d ',')"
    echo "ptxas=$("$CUDA_USED/bin/ptxas" --version 2>/dev/null | awk '/release/{print $NF}' | tr -d ',')"
    echo "nvcc_on_path_NOT_used=$(nvcc --version 2>/dev/null | awk '/release/{print $NF}' | tr -d ',')"
    # 六件全记 —— BUILD_REPRO.md 的指纹表是**六件**，档案只记三件的话，
    # 下次对账就得现场再算一遍 nvlog/aerial_utils/fmtlog（而这三件恰恰是"链错树"最容易出事的地方）。
    echo "nvlog_md5=$(md5sum "$BUILD/cuPHY/nvlog/libnvlog.so" 2>/dev/null | cut -c1-8)"
    echo "aerial_utils_md5=$(md5sum "$BUILD/cuPHY/util/aerial_utils/libaerial_utils.so" 2>/dev/null | cut -c1-8)"
    echo "fmtlog_md5=$(md5sum "$BUILD/_acar_fmtlog/libfmtlog-shared.so" 2>/dev/null | cut -c1-8)"
    # 三道验收门的**实测值**进档案（从本次 build_repro 的日志里抠，不是"应该值"）
    local LG="$BUILD/../build_tip.log"
    echo "gate_pdbg=$(grep -o 'PDBG] 计数 = [0-9]*' "$LG" 2>/dev/null | awk '{print $NF}' | head -1)"
    echo "gate_dynsym=$(grep -o '\.dynsym 命中 = [0-9]*' "$LG" 2>/dev/null | awk '{print $NF}' | head -1)"
    echo "gate_kernels=$(grep -o 'kernels_total=[0-9]*' "$LG" 2>/dev/null | cut -d= -f2 | head -1)"
    # 时间字段必须说清它是**打档案的时刻**还是**产物被生成的时刻**：
    # 12-22 那份档案写 built_utc=19:48:38Z，可六件产物的 mtime 全在 12:36~12:52 ——
    # 那次增量构建什么都没编，"built_utc"读起来像"19:48 编出来的"，于是谁拿它去推
    # "这份二进制出自哪个 tip"就会推错。同一类错（provenance 记了个不相干的时间/版本）
    # 这周已经犯过两次，所以这里两个时刻都记，并把产物自身的 mtime 一起记上。
    echo "stamped_utc=$(date -u +%FT%TZ)"
    echo "artifacts_max_mtime_utc=$(date -u -r "$BUILD/testBenches/cubb_gpu_test_bench/cubb_gpu_test_bench" +%FT%TZ)"
  } > "$STAMP"
  rm -f "$STAMP.tmp" 2>/dev/null
  log "tip 产物 bench_md5=$before  ldpc=$(grep -o 'ldpc_md5=.*' "$STAMP")"
  log "对照在跑的 E 臂（.31）应等于 82f41c66；相等就证明『tip 编译 == 这颗二进制』"
}

ship() {
  local mine=$(bench_md5_30) theirs
  theirs=$(ssh -o BatchMode=yes "$B31" "md5sum $P31/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench" 2>/dev/null | cut -c1-8)
  log ".30=$mine  .31=$theirs"
  [ "$mine" = "$theirs" ] && { log "逐字节相同 ⇒ 无需 ship，E 臂计时证据直接对 tip 有效"; return 0; }
  log "不同 ⇒ 送过去（bench + 两枚库）"
  scp -o BatchMode=yes -q "$BUILD/testBenches/cubb_gpu_test_bench/cubb_gpu_test_bench" \
      "$B31:$P31/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench.new" || return 1
  ssh -o BatchMode=yes "$B31" "mv $P31/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench.new $P31/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench" || return 1
  log "已替换（旧的二进制没备份 = 故意：md5 已记在 $STAMP 里）"
}

golden() {
  # ⚠ 故意不用 tools/run31.sh：那支会注入 S2_FOLD/S2_THIN_GX1，正是这一步要排除的。
  local R=$P31/E2/acar
  [ -d "$R/opt/scripts" ] || { log "缺 tip worktree $R（先在 .30 跑 sync_tip_to_31.sh）"; return 1; }
  cd "$R" || return 1
  env -u S2_FOLD -u S2_THIN_GX1 -u CRC_PREP_MIN -u S2_NO_FUSE -u CUPHY_PUSCH_RX_PDBG \
    GPU=$GPU_ID NUMA=$NUMA_ID BENCH=$P31/bench_clone VECTORS=$P31/cmcc \
    CONFIG=opt/configs/cmcc_tdd_k$K_GOLDEN.yaml OUT=$P31/runs31/e_noinject_k$K_GOLDEN \
    PYTHON=$HOME/wzong/venvs/oran31/bin/python3 \
    bash opt/scripts/run_cmcc_bench.sh golden "$K_GOLDEN" e_noinject_k$K_GOLDEN 2>&1 | tail -10
  if grep -q "ref_check" "$P31/runs31/e_noinject_k$K_GOLDEN/summary.txt" 2>/dev/null; then
    log "golden 出数：$(grep -h ref_check "$P31/runs31/e_noinject_k$K_GOLDEN/summary.txt" | head -1)"
  else
    log "⚠ 没出数，见 $P31/runs31/e_noinject_k$K_GOLDEN/"
    return 1
  fi
}

case "${1:-bump}" in
  bump)   bump ;;
  build)  build ;;
  ship)   ship ;;
  golden) golden ;;
  all)    case "$(hostname)" in *aic31*|*31*) golden ;; *) build && ship ;; esac ;;
  *) echo "用法: $0 [bump|build|ship|golden|all]"; exit 2 ;;
esac
