#!/bin/bash
# =============================================================================
# dev6_dl_census_1230.sh —— device #6 上"一个 K=50 槽里到底发射了哪些核"的普查（**nsys，DIAGNOSTIC**）
#
# 为什么单独要一支：`d15ncu_1230.sh` 的 ncu 档是**按名字去采**的——按不到的那两颗，
# 只能证明"名字没命中"，不能证明"这一槽没发射"（ncu 只在被命中的 launch 上停下来）。
# nsys 走 CUPTI activity，**不挑名字、全量记账**，且 `RmProfilingAdminOnly=1` 只管计数器不管 activity
# ⇒ 免 sudo 就能拿到"每一枚核的发射次数 + 每次时长"。它回答的是两个 ncu 档答不了的问题：
#   ① `fused_dl_rm_and_modulation<1>` / `fused_post_rm_scrambling<1>` 在整个 run 里出现过没有；
#   ② 靶心那颗在 **boost 口径**（交付口径，不是 ncu 那段的 lgc1980）下每次多少 µs、n 有多大。
#
# 口径钉子：**不改时钟**（与容量轮同为 boost）；**DIAGNOSTIC** ⇒ 墙钟不可与容量轮比、不进 --need、
#   不进任何分母；bench argv 照抄 `runs31/prof_k50_r2/prof_provenance.txt`，`-w` 由 WARM 给（缺省母本 200）。
# 用法：bash optwork/dev6_dl_census_1230.sh [臂目录] [tag]      缺省 臂=libs/d15 tag=dev6census_<臂名>
#       GPU_ID / WARM / K / OUTROOT 可覆盖
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-6}
WANT_UUID=${WANT_UUID:-GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec}
NUMA_ID=${NUMA_ID:-1}
# 位置参数：<臂目录> [tag]。（第一版把 $1 当 tag 用了 ⇒ OUT 里嵌进整条臂路径、两臂各写进自己的
# 嵌套目录，12-30 第一跑当场看出：日志里 OUT=runs31/census_/home/ft/… ⇒ 停棒改这里，别等出表才发现。）
LIB=${1:-${LIBDIR:-$P/libs/d15}}
TAG=${2:-dev6census_$(basename "$LIB")}
VK=${K:-50}
WARM=${WARM:-200}
BD=$P/bench_clone
PERM=${VECROOT:-$P/E2/acar/testBenches/perf}
YAML=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
BV=$P/build-1222u
ACAR=$HOME/acar-prefix
NSYS=$(command -v nsys || echo /usr/local/cuda/bin/nsys)
# ⚠ **`--cuda-graph-trace node` 是必须的**（12-30 第一跑踩出来的）：默认 `graph` 档把整张 CUDA graph
#   记成一枚活动，**图里的节点核一颗都不进 kern_sum** —— 实测第一跑全表只有 6 颗、连 ncu 每档必采到的
#   `fused_dl_rm_and_modulation<0>` 都印"未出现"。这一支问的恰恰是"这一槽发射了哪些核"，
#   用默认档等于系统性漏掉整条下行链（在册 prof_k50_r2 那份档同有一处盲点，见本段档案 README）。
GTRACE=${GTRACE:-node}
OUT=${OUTROOT:-$P/runs31/census_$TAG}; mkdir -p "$OUT"
# ⚠ **TMPDIR 必须换**：nsys 要建 /tmp/nvidia/nsight_systems，而板上 /tmp/nvidia 归 root（ncu 走 sudo 留下的）
#   ⇒ 直接跑会 `Failed to create directory "/tmp/nvidia/nsight_systems": Permission denied` 当场 rc=1
#   （12-30 第一跑两条臂各这么废一次，日志留在 runs31/_aborted_1230_census_argbug/）。
export TMPDIR=$OUT/nsystmp; mkdir -p "$TMPDIR"
LOCKD=/tmp/dev${GPU_ID}.lock; LOCKF=/tmp/gpu${GPU_ID}.flock
LOG=$OUT/census.log
log(){ echo "$(date -u +%FT%TZ) [CENSUS] $*" | tee -a "$LOG"; }
die(){ log "拒绝起跑：$*"; exit 2; }

[ -x "$NSYS" ] || die "找不到 nsys"
[ -d "$LIB" ] || die "臂目录不存在 $LIB"
[ -f "$PERM/vectors-$VK.yaml" ] || die "缺 $PERM/vectors-$VK.yaml"
BM=$(md5sum "$BD/cubb_gpu_test_bench/cubb_gpu_test_bench" | cut -c1-8)
[ "$BM" = "82f41c66" ] || die "bench 身份 $BM ≠ 82f41c66"

# preflight：UUID 正查（形状同 dev6run_1230.sh:20-30 / d15ncu_1230.sh）
Q=$(nvidia-smi --query-gpu=index,uuid,memory.free --format=csv,noheader 2>/dev/null) || die "nvidia-smi 查询失败"
IDX=$(echo "$Q" | awk -F', ' -v u="$WANT_UUID" '$2==u{print $1}')
[ "${IDX:-}" = "$GPU_ID" ] || die "UUID $WANT_UUID 现在在 index ${IDX:-不在表里}，不是 $GPU_ID"
BUS=$(nvidia-smi -i "$GPU_ID" --query-gpu=pci.bus_id --format=csv,noheader | tr 'A-Z' 'a-z')
NODE=$(cat /sys/bus/pci/devices/${BUS#0000}/numa_node 2>/dev/null)
[ "${NODE:-}" = "$NUMA_ID" ] || die "numa_node=$NODE != $NUMA_ID"
FREE=$(echo "$Q" | awk -F', ' -v i="$GPU_ID" '$1==i{print $3}' | tr -dc '0-9')
[ "${FREE:-0}" -ge 16000 ] || die "GPU#$GPU_ID 空闲 ${FREE} MiB 不够"
nvidia-smi --query-compute-apps=gpu_uuid,pid --format=csv,noheader | grep -q "$WANT_UUID" && die "GPU#$GPU_ID 上已有进程"

export LD_LIBRARY_PATH=$LIB:$ACAR/usr/lib/aarch64-linux-gnu:$ACAR/usr/lib/aarch64-linux-gnu/hdf5/serial/lib:$ACAR/lib:$HOME/acar-prefix-trt/usr/lib/aarch64-linux-gnu:$P/cuda128/lib:$BV/_acar_fmtlog:$BV/cuPHY/util/aerial_utils:$BV/aerial_common/src:$BV/cuPHY/nvlog
export CUDA_VISIBLE_DEVICES=$GPU_ID CUDA_DEVICE_MAX_CONNECTIONS=16
MISS=$(LD_LIBRARY_PATH="$LD_LIBRARY_PATH" ldd "$BD/cubb_gpu_test_bench/cubb_gpu_test_bench" 2>/dev/null | awk '/not found/{print $1}' | sort -u | tr "[:space:]" " ")
[ -z "${MISS// /}" ] || die "缺运行时依赖: $MISS"
{ echo "ts=$(date -u +%FT%TZ) host=$(hostname) gpu=#$GPU_ID uuid=$WANT_UUID numa=$NODE"
  echo "arm=$LIB  $(md5sum $LIB/libcuphy.so|cut -c1-8) + $(md5sum $LIB/libcuphy_ldpc.so|cut -c1-8)"
  echo "bench=$BM  vectors=$PERM/vectors-$VK.yaml  WARM=$WARM  clock=boost(本脚本不动时钟)"
  echo "nsys=$($NSYS --version 2>&1 | tail -1)  TMPDIR=$TMPDIR  cuda-graph-trace=$GTRACE"
  echo "DIAGNOSTIC：带 nsys ⇒ 墙钟不可与容量轮比，不进 --need 计数，不进任何分母"
} > "$OUT/CENSUS_provenance.txt" 2>&1
cat "$OUT/CENSUS_provenance.txt" | tee -a "$LOG"

cd "$PERM" || die "cd $PERM 失败"
log "起 nsys 普查（-t cuda，不动时钟）⇒ $OUT/census.nsys-rep"
flock "$LOCKD" -c "flock $LOCKF -c \"$NSYS profile -t cuda -s none --cuda-graph-trace $GTRACE -o $OUT/census -f true env LD_LIBRARY_PATH='$LD_LIBRARY_PATH' CUDA_VISIBLE_DEVICES=$GPU_ID CUDA_DEVICE_MAX_CONNECTIONS=16 '$BD/cubb_gpu_test_bench/cubb_gpu_test_bench' -i '$PERM/vectors-$VK.yaml' -r 1 -w $WARM -u 5 -d 0 -m 1 -B -K 1 --P --G --b --g --M 8,42,42 -L --R -n --U --D\"" > "$OUT/nsys_run.log" 2>&1
RC=$?
log "nsys 收摊 rc=$RC"
$NSYS stats --report cuda_gpu_kern_sum --format csv "$OUT/census.nsys-rep" > "$OUT/kern_sum.csv" 2> "$OUT/kern_sum.err"
log "核名普查导出 rc=$? 行数=$(wc -l < "$OUT/kern_sum.csv")"
python3 - "$OUT/kern_sum.csv" > "$OUT/CENSUS_verdict.txt" 2>&1 <<'PY'
import csv, sys
rows=[r for r in csv.reader(open(sys.argv[1],encoding='utf-8',errors='replace')) if len(r)>=9]
i=[n for n,r in enumerate(rows) if r[0].strip()=='Time (%)']
if not i: raise SystemExit("kern_sum.csv 里找不到表头 'Time (%)' 那一行 ⇒ nsys stats 没出表，别拿空档下结论")
body=[r for r in rows[i[0]+1:] if r[1].strip().isdigit() and r[2].strip()]
print("全 run 核数(按名聚合)=%d" % len(body))
print("--- 普查全表（次数 / 每次中位 ns / 名字前 78 字）---")
for r in sorted(body,key=lambda r:-float(r[1])):
    print("%6s  %14s  %s" % (r[2], r[4], r[8][:78]))
if not any("fused_" in r[8] for r in body):
    print("!! 全表里没有一颗 fused_* ⇒ 八成是 graph 追踪档位不对（默认 graph 档不记节点核），"
          "这份档**不能**用来判'某颗核没发射'；确认 --cuda-graph-trace=node 再重跑")
print("--- 三颗点名（D15 的 A/B 有根门里那三颗）---")
# ⚠ nsys 的 demangler 把模板里的 bool 印成 `(bool)0`（ncu 印成 `<0>`）⇒ 直接拿 ncu 那套字面串去比会假报"未出现"。
norm=lambda s: s.replace('(bool)','').replace(' ','')
for want in ('fused_dl_rm_and_modulation<0>','fused_dl_rm_and_modulation<1>',
             'fused_post_rm_scrambling<1>','fused_post_rm_scrambling<0>',
             'fused_dl_rm_and_modulation_fast','fused_post_rm_scrambling_fast'):
    hit=[r for r in body if want in norm(r[8])]
    print("%-34s %s" % (want, ("出现，instances=%s med=%s ns" % (hit[0][2],hit[0][4])) if hit else "本 run 未出现"))
PY
RC2=$?
log "普查判定 rc=$RC2 ⇒ $OUT/CENSUS_verdict.txt"
cat "$OUT/CENSUS_verdict.txt" | tee -a "$LOG" | tail -12
exit $(( RC || RC2 ))
