#!/bin/bash
# =============================================================================
# nbr_ctl_1228.sh —— 邻居取样器的**起跑时机**与**覆盖率记账**（12-28 新增）
#
# 被复核到的形状（issue #1 §5，`xshell_pair_1228.sh` 第一版）：
#     nbr_start          # ← 在四发循环**之前**
#     for step in $PLAN; do unlock || ...; ...   # ← 第一次 wait_window 在循环**里面**
# 而取样器是 `--duration 14400`（四小时）写死的。⇒ 如果等 K=49 批/等空窗超过四小时，
#   取样器会在**第一发跑分之前**就自己退出：那批照样有"邻居档案"这个目录，
#   但里面根本没有覆盖到任何一发 ⇒ 最坏情况是把"没档案"读成"整机干净"。
#
# 本工装把三件事变成机械约定（**0 GPU / 0 副作用**，可被自检驱动）：
#   A 起跑时机：取样器只能在**拿到窗之后**起（`nbr_ctl_start` 幂等，放在 unlock 之后即可）
#   B 时长：缺省按**本批截止线**给（不再写死 14400），显式给了就照给
#   C 记账：每一发起跑前确认取样器还活着；中途掉线 ⇒ `NBR_LOST=1`，
#           收尾时 `nbr_ctl_coverage` 直接给"未取证"，**绝不**把没档案当成干净主机
#
# 起跑动作与存活判据由**调用方**覆盖这两个函数提供（自检用假实现驱动，不需要 GPU）：
#     nbr_spawn()   真正把取样器拉起来（本工装只负责时机/时长/记账）
#     nbr_probe()   返回 0 = 还在跑
#     nbr_note()    一行日志的去向（缺省 echo；壳里覆盖成 log）
# =============================================================================

NBR=${NBR:-1}
NBR_DUR=${NBR_DUR:-}                 # 空 = 按截止线推；给了就照给
NBR_MARGIN=${NBR_MARGIN:-600}        # 秒：四发之外留给轮内等窗/收尾的余量
NBR_STARTED=0
NBR_LOST=0
NBR_START_TS=0
NBR_NOW=${NBR_NOW:-$(date +%s)}      # 自检可注入假时钟

nbr_spawn() { nbr_note "nbr_ctl: 调用方没给 nbr_spawn ⇒ 本批不取邻居档案（照实写未取证）"; return 1; }
nbr_probe() { return 1; }
nbr_note() { echo "[NBR] $*"; }

nbr_ctl_default_dur() {   # 时长 = 到截止线还剩多久 + 余量（不写死）
  #   时钟取调用方给的第二优先、其次取注入的 NBR_NOW、最后才问 date：
  #   自检拿假时钟驱动时必须能推进它（否则假截止线对不上真 now，会被夹到下限）
  local now=${1:-${NBR_NOW:-$(date +%s)}} left
  if [ -n "${DEADLINE:-}" ]; then
    left=$(( DEADLINE - now ))
    [ "$left" -lt 3600 ] && left=3600
    echo $(( left + NBR_MARGIN ))
  else
    echo $(( 4 * 45 * 60 + NBR_MARGIN ))      # 四发 × ~45min + 余量
  fi
}

nbr_ctl_start() {         # 幂等：**必须**在拿到窗之后调用
  [ "$NBR" = 1 ] || { return 0; }
  [ "$NBR_STARTED" = 1 ] && return 0
  local dur=${NBR_DUR:-}
  [ -n "$dur" ] || dur=$(nbr_ctl_default_dur)
  NBR_STARTED=1
  NBR_START_TS=${NBR_NOW:-$(date +%s)}
  nbr_note "邻居取样器起跑（窗已到手之后）：duration=${dur}s margin=${NBR_MARGIN}s"
  nbr_spawn "$dur" || { NBR_LOST=1; nbr_note "⚠ 取样器没起来 ⇒ 本批邻居覆盖记为未取证（Q7 不许写干净）"; return 1; }
  return 0
}

nbr_ctl_ensure() {        # 每一发起跑之前确认还活着
  [ "$NBR" = 1 ] || return 0
  if [ "$NBR_STARTED" != 1 ]; then
    NBR_LOST=1
    nbr_note "⚠ ${1:-?} 之前取样器根本没起 ⇒ 这一发没有邻居档案（未取证 ≠ 主机干净）"
    return 1
  fi
  if ! nbr_probe; then
    if [ "$NBR_LOST" != 1 ]; then
      NBR_LOST=1
      nbr_note "⚠ ${1:-?} 之前取样器已退出（跑满了 duration）⇒ 从这里起无邻居覆盖；未取证 ≠ 主机干净"
    fi
    return 1
  fi
  return 0
}

nbr_ctl_coverage() {      # ⇒ 0 全程覆盖 / 1 未取证（调用方据此决定 Q7 怎么写）
  if [ "$NBR" != 1 ]; then
    nbr_note "邻居覆盖：本批没开取样器（NBR=0）⇒ 未取证"
    return 1
  fi
  if [ "$NBR_LOST" = 1 ] || [ "$NBR_STARTED" != 1 ]; then
    nbr_note "邻居覆盖：**未取证**（started=$NBR_STARTED lost=$NBR_LOST）⇒ 别把没档案读成整机干净"
    return 1
  fi
  nbr_note "邻居覆盖：取样器自窗内第一发起跑到收尾全程在跑（started_ts=$NBR_START_TS）⇒ 取证成立"
  return 0
}
