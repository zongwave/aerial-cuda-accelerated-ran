#!/bin/bash
# clone_repro_golden.sh —— 在 **.31** 上跑：兑现常令"从 fork `opt/cmcc-l20` clone+编译应能复现优化结果"。
#
# 这个脚本存在的唯一理由：**除了调用仓库自带的 opt/scripts/run_cmcc_bench.sh，一个字都不加**。
#   我们平时计时走的是自研壳 tools/run31.sh（它会显式注入 S2_FOLD=1 S2_THIN_GX1=1），
#   那条路证的是"这颗二进制在交付开关下是多少微秒"；
#   而"裸 clone 即复现"要的是另一条：**仓库默认值 + 仓库自己的跑分壳**跑出位级 PASS。
#   两者不能互相替代 —— 12-22 差点把前者当后者写进报告，所以把它写成可重放的脚本。
#
# 三道硬断言（不满足直接退出，不给你跑）：
#   ① E2 worktree HEAD == GitHub tip 且 dirty=0（对象由 .30 的 bundle 送来，tip 向 GitHub 核过）
#   ② 输入向量 sha256 == BUILD_REPRO.md 记的三个指纹（CMCC 提供的数据，不入库 ⇒ 必须先对指纹）
#   ③ 环境里不许出现任何优化开关（fork 的壳自己也会 exit 6，这里是提前把话说明白）
#
# 用法：bash clone_repro_golden.sh [K]        默认 K=49（交付档）
#   互斥：走 /tmp/gpu4.lock，与 capq1222f 队列同源互斥（队列的 gate 还额外要求"自家 bench=0"，
#         ⇒ 这一轮在跑时队列不会起新轮，两边不会同卡并发）。
set -uo pipefail
P=$HOME/wzong/workspace/airan
E2=$P/E2/acar
K=${1:-49}
GPU_ID=${GPU_ID:-4}
NUMA_ID=${NUMA_ID:-4}
TAG=${TAG:-cloneE2_golden_k${K}}
# 配置跟着 K 走：fork 的 opt/configs 里有**两档**，唯一差别 = green_context_sm_alloc.PDSCH
# （k49=[32,59] 交付档 / k50=[36,56] 判据档）。这里以前硬写 k49 ⇒ `... 50` 会拿 K=49 的配额跑 K=50，
# 位级照样过（配额不改数值）但**档案口径是错的**，事后没人看得出来。
CFGREL="opt/configs/cmcc_tdd_k${K}.yaml"
OUT=${OUT:-$P/runs31/$TAG}
# 位级判据（12-28 收紧，见 opt/notes/golden_gate2_prereg_1228.md）：这里原来是
#   `grep -q "ref_check $K cells] PASS" summary.txt` —— 前缀匹配、不核三条子通道、不核 provenance
#   里那两颗 .so ⇒ "裸 clone 复现"可以其实是别的二进制跑出来的。**缺工装就直接不起**。
GVR=$P/tools/golden_verdict_repo_1228.sh
[ -f "$GVR" ] || { echo "缺 $GVR ⇒ 位级判据不能是通配，不起"; exit 2; }
. "$GVR"
log() { echo "$(date -u +%H:%M:%S) [CLONE-REPRO] $*" >&2; }

# ① 裸源树
HEAD=$(git -C "$E2" rev-parse HEAD 2>/dev/null) || { log "E2 worktree 不存在，先跑 sync_tip_to_31.sh"; exit 1; }
WANT=$(sed -n 's/^tip_wanted=//p' "$P/E2/build_stamp.src")
[ -n "$WANT" ] && [ "$HEAD" = "$WANT" ] || { log "HEAD=${HEAD:0:7} != GitHub tip=${WANT:0:7}"; exit 1; }
# ⚠ "裸 clone"只判**跟踪文件**。跑过一次之后，仓库自带壳会在这棵树里留下
#   testBenches/perf/vectors-<K>.yaml 和一圈 __pycache__（12-22 实测 golden 跑完是 7 条 `??`），
#   它们一个字都没改源码 ⇒ 不能据此判"这不是裸 clone"，
#   否则这个工装第二次就永远起不来（12-22 18:02 我自己就被它锁在门外）。
TRACKED_DIRTY=$(git -C "$E2" status --porcelain | grep -vc '^??' || true)
UNTRACKED=$(git -C "$E2" status --porcelain | grep -c '^??' || true)
[ "$TRACKED_DIRTY" = 0 ] || { log "跟踪文件被改 $TRACKED_DIRTY 处 ⇒ 不算裸 clone："
  git -C "$E2" status --porcelain | grep -v '^??' | head -10; exit 1; }
log "裸源树 ${HEAD:0:7} tracked_dirty=0（另有 $UNTRACKED 条 ?? = 上一轮 bench 自产的 vectors/pycache，不动源码）"

# ② 输入指纹（BUILD_REPRO.md『VECTORS 是什么』那节）
declare -A WANT_SHA=(
  [PEAK54_REF_DL_PDSCH_gNB_CUPHY_s0p0.h5]=e7354c06e55a9ffe
  [PEAK54_REF_UL_PUSCH_gNB_CUPHY_s0p0.h5]=75a47541c71ec0fd
  [TVnr_ULMIX_4417_PRACH_gNB_CUPHY_s0p0.h5]=1969aa20496b3343 )
for f in "${!WANT_SHA[@]}"; do
  got=$(sha256sum "$P/cmcc/$f" 2>/dev/null | cut -c1-16)
  [ "$got" = "${WANT_SHA[$f]}" ] || { log "向量指纹不符 $f got=$got want=${WANT_SHA[$f]}"; exit 1; }
done
log "三份 CMCC 输入指纹全部一致"

# ③ 不带任何优化开关
for v in S2_FOLD S2_THIN_GX1 CRC_PREP_MIN S2_NO_FUSE CUPHY_PUSCH_RX_PDBG; do unset "$v"; done

# 库路径：全用**克隆构建产物**那一套（libs/E = build-clone1222b 的产物），
# 再加 acar-prefix 的 hdf5/yaml 与 cuda12 运行库。bench 的 RUNPATH 指向 .30 的构建树，
# 在 .31 上不存在 ⇒ 必须显式给（脚本内那圈 BUILD/* 追加在这里不会命中，因为 .31 没有构建树）。
export LD_LIBRARY_PATH=$P/libs/E:$HOME/acar-prefix/usr/lib/aarch64-linux-gnu:\
$HOME/acar-prefix/usr/lib/aarch64-linux-gnu/hdf5/serial/lib:\
$HOME/acar-prefix/lib:$HOME/acar-prefix-trt/usr/lib/aarch64-linux-gnu:$P/cuda128/lib

mkdir -p "$OUT"
{ echo "e2_head=$HEAD"; echo "e2_tracked_dirty=$TRACKED_DIRTY"; echo "e2_untracked_artifacts=$UNTRACKED"
  echo "tip_source=git ls-remote fork opt/cmcc-l20（GitHub 侧）/ 对象经 .30 bundle"
  echo "runner=$E2/opt/scripts/run_cmcc_bench.sh（仓库自带，非自研壳）"
  md5sum "$P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench" \
         "$P/libs/E/libcuphy.so" "$P/libs/E/libcuphy_ldpc.so"
  echo "nvcc_of_record=$(sed -n 's/^nvcc=//p' "$P/E2/build_stamp.txt" 2>/dev/null || echo unknown)"
  echo "config=$CFGREL（仓库自带那份，不是板上 yaml）"
} > "$OUT/provenance.txt"

# ④ 别插计时队列的队（12-22 实测教训）
#    golden 单轮 ~70min，而 v3 队列 capq1222f 的 `timeout` 把**等锁时间也算进跑分预算**
#    ⇒ 16:3x 这一次插队，把它的 zA_r2 直接拖成 rc=124（等锁 33min 后自杀，白烧一个安静窗口）。
#    v4 队列 capq1222g 把锁提到 timeout 外面，不再白烧，但 70min 独占照样打乱它的交错节奏
#    ⇒ 这里先拒绝，确认过无碍再 FORCE=1。
if [ "${DRY:-0}" != "1" ] && [ "${FORCE:-0}" != "1" ]; then
  for pid in $(pgrep -f "capq1222[a-z]*\.sh" 2>/dev/null); do
    [ "$pid" = "$$" ] && continue
    [ "$pid" = "$PPID" ] && continue
    log "检测到计时队列在跑（pid=$pid $(tr '\0' ' ' < /proc/$pid/cmdline 2>/dev/null | cut -c1-70)）"
    log "⇒ 拒绝起 golden（会独占 GPU#$GPU_ID 约 70min）。等队列结束，或确认无碍后 FORCE=1 重跑。"
    exit 7
  done
fi

if [ "${DRY:-0}" = "1" ]; then log "DRY=1 ⇒ 只验三道断言 + 落 provenance，不起 bench"; exit 0; fi
# 配置必须跟着 K 走：fork 的 opt/configs 里有**两档**，且它们唯一的差别就是
# green_context_sm_alloc.PDSCH（k49=[32,59] 交付档 / k50=[36,56] 判据档）。
# 之前这里硬写 k49 ⇒ 传 `clone_repro_golden.sh 50` 会拿 K=49 的配额跑 K=50，
# 位级照样过（配额不改数值）但**档案口径是错的**，事后没人看得出来。
[ -f "$E2/$CFGREL" ] || { log "仓库里没有 $CFGREL ⇒ 这一档没入过仓，别用别的档凑"; exit 1; }
log "开跑：仓库自带壳 golden K=$K（GPU#$GPU_ID / NUMA $NUMA_ID / 锁 /tmp/gpu$GPU_ID.lock / $CFGREL）"
BENCH=$P/bench_clone VECTORS=$P/cmcc PYTHON=$HOME/wzong/venvs/oran31/bin/python3 \
GPU=$GPU_ID NUMA=$NUMA_ID CONFIG=$E2/$CFGREL \
LOCK=/tmp/gpu$GPU_ID.lock OUT=$OUT \
  bash "$E2/opt/scripts/run_cmcc_bench.sh" golden "$K" "$TAG"
RC=$?
log "run_cmcc_bench.sh RC=$RC"
echo "=== summary.txt ==="; cat "$OUT/summary.txt" 2>/dev/null
# 位级门 = 机械六件 R1~R6（判定权在这里，不再是一句 grep）。判定同时落到 $OUT/verdict_golden.txt，
# 让档案自带结论，不必回头翻日志。
# 在册身份从环境给（换了重建就得换值 ⇒ 宁缺毋滥）：
#   WANT_CLONE_SO=89e1ff7c+7206838a 或整串 md5+整串 md5；WANT_CLONE_HEAD=<e2_head 前缀>；WANT_CLONE_BENCH=<bench 前缀>
# 没给 WANT_CLONE_SO ⇒ 判据停在 rc=6「位级跑通但身份未定」，**不给**"复现成功"这句话。
GVR_RC=0
golden_verdict_repo "$OUT" "${WANT_CLONE_SO:--}" "$K" "${WANT_CLONE_HEAD:-}" "${WANT_CLONE_BENCH:-}" \
  > "$OUT/verdict_golden.txt" 2>&1 || GVR_RC=$?
sed 's/^/    /' "$OUT/verdict_golden.txt" >&2
case $GVR_RC in
  0) log "✅ 位级门 R1~R6 全过（机械判据）—— 裸 clone + 仓库默认值 + 仓库自带壳 复现成功" ;;
  6) log "⚠ 位级跑通但**身份未定**（没给 WANT_CLONE_SO）⇒ 这句不许写进交付包；要记账先补在册臂指纹" ;;
  *) log "❌ 位级门不过（rc=$GVR_RC）⇒ 这份档案不能当交付级位级证据，看 $OUT/verdict_golden.txt"
     # 收紧退出码：bench 自己 0 但位级门不过 ⇒ 不再对外报 0（原来这里 exit 0 = fail-open）
     [ "$RC" = 0 ] && RC=8 ;;
esac
exit $RC
