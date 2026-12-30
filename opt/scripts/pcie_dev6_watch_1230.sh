#!/bin/bash
# pcie_dev6_watch_1230.sh —— 负载下复测 GPU#6 的 PCIe 协商速率。
# 12-29 空载读到 LnkSta 只有 2.5GT/s（LnkCap 16GT/s x16），怀疑是空载降速；这一支在跑批的同时
# 每秒采一次"协商速率 + 实时吞吐 + SM 占用"，用来判它到底是空闲省电还是真降在 Gen1。
# 读扩展配置空间要 root，所以这支以 root 起：
#   printf "%s\n" "$(cat ~/.sudo_pw)" | sudo -S -p "" bash ~/wzong/workspace/airan/optwork/pcie_dev6_watch_1230.sh
set -uo pipefail
GPU=${GPU:-6}
BUSID=${BUSID:-0001:96:00.0}
EVERY=${EVERY:-1}
OUT=${OUT:-/home/ft/wzong/workspace/airan/optwork/pcie_dev6_1230.log}
exec 9>/tmp/pcie_dev6_watch.lock && flock -n 9 || { echo "已有一个采样在跑"; exit 0; }
[ -f "$OUT" ] || echo "ts_utc,lsta_speed,lsta_width,sm_MHz,util_pct,power_W,rxpci_GBs,txpci_GBs" > "$OUT"
while :; do
  STA=$(lspci -s "$BUSID" -vv 2>/dev/null | grep -m1 "LnkSta:" | sed -E "s/.*Speed ([0-9.]+)GT\/s[^,]*, Width (x[0-9]+).*/\1,\2/")
  read -r SM UTIL PW < <(nvidia-smi -i "$GPU" --query-gpu=clocks.sm,utilization.gpu,power.draw --format=csv,noheader,nounits | tr ',' ' ' | awk '{print $1, $2, $3}')
  read -r RX TX < <(nvidia-smi dmon -i "$GPU" -s t -c 2 2>/dev/null | tail -1 | awk '{print $2, $3}')
  printf "%s,%s,%s,%s,%s,%s,%s\n" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${STA:-na}" "${SM:-na}" "${UTIL:-na}" "${PW:-na}" "${RX:-na}" "${TX:-na}" >> "$OUT"
  sleep "$EVERY"
done
