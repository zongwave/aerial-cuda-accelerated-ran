#!/bin/bash
# 增量把 .31 上 c69k49_1228 的 8 轮档案 + 探针 + 驱动日志 + 时钟流水搬到 .30 暂存区。
# 只在 .30 跑；对 .31 **只读**（rsync 拉取，不写不改不删）。批次收摊后自己退出。
# 形状照抄在册先例 opt/tools/stage_pull_c69k50n30_1227.sh（那一套的"循环里 ssh 吃 stdin"已经翻过车并修好）。
# 用法：DRY=1 bash stage_pull_c69k49_1228.sh   # 只报计划，不连板
#            bash stage_pull_c69k49_1228.sh   # 正式增量搬运
set -uo pipefail
B=ft@10.9.11.31
RP=/home/ft/wzong/workspace/airan/runs31
D=$HOME/wzong/workspace/airan/optwork/stage_c69k49_1228
TAGS=(zF49c69_b1 zF49c69_b2 zF49c69_b3 zF49c69_b4 zF49c69_b5 zF49c69_b6 zF49f13_a1 zF49f13_a2)
NEED=${#TAGS[@]}
# 完成信号 = **驱动本体**消失。⚠ 不能用 pgrep 的"有几个进程匹配脚本名"：
#   板上 03:4x 实测有三类匹配 —— 驱动 2487651、它每轮的 round() 子壳（cmdline 也是脚本名）、
#   以及 12-28 01:57 那次启动留下的 `bash -c …setsid nohup…` 包装壳（至今没退）。
#   按"匹配数=0"判收摊 ⇒ 永远等不到；按"匹配数>0"判在跑 ⇒ 会误判。所以认亲只认驱动 pid。
DRIVER=${DRIVER:-2487651}          # prereg §13 记名的驱动 pid；换了驱动就传 DRIVER=<新 pid>
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-8} * 3600 ))
if [ "${DRY:-0}" = 1 ]; then
  echo "[DRY] 拉取轮（$NEED 个）：${TAGS[*]}"
  echo "[DRY] 每轮再带 <轮名>_probe1s 探针目录；另拉 c69k49_1228.log 与 clocks/gpu4.csv"
  echo "[DRY] 收摊条件 = 驱动 pid（DRIVER，缺省 2487651）消失 且 $NEED 轮 result.json 齐 ⇒ 做 mtime_check + 逐文件 md5 integrity_check 后退出；上限 ${MAXWAIT_H:-8}h"
  echo "[DRY] 对 .31 只读；暂存区 $D（append 增量，不动板上）"
  exit 0
fi
mkdir -p "$D/runs" "$D/probes" "$D/logs" "$D/clocks"
log(){ echo "$(date -u +%FT%TZ) [STAGE-K49] $*" >> "$D/stage.log"; }
log "开始增量搬运（每 15min 一趟；.31 只读）"
while :; do
  for t in "${TAGS[@]}"; do
    ssh -o BatchMode=yes $B "test -f $RP/$t/result.json && test -f $RP/$t/summary.txt" 2>/dev/null && {
      rsync -a -e "ssh -o BatchMode=yes" "$B:$RP/$t/" "$D/runs/$t/" 2>>"$D/stage.log"
      rsync -a -e "ssh -o BatchMode=yes" "$B:$RP/${t}_probe1s/" "$D/probes/${t}_probe1s/" 2>>"$D/stage.log"
    }
  done
  rsync -a -e "ssh -o BatchMode=yes" "$B:$RP/c69k49_1228.log" "$D/logs/" 2>>"$D/stage.log"
  rsync -a -e "ssh -o BatchMode=yes" "$B:$RP/clocks/gpu4.csv" "$D/clocks/" 2>>"$D/stage.log"
  [ -d "$D/readings" ] || true
  n=0; for t in "${TAGS[@]}"; do [ -s "$D/runs/$t/result.json" ] && n=$((n+1)); done
  # ⚠ 方括号防自匹配：命令行里是字面 [8]，正则要的是字符 8 ⇒ 不会把本脚本自己算成"驱动还活着"
  alive=$(ssh -o BatchMode=yes $B "ps -o pid= -p $DRIVER 2>/dev/null | wc -l" 2>/dev/null)
  peers=$(ssh -o BatchMode=yes $B "pgrep -cf 'c69k49_122[8]\.sh'" 2>/dev/null)
  log "已搬 $n/$NEED 轮；驱动 $DRIVER 存活=${alive:-?}（同名匹配数=${peers:-?}，只作参考不作收摊条件）"
  if [ "$(date +%s)" -ge "$DEADLINE" ]; then log "等到上限仍没收摊 ⇒ 退出（暂存区留着，人工接着搬）"; exit 3; fi
  if [ "${alive:-1}" = 0 ] && [ "$n" -ge "$NEED" ]; then
    sleep 60
    for t in "${TAGS[@]}"; do
      rsync -a -e "ssh -o BatchMode=yes" "$B:$RP/$t/" "$D/runs/$t/" 2>>"$D/stage.log"
    done
    { echo "轮名 本地mtime 板上mtime same"
      for t in "${TAGS[@]}"; do
        l=$(stat -c %Y "$D/runs/$t/result.json" 2>/dev/null)
        r=$(ssh -n -o BatchMode=yes $B "stat -c %Y $RP/$t/result.json" 2>/dev/null)
        [ "$l" = "$r" ] && s=yes || s=NO
        echo "$t $l $r $s"
      done; } > "$D/mtime_check.txt" 2>&1
    { echo "轮名 文件 板上md5 本地md5 同?"
      for t in "${TAGS[@]}"; do
        ssh -n -o BatchMode=yes $B "cd $RP/$t && find . -type f | sort | xargs md5sum" 2>/dev/null \
          | while read -r r f; do
              l=$(md5sum "$D/runs/$t/${f#./}" 2>/dev/null | awk '{print $1}')
              [ "$l" = "$r" ] && s2=yes || s2=NO
              echo "$t ${f#./} $r ${l:-缺失} $s2"
            done
      done; } > "$D/integrity_check.txt" 2>&1
    NB=$(awk 'NR>1 && $NF=="NO"' "$D/integrity_check.txt" | wc -l)
    NM=$(awk 'NR>1 && $NF=="NO"' "$D/mtime_check.txt" | wc -l)
    log "逐文件对账不一致=$NB；mtime 不一致=$NM（任一 ≠0 ⇒ 别拿去归档）"
    log "收摊：$NEED 轮齐 ⇒ 暂存完成，退出"
    exit 0
  fi
  sleep 900
done
