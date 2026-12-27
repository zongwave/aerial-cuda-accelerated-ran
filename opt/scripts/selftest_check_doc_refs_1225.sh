#!/usr/bin/env bash
# selftest_check_doc_refs_1225.sh —— check_doc_refs.py 的沙盒自检（0 板窗，临时 git 仓库）
# 验五件事（重点是**别把豁免修成万能钥匙**：豁免一旦无牙，这门就永远是绿的，比没有更糟）：
#   a 引用的文件真存在            ⇒ rc=0
#   b 引用的文件不存在            ⇒ rc=1 且打印 MISS（门必须咬人）
#   c 引用一枚**只存在于远端跟踪分支**的臂支名 ⇒ rc=0（12-25 从全新 clone 跑门时抓到的假阳性）
#   d 借"分支名豁免"写一个既不是文件也不是 ref 的名字 ⇒ **仍须 rc=1**（豁免不等于免检）
#   e GEN/占位符（运行期产物）    ⇒ rc=0
#   f **清单里有、本地没有 ref**（模拟 `git clone --depth 1 -b`：仓库里 opt/BRANCHES.txt 记着这枚臂支）
#     ⇒ rc=0（12-27 用 pristine clone 复现过：只有本地 ref 这一把豁免时，复现配方第一步就撞红门）
#   g/h 清单存在时**仍然咬人**：清单外又不存在的路径 ⇒ 仍 rc=1（清单不是万能钥匙）
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CHECK="$SRC/check_doc_refs.py"
[ -f "$CHECK" ] || { echo "缺 check_doc_refs.py"; exit 1; }
BASE_TMP=${SELFTEST_ROOT:-$HOME/wzong/workspace/airan/optwork}
mkdir -p "$BASE_TMP"
T=$(mktemp -d "$BASE_TMP/selftest_docrefs.XXXXXX")
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { echo "  ✓ $1"; PASS=$((PASS+1)); }
bad() { echo "  ✗ $1"; FAIL=$((FAIL+1)); }

R=$T/repo
mkdir -p "$R/opt/scripts" "$R/opt/tools"
cp "$CHECK" "$R/opt/scripts/check_doc_refs.py"
: > "$R/opt/tools/real.py"
cd "$R" || exit 1
git init -q . && git config user.email t@example.invalid && git config user.name t
git add -A >/dev/null && git commit -qm init
git update-ref refs/remotes/origin/opt/cmcc-l20-armx HEAD     # **只有**远端跟踪分支，没有本地分支

run_case() {   # run_case <名字> <文档正文> <期望 rc> <附加期望 grep（可空）>
  local n=$1 body=$2 want=$3 grepfor=${4:-}
  printf '%s\n' "$body" > "$R/opt/DOC.md"
  local out rc
  out=$(python3 opt/scripts/check_doc_refs.py 2>&1); rc=$?
  if [ "$rc" = "$want" ]; then ok "$n ⇒ rc=$rc"
  else bad "$n ⇒ rc=$rc（应为 $want）：$(printf '%s' "$out" | head -2 | tr '\n' ' ')"; fi
  if [ -n "$grepfor" ]; then
    printf '%s\n' "$out" | grep -q -- "$grepfor" && ok "$n：输出含 '$grepfor'" \
      || bad "$n：输出里没有 '$grepfor'"
  fi
}

run_case "a 文件存在"      '引用 `opt/tools/real.py` 应当命中' 0
run_case "b 文件不存在"    '引用 `opt/tools/__bogus_missing__.py`' 1 "MISS"
run_case "c 仅远端跟踪分支" '臂支 `opt/cmcc-l20-armx` 不在本地也要放过' 0
run_case "d 假分支名"      '分支 `opt/cmcc-l20-not-a-ref` 不许当豁免' 1 "MISS"
run_case "e 运行期产物"    '跑分产物 `testBenches/perf/vectors-50.yaml` 走 GEN 豁免' 0

# —— 以下三例专门测 opt/BRANCHES.txt 这把新豁免：先造清单，再**删掉本地/远端 ref**，
#    模拟第三方按复现配方做的 `git clone --depth 1 -b opt/cmcc-l20`（别的分支不在本地）。
printf '%s\n' '# 沙盒清单' 'opt/cmcc-l20-army' > "$R/opt/BRANCHES.txt"
git add -A >/dev/null && git commit -qm branches >/dev/null
git update-ref -d refs/remotes/origin/opt/cmcc-l20-armx      # 清掉唯一的远端 ref ⇒ ref 这把豁免失效
[ -z "$(git for-each-ref 'refs/remotes/*')" ] || echo "  （注意：沙盒里仍有远端 ref，f 例的模拟不纯）"
run_case "f 清单里的臂支(无 ref)" '叠臂 `opt/cmcc-l20-army` 在浅克隆里也要放过' 0
run_case "g 清单外又不存在"      '分支 `opt/cmcc-l20-not-listed` 不许当豁免' 1 "MISS"
run_case "h 清单在也咬假文件"    '引用 `opt/tools/__bogus_missing__.py`' 1 "MISS"

echo
echo "selftest_check_doc_refs_1225: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = 0 ] || exit 1
