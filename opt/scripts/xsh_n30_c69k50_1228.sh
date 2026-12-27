#!/bin/bash
# xsh_n30_c69k50_1228.sh —— 把 C69@K=50 的**跨壳一致性**从 n=18 池重算到 n=30 池（0 板窗，纯离线重放）
#
# 为什么要有这一支：跨壳一致性以前只在 n=18 池上算过（c69xshn18_1227）。c69k50n30_1227 把 C69 own
# 读数池从 18 扩到 30 ⇒ 容差带（= 基线组自身散布）会变，"三发仓库壳落不落得进带"必须重算一次；
# 不重算就等于拿一把旧尺去量新池。
#
# 纪律：判定权在 cross_shell_check.py（RULE_VERSION 跟着仓库走），本脚本**只拼池、只跑、只落盘**，
#       自己不写任何"一致/不一致"的结论；缺省口径与 --strict-loo 两种口径都出，读法留给文档。
# 用法：bash opt/scripts/xsh_n30_c69k50_1228.sh [--keep]
# 退出码：0 = 六次都跑成了（不代表判过）/ 2 = 池拼不出 30 轮或前置档案缺失
set -uo pipefail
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
n=0
for src in "$OLD6" "$OLD18" "$NEW"; do
  for rd in "$src"/z*/; do
    [ -s "$rd/result.json" ] || continue
    tag=$(basename "$rd")
    [ -e "$ROOT/$tag" ] && { echo "⚠ 轮名撞车：$tag 在两个归档目录里都有 ⇒ 不静默覆盖"; exit 2; }
    ln -s "$rd" "$ROOT/$tag"; n=$((n+1))
  done
done
[ "$n" = "$EXPECT_OWN" ] || { echo "自研壳基线只拼出 $n 轮，期望 $EXPECT_OWN ⇒ 不重算（拿半截池算容差比不算更坏）"; exit 2; }
for t in $TARGETS; do
  [ -e "$XSH/$t" ] || { echo "缺仓库壳目标 $XSH/$t"; exit 2; }
  ln -s "$XSH/$t" "$ROOT/$t"
done

echo "池：自研壳基线 $n 轮 + 仓库壳目标 $(echo $TARGETS | wc -w) 发 ⇒ $ROOT"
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
