#!/bin/bash
# reaudit_mtime_1228.sh —— 把"当时那份复算输出声称 ⑦ 全部一致、实际只审了名单第一轮"的历史档案**补审**一遍。
#
# 为什么需要（12-28）：`replay_k50_audit_1225.sh` 的 ⑦ 在 12-25~12-27 之间漏了 ssh 的 `-n`
# ⇒ 循环的 stdin（名单剩下的部分）被 ssh 吃掉 ⇒ 每份档案只比对了第一个目录，末尾照样印"全部一致（±2s）"。
# 已入档的 9 份复算输出全在这个区间里（`grep -rlF "⇒ 全部一致（±2s）" airan/evidence/`）。
# 板上原件大多还在 ⇒ 这一维**现在可以补审**，不必重跑任何 GPU 轮次：本脚本只做 `stat`，0 板窗。
#
# 判据一条都不在这里复制：名单从档案里那份输出原文解析，比对仍走 replay_k50_audit_1225.sh 的 mtime_reconcile()。
# 本脚本**只**为 ⑦ 这一维出结论：①②③④⑤⑥ 那几维在合成/半份档案上重跑没有意义，一律声明不审。
#
# 用法：bash opt/scripts/reaudit_mtime_1228.sh <当时那份复算输出> [<第二份> …]
#   档案目录、轮次名单、golden/跨壳/对照都从那份输出的「口径：轮次=…」「档案目录 …」两行读出来，不手敲。
# 退出码：0 = 每份都补齐了 N/N；1 = 有档案补不齐（轮数对不上或有 FAIL/NOTE）；2 = 前置条件不满足（板够不着、档案缺）
# 注意：档案目录是**只读**引用 —— 本脚本把 replay 的落盘点（D_full.txt）放到临时暂存区的符号链接目录里，
#       不往任何档案目录写一个字节。
set -uo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
REPLAY=$REPO/opt/scripts/replay_k50_audit_1225.sh
BOARD=${BOARD:-ft@10.9.11.31}
RUNS31=${RUNS31:-~/wzong/workspace/airan/runs31}
SCRATCH=${SCRATCH:-$HOME/wzong/workspace/airan/optwork/reaudit_mtime_1228}
[ $# -ge 1 ] || { echo "用法：$0 <复算输出1> [<复算输出2> …]"; exit 2; }
[ -f "$REPLAY" ] || { echo "找不到 $REPLAY"; exit 2; }
if ! ssh -n -o BatchMode=yes -o ConnectTimeout=8 "$BOARD" true 2>/dev/null; then
  echo "连不上 $BOARD ⇒ ⑦ 这一维没法补审（不是档案坏了）。本脚本**不降级**成"未审也算过"，直接 rc=2。"
  exit 2
fi
mkdir -p "$SCRATCH" || exit 2
overall=0
for LOG in "$@"; do
  echo ""
  echo "######## 补审：$LOG"
  [ -f "$LOG" ] || { echo "   取不到这份档案输出 ⇒ 跳过"; overall=1; continue; }
  HDR=$(grep -m1 "口径：轮次=" "$LOG")
  SRC=$(grep -m1 -oE "档案目录 [^ ]+" "$LOG" | awk '{print $2}')
  [ -n "$HDR" ] && [ -n "$SRC" ] || { echo "   这份输出里没有「口径：轮次=…」或「档案目录 …」⇒ 没法机械取名单"; overall=1; continue; }
  [ -d "$SRC" ] || { echo "   档案目录已不在：$SRC"; overall=1; continue; }
  ROUNDS=$(printf '%s\n' "$HDR" | sed -n 's/.*轮次=\[\([^]]*\)\].*/\1/p')
  GOLDEN=$(printf '%s\n' "$HDR" | sed -n 's/.*golden=\([^ ]*\).*/\1/p')
  XSHELL=$(printf '%s\n' "$HDR" | sed -n 's/.*跨壳=\([^ ]*\).*/\1/p')
  CTRL=$(printf '%s\n' "$HDR" | sed -n 's/.*对照=\([^ ]*\).*/\1/p')
  : "${GOLDEN:=none}" "${XSHELL:=none}" "${CTRL:=none}"
  STG=$SCRATCH/$(basename "$(dirname "$LOG")")__$(basename "$LOG" | tr '.' '_')
  mkdir -p "$STG"
  WANT=0
  for t in $(printf '%s\n' "$ROUNDS" | tr ',' ' ') "$GOLDEN" "$XSHELL" "$CTRL"; do
    [ "$t" = none ] && continue
    WANT=$((WANT+1))
    if [ -e "$SRC/$t" ]; then ln -sfn "$SRC/$t" "$STG/$t"
    else echo "   NOTE 档案目录里没有 $t 这一轮 ⇒ replay 会把它记成「有一边取不到 mtime」"; fi
  done
  [ "$WANT" -ge 1 ] || { echo "   名单是空的 ⇒ 没法补审"; overall=1; continue; }
  [ -f "$SRC/gpu4.csv" ] && ln -sfn "$SRC/gpu4.csv" "$STG/gpu4.csv"
  echo "   档案 $SRC    名单 $WANT 项（轮次 $(printf '%s\n' "$ROUNDS" | tr ',' '\n' | grep -c .) + golden $GOLDEN + 跨壳 $XSHELL + 对照 $CTRL）"
  OUT=$(BOARD="$BOARD" RUNS31="$RUNS31" bash "$REPLAY" --local "$STG" \
          --rounds "$ROUNDS" --golden "$GOLDEN" --xshell "$XSHELL" --ctrl "$CTRL" \
          --build-check off --no-clock-audit 2>&1)
  SECT=$(printf '%s\n' "$OUT" | awk '/⑦ 取档案到底有没有带 -p/{f=1;next} f&&/^========/{exit} f')
  printf '%s\n' "$SECT" | sed 's/^/     /'
  NLINE=$(printf '%s\n' "$SECT" | grep -cE '^   (OK|NOTE|FAIL)' || true)
  NOK=$(printf '%s\n' "$SECT" | grep -c '^   OK   ' || true)
  NBAD=$(printf '%s\n' "$SECT" | grep -c '^   FAIL ' || true)
  NNOTE=$(printf '%s\n' "$SECT" | grep -c 'NOTE' || true)
  if [ "$NBAD" -gt 0 ]; then
    echo "   ⇒ 补审结论：**拦到了**（$NBAD 项 mtime 对不上）⇒ 那份档案当时的"全部一致"之外还有真问题，引用它的地方要重看"
    overall=1
  elif [ "$NNOTE" -gt 0 ]; then
    echo "   ⇒ 补审结论：$NOK/$WANT 项逐轮对上，$NNOTE 项取不到（多半是板上已清理）⇒ 只能算**部分补审**"
    overall=1
  elif [ "$NLINE" != "$WANT" ]; then
    echo "   ⇒ 补审结论：**行数 $NLINE ≠ 名单 $WANT** ⇒ 这一维仍然没审全，别引用"
    overall=1
  else
    echo "   ⇒ 补审结论：$NOK/$WANT 全部逐轮对上 ⇒ 那份档案当时那句"全部一致"现在有 N/N 的逐轮背书了"
  fi
done
echo ""
echo "（本脚本只审 ⑦ 这一维；①②③④⑤⑥ 一律声明不审，容量/位级结论仍以各批档案里出档那次的原件为准）"
exit $overall
