#!/bin/bash
# dev6_start_watch_1230.sh —— 以 root 起 PCIe 协商速率采样（脚本内部读 ~/.sudo_pw，不回显）。
set -uo pipefail
P=$HOME/wzong/workspace/airan
printf "%s\n" "$(cat "$HOME/.sudo_pw")" | sudo -S -p "" bash -c "setsid nohup bash $P/optwork/pcie_dev6_watch_1230.sh >$P/logs/pcie_watch_1230.log 2>&1 </dev/null &"
sleep 6
echo "watcher procs: $(pgrep -fc pcie_dev6_watch)"
tail -3 $P/optwork/pcie_dev6_1230.log 2>&1
tail -2 $P/logs/pcie_watch_1230.log 2>&1
