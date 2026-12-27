#!/bin/bash
# =============================================================================
# c69k50n30_collect_1227.sh —— 等 c69k50n30_1227.sh 收摊后，把预登记 §3 要的**三次判分读数**跑齐。
#
# 只做机械活，不做判读：判读表在 opt/notes/c69k50n30_prereg_1227.md §4，由人按表下结论。
# 三次读数 = `--need 6`(b1..b6) / `--need 6`(b7..b12) / `--need 12`(b1..b12)，同一判分器同一门槛。
# 另外把每轮探针的 foreign 拍数与 run31.sh 的 rc/wall/load5 摘成一张表（只记录，不判分）。
# 末了把驱动日志与本次窗口的时钟流水切片搬进 OUT（append-only 副本，正本仍在 runs31/）。
#
# ⚠ 本脚本名里**不能**出现 c69k50n30_1227.sh 这个模式串（pgrep 自匹配，已踩过三次）—— 所以叫 collect。
# 用法（.31）：setsid nohup bash tools/c69k50n30_collect_1227.sh >>runs31/c69k50n30_collect.log 2>&1 </dev/null &
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
OUT=$P/runs31/c69k50n30_readings
CK=$P/runs31/clocks/gpu4.csv
DRVLOG=$P/runs31/c69k50n30_1227.log
PREFIX=${PREFIX:-zE50c69n}
N=${N:-12}
mkdir -p "$OUT"
log() { echo "$(date -u +%FT%TZ) [COLLECT] $*"; }
alive() { pgrep -f 'c69k50n30[_]1227[.]sh' >/dev/null 2>&1; }

log "等驱动收摊（每 120s 看一眼；上限 14h）"
i=0
while alive; do
  i=$((i+1)); [ "$i" -gt 420 ] && { log "超 14h 仍在跑 ⇒ 我退出，人工接手"; exit 1; }
  sleep 120
done
log "驱动已退出 ⇒ 开始取读数"
sleep 20   # 让最后一条 summary 落盘

tags() { local a=$1 b=$2 arr=(); for j in $(seq "$a" "$b"); do arr+=("$P/runs31/${PREFIX}_b${j}"); done; printf '%s\n' "${arr[@]}"; }

for spec in "1 6 6 g1t6" "7 12 6 g7t12" "1 12 12 all12"; do
  set -- $spec; A=$1; B=$2; NEED=$3; NAME=$4
  mapfile -t T < <(tags "$A" "$B")
  python3 "$P/tools/score_run.py" --need "$NEED" --clocks-csv "$CK" "${T[@]}" \
    > "$OUT/score_need${NEED}_${NAME}.txt" 2>&1
  RC=$?
  echo "rc=$RC need=$NEED rounds=${A}..${B}" >> "$OUT/score_need${NEED}_${NAME}.txt"
  log "读数 $NAME（need=$NEED 轮 ${A}..${B}）rc=$RC ⇒ $OUT/score_need${NEED}_${NAME}.txt"
done

: > "$OUT/round_table.txt"
for j in $(seq 1 "$N"); do
  d=$P/runs31/${PREFIX}_b${j}; pr=$P/runs31/${PREFIX}_b${j}_probe1s/window_probe1s.txt
  line=$(grep -h "^${PREFIX}_b${j} |" "$d/summary.txt" 2>/dev/null | head -1)
  wall=$(grep -h "^wall=" "$d/summary.txt" 2>/dev/null | head -1)
  rc=$(grep -h "^rc=" "$d/summary.txt" 2>/dev/null | head -1)
  np=$(grep -vc '^#' "$pr" 2>/dev/null); np=${np:-0}
  fr=$(awk '/foreign=[1-9]/' "$pr" 2>/dev/null | wc -l)
  printf '%s || %s || %s || 探针 %s 拍/foreign>0 %s 拍\n' "$line" "$rc" "$wall" "$np" "$fr" >> "$OUT/round_table.txt"
done
log "轮次摘要已写 $OUT/round_table.txt（判读仍按预登记 §4，本文件只是搬运）"

# 搬运驱动日志与本次窗口的时钟流水切片（只复制，不改动正本）
cp -f "$DRVLOG" "$OUT/driver_log.txt" 2>/dev/null && log "驱动日志副本 ⇒ $OUT/driver_log.txt"
if [ -f "$CK" ]; then
  head -1 "$CK" > "$OUT/clocks_gpu4_slice.csv"
  awk -F, 'NR>1 && $1>="2026-12-27T18:3" {print}' "$CK" >> "$OUT/clocks_gpu4_slice.csv"
  log "时钟流水切片 ⇒ $OUT/clocks_gpu4_slice.csv（$(grep -c . "$OUT/clocks_gpu4_slice.csv") 行含表头）"
fi
log "全部读数已落 $OUT；判读按预登记 §4 判读表，本脚本不下结论"
