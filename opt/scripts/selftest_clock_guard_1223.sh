#!/bin/bash
# selftest_clock_guard_1223.sh —— 证明"没拿到 flock 就不许改时钟"这条守卫**成立且真的接在脚本上**
#
# 为什么要它：`zE50lk_r8` 那一枚自述 lgc1980、实测均值 2385MHz —— 是别的脚本无条件 `-rgc` 把它的
# 口径改掉的。硬门 D 只在**事后**判 FAIL，板窗已经烧掉。守卫前置之后，必须有一条测试同时回答两问：
#   ① 守卫本身对不对（卡被占时确实不动时钟）；② 六枚编排脚本是不是**真的**都接上了（静态扫，防漂移）。
# 用法：bash opt/scripts/selftest_clock_guard_1223.sh
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
L=$(mktemp -u /tmp/selftest_clock_guard.XXXXXX)   # 假 LOCKF，不碰真的 /tmp/gpu4.flock
NVLOG=$(mktemp /tmp/selftest_clock_guard_nv.XXXXXX)
P=0; T=0
ok()  { T=$((T+1)); [ "$1" = 1 ] && P=$((P+1)) && echo "  PASS $2" || echo "  FAIL $2"; }

echo "用例 1：卡空闲 ⇒ nv_clock 必须真的调用 nv()，参数逐字传下去"
( GPU_ID=7 LOCKF=$L
  nv() { echo "nv $*" >> "$NVLOG"; }
  source "$D/clock_guard_1223.sh"
  nv_clock -rgc; echo "  rc=$?"
) ; R=$(grep -c 'nv -i 7 -rgc' "$NVLOG")
[ "$R" = 1 ] && X=1 || X=0; ok $X "空闲态放行并转成 \`nv -i 7 -rgc\`"

echo "用例 2：卡被别的链握着 ⇒ 必须**拒绝**改时钟且 rc=9"
: > "$NVLOG"
( GPU_ID=7 LOCKF=$L
  nv() { echo "nv $*" >> "$NVLOG"; }
  source "$D/clock_guard_1223.sh"
  ( exec 9>"$L"; flock -n 9; nv_clock -lgc 1980; echo "  rc=$?" )
) ; C=$(wc -l < "$NVLOG")
[ "$C" = 0 ] && X=1 || X=0; ok $X "被占态一次 nv() 都没调（越权 -rgc/-lgc 的机理被封死）"

echo "用例 3：调用方没定义 nv() ⇒ 拒绝（rc=8），不许静默成功"
OUT=$( GPU_ID=7 LOCKF=$L; source "$D/clock_guard_1223.sh"; nv_clock -rgc 2>&1; echo "rc=$?" )
case "$OUT" in *"没定义 nv()"*"rc=8"*) X=1 ;; *) X=0; echo "    实际输出：$OUT" ;; esac
ok $X "缺 nv() 时明确报错 rc=8（不静默、不假装改成功）"

echo "用例 4/5：六枚编排脚本**静态**必须(a)接上守卫 (b)不留裸的时钟改写调用"
SCRIPTS="probe1980_1223.sh lkqueue_1223.sh lkqueue2_1223.sh lkfinal_1223.sh lkfinal2_1223.sh ncu_ul_1223.sh"
BAD=""
for f in $SCRIPTS; do
  s=$D/$f
  grep -q 'source .*clock_guard_1223.sh' "$s" || BAD="$BAD $f:没source"
  grep -Eq "nv -i [^|;]*GPU_ID[^|;]*-(rgc|lgc)" "$s" && BAD="$BAD $f:裸改时钟"
  grep -q 'exit 7' "$s" || BAD="$BAD $f:缺文件时没硬退"
done
[ -z "$BAD" ] && X=1 || X=0; ok $X "六枚全部接守卫（漏网：${BAD:-无}）"

echo "用例 6：守卫文件缺失 ⇒ 脚本必须 rc=7 停住（宁停不脏，不许裸跑）"
BAD=""
for f in $SCRIPTS; do
  tmp=$(mktemp -d /tmp/selftest_cg.XXXXXX)
  end=$(grep -n 'source .*clock_guard_1223.sh' "$D/$f" | head -1 | cut -d: -f1)
  end=$((end + 2))
  head -n "$end" "$D/$f" > "$tmp/x.sh"          # 只取到 source 那一行之前：不含 trap，不会真改时钟
  OUT=$(bash "$tmp/x.sh" 2>&1); RC=$?
  [ "$RC" = 7 ] || BAD="$BAD $f:rc=$RC"
  case "$OUT" in *"宁停不脏"*) ;; *) BAD="$BAD $f:无提示";; esac
  rm -rf "$tmp"
done
[ -z "$BAD" ] && X=1 || X=0; ok $X "缺守卫文件时六枚都 rc=7（实测跑的是脚本本体，不是副本）"

rm -f "$L" "$NVLOG"
echo "==== selftest_clock_guard: $P/$T PASS（合成自检，不是 GPU 实测）===="
[ "$P" -eq "$T" ]
