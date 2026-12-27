#!/bin/bash
# 增量把 .31 上 c69k50n30_1227 的 12 轮档案 + 探针 + 驱动日志 + 时钟流水搬到 .30 暂存区。
# 只在 .30 跑；对 .31 **只读**（rsync 拉取，不写不改不删）。批次收摊后自己退出。
set -uo pipefail
B=ft@10.9.11.31
RP=/home/ft/wzong/workspace/airan/runs31
D=$HOME/wzong/workspace/airan/optwork/stage_c69k50n30_1227
mkdir -p "$D/runs" "$D/probes" "$D/logs" "$D/clocks"
log(){ echo "$(date -u +%FT%TZ) [STAGE] $*" >> "$D/stage.log"; }
log "开始增量搬运（每 12min 一趟；.31 只读）"
while :; do
  for i in $(seq 1 12); do
    t=zE50c69n_b${i}
    ssh -o BatchMode=yes $B "test -f $RP/$t/result.json && test -f $RP/$t/summary.txt" 2>/dev/null && {
      rsync -a -e "ssh -o BatchMode=yes" "$B:$RP/$t/" "$D/runs/$t/" 2>>"$D/stage.log"
      rsync -a -e "ssh -o BatchMode=yes" "$B:$RP/${t}_probe1s/" "$D/probes/${t}_probe1s/" 2>>"$D/stage.log"
    }
  done
  rsync -a -e "ssh -o BatchMode=yes" "$B:$RP/c69k50n30_1227.log" "$D/logs/" 2>>"$D/stage.log"
  rsync -a -e "ssh -o BatchMode=yes" "$B:$RP/clocks/gpu4.csv" "$D/clocks/" 2>>"$D/stage.log"
  for f in score_need6_g1t6.txt score_need6_g7t12.txt score_need12_all12.txt round_table.txt; do
    rsync -a -e "ssh -o BatchMode=yes" "$B:$RP/c69k50n30_readings/$f" "$D/" 2>>"$D/stage.log"
  done
  n=$(ls -d "$D"/runs/zE50c69n_b* 2>/dev/null | wc -l)
  # 驱动与 collect 都不在了 ⇒ 收摊完成，做最后一次 mtime 对账后退出
  # ⚠ 方括号是给远端 pgrep 防自匹配的：命令行里是字面 [7]，正则要的是字符 7 ⇒ 不会把自己算成存活
  alive=$(ssh -o BatchMode=yes $B "pgrep -f 'c69k50n30_122[7]\.sh|c69k50n30_collect_122[7]\.sh' | wc -l" 2>/dev/null)
  log "已搬 $n/12 轮；板上驱动/collect 存活进程数=${alive:-?}"
  if [ "${alive:-1}" = 0 ] && [ "$n" -ge 12 ]; then
    sleep 60
    rsync -a -e "ssh -o BatchMode=yes" "$B:$RP/c69k50n30_readings/" "$D/readings/" 2>>"$D/stage.log"
    { echo "轮名 本地mtime 板上mtime same"
      for i in $(seq 1 12); do t=zE50c69n_b${i}
        l=$(stat -c %Y "$D/runs/$t/result.json" 2>/dev/null); r=$(ssh -o BatchMode=yes $B "stat -c %Y $RP/$t/result.json" 2>/dev/null)
        [ "$l" = "$r" ] && s=yes || s=NO
        echo "$t $l $r $s"
      done; } > "$D/mtime_check.txt" 2>&1
    # 逐文件 md5 对账（对 .31 只读）：暂存区与板上必须逐字节相同，否则归档前就得发现
    { echo "轮名 文件 板上md5 本地md5 同?"
      for i in $(seq 1 12); do t=zE50c69n_b${i}
        ssh -o BatchMode=yes $B "cd $RP/$t && find . -type f | sort | xargs md5sum" 2>/dev/null \
          | while read -r r f; do
              l=$(md5sum "$D/runs/$t/${f#./}" 2>/dev/null | awk '{print $1}')
              [ "$l" = "$r" ] && s2=yes || s2=NO
              echo "$t ${f#./} $r ${l:-缺失} $s2"
            done
      done; } > "$D/integrity_check.txt" 2>&1
    NB=$(awk 'NR>1 && $5=="NO"' "$D/integrity_check.txt" | wc -l)
    log "逐文件对账不一致条目 = $NB（详见 integrity_check.txt；≠0 就别拿去归档）"
    log "收摊：12 轮齐 + 读数已搬 ⇒ 暂存完成，退出"
    exit 0
  fi
  sleep 720
done
