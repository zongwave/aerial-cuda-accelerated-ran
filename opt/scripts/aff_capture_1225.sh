#!/bin/bash
# aff_capture_1225.sh —— 把"这一轮**实际生效**的 CPU/内存亲和性"抄成档案（纯 /proc 读，0 板窗）。
#
# 用法: aff_capture_1225.sh <bench 子进程 pid> <输出文件>          # 追加写，可多次采样
#   env: PROC_ROOT=/proc   自检把它指到一棵假 /proc 树；板上永远用缺省
#
# 退出码（调用方**不许**改写含义）：
#   0  写成了带 `--cpunodebind=N --membind=N` 的证据
#   3  进程读到了，但 launcher 命令行里**没有** numactl ⇒ 写"未绑定"的证据（**绝不编数**）
#   4  pid 读不到 ⇒ **什么都不写**（留一份空档案比不留更容易骗过评分器）
#
# 为什么非要抄这个（评分器缺这一项就只记 NOTE，六轮档案 aff=未记 就是这么来的）：
#   `score_run.py:affinity_identity()` 只认轮目录里的 `effective_affinity.txt`，正则
#   AFF_RE=`--cpunodebind=(\d+)\s+--membind=(\d+)`；**yaml 里的 `numa:` 不算证据**，
#   因为 `measure/cli.py` 是"CLI 给了就覆盖 yaml"——档案里那份 yaml 一直写 `numa: 5`，
#   实测那几轮跑的是壳显式传的 `--numa 4` ⇒ 拿 yaml 当证据会把口径记错。
#   唯一可信的来源是 bench 的 launcher：measure 现场拼的
#     sh -c '… numactl --cpunodebind=<args.numa> --membind=<args.numa> <bench> … >buffer-<K>.txt'
#   （`measure/{FDD,TDD}/configure*.py` 六处同一句）。**numactl 会 exec 掉自己** ⇒
#   这串前缀只在**父进程** cmdline 里，bench 自己的 cmdline 里没有 ⇒ 必须走 ppid 一层。
set -u
PIDARG=${1:?需要 bench 子进程 pid}
OUT=${2:?需要输出文件路径}
PROC_ROOT=${PROC_ROOT:-/proc}

st="$PROC_ROOT/$PIDARG/status"
[ -r "$st" ] || exit 4                       # 进程都没了 ⇒ 不建档案（见退出码 4 的理由）

# /proc/PID/status 是 "Key:\tvalue"，**别用 awk -F': \\'**（那样会把制表符留在值里，档案里就多出一个隐形 tab）
name=$(sed -n "s/^Name:[[:space:]]*//p" "$st" | head -1)
ppid=$(sed -n "s/^PPid:[[:space:]]*//p" "$st" | head -1)
allowed=$(sed -n "s/^Cpus_allowed_list:[[:space:]]*//p" "$st" | head -1)

# launcher 整条命令：先看父进程，再看自己（measure 少包一层时也能命中）。命中不了 ⇒ 留空，不猜。
cmd=""; src=""
for p in "$ppid" "$PIDARG"; do
  [ -n "$p" ] || continue
  [ -r "$PROC_ROOT/$p/cmdline" ] || continue
  c=$(tr '\0' ' ' < "$PROC_ROOT/$p/cmdline" 2>/dev/null)
  # 只认 **`numactl --cpunodebind=…` 这种"程序 + 参数"连写**的形状：
  # 光匹配 `--cpunodebind=` 会把"命令行里恰好提到这个字样的无关祖先"（例如有人在 shell 里
  # 打过这串字）当成 launcher ⇒ 取证就假了。评分器的 AFF_RE 宽是它的事，**写进档案的必须严**。
  case "$c" in
    *"numactl --cpunodebind="*) cmd="$c"; src="$p"; break ;;
  esac
done

# 内存落位（内核侧第二路证据）。取前 200 条映射数策略词——**只是读数**，不参与判定。
mempol=""
if [ -r "$PROC_ROOT/$PIDARG/numa_maps" ]; then
  mempol=$(head -200 "$PROC_ROOT/$PIDARG/numa_maps" 2>/dev/null \
    | awk '{for(i=1;i<=NF;i++) if($i ~ /^(bind|interleave|preferred|default|weighted-interleave):/ ) print $i}' \
    | sort | uniq -c | sort -rn | head -3 | tr -s ' ' | tr '\n' ';')
fi

# 同一份档案里前后取值不同 = 轮内被改过绑定。评分器（AFF_RE.search）只取**第一条**，
# 不喊出来就会被静默洗白 ⇒ 这里主动写一枚显式冲突标记，让档案自己会说话。
CONFLICT=""
if [ -n "$cmd" ] && [ -r "$OUT" ]; then
  prev=$(grep -o -- "--cpunodebind=[0-9]\+ --membind=[0-9]\+" "$OUT" | tail -1)
  now=$(printf '%s' "$cmd" | grep -o -- "--cpunodebind=[0-9]\+ --membind=[0-9]\+" | head -1)
  if [ -n "$prev" ] && [ -n "$now" ] && [ "$prev" != "$now" ]; then
    CONFLICT="!!! AFF_CONFLICT 轮内绑定变了：$prev -\> $now（评分器只认第一条 ⇒ 这份档案必须人工看，别当同一口径凑 --need）"
  fi
fi

{
  echo "# $(date -u +%FT%TZ) 生效亲和性取证：/proc 内核读数，不是 yaml 里的默认值"
  [ -n "$CONFLICT" ] && echo "$CONFLICT"
  echo "bench_pid=$PIDARG name=${name:-?} ppid=${ppid:-?} Cpus_allowed_list=${allowed:-未读到}"
  [ -n "$mempol" ] && echo "numa_maps_policy=${mempol}"
  if [ -n "$cmd" ]; then
    echo "launcher_pid=$src"
    echo "launcher_cmdline=$cmd"          # ← AFF_RE 咬的就是这行
  else
    echo "launcher_cmdline=未读到 numactl ⇒ 本轮亲和性=继承自跑分壳，未做节点绑定（这不是失败，是口径）"
  fi
} >> "$OUT"

[ -n "$cmd" ] && exit 0
exit 3
