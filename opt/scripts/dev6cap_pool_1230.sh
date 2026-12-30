#!/bin/bash
# dev6cap_pool_1230.sh —— 新机 gangdisi / device#6 上连跑 N 轮容量，给新壳攒自己的池。
# 为什么单独一支：12-30 换机后新机与在册数字不同尺（NUMA 2 节点 / CPU 亲和 80 核 / 另一枚 L20 /
# PCIe 与机箱都换了），在册的 F13@K50 中位 348.2 不能拿来当新机的判读分母，必须先在新壳上重立基线。
# 这些轮次一律用 nsh 前缀，与在册池（zE*/zF*/xpair*）分家，不并池、不凑 --need。
# 用法： bash optwork/dev6cap_pool_1230.sh <臂目录名(在 libs 下)> <K> <轮数> <tag前缀>
set -uo pipefail
P=$HOME/wzong/workspace/airan
ARM=${1:?arm}; K=${2:?K}; N=${3:?N}; PREFIX=${4:?prefix}
Y=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
[ -d "$P/libs/$ARM" ] || { echo "臂不存在: libs/$ARM"; exit 2; }
for i in $(seq 1 "$N"); do
  tag=${PREFIX}_$(printf "%02d" "$i")
  [ -e "$P/runs31/$tag" ] && { echo "SKIP $tag 已存在"; continue; }
  echo "=== $(date -u +%FT%TZ) $i/$N $tag"
  bash "$P/optwork/dev6run_1230.sh" cap "$Y" "$K" "$tag" "$P/libs/$ARM" \
    || { echo "STOP 第 $i 轮 rc=$?（前置门挡着或跑批失败）"; break; }
done
echo "pool done $(date -u +%FT%TZ)"
