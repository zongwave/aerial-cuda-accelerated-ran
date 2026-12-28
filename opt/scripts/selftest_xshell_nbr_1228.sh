#!/bin/bash
# 邻居取样器**起跑时机**的自检（12-28 新增；**0 GPU / 0 板窗 / 不起任何真进程**）
# 来源 = GitHub issue #1 §5：`xshell_pair_1228.sh` 第一版在四发循环**之前**调 nbr_start，
#   而第一次 wait_window 在循环**里面**，取样器又是写死的 14400s ⇒
#   等窗超过四小时时，取样器会在**第一发跑分之前**退出，那批的"邻居档案"是空的。
# 本自检用**假时钟 + 假 spawn**把两件事分开证：
#   ① 旧顺序（等窗之前起）在同样场景下确实会漏覆盖 ⇒ 洞是真的，不是想象；
#   ② 新顺序（拿到窗之后起、时长按截止线推）在同一场景下覆盖完整；
#   ③ 中途掉线 / 根本没起 / 关掉取样器 ⇒ 一律记「未取证」，绝不写「整机干净」。
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
CTL=$HERE/nbr_ctl_1228.sh
PAIR=$HERE/xshell_pair_1228.sh
PASS=0; FAIL=0; CASES=()
ok()   { CASES+=("OK   $1"); PASS=$((PASS+1)); }
badc() { CASES+=("FAIL $1"); FAIL=$((FAIL+1)); }
for f in "$CTL" "$PAIR"; do
  [ -f "$f" ] && ok "工装在仓：$(basename "$f")" || { badc "缺 $f"; printf '%s\n' "${CASES[@]}"; exit 1; }
done

# ── 静态①：起跑调用点必须在循环**之后**（行号比较，只看代码行）
code_lines() { grep -nvE '^[[:space:]]*#' "$1" | sed 's/^[0-9]*://'; }   # 丢注释，避免留档文字误报
LOOP_LN=$(grep -nE '^[[:space:]]*for step in \$PLAN' "$PAIR" | head -1 | cut -d: -f1)
START_LN=$(grep -nE '^[[:space:]]*nbr_ctl_start$' "$PAIR" | head -1 | cut -d: -f1)
OLD_CALL=$(grep -vnE '^[[:space:]]*#' "$PAIR" | grep -cE '^[0-9]+:nbr_start$')
if [ -n "$LOOP_LN" ] && [ -n "$START_LN" ] && [ "$START_LN" -gt "$LOOP_LN" ]; then
  ok "起跑点在循环内（loop=$LOOP_LN，start=$START_LN）⇒ 只有拿到窗之后才会起"
else
  badc "起跑点不在循环内（loop=${LOOP_LN:-缺}，start=${START_LN:-缺}）⇒ 又回到等窗之前起"
fi
[ "$OLD_CALL" = 0 ] && ok "旧的循环前 nbr_start 已从代码里摘除" \
                    || badc "代码里还留着循环前的裸 nbr_start（$OLD_CALL 处）"
grep -qE -- '--duration 14400' <(code_lines "$PAIR") \
  && badc "取样器时长又被写死成 14400" || ok "取样器时长不再写死 14400（改由 nbr_ctl 按截止线推）"
grep -q "tools/nbr_ctl_1228.sh" "$PAIR" \
  && ok "批次壳装了记账工装，缺工装直接不起" || badc "批次壳没装 nbr_ctl（覆盖率又得靠人回忆）"

# ── 行为台：假时钟 + 假 spawn/probe（0 进程 0 GPU）
FAKE_NOW=100000; SPAWN_TS=0; SPAWN_DUR=0; SPAWN_N=0
notesink() { :; }
spawn_stub() { SPAWN_TS=$FAKE_NOW; SPAWN_DUR=${1:-0}; SPAWN_N=$((SPAWN_N+1)); return 0; }
probe_stub() { [ "$SPAWN_N" -gt 0 ] && [ "$FAKE_NOW" -lt $(( SPAWN_TS + SPAWN_DUR )) ]; }
fresh() {   # 每格重新装一遍工装（全局量要归零，否则格子之间互相污染）
  # ⚠ 逐条赋值再 source：`VAR=x . file` 在 bash 里**不会**把 VAR 带进被 source 的脚本
  #    （第一版就是这里撞了 set -u：nbr_ctl 读不到 NBR）
  NBR=1; NBR_DUR=""; NBR_MARGIN=600; NBR_NOW=$FAKE_NOW; DEADLINE=""
  SPAWN_TS=0; SPAWN_DUR=0; SPAWN_N=0      # 假进程台也要归零，否则幂等那格会被上一格的计数污染
  . "$CTL"
  nbr_note() { notesink "$@"; }; nbr_spawn() { spawn_stub "$@"; }; nbr_probe() { probe_stub "$@"; }
}
run_batch() {   # run_batch <每发秒数> <等窗秒数> <起在窗之前?1/0> [duration]
  local per=$1 wait=$2 pre=$3 dur=${4:-}
  fresh
  [ -n "$dur" ] && NBR_DUR=$dur
  [ "$pre" = 1 ] && nbr_ctl_start            # 旧顺序：窗还没拿到就起
  FAKE_NOW=$(( FAKE_NOW + wait ))            # 等窗
  [ "$pre" = 0 ] && nbr_ctl_start            # 新顺序：拿到窗之后才起
  local s
  for s in own1 repo1 own2 repo2; do
    nbr_ctl_ensure "$s" || true
    FAKE_NOW=$(( FAKE_NOW + per ))
  done
}

# ① 旧顺序：等窗 5h > 写死的 14400s ⇒ 第一发之前取样器就已经死了
run_batch 2400 18000 1 14400
if [ "$NBR_LOST" = 1 ] && ! nbr_ctl_coverage >/dev/null 2>&1; then
  ok "旧顺序复现：等窗 5h > 14400s ⇒ lost=1、覆盖判为未取证（洞真实存在）"
else
  badc "旧顺序本该漏覆盖，实得 lost=$NBR_LOST ⇒ 这台假时钟没能复现 §5"
fi

# ② 新顺序：同一场景（等窗 5h），时长按截止线推 ⇒ 四发全程覆盖
DEADLINE=$(( 100000 + 10*3600 ))
fresh_dur() { NBR=1; NBR_DUR=""; NBR_MARGIN=600; NBR_NOW=$FAKE_NOW
  SPAWN_TS=0; SPAWN_DUR=0; SPAWN_N=0
  . "$CTL"
  nbr_note() { notesink "$@"; }; nbr_spawn() { spawn_stub "$@"; }; nbr_probe() { probe_stub "$@"; }; }
fresh_dur
DUR_GUESSED=$(nbr_ctl_default_dur 100000)
[ "$DUR_GUESSED" = $(( 10*3600 + 600 )) ] \
  && ok "时长按截止线推（=截止线剩余+余量 ${DUR_GUESSED}s），不是写死的 14400" \
  || badc "时长推导不对：期望 $(( 10*3600+600 )) 实得 $DUR_GUESSED"
FAKE_NOW=100000
FAKE_NOW=$(( FAKE_NOW + 18000 ))       # 等窗 5h（比旧的写死时长还长）
nbr_ctl_start
{ local_ok=1; for s in own1 repo1 own2 repo2; do nbr_ctl_ensure "$s" || local_ok=0; FAKE_NOW=$(( FAKE_NOW + 2400 )); done; }
[ "$local_ok" = 1 ] && nbr_ctl_coverage >/dev/null 2>&1 \
  && ok "新顺序：等窗 5h 之后起 ⇒ 四发全程覆盖（lost=$NBR_LOST，起于窗后 ts=$SPAWN_TS）" \
  || badc "新顺序仍判未取证（lost=$NBR_LOST）⇒ 修得不到位"

# ③ 中途掉线：第 3 发之前取样器已经跑满 ⇒ 必须记未取证，且不许写成干净
run_batch 3600 0 0 5400
[ "$NBR_LOST" = 1 ] && ! nbr_ctl_coverage >/dev/null 2>&1 \
  && ok "中途掉线（第 3 发前跑满 5400s）⇒ lost=1、覆盖判未取证" \
  || badc "中途掉线没被抓到（lost=$NBR_LOST）⇒ ensure 没起作用"
nbr_note() { echo "[NBR] $*"; }      # 这一格要读**话术**，所以把日志接回来（前面几格是丢弃的）
out=$( { nbr_ctl_coverage; } 2>&1 )
printf '%s' "$out" | grep -q '未取证' \
  && ok "话术核对：覆盖率结论明确写「未取证」，没有「干净/无邻居」这种说法" \
  || badc "覆盖率结论没写「未取证」：$out"
#   ⚠ 这里只拦"对主机下断言"的措辞（无邻居活动/全部空闲/覆盖完整）；
#     提醒语里出现「别把没档案读成整机干净」是**有意**的，不能算违规（第一版自打了一次）
printf '%s' "$out" | grep -qE '无邻居活动|全部空闲|覆盖完整' \
  && badc "结论里对主机下了断言（未取证时不准这么说）：$out" \
  || ok "结论只报覆盖状态，不替主机下「无邻居/空闲」的断言"

# ④ 幂等：四发各调一次 start，只准起一次（否则四份档案互相覆盖）
fresh; nbr_ctl_start; nbr_ctl_start; nbr_ctl_start; nbr_ctl_start
[ "$SPAWN_N" = 1 ] && ok "nbr_ctl_start 幂等（调 4 次只起 1 次）" || badc "start 不幂等：起了 $SPAWN_N 次"

# ⑤ 根本没起 / 显式关掉 ⇒ 一律未取证（不能悄悄变成"没记录 = 没邻居"）
fresh
nbr_ctl_ensure own1 >/dev/null 2>&1; ! nbr_ctl_coverage >/dev/null 2>&1 \
  && ok "没起就跑到分 ⇒ 判未取证" || badc "没起也判成有覆盖"
NBR=0; . "$CTL"; nbr_ctl_start; nbr_ctl_ensure own1 >/dev/null 2>&1
! nbr_ctl_coverage >/dev/null 2>&1 && ok "NBR=0（本批没开取样器）⇒ 也判未取证" || badc "NBR=0 却判成有覆盖"

# ⑥ spawn 失败（板上缺 neighbor_watch）⇒ 立刻记账，不是等到收尾才发现
fresh; nbr_spawn() { return 1; }; nbr_ctl_start >/dev/null 2>&1
[ "$NBR_LOST" = 1 ] && ok "取样器起不来 ⇒ 当场 lost=1" || badc "spawn 失败没记账"

printf '%s\n' "${CASES[@]}"
echo "── selftest_xshell_nbr_1228: PASS=$PASS FAIL=$FAIL ──"
[ "$FAIL" = 0 ] || exit 1
