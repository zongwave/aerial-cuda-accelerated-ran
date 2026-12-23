#!/bin/bash
# lockrun_1223.sh —— 在 run31.sh **外面**把 GPU 锁到 CMCC yaml 自己要求的 freq，跑完还原。
#
# 为什么需要它（12-23 08:1x）：上游 measure.py 进门就该 `sudo nvidia-smi -lgc <freq>`，
# 但 run31.sh 固定传 `--no_gpu_config`（当年 .12/.31 无 sudo 留下的偏离，档案里那行
# `[gpu-config] apply=False requested_freq=1980MHz … --freq NOT applied` 就是证据）。
# 用户 12-23 明确："可以按照 cmcc 测试配置里锁定频率" ⇒ 这里把这一维补回去。
#
# 三条不越界：
#   1) 频率**从 yaml 里读**（`freq:` 字段，板上/仓库两份都是 1980），不是我在命令行上另配的数；
#   2) 不动 run31.sh ⇒ 它的 harness md5 不变（壳身份仍可比），锁频这件事单独落档 CLOCK_LOCK_NOTE.txt；
#   3) 密码只从 stdin 读进来，不进 argv（ps 里看不见）、不写盘、不进任何档案。
#
# 用法:  printf '%s\n' "$SUDO_PW" | bash tools/lockrun_1223.sh <mode> <yaml> <K> <tag> [libdir]
#        KEEP_LOCK=1 ⇒ 跑完不还原（后面还要接 nsys 诊断轮时用），必须记得手动 -rgc 还原。
set -uo pipefail
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
KEEP_LOCK=${KEEP_LOCK:-0}

# 同卡互斥（12-23 08:43 血的教训）：诊断轮 prof_k50_r1 与本容量轮 08:19 起在 GPU#4 并跑 23 分钟，两边全废。
# pgrep 有十几秒时间窗（容量轮的 bench 比 gate 晚起 15 秒）⇒ 必须用 flock 原子占卡。
exec 8>"/tmp/gpu${GPU_ID}.flock"
flock -n 8 || { echo "GPU#${GPU_ID} 已被别的测试链 flock 占着 ⇒ 不起跑（宁等不测脏数）"; exit 4; }

# **bench 身份守卫**（12-23 09:23 抓到的第二个坑）：`run31.sh` 的默认 `$BD=$P/benchdir` 是
# **Dec 22 08:10 那构（3cb3b0a7）**，而容量臂 10 轮用的都是 `bench_clone`（Dec 22 13:02 构，82f41c66）。
# 锁频臂首枚 `zE50lk_r2` 忘了改 BENCHDIR ⇒ 跑出错位的 bench，三条链齐刷刷 ×1.22~1.27（正好是
# 2475/1980 的时钟比），账就没法读（评分器靠 `bench=` 指纹把它分到了另一组，没混进同臂——这是运气好）。
# 所以：默认就用臂那颗 bench，并且**动手之前先核 md5**，对不上直接不起跑。
export BENCHDIR=${BENCHDIR:-$P/bench_clone}
EXPECT_BENCH=${EXPECT_BENCH:-82f41c66}
BM=$(md5sum "$BENCHDIR/cubb_gpu_test_bench/cubb_gpu_test_bench" 2>/dev/null | cut -c1-8)
if [ "$EXPECT_BENCH" != "any" ] && [ "$BM" != "$EXPECT_BENCH" ]; then
  echo "bench 身份对不上：$BENCHDIR = ${BM:-取不到 md5}，期望 $EXPECT_BENCH ⇒ 不起跑（要故意换就 EXPECT_BENCH=any 显式覆盖）"
  exit 5
fi
echo "bench 身份 OK：$BENCHDIR = $BM"
MODE=${1:?mode}; YAML=${2:?yaml}; K=${3:?K}; TAG=${4:?tag}; LIBDIR=${5:-$P/libs/E}
OUT=$P/runs31/$TAG
[ -f "$YAML" ] || { echo "找不到 yaml: $YAML"; exit 2; }
FREQ=$(awk '/^[[:space:]]*freq:/{gsub(/[^0-9]/,"",$2); print $2; exit}' "$YAML")
[ -n "$FREQ" ] || { echo "yaml 里没有 freq 字段 ⇒ 不猜数，退出"; exit 2; }
read -r SUDO_PW
[ -n "$SUDO_PW" ] || { echo "stdin 没读到 sudo 口令"; exit 2; }
nv() { printf '%s\n' "$SUDO_PW" | sudo -S -p '' nvidia-smi "$@"; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu="$1" --format=csv,noheader,nounits; }

BEFORE=$(q clocks.sm); BEFORE_MAX=$(q clocks.max.sm); PLIM=$(q power.limit)
echo "freq(来自 yaml)=$FREQ  clocks.sm(锁前)=${BEFORE}MHz max=${BEFORE_MAX}MHz power.limit=${PLIM}W"
nv -i "$GPU_ID" -lgc "$FREQ" || { echo "-lgc 失败 ⇒ 不跑（宁可不测也别测出口径不明的数）"; exit 3; }
sleep 2
ATSTART=$(q clocks.sm)
case "$ATSTART" in
  "$FREQ") echo "锁频生效：clocks.sm=${ATSTART}MHz" ;;
  *) echo "⚠ 锁频后 clocks.sm=${ATSTART}MHz（期望 $FREQ）⇒ 记档但仍跑，靠 gpu_watch 复核";;
esac

START=$(date -u '+%F %T')
# **生效亲和性取证**（12-23 复审点名的硬门隐患）：yaml 里的 `gpu/numa` 是"CLI 没给才生效"的默认值，
# 而档案里那份 yaml 一直显示 `numa: 5`，实际跑的是壳显式传的 `--numa 4` ⇒ 光看 yaml 会记错口径。
# 唯一可信的是 bench 那条 `sh -c` 前缀里的 `numactl --cpunodebind=N --membind=N`（measure.py 现场拼的），
# 所以趁轮子活着把它抄进档案。放在**壳外**做 ⇒ run31.sh 的 harness md5 不变，同臂轮数不被拆散。
mkdir -p "$P/runs31/$TAG"
# ⚠ **fd 必须就地关掉**（12-23 12:45 事故根因）：这个采样器是 flock 持锁之后 fork 出来的，
# 天然继承 fd 8。`kill $AFF_SAMPLER` 只杀得到子壳，杀不到正在 `sleep 20` 的孙进程，
# 而孙进程手里那份 fd 8 就是锁本身 ⇒ 上一枚退出后锁还被握着 ~20s，
# 下一枚 `flock -n` 抢不到 ⇒ rc=4 秒退（r6/r7 两枚就是这么丢的）。
# 关掉 fd 之后，孙进程即使还活着也不持有锁；下面的 pkill 只是顺手收尸。
( exec 8>&- 9>&-
  for i in $(seq 1 500); do
    # 只认**我们自己那条 bench 命令行**上的 numactl/CUDA_VISIBLE_DEVICES（共享机上别人的 numactl 不算证据）
    line=$(ps -eo args 2>/dev/null | grep cubb_gpu_test_bench | grep -v grep | head -1)
    aff=$(printf '%s\n' "$line" | grep -m1 -o 'numactl --cpunodebind=[0-9]\+ --membind=[0-9]\+')
    cvd=$(printf '%s\n' "$line" | grep -m1 -o 'CUDA_VISIBLE_DEVICES=[0-9]\+')
    [ -n "$aff" ] && printf '%s  %s  %s\n' "$(date -u '+%T')" "$aff" "$cvd" >> "$P/runs31/$TAG/effective_affinity.txt"
    sleep 20
  done ) &
AFF_SAMPLER=$!

bash "$P/tools/run31.sh" "$MODE" "$YAML" "$K" "$TAG" "$LIBDIR"; RC=$?
pkill -P "$AFF_SAMPLER" 2>/dev/null   # 先收孙进程（正在 sleep 的那颗）
kill "$AFF_SAMPLER" 2>/dev/null
wait "$AFF_SAMPLER" 2>/dev/null
END=$(date -u '+%F %T')
AFTER=$(q clocks.sm)

mkdir -p "$OUT"
{ echo "== 这一轮的频率口径与前 20 轮不同（12-23 用户批准：按 CMCC 配置锁频）"
  echo "started_utc=$START ended_utc=$END tag=$TAG K=$K mode=$MODE"
  echo "freq_source=$YAML 的 freq 字段 = $FREQ MHz   （上游 cubb_gpu_test_config*.yaml 同值）"
  echo "clocks.sm: 锁前=${BEFORE}MHz max=${BEFORE_MAX}MHz 锁后开跑瞬间=${ATSTART}MHz 收摊=${AFTER}MHz  power.limit=${PLIM}W"
  echo "命令: nvidia-smi -i $GPU_ID -lgc $FREQ  （跑完 $([ "$KEEP_LOCK" = 1 ] && echo '未还原 KEEP_LOCK=1' || echo '已 -rgc 还原')）"
  echo "注意: run31.sh 仍传 --no_gpu_config ⇒ measure.py 里那行 [gpu-config] apply=False 说的是它自己没动手，"
  echo "      卡是我们从外面锁的 ⇒ 读这行别误判成'没锁'，以本文件与 gpu_watch.txt 为准。"
  echo "bench=$BM  BENCHDIR=$BENCHDIR   （容量臂口径：bench_clone=82f41c66）"
  echo "gpu_watch 里 clocks 采样: $(grep -o '[0-9]\{4\}, *[0-9]\+' "$OUT/gpu_watch.txt" 2>/dev/null | cut -d, -f1 | sort -n | uniq -c | tr '\n' ' ' | head -c 400)"
} > "$OUT/CLOCK_LOCK_NOTE.txt" 2>&1
cat "$OUT/CLOCK_LOCK_NOTE.txt"

if [ "$KEEP_LOCK" != 1 ]; then
  nv -i "$GPU_ID" -rgc && sleep 2 && echo "已还原：clocks.sm=$(q clocks.sm)MHz"
else
  echo "KEEP_LOCK=1 ⇒ 保持锁在 ${FREQ}MHz（记得跑完诊断轮手动 -rgc）"
fi
echo "run31 rc=$RC"
exit $RC
