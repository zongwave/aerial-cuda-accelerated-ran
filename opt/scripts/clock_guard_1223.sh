#!/bin/bash
# clock_guard_1223.sh —— 给"改 GPU 时钟"这个动作本身上一道锁（12-23 16:2x）
#
# 事故（不是假想，是已发生的）：`zE50lk_r8` 自述 `lgc1980`，实测 SM **均值 2385MHz**
# （112 采样，min 1980 / max 2520）——那一枚 36 分钟实际跑在 boost 口径
# （`PUSCH1` med 1192.9 / max 1210.4，正好是 boost 档的数）。
# 机理：编排脚本（probe/lkqueue/lkfinal/ncu）**开局**和**退出 trap** 都无条件 `-rgc`，
# 而那一刻卡可能正被另一条链的 `lockrun_1223.sh` 握着 `flock` 在跑：
# 它 `exec 8>gpu4.flock; flock -n 8` 握的是"跑这一枚"，可**没有任何人保护时钟不被第三方改**。
# 结果 = 一次越权 `-rgc` 把别人那一枚的口径悄悄换掉，档案里的自述字段还是 `lgc1980`。
#
# 为什么这次没骗到人：靠**硬门 D**（实测时钟 vs 自述口径，单一事实源 `clock_window_1223.py`）
# 事后把它判成 FAIL —— 但那是**事后**，板窗已经烧掉 36 分钟。
# 所以这里把守卫**前置**：`flock` 探不到空闲就**拒绝改时钟**。
# **宁可不动时钟，也不能动别人的口径。**
#
# 用法：脚本里**先**定义好 `nv()`（真正执行 nvidia-smi 的那层），再 `source` 本文件，
# 然后把所有 `nv -i "$GPU_ID" -rgc` / `nv -i "$GPU_ID" -lgc <f>` 换成 `nv_clock -rgc` / `nv_clock -lgc <f>`。
# ⚠ `lockrun_1223.sh` 不在本文件的适用范围内：它**自己就握着 flock**，改时钟天然是独占的。
#
# 依赖：`nv()`（必需，由调用方提供）、`GPU_ID`、`LOCKF`（缺省 `/tmp/gpu$GPU_ID.flock`）。
LOCKF=${LOCKF:-/tmp/gpu${GPU_ID:-0}.flock}

nv_clock() {   # $@ = 传给 nvidia-smi 的时钟子命令，如 -rgc / -lgc 1980
  if ! command -v nv >/dev/null 2>&1; then
    echo "  [clock-guard] 调用方没定义 nv() ⇒ 拒绝改时钟（$*）"; return 8
  fi
  if flock -n "$LOCKF" -c true; then
    nv -i "$GPU_ID" "$@"
  else
    echo "  [clock-guard] GPU#${GPU_ID} 正被别的测试链占着 ⇒ 本次不动时钟（$*）"
    return 9
  fi
}
