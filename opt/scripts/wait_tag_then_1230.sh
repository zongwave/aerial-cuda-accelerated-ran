#!/bin/bash
# wait_tag_then_1230.sh —— 等某一轮的 so_attr 收尾（末行有 wall=）之后，再顺序起跑后面的命令。
# 用途：device#6 只有一张卡，几条批之间要靠这个排队（dev6run 里那把 flock 只是防并发，不会排队等待）。
# 用法： bash wait_tag_then_1230.sh <要等的 tag> <命令...>
set -uo pipefail
P=$HOME/wzong/workspace/airan
TAG=${1:?tag}; shift
while :; do
  grep -q "^wall=" "$P/runs31/$TAG/so_attr" 2>/dev/null && break
  sleep 20
done
exec "$@"
