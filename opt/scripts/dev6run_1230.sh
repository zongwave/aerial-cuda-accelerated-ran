#!/bin/bash
# dev6run_1230.sh —— 12-30 换机后在新机 gangdisi 上跑 run31.sh 的外壳（device #6 专用）。
# 为什么要有这一层：
#   1) 换机后 index 和 PCI 域都不是稳定标识，只有 UUID/序列号是；而 run31.sh:60 的 GPU_UUID
#      是**从 index 反查**的 —— GPU_ID 传错会静默跑在别人的卡上且 gpu_guard 照样 PASS。
#      这一层先用 UUID 正查 index，对不上直接 abort，不进 run31.sh。
#   2) 新机 NUMA 只剩 2 个节点（node0=CPU0-79 / node1=CPU80-159），run31.sh 缺省 NUMA_ID=4 会 rc=1；
#      GPU#6 的本地节点 = node1，故 NUMA_ID 缺省给 1，并断言与卡的 numa_node 一致。
#   3) run31.sh 里的锁路径硬编码 /tmp/gpu4.lock（正本不许改）⇒ 本层按设备另起 /tmp/dev6.lock。
#   4) 容量轮要等机器静下来：load5 门（缺省 26，与在册批次同款）。
# 用法： bash optwork/dev6run_1230.sh <golden|cap> <yaml绝对路径> <K> <tag> [libdir]
# 可用环境变量覆盖： WANT_UUID / GPU_ID / NUMA_ID / BENCHDIR / LOAD_MAX / SKIP_LOAD_GATE=1
set -uo pipefail
P=$HOME/wzong/workspace/airan
WANT_UUID=${WANT_UUID:-GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec}   # 序列号 1325023057309
GPU_ID=${GPU_ID:-6}
NUMA_ID=${NUMA_ID:-1}
BENCHDIR=${BENCHDIR:-$P/bench_clone}          # 在册 141 轮用的都是这颗 bench（md5 82f41c66）
LOAD_MAX=${LOAD_MAX:-26}
MODE=${1:?mode}; YAML=${2:?yaml}; K=${3:?K}; TAG=${4:?tag}; LIBDIR=${5:-$P/libs/F13}
die() { echo "PREFLIGHT_FAIL: $*" >&2; exit 2; }

command -v nvidia-smi >/dev/null || die "nvidia-smi 不在 PATH"
Q=$(nvidia-smi --query-gpu=index,uuid,memory.free --format=csv,noheader 2>/dev/null) || die "nvidia-smi 查询失败（驱动又掉了？）"
[ -n "$Q" ] || die "nvidia-smi 返回空"
IDX=$(echo "$Q" | awk -F', ' -v u="$WANT_UUID" '$2==u{print $1}')
[ -n "$IDX" ] || die "在册 UUID $WANT_UUID 不在 nvidia-smi 里（卡被换掉了）"
[ "$IDX" = "$GPU_ID" ] || die "UUID $WANT_UUID 现在在 index $IDX，不是 $GPU_ID ⇒ 拒绝起跑（会把轮子跑在别人卡上）"
BUS=$(nvidia-smi -i "$GPU_ID" --query-gpu=pci.bus_id --format=csv,noheader | tr 'A-Z' 'a-z')
CARD_NODE=$(cat /sys/bus/pci/devices/${BUS#0000}/numa_node 2>/dev/null)
[ "$CARD_NODE" = "$NUMA_ID" ] || die "GPU#$GPU_ID 的 numa_node=$CARD_NODE，与 NUMA_ID=$NUMA_ID 不符"
FREE=$(echo "$Q" | awk -F', ' -v i="$GPU_ID" '$1==i{print $3}' | tr -dc '0-9')
[ "${FREE:-0}" -ge 40000 ] || die "GPU#$GPU_ID 空闲显存只有 ${FREE} MiB，不足以起一轮"
nvidia-smi --query-compute-apps=gpu_uuid,pid --format=csv,noheader | grep -q "$WANT_UUID" \
  && die "GPU#$GPU_ID 上已有别人进程"
PERS=$(nvidia-smi -i "$GPU_ID" --query-gpu=persistence_mode --format=csv,noheader | tr -d ' ')
L5=$(awk '{print $1}' /proc/loadavg)
if [ "${SKIP_LOAD_GATE:-0}" != "1" ]; then
  awk -v a="$L5" -v b="$LOAD_MAX" 'BEGIN{exit !(a<b)}' || die "load5=$L5 >= $LOAD_MAX，机器没静下来"
fi
echo "preflight ok: uuid=$WANT_UUID index=$GPU_ID bus=$BUS numa=$CARD_NODE free=${FREE}MiB persistence=$PERS load5=$L5 host=$(hostname)"
[ "$PERS" = "Enabled" ] || echo "preflight WARN: GPU#$GPU_ID persistence_mode=$PERS（在册条件是 Enabled）⇒ 时钟流水与冷启动噪声口径要单独说明"
[ -d "$LIBDIR" ] || die "臂库目录不存在：$LIBDIR"
md5sum "$LIBDIR"/libcuphy*.so | cut -c1-8,33- | sed 's/^/arm: /'

LOCK=/tmp/dev${GPU_ID}.lock
( exec 7>"$LOCK" && flock -x 7 && \
  GPU_ID=$GPU_ID NUMA_ID=$NUMA_ID BENCHDIR=$BENCHDIR bash "$P/tools/run31.sh" "$MODE" "$YAML" "$K" "$TAG" "$LIBDIR" )
RC=$?
echo "dev6run rc=$RC tag=$TAG"
exit $RC
