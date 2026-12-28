#!/bin/bash
# 跑分批次的**时钟门**（12-28 新增，来源 = GitHub issue #1 复核意见 §3/§4）
#
# 当年的形状（fail-open）：
#     printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i $GPU_ID -rgc >/dev/null 2>&1
#     sleep 3
#     log "已请求还原默认调频（-rgc）；clocks.sm=…（boost 口径）"
#     return 0
# 三处漏洞：① `-rgc` 的 rc 被 `>/dev/null 2>&1` 吞了；② 只看"请求过"，从不回查时钟策略到底变成什么；
# ③ 无条件 `return 0` ⇒ **还原失败也能起下一轮，而日志写着"已还原（boost 口径）"**。
# 后果不是崩，是**口径悄悄变了**：上一批留的锁频（如 -lgc 1980,1980）没被解掉，
# 这一批按 boost 记账，读数和台账口径差一截，事后只能靠人翻档案才发现。
#
# 用法（跑分批次的壳里）：
#     . "$P/tools/clock_gate_1228.sh"          # 需要 GPU_ID / PW / log() 已定义
#     clock_gate || { log "时钟门不过 ⇒ 不起这一轮"; break; }
# 退出码：0 通过｜3 等不到空窗（沿用旧约定）｜4 `-rgc` 本身失败｜5 还原后回查不过（被锁 / 读不出来）
#
# 校验依据（`.31` GPU#4 L20 实测）：boost（未锁）时 `Applications Clocks / Graphics`
# 与 `Default Applications Clocks / Graphics` **相等**（都是 2520 MHz）；被 `-lgc` 锁住时前者会变成那个锁值。
# **读不出来 = 不过**（宁可不起批次，也不要用"看起来正常"顶替"确认过"）。
# ⚠ 取数字时别写 `gsub(/[^0-9]/,"",$NF)`：那行结尾是 `: 2520 MHz`，`$NF` 是 **MHz**，
#   剥完非数字就成空串 ⇒ 回查永远读不出 Default ⇒ 门永远 rc=5（自检第一轮就是这么抓到的）。

clock_policy_ok() {   # ⇒ 打印 "apps default"，rc=0 表示确实是默认（未锁）策略
  local apps def line
  apps=$(nvidia-smi -i "$GPU_ID" --query-gpu=clocks.applications.graphics --format=csv,noheader,nounits 2>/dev/null | tr -d ' ')
  def=$(nvidia-smi -i "$GPU_ID" -q -d CLOCK 2>/dev/null \
        | awk '/^ *Default Applications Clocks *$/ {f=1; next}
               f && /Graphics/ { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9]+$/) { print $i; exit } }')
  line="${apps:-?} ${def:-?}"
  case "$apps$def" in
    *[!0-9]*|"") echo "$line"; return 1 ;;                  # 读不出来/混进 N/A ⇒ 不过（fail-closed）
  esac
  [ "$apps" = "$def" ] || { echo "$line"; return 1; }        # 不相等 ⇒ 还被锁着
  echo "$line"
  return 0
}

clock_gate() {        # ⇒ rc=0 才准起下一轮
  local now out rc pol
  now=$(nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits 2>/dev/null)
  out=$(printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc 2>&1); rc=$?
  sleep 3
  if [ "$rc" != 0 ] || ! printf '%s' "$out" | grep -q "All done"; then
    log "时钟门不过：-rgc 还原调频失败 rc=$rc ⇒ **不起这一轮**（boost 口径不能默认成立）。原始输出：$(printf '%s' "$out" | tr '\n' ' ' | cut -c1-220)"
    return 4
  fi
  pol=$(clock_policy_ok); rc=$?
  if [ "$rc" != 0 ]; then
    log "时钟门不过：还原后回查 Applications/Default Graphics = ${pol}（不相等 = 还被锁着，读不出来 = 没查成）⇒ **不起这一轮**"
    return 5
  fi
  log "时钟门过：-rgc 已生效且回查一致 Applications/Default Graphics = ${pol} MHz；clocks.sm ${now}MHz → $(nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits 2>/dev/null)MHz（boost 口径）"
  return 0
}
