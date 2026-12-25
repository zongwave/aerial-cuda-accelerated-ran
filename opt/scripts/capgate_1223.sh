#!/bin/bash
# capgate_1223.sh —— 把 capq1222f.sh 那道"逐轮开门"抽成可 source 的库（bench_count + gate）。
#
# 为什么要抽出来而不是照抄一份：续跑队列（capqE_more_1223.sh）与 capq1222f.sh 必须是**同一道门**，
# 否则"同臂 ≥6 轮"里会出现两种起轮条件。capq1222f.sh 此刻正在跑，**不许编辑**（bash 懒读 inode），
# 所以这里 12-22 23:0x 用 awk 从它的**在跑的那份**里原样抽函数体，只加下面的变量缺省；
# 部署后拿两边各自的 --gate 同一时刻对拍（见 HANDOFF (114) 的实测行）。
# 依赖：调用方先定义 log()（gate 的否决原因走 stderr）。
: "${GPU_ID:=4}" "${QMAX:=26}" "${QIDEAL:=14}"
NB_SELF=${NB_SELF:-0}; NB_OTHER=${NB_OTHER:-0}

bench_count() {
  local s=0 o=0 pid first ex
  for pid in $(pgrep -f "cubb_gpu_test_bench" 2>/dev/null); do
    # 用 cat 的 stderr 而不是 `< file`：候选 PID 可能在 pgrep 之后就退出，
    #   `< file` 的打开失败由**当前 shell** 打到 stderr，挂在 tr 上的 2>/dev/null 拦不住，会污染日志。
    first=$( { tr '\0' '\n' < "/proc/$pid/cmdline"; } 2>/dev/null | head -1 )
    ex=$(readlink -f "/proc/$pid/exe" 2>/dev/null)
    # 真身判据二选一：exe 名 = cubb_gpu_test_bench，或 argv[0] 以该名字结尾（`sh -c`/`numactl` 包装都不满足）
    if [ "${ex##*/}" = "cubb_gpu_test_bench" ] || [ "${first##*/}" = "cubb_gpu_test_bench" ]; then
      case "${ex:-$first}" in
        "$P/bench_nb/"*|"$P/bench_clone/"*) s=$((s+1)) ;;
        *) o=$((o+1)) ;;                      # 路径不在自家两臂里 ⇒ 一律算别人（宁可误严）
      esac
    fi
  done
  echo "$s $o"
}

gate() {
  local l5 m others band
  l5=$(awk '{print $1}' /proc/loadavg)
  m=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader -i "$GPU_ID" | tr -dc '0-9')
  set -- $(bench_count)            # "<self> <other>"
  NB_SELF=$1; NB_OTHER=$2          # 起轮前两个都必须为 0
  if [ "${m:-999999}" -ge 1000 ]; then log "gate: 目标卡显存 ${m}MiB 未空"; return 1; fi
  if [ "${NB_OTHER:-0}" -gt 0 ]; then log "gate: 同机还有 $NB_OTHER 个别人的 bench"; return 1; fi
  if [ "${NB_SELF:-0}" -gt 0 ]; then log "gate: 自家还有 $NB_SELF 个 bench 没收干净"; return 1; fi
  if ! awk -v l="$l5" -v q="$QMAX" 'BEGIN{exit !(l<q)}'; then log "gate: load5=$l5 >= $QMAX"; return 1; fi
  band=mid; awk -v l="$l5" -v q="$QIDEAL" 'BEGIN{exit !(l<q)}' && band=quiet
  echo "$band $l5"
  return 0
}
