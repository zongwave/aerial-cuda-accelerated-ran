#!/bin/bash
# dev6cap_pool2_1230.sh —— dev6cap_pool_1230.sh 的第二版：臂可以给名字（libs/<名>）也可以给绝对路径（libs_arm/<名> 用得上）。
# 为什么另起一支而不改第一支：第一支正在被跑批进程读着，边跑边改会把它当前的循环读坏。
# 用法： bash dev6cap_pool2_1230.sh <臂名或绝对路径> <K> <轮数> <tag前缀>
set -uo pipefail
P=$HOME/wzong/workspace/airan
ARM=${1:?arm}; K=${2:?K}; N=${3:?N}; PREFIX=${4:?prefix}
Y=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
case "$ARM" in
  /*) LIBDIR=$ARM ;;
  *)  LIBDIR=$P/libs/$ARM; [ -d "$LIBDIR" ] || LIBDIR=$P/libs_arm/$ARM ;;
esac
[ -d "$LIBDIR" ] || { echo "臂不存在: $ARM"; exit 2; }
echo "arm dir: $LIBDIR"
for i in $(seq 1 "$N"); do
  tag=${PREFIX}_$(printf "%02d" "$i")
  [ -e "$P/runs31/$tag" ] && { echo "SKIP $tag 已存在"; continue; }
  echo "=== $(date -u +%FT%TZ) $i/$N $tag"
  bash "$P/optwork/dev6run_1230.sh" cap "$Y" "$K" "$tag" "$LIBDIR" \
    || { echo "STOP 第 $i 轮 rc=$?（前置门挡着或跑批失败）"; break; }
done
echo "pool done $(date -u +%FT%TZ)"
