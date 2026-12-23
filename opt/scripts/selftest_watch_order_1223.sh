#!/bin/bash
# selftest_watch_order_1223.sh —— 证明"三棒 watcher 的等待图**无环**"（静态扫，不占板）
#
# 为什么必须有（12-23 16:5x 实测事故）：为了让 golden 不从 ncu 两棒之间的空档插进来，
# 三棒脚本各自把**别的棒的名字**加进了 busy 判据 —— 结果 ncu 等 goldlk+dlarm、goldlk 等 ncu+dlarm、
# dlarm 等 ncu+goldlk ⇒ **三棒互等，板窗空了一整轮，一棒都没跑**。
# 正确的形状只有一种：**等待者不算忙，顺序靠 pid 依赖**；名字判据只允许"下游认上游"这一向。
#   ncu_both（第 1 棒）→ 谁的名字都不认
#   goldlk （第 2 棒）→ 认 ncu_both，**不认** dlarm
#   dlarm  （第 3 棒）→ 认 ncu_both + goldlk
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
P=0; T=0
ok(){ T=$((T+1)); if [ "$1" = 1 ]; then P=$((P+1)); echo "  PASS $2"; else echo "  FAIL $2"; fi; }
busy_re() {   # 取出该脚本"别人在忙"的完整判据（PATT 与 PATT_BUSY 拼起来）
  awk '/^PATT=/{p=$0} /^PATT_BUSY=/{b=$0} END{print p"|"b}' "$D/$1"
}

echo "用例 1：第 1 棒 ncu_both 的 busy 判据里**不许**出现下游两棒的名字"
B=$(busy_re ncu_both_1223.sh); X=1
case "$B" in *goldlk*|*dlarm*) X=0 ;; esac
ok $X "ncu_both 不认 goldlk/dlarm（认了就构成环）"

echo "用例 2：第 2 棒 goldlk 认上游 ncu_both，但**不认**下游 dlarm"
B=$(busy_re goldlk_1223.sh); X=0
case "$B" in *ncu_both*) X=1 ;; esac
ok $X "goldlk 认 ncu_both（防忘传 NCU_PID 时和 ncu 同窗）"
X=1; case "$B" in *dlarm*) X=0 ;; esac
ok $X "goldlk 不认 dlarm（下游堵上游 = 环）"

echo "用例 3：第 3 棒 dlarm 认**两根上游**"
B=$(busy_re dlarm1980_1223.sh); X=0
case "$B" in *ncu_both*) X=1 ;; esac
ok $X "dlarm 认 ncu_both"; X=0
case "$B" in *goldlk*) X=1 ;; esac
ok $X "dlarm 认 goldlk"

echo "用例 4：顺序依赖必须**另有 pid 抓手**（不能只靠名字，也不能只有名字）"
X=1; grep -q 'NCU_PID' "$D/goldlk_1223.sh" || X=0
ok $X "goldlk 有 NCU_PID（显式等第 1 棒收摊）"
X=1; grep -q 'GOLD_PID' "$D/dlarm1980_1223.sh" || X=0
ok $X "dlarm 有 GOLD_PID（显式等第 2 棒收摊）"

echo "用例 5：三棒的 busy 判据都必须仍然认'**真的在动卡**'的东西"
BAD=""
for f in ncu_both_1223.sh goldlk_1223.sh dlarm1980_1223.sh; do
  B=$(busy_re $f)
  case "$B" in *cubb_gpu_test_bench*) ;; *) BAD="$BAD $f:不认bench" ;; esac
  case "$B" in *lockrun_1223*) ;; *) BAD="$BAD $f:不认lockrun" ;; esac
done
[ -z "$BAD" ] && X=1 || X=0; ok $X "三棒都认 bench / lockrun（漏网：${BAD:-无}）"

echo "==== selftest_watch_order: $P/$T PASS（静态自检，不是 GPU 实测）===="
[ "$P" -eq "$T" ]
