#!/bin/bash
# clocklog31.sh —— 给 .31:GPU#4 记**实测时钟**流水（12-23 复审缺口：zE_r1..r8 的 -lgc 全部失败
# 且档案里没有任何一列时钟 ⇒ "同条件"是断言不是测量；K=50 八轮余量跨度 12.3us 的正典嫌疑变量就是 DVFS）。
# 只读查询（nvidia-smi query），不占卡、不改状态；单实例由 flock 保证。
# 用法： bash tools/clocklog31.sh            前台
#       nohup bash tools/clocklog31.sh >/dev/null 2>&1 &   后台
# 判读：把轮目录的 START/END 时刻对到 csv 的 ts 区间上即可（轮内起止在 queue_log/run.log 里）。
set -uo pipefail
GPU=${GPU:-4}; EVERY=${EVERY:-15}
OUT=${OUT:-$HOME/wzong/workspace/airan/runs31/clocks/gpu$GPU.csv}
LOCK=${LOCK:-/tmp/clocklog$GPU.lock}
exec 9>"$LOCK" && flock -n 9 || { echo "已有一个 clocklog 在跑（$LOCK）"; exit 0; }
[ -f "$OUT" ] || echo "ts_utc,gpu,sm_clock_MHz,mem_clock_MHz,util_pct,power_W,temp_C,persistence" > "$OUT"
while :; do
  IFS=", " read -r sm mem util pw tp pers < <(nvidia-smi -i "$GPU" \
    --query-gpu=clocks.sm,clocks.mem,utilization.gpu,power.draw,temperature.gpu,persistence_mode \
    --format=csv,noheader,nounits 2>/dev/null | tr -d " ")
  [ -n "${sm:-}" ] && printf "%s,%s,%s,%s,%s,%s,%s,%s\n" \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$GPU" "$sm" "$mem" "$util" "$pw" "$tp" "$pers" >> "$OUT"
  sleep "$EVERY"
done
