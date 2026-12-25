#!/bin/bash
# kick5_1224.sh —— 把"候选 6 的 K=50 boost 容量棒"排到当前链尾（严格 FIFO，不插队）。
# 名字中性的理由同 kick3/kick4：真名进 cmdline 会被排队者的 PATT_BUSY 看成"有人在跑"。
# 用法：UPSTREAM="<前序编排 pid>" bash opt/scripts/kick5_1224.sh     （板上部署名 tools/kick5_1224.sh）
cd "$HOME/wzong/workspace/airan" || exit 2
export UPSTREAM="${UPSTREAM:?用法: UPSTREAM=<pid...> bash tools/kick5_1224.sh}"
export MAXWAIT_H="${MAXWAIT_H:-16}"
export ENQ_CMD="bash tools/c6k50cap_1224.sh"
setsid nohup bash tools/enqueue_1224.sh >>runs31/enqueue_c6cap.log 2>&1 </dev/null &
echo "enqueued pid=$! upstream=[$UPSTREAM] cmd=$ENQ_CMD"
