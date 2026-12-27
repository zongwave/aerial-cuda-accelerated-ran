#!/bin/bash
# selftest_xsh_n30_pool_1228.sh —— 给 xsh_n30_c69k50_1228.sh 的**池计数口径**上硬门（合成档案，0 板窗）
#
# 为什么需要：那支脚本用「轮目录里有非空 result.json」当一个轮，而归档目录里除了 12 轮容量轮，
# 还摊着**位级轮 zG50c69_g1**（也有 result.json）和 12 个 `*_probe1s` 探针目录。
# 位级轮一旦数进去 ⇒ 池拼成 31 轮 ⇒ 被自己的 EXPECT_OWN=30 拒掉，出档当场卡住；
# 探针现在恰好没有 result.json，那是巧合不是口径 ⇒ 必须显式剔除并让自检盯住。
#
# 纪律：只读 fork 里那支脚本，档案全在 mktemp 里合成；脚本不删任何目录。
# 注意：这是**合成档案自检**，不是 GPU 实测，也不产出任何跨壳判定。
set -uo pipefail
F=$(cd "$(dirname "$0")/../.." && pwd)
S=$F/opt/scripts/xsh_n30_c69k50_1228.sh
SC=${SCRATCH:-$(mktemp -d)}
pass=0; fail=0
ck(){ # ck <用例名> <期望rc> <期望子串> <实际rc> <文件>
  local name=$1 want=$2 pat=$3 got=$4 file=$5
  if [ "$got" != "$want" ]; then
    echo "FAIL  $name —— 期望 rc=$want，实得 rc=$got"; fail=$((fail+1)); return
  fi
  if [ -n "$pat" ] && ! grep -qF -- "$pat" "$file"; then
    echo "FAIL  $name —— 输出里找不到：$pat"; fail=$((fail+1)); return
  fi
  echo "OK    $name"; pass=$((pass+1))
}

# ---- 合成一份归档树 ----------------------------------------------------------
EV=$SC/ev
mk_run(){ mkdir -p "$1"; printf '{"cells":1}\n' > "$1/result.json"; printf 'x\n' > "$1/summary.txt"; }
build(){ # build <根> <是否放位级轮 0/1> <容量轮前缀> <轮数> <是否放探针 0/1>
  local root=$1 gold=$2 pre=$3 cnt=$4 probe=$5 i
  mkdir -p "$root"
  [ "$gold" = 1 ] && mk_run "$root/zG50c69_g1"
  for i in $(seq 1 "$cnt"); do mk_run "$root/${pre}_b$i"; done
  if [ "$probe" = 1 ]; then for i in $(seq 1 "$cnt"); do mk_run "$root/${pre}_b${i}_probe1s"; done; fi
}
mk_old6(){ # 老配方里那 6 轮叫 zK50c69_r*，外加位级轮
  local root=$1 i; mkdir -p "$root"; mk_run "$root/zG50c69_g1"
  for i in 1 2 3 4 5 6; do mk_run "$root/zK50c69_r$i"; done
}
mk_xsh(){ local root=$1 t; mkdir -p "$root"
  for t in cloneRepo_c69b_k50_r1 cloneRepo_c69c_k50_r1 cloneRepo_c69c_k50_r2; do mk_run "$root/$t"; done; }
run(){ # run <脚本> <NEW> <work> <out> [额外参数…]
  local scr=$1 new=$2 work=$3 out=$4; shift 4
  EV=$SC/ev F="$F" OLD6="$SC/ev/old6" OLD18="$SC/ev/old18" NEW="$new" XSH="$SC/ev/xsh" WORK="$work" \
    bash "$scr" "$@" >"$out" 2>&1; echo $?
}

mk_old6 "$SC/ev/old6"
build "$SC/ev/old18" 0 zE50c69p 12 1
build "$SC/ev/new"    0 zE50c69n 12 0
mk_xsh "$SC/ev/xsh"

# T1 正例：6 + 12 + 12 = 30 ⇒ dry-run rc=0
r=$(run "$S" "$SC/ev/new" "$SC/w1" "$SC/t1.txt" --dry-run); ck "T1 满池 30 轮（位级轮与探针都在场）⇒ rc=0" 0 "自研壳基线 30 轮" "$r" "$SC/t1.txt"
grep -qF "容量轮 30 轮" "$SC/t1.txt" && grep -qF "zG50c69_g1" "$SC/t1.txt" && grep -qF "zE50c69p_b1_probe1s" "$SC/t1.txt"
ck "T2 剔除清单点名位级轮与探针" 0 "" "$?" "$SC/t1.txt"

# T3 缺一轮 ⇒ 拒绝，且报出实数
mv "$SC/ev/new/zE50c69n_b12" "$SC/parked_b12"
r=$(run "$S" "$SC/ev/new" "$SC/w2" "$SC/t3.txt" --dry-run); ck "T3 池只有 29 轮 ⇒ rc=2 并报「只拼出 29 轮」" 2 "只拼出 29 轮" "$r" "$SC/t3.txt"
mv "$SC/parked_b12" "$SC/ev/new/zE50c69n_b12"

# T4 轮名撞车 ⇒ 不静默覆盖
mk_run "$SC/ev/old18/zE50c69n_b3"
r=$(run "$S" "$SC/ev/new" "$SC/w3" "$SC/t4.txt" --dry-run); ck "T4 同名轮出现在两个归档目录 ⇒ rc=2「轮名撞车」" 2 "轮名撞车" "$r" "$SC/t4.txt"
mv "$SC/ev/old18/zE50c69n_b3" "$SC/parked_dup"

# T5 归档未出 ⇒ 拒绝并指向出档脚本
r=$(run "$S" "$SC/ev/nonexistent" "$SC/w4" "$SC/t5.txt" --dry-run); ck "T5 归档目录不存在 ⇒ rc=2 并指向出档" 2 "build_archive_c69k50n30_1228.sh" "$r" "$SC/t5.txt"

# T6 未知参数 ⇒ 拒绝（原来 --keep 只写在注释里从没解析过，参数是被静默吞掉的形状）
r=$(run "$S" "$SC/ev/new" "$SC/w5" "$SC/t6.txt" --allow-anything); ck "T6 未知参数 ⇒ rc=2" 2 "未知参数" "$r" "$SC/t6.txt"
r=$(run "$S" "$SC/ev/new" "$SC/w6" "$SC/t6b.txt" --keep --dry-run); ck "T7 --keep 是空操作且可与 --dry-run 同用" 0 "" "$r" "$SC/t6b.txt"

# T8 负控：摘掉过滤器 ⇒ 同一份档案应该拼成 31 轮并被拒（证明剔除真的在起作用，不是档案本来就干净）
cp -a "$S" "$SC/S_nofilter.sh"
python3 - "$SC/S_nofilter.sh" <<'PY'
import sys,re
p=sys.argv[1]; s=open(p,encoding='utf-8').read()
s2=s.replace('      zG*|*_probe1s) skipped="$skipped $tag"; continue ;;','      zNOTHINGMATCHTHIS) skipped="$skipped $tag"; continue ;;')
assert s2!=s, "负控没改动成功"
open(p,'w',encoding='utf-8').write(s2)
PY
r=$(run "$SC/S_nofilter.sh" "$SC/ev/new" "$SC/w7" "$SC/t8.txt" --dry-run)
ck "T8 负控：摘掉过滤器 ⇒ 位级轮 + 12 个探针全混进池 ⇒ 43 轮被自己的门按「超过期望」拒掉" 2 "超过期望 30" "$r" "$SC/t8.txt"

echo "自检 $pass/$((pass+fail)) 合预期（**合成档案自检，不是 GPU 实测**）"
[ "$fail" = 0 ] || exit 1
