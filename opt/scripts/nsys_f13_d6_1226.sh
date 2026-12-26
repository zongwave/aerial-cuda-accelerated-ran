#!/bin/bash
# nsys_f13_d6_1226.sh —— 在**现行交付口径**（臂 F13 / boost 不锁频 / K=50）下抓一份 nsys，
# 专供 D#6（pattern dddsuudddd 里上行块之后第一根下行槽）逐 kernel 分解：与同帧 D#0/D#1/D#7 同框对照。
#
# 与 prof50lk_1224.sh 的**唯一差异**只有三处（余下逐字同源，避免两套工装漂移）：
#   1) 口径 boost：不 -lgc（1980 那个数是参考模板继承值，不是 CMCC 政策；12-26 已把"CMCC=锁 1980"
#      这条错误溯源删掉 ⇒ 诊断轮必须与容量轮同一个物理口径，否则 D3 观测者效应门没法用六轮带卡）；
#      时钟流水照采（clocks_during.txt），trap 仍 -rgc（幂等，不会把别人留下的锁留成我的）。
#   2) 臂 = F13（libs/F13 = libcuphy 81814e3a + libcuphy_ldpc fb83ddf9），起跑前实测 md5，不符 exit 5；
#      交付臂的槽位账此前只有**旧 E 臂 + 锁频**那份（§5.5.48：方向可迁移、数值不可迁移），这一份补的就是数值。
#   3) 待窗多认一个邻居：ab_shell_1226.sh（同窗 A/B 四发在跑时绝不插队）。
#
# 判据 = opt/notes/d6_f13_boost_nsys_prereg_1226.md（出数前落盘，事后不改字）。
# 三条硬规矩沿用原件：诊断轮不判分（不落 result.json/summary.txt + DIAGNOSTIC_DO_NOT_SCORE.txt）；
# bench 与库一个字节都不换（82f41c66 那颗 + libs/F13，argv 与容量轮同形）；TMPDIR 指到工作区。
#
# 用法（.31）：
#   DRY=1 bash opt/scripts/nsys_f13_d6_1226.sh                     # 只打印计划，不碰 GPU
#   MAXWAIT_H=8 bash opt/scripts/nsys_f13_d6_1226.sh               # 待窗然后采（约 50min）
#   排队走 FIFO：bash tools/enqueue_1224.sh（ENQ_CMD 指本脚本），不插队
# （厚件 prof50lk_1224.sh 的头注已迁到上面） —— 在 **lgc1980 口径**下抓 **K=50** 的 nsys per-kernel 轨迹（prof39lk 的姊妹档）
#
# 为什么现在要它（12-24 00:1x）：`ul_gap_1223.py` 把 (171) 的"UL 每 slot 有 146µs 间隙可压"**证伪**了
#   —— K=39 锁频实测 UL slot：span 932.2µs / busy(并集) 915.7µs ⇒ **间隙只有 15.9µs，占用 98.2%**。
#   可 K=50 实测 PUSCH1 med 1523.9，而 K=39 的 busy 按 1/K 线性外推只有 1184µs ⇒ 多出 **≈340µs**。
#   这 340µs 只有两种去处：①**链本身超线性变慢**（占用率/争用/尾波）⇒ 只能回 kernel；
#   ②**判分窗口里链外的部分**（bench 的 event 从 slot 起点算，链要排队等 SM）变长 ⇒ 是排布问题。
#   分开这两者**只有 K=50 自己的 nsys 档**能做（K=39 档 + 外推不行，外推恰恰是要求证的那个假设）。
#   对照锚点：K=39 同形档 zP39lk_n3 链 span 932.2µs vs 同档判分 1049.4µs ⇒ 链外 ≈117µs（已知常数）。
#
# 原 K=39 档的动机（保留）：专查 `PDSCH` 尾部（D#6 那一类槽）
#
# 为什么是它（12-23）：容量上限已实测定在 K=39，**卡点通道三枚全是 `PDSCH`**（§5.5.5），
# 而 §5.5.6 把 K=50 的价码钉成"每条受限链各削 ≈20%"⇒ 下一个靶子必须在下行链上找到**具体 kernel**。
# ncu 那两棒答的是"单个 kernel 是带宽还是算力受限"（roofline），**答不了"这一根 slot 的 357µs 里
# 谁排在谁后面"**——那是时间线问题，只有 nsys 有 per-kernel 时间戳。
# 上一份 nsys 档 `runs31/prof_k50_r2/prof.sqlite` 里**一个 PDSCH 侧 kernel 都没有**（§5.5.5 的证据真空），
# 所以这一支必须自己采，且**档位取实测过的 K=39**（卡点只在接近上限时才有意义）。
#
# 三条硬规矩（沿用 prof_k50_1223.sh，一条不放）：
#   1) **诊断轮不判分**：不落 result.json/summary.txt，另放 DIAGNOSTIC_DO_NOT_SCORE.txt；
#      带 nsys 的墙钟**绝不与容量轮比**。
#   2) **bench 与库一个字节都不换**：`bench_clone`(82f41c66) + `libs/E`，argv 与容量轮同形，
#      只把 `-w`（预热）与 `-r` 缩到诊断量级。
#   3) **必须锁频，且频率取所用 yaml 的 `freq` 字段**：`freq: 1980` 写在
#      `cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml` 的 `gpu:` 段里（上游注释原文
#      "Target GPU graphics clock MHz for run (passed to --freq)"）⇒ **不是我另配的数**，
#      是测试规范要求的口径；不锁就是 boost 档的图，读不得。
#      改时钟一律走 `clock_guard_1223.sh` 的 `nv_clock`（没独占就不许动），
#      并带 EXIT trap 还原（12-23 zE50lk_r8 那次越权 `-rgc` 是同族事故）。
set -uo pipefail
P=${P:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
LOCKF=/tmp/gpu${GPU_ID}.flock
NSYS=${NSYS:-/usr/local/cuda-13.0/bin/nsys}
BENCH=${BENCH:-$P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench}
EXPECT_BENCH=${EXPECT_BENCH:-82f41c66}
LIBDIR=${LIBDIR:-$P/libs/F13}
EXPECT_SO=${EXPECT_SO:-81814e3a+fb83ddf9}   # 交付臂 F13；实测不符 ⇒ exit 5
K=${K:-50}                                  # 12-24：本档就是为 K=50 的超线性差口而采（K=39 姊妹档 = zP39lk_n3）
PERFDIR=${PERFDIR:-$P/acar/testBenches/perf} # vectors-39.yaml 在这份里（E2 那份只有 49/50）
# -w 必须与判分档同源：判分档走 measure/TDD/run.py，它**不传 -w** ⇒ bench 用内置默认 delayUs=10000
# （cubb_gpu_test_bench.cpp:961 + case 'w' :1161；gpu_us_delay 注在 main stream 上，是 pattern 前的 GPU 延迟）。
# 之前这里硬编码 200 ⇒ 诊断档的 pattern 间空转只有判分档的 1/50，帧间节奏不可比，别拿它解释帧0 台阶。
W=${W:-10000}; R=${R:-1}
TAG=${TAG:-zK${K}f13n_d6}
OUT=$P/runs31/$TAG
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}   # 与容量轮/goldlk 同一份 CMCC 配置
PW=$(cat $HOME/.sudo_pw)
MAXWAIT_H=${MAXWAIT_H:-10}
DEADLINE=$(( $(date +%s) + MAXWAIT_H * 3600 ))
# ⚠ 顺序在**最后一棒之后**：这三棒没退场就不动（它们才是当前板窗的合法持有者）
UPSTREAM=${UPSTREAM:-}                      # 12-24 改：缺省**不填 pid**（长跑等窗时 pid 会被复用 ⇒ 只认下面的 PATT + 三重 flock）
ME_PATT='rof50lk_1224\.sh|rof39lk_1223\.sh'
PATT='lkfinal2_1223\.sh|lkqueue2_1223\.sh|lkqueue_1223\.sh|f1arm_1223\.sh|f1gate_1223\.sh|e38arm_1223\.sh|dlarm_1223\.sh|probe1980_1223\.sh|ncu_both_122[3]\.sh|ncu_ul_1223\.sh|goldlk_122[3]\.sh|dlarm198[0]_1223\.sh|lockrun_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu |nsys |ab_shell_1226\.sh'
LD_PATH="$LIBDIR:/home/ft/acar-prefix/usr/lib/aarch64-linux-gnu:/home/ft/acar-prefix/usr/lib/aarch64-linux-gnu/hdf5/serial/lib:/home/ft/acar-prefix/lib:/home/ft/acar-prefix-trt/usr/lib/aarch64-linux-gnu:$P/cuda128/lib"
log() { echo "$(date -u +%FT%TZ) [NSD6] $*"; }
nv() { printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi "$@" >/dev/null 2>&1; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
# 时钟守卫：见 clock_guard_1223.sh 头部。本脚本**自己握 flock 跑**（下面 exec 8>），
# 那种状态下 `flock -n` 探针必然抢不到自己的锁 ⇒ 用 HAVE_LOCK 明示"我已独占"；
# 还没拿到锁就触发 trap 的分支（起跑前退出）退回守卫版，绝不裸改时钟。
source "$(dirname "${BASH_SOURCE[0]}")/clock_guard_1223.sh" \
  || { echo "缺 clock_guard_1223.sh ⇒ 不许动时钟（宁停不脏）"; exit 7; }
nv_tclk() { if [ "${HAVE_LOCK:-0}" = 1 ]; then nv -i "$GPU_ID" "$@"; else nv_clock "$@"; fi; }
[ -f "$YAML" ] || { log "缺 CMCC 配置 $YAML ⇒ 不跑（频率口径没有出处就不采）"; exit 2; }
FREQ=$(awk '/^[[:space:]]*freq:/{gsub(/[^0-9]/,"",$2); print $2; exit}' "$YAML")
[ -n "$FREQ" ] || { log "$YAML 里没有 freq 字段 ⇒ 不猜数，退出"; exit 2; }
log "口径=boost（yaml 里 freq=$FREQ MHz 只备查、本档不锁；取自 $YAML，该值是模板继承值而非 CMCC 规定）"
others_busy() { pgrep -af "$PATT" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -v "$ME_PATT" | grep -q .; }

# DRY=1 = **只打印计划**：不待窗、不拿锁、不改时钟、不碰 GPU（否则干跑本身就会动别人的口径）
if [ "${DRY:-0}" = 1 ]; then
  echo "DRY（不待窗/不拿锁/不改时钟）"
  echo "  UPSTREAM=${UPSTREAM:-<未设置>}  K=$K  vectors=$PERFDIR/vectors-$K.yaml  tag=$TAG"
  echo "  freq=不锁（boost；yaml 记 $FREQ MHz 仅备查）  freq_source=$YAML"
  echo "  arm=$LIBDIR libcuphy=$(md5sum "$LIBDIR/libcuphy.so" 2>/dev/null | cut -c1-8)+$(md5sum "$LIBDIR/libcuphy_ldpc.so" 2>/dev/null | cut -c1-8)"
  echo "  bench=$BENCH($(md5sum "$BENCH" 2>/dev/null | cut -c1-8)) libdir=$LIBDIR"
  echo "  cd $PERFDIR && LD_LIBRARY_PATH=<LD_PATH> CUDA_VISIBLE_DEVICES=$GPU_ID CUDA_DEVICE_MAX_CONNECTIONS=16 \\"
  echo "    numactl --cpunodebind=4 --membind=4 \\"
  echo "    $NSYS profile -t cuda,nvtx --cuda-graph-trace=node --export=sqlite --force-overwrite=true -o $OUT/prof \\"
  echo "    $BENCH -i vectors-$K.yaml -r $R -w $W -u 5 -d 0 -m 1 -B -K 1 --P --G --b --g --M 8,42,42 -L --R -n --U --D"
  exit 0
fi

echo "==== 待命：等 UPSTREAM(${UPSTREAM}) 全部退场 + 场上无编排/bench/ncu/nsys + 锁连击 3 次（上限 ${MAXWAIT_H}h）===="
while :; do
  [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等窗超时 ⇒ 不采（板窗没空出来就别抢）"; exit 3; }
  for p in $UPSTREAM; do kill -0 "$p" 2>/dev/null && { sleep 30; continue 2; }; done
  others_busy && { sleep 30; continue; }
  ok=1; for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep 10; done
  [ "$ok" = 1 ] && break
  log "锁还在别人手里 ⇒ 再等 30s"; sleep 30
done

# 身份守卫：bench 必须是交付那颗（诊断读错 bench = 结论全废，12-23 09:23 抓过这个坑）
BM=$(md5sum "$BENCH" 2>/dev/null | cut -c1-8)
[ "$EXPECT_BENCH" = any ] || [ "$BM" = "$EXPECT_BENCH" ] || { log "bench=${BM:-取不到} != $EXPECT_BENCH ⇒ 不跑"; exit 5; }
[ -f "$PERFDIR/vectors-$K.yaml" ] || { log "缺 $PERFDIR/vectors-$K.yaml ⇒ 不跑（采一个不存在的档=白跑）"; exit 2; }
[ -x "$NSYS" ] || { log "nsys 不可执行：$NSYS"; exit 2; }
CUR_A=$(md5sum "$LIBDIR/libcuphy.so" 2>/dev/null | cut -c1-8); CUR_B=$(md5sum "$LIBDIR/libcuphy_ldpc.so" 2>/dev/null | cut -c1-8)
[ "$CUR_A+$CUR_B" = "$EXPECT_SO" ] || { log "臂实测 $CUR_A+$CUR_B != $EXPECT_SO ⇒ 不采（串臂的槽位账不可与交付档对照）"; exit 5; }
log "臂自证 F13：libcuphy.so=$CUR_A libcuphy_ldpc.so=$CUR_B bench=${BM}（此档**不锁频**，口径=boost）"

# 自己握 flock 跑（跑的时候别人 flock -n 抢不到 ⇒ 不会有第二家用这张卡）
exec 8>"$LOCKF"; flock -n 8 || { log "抢不到 flock ⇒ 不起跑"; exit 4; }
HAVE_LOCK=1
trap 'nv_tclk -rgc; echo "$(date -u +%T) trap 还原 clocks.sm=$(q)MHz"' EXIT
mkdir -p "$OUT"
echo "口径=boost（**不锁频**，与 12-25 六轮容量档同一物理口径；yaml 里的 freq=$FREQ 是模板继承值，不采纳）" | tee "$OUT/CLOCK_LOCK_NOTE.txt"
echo "起采前 clocks.sm=$(q)MHz" >> "$OUT/CLOCK_LOCK_NOTE.txt"
echo "freq_source=$YAML 的 freq 字段 = $FREQ MHz（只作记录，本档**不锁**）" >> "$OUT/CLOCK_LOCK_NOTE.txt"
echo "诊断轮：**不进容量记账**（无 result.json/summary.txt ⇒ score_run 认不到）。带 nsys 的墙钟不可与容量轮比。K=$K 口径=boost clocks=$(q)MHz arm=F13" \
  > "$OUT/DIAGNOSTIC_DO_NOT_SCORE.txt"
# nsys 落在 /tmp/nvidia/nsight_systems ⇒ 那枚目录是 root 的（Dec 22 sudo 遗留）⇒ 直接 rc=1 退出
# 修法：TMPDIR 指到工作区（也顺带满足"别往 /tmp 写"这条常令），失败轮 zP39lk_n1 就是栽在这
export NSYS_TMPDIR=${NSYS_TMPDIR:-$P/runs31/nsystmp}
mkdir -p "$NSYS_TMPDIR" || { log "建不了 $NSYS_TMPDIR"; exit 2; }
export TMPDIR="$NSYS_TMPDIR" TMP="$NSYS_TMPDIR" TEMP="$NSYS_TMPDIR"
START=$(date -u '+%F %T')
# 采样器必须 `exec 8>&-`：否则它继承 fd 8，我退出后锁还被孙进程握着 ~20s（12-23 12:45 事故同源）
( exec 8>&-; while :; do echo "$(date -u +%FT%TZ),$(q)" >> "$OUT/clocks_during.txt"; sleep 5; done ) &
CLK=$!
if [ "${DRY:-0}" = 1 ]; then :; else  # 兜底：真跑分支
  ( cd "$PERFDIR" && LD_LIBRARY_PATH="$LD_PATH" CUDA_VISIBLE_DEVICES=$GPU_ID CUDA_DEVICE_MAX_CONNECTIONS=16 \
      numactl --cpunodebind=4 --membind=4 \
      "$NSYS" profile -t cuda,nvtx --cuda-graph-trace=node --export=sqlite --force-overwrite=true \
      -o "$OUT/prof" "$BENCH" -i "vectors-$K.yaml" -r "$R" -w "$W" -u 5 -d 0 -m 1 -B -K 1 \
      --P --G --b --g --M 8,42,42 -L --R -n --U --D ) >"$OUT/run.log" 2>&1
  RC=$?
fi
kill $CLK 2>/dev/null; pkill -P $CLK 2>/dev/null
END=$(date -u '+%F %T'); echo "started=$START ended=$END rc=${RC:-dry} K=$K clocks_end=$(q)MHz" >> "$OUT/CLOCK_LOCK_NOTE.txt"
echo "收采 clocks.sm=$(q)MHz（boost，全程未改时钟）" | tee -a "$OUT/CLOCK_LOCK_NOTE.txt"
log "收摊 rc=${RC:-dry} ⇒ 产物 $OUT/prof.sqlite；下一步：kprof_top_1223.py / pdsch_slot_position.py 逐 kernel 拆 D#6"
