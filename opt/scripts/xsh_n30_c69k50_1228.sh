#!/bin/bash
# xsh_n30_c69k50_1228.sh —— 把 C69@K=50 的**跨壳一致性**从 n=18 池重算到 n=30 池（0 板窗，纯离线重放）
#
# 为什么要有这一支：跨壳一致性以前只在 n=18 池上算过（c69xshn18_1227）。c69k50n30_1227 把 C69 own
# 读数池从 18 扩到 30 ⇒ 容差带（= 基线组自身散布）会变，"三发仓库壳落不落得进带"必须重算一次；
# 不重算就等于拿一把旧尺去量新池。
#
# 纪律：判定权在 cross_shell_check.py（RULE_VERSION 跟着仓库走），本脚本**只拼池、只跑、只落盘**，
#       自己不写任何"一致/不一致"的结论；缺省口径与 --strict-loo 两种口径都出，读法留给文档。
# 用法：bash opt/scripts/xsh_n30_c69k50_1228.sh [--dry-run|--keep]
#   --dry-run 只拼池、只报计数与剔除清单，不调 cross_shell_check（出档前预演池算术用；0 板窗）
#   --keep    保留池根 —— 本脚本本来就不删任何目录，这个开关只为兼容旧命令，是空操作
# 退出码：0 = 六次都跑成了（不代表判过）/ 2 = 池拼不出 30 轮或前置档案缺失
set -uo pipefail
DRY=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --keep)    : ;;                                  # 空操作：本脚本从不删目录
    *) echo "未知参数：$a"; exit 2 ;;
  esac
done
EV=${EV:-$HOME/wzong/workspace/silicraft/airan/evidence}
F=${F:-$HOME/wzong/workspace/upstream/aerial-cuda-accelerated-ran}
NEW=${NEW:-$EV/patches1226/c69k50n30_1227}          # 本批归档目录（出档之后才存在）
OLD18=${OLD18:-$EV/patches1226/c69k50pow_1227}
OLD6=${OLD6:-$EV/patches1225/k50c69_1225}
XSH=${XSH:-$EV/patches1226/c69xsh_1226}
WORK=${WORK:-$HOME/wzong/workspace/airan/optwork/xsh_n30_1228}
# ROOT 带时间戳且只由本次创建 ⇒ **不用 rm**（在册纪律）：WORK 被人指错时，"先清空"是能把档案树删掉的形状
ROOT=$WORK/root_$(date -u +%Y%m%d%H%M%S)
OUT=$WORK/out
TARGETS="cloneRepo_c69b_k50_r1 cloneRepo_c69c_k50_r1 cloneRepo_c69c_k50_r2"
EXPECT_OWN=${EXPECT_OWN:-30}

[ -d "$NEW" ] || { echo "缺 $NEW ⇒ 先出档（build_archive_c69k50n30_1228.sh）再来重算跨壳"; exit 2; }
for d in "$OLD18" "$OLD6" "$XSH" "$F"; do [ -d "$d" ] || { echo "缺前置 $d"; exit 2; }; done

mkdir -p "$ROOT" "$OUT"
n=0; skipped=""
for src in "$OLD6" "$OLD18" "$NEW"; do
  for rd in "$src"/z*/; do
    [ -s "$rd/result.json" ] || continue
    tag=$(basename "$rd")
    # 只数**容量轮**：位级轮 zG* 与探针 *_probe1s 不是容量轮 ⇒ 不进池
    # 口径正本 = c69xshn18_1227/commands.sh（那里用 glob zK50c69_r* 天然排掉了 zG50c69_g1）
    # 判据 v2026-12-24c 第 5 条本来就机械剔除位级轮，但**计数门必须自己排**，否则 30 轮门会被拼成 31 轮
    case "$tag" in
      zG*|*_probe1s) skipped="$skipped $tag"; continue ;;
    esac
    [ -e "$ROOT/$tag" ] && { echo "⚠ 轮名撞车：$tag 在两个归档目录里都有 ⇒ 不静默覆盖"; exit 2; }
    ln -s "$rd" "$ROOT/$tag"; n=$((n+1))
  done
done
skipped=$(printf '%s' "$skipped" | sed -e 's/^ //' -e 's/  */ /g')
echo "计数口径：容量轮 $n 轮；剔除的非容量轮：${skipped:-无}（探针目录一般在 result.json 那关就已经被挡掉，这里只点名带了 result.json 却不是容量轮的那些）"
if [ "$n" != "$EXPECT_OWN" ]; then
  if [ "$n" -gt "$EXPECT_OWN" ]; then
    echo "自研壳基线拼出 $n 轮，超过期望 $EXPECT_OWN ⇒ 池里混进了非容量轮（对照上一行的剔除清单）⇒ 不重算"
  else
    echo "自研壳基线只拼出 $n 轮，期望 $EXPECT_OWN ⇒ 不重算（拿半截池算容差比不算更坏）"
  fi
  exit 2
fi
for t in $TARGETS; do
  [ -e "$XSH/$t" ] || { echo "缺仓库壳目标 $XSH/$t"; exit 2; }
  ln -s "$XSH/$t" "$ROOT/$t"
done

echo "池：自研壳基线 $n 轮 + 仓库壳目标 $(echo $TARGETS | wc -w) 发 ⇒ $ROOT"
if [ "$DRY" = 1 ]; then
  echo "DRY-RUN ⇒ 不跑 cross_shell_check，只交池算术；池根 $ROOT 保留供复查"
  exit 0
fi
rc_all=0
for t in $TARGETS; do
  python3 "$F/opt/scripts/cross_shell_check.py" --root "$ROOT" --target "$t"        >"$OUT/n30_${t}_default.txt"     2>&1; r1=$?
  python3 "$F/opt/scripts/cross_shell_check.py" --root "$ROOT" --target "$t" --strict-loo >"$OUT/n30_${t}_strictloo.txt" 2>&1; r2=$?
  echo "  $t  缺省 rc=$r1 ｜ --strict-loo rc=$r2   → $OUT/n30_${t}_{default,strictloo}.txt"
  [ "$r1" = 0 ] || rc_all=1
done
echo "六份输出在 $OUT（口径读法与结论留给文档，本脚本不写判定）"
echo "（池根 $ROOT 保留供复查；本脚本不删任何目录）"
exit $rc_all
