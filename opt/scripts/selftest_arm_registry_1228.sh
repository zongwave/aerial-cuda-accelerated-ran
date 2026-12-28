#!/bin/bash
# `arm_registry_check_1228.sh` 的自检（**合成 git 仓自检，不是 GPU 实测，也不是"臂库真身对拍"**，12-28）
# 要覆盖的是三道格的判定本身：①血统 ②构建树继承 ③实档 md5，外加表坏/前置不满足必须 rc=2（不许悄悄放行）。
# 另附一条**旧写法负控**：证明"只念表不核 md5"的那种写法在同一枚实档不符的桩上确实会放行。
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
CHK=$HERE/arm_registry_check_1228.sh
CASES=(); PASS=0; FAIL=0
ok()  { CASES+=("OK    $1"); PASS=$((PASS+1)); }
bad() { CASES+=("FAIL  $1"); FAIL=$((FAIL+1)); }
want_not() { # want_not 期望rc 实际rc 用例名 输出 禁用关键词 ⇒ 输出里**不许**出现那个词
  if [ "$2" = "$1" ] && ! printf '%s' "$4" | grep -q -- "$5"; then
    ok "$3（rc=$2，且未出现禁用词）"
  else
    bad "$3（期望 rc=$1 且不含禁用词；实得 rc=$2$(printf '%s' "$4" | grep -q -- "$5" && echo '，但输出里出现了它' || echo '')）"
    printf '%s\n' "$4" | sed 's/^/        | /' | tail -3
  fi
}

want() { # want 期望rc 实际rc 用例名 输出 关键词
  if [ "$2" = "$1" ] && { [ -z "$5" ] || printf '%s' "$4" | grep -q -- "$5"; }; then
    ok "$3（rc=$2）"
  else
    bad "$3（期望 rc=$1，实得 rc=$2；关键词 '$5' $(printf '%s' "$4" | grep -q -- "$5" && echo 命中 || echo 未命中)）"
    printf '%s\n' "$4" | sed 's/^/        | /' | head -6
  fi
}

TD=$(mktemp -d); trap 'mv "$TD" "${TD}.used" 2>/dev/null || true' EXIT

# ---- 合成仓工装 ----
mkrepo() { # mkrepo dir ⇒ 在 dir 里造一个带 cuPHY/ 与 opt/scripts/ 的 git 仓，返回 tip 到 $TD 无关
  local d=$1
  mkdir -p "$d/cuPHY/src" "$d/opt/scripts" "$d/docs"
  git -C "$d" init -q . || return 1
  git -C "$d" config user.email t@t.invalid; git -C "$d" config user.name t
  echo "__global timeline__" > "$d/cuPHY/src/a.cu"
  echo "cfg" > "$d/opt/scripts/build_repro.sh"
  echo "doc" > "$d/docs/x.md"
  git -C "$d" add -A && git -C "$d" commit -qm base || return 1
}
mktab() { # mktab 文件 臂 分支 锚点 md5a md5b 目录 节
  printf 'arm\tbranch\tanchor\tmd5_cuphy\tmd5_ldpc\tboard_dir\tbuild_repro_ref\n' > "$1"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$5" "$6" "$7" "$8" >> "$1"
}

# T1 PATHS 清单与 repro_anchor_check_1225.sh 逐字相同（两支门不许对同一个 commit 给出不同结论）
p_new=$(python3 - "$CHK" <<'EOP'
import io,re,sys
t=io.open(sys.argv[1],encoding="utf-8").read()
m=re.search(r"PATHS=\(([^)]*)\)", t, re.S)
print(" ".join(m.group(1).split()) if m else "")
EOP
)
p_old=$(python3 - "$HERE/repro_anchor_check_1225.sh" <<'EOP'
import io,re,sys
t=io.open(sys.argv[1],encoding="utf-8").read()
m=re.search(r"PATHS=\(([^)]*)\)", t, re.S)
print(" ".join(m.group(1).split()) if m else "")
EOP
)
if [ -n "$p_new" ] && [ "$p_new" = "$p_old" ]; then ok "T1 影响产物的路径清单与 repro_anchor_check_1225.sh 逐字相同"; else bad "T1 两份 PATHS 清单不一致（新：${p_new:0:60}… 旧：${p_old:0:60}…）"; fi

# T2/T2b 真仓 + 在册表：rc 必须 0，且**审到的条数要和本机 clone 形状严格对齐**
# （12-28 CI run #32 实测红过一次：旧写法在这里钉死期望词"构建树自锚点无改动"，而 CI 那条
#   checkout 是浅克隆 + 只拉当前分支 ⇒ 臂支看不见 ⇒ 判定本身是对的（①②印"未审"、rc=0）却被判成红。
#   判据不能取决于读者怎么 clone。但也不能反过来松成"未审一律放过"——那等于把这道门拆了：
#   所以这里独立重算一遍"本机审得到几支"（branch 与 anchor 两个 commit 都取得出才算审得到），
#   再要求工装印出的"通"的条数**正好等于**它，一条都不许多标未审偷懒。）
TAB0=$REPO/opt/notes/arm_registry_1228.tsv
n_arms=0; n_aud=0
while IFS=$'\t' read -r arm branch anchor _r1 _r2 _r3 _r4; do
  case "${arm:-}" in ''|'#'*) continue ;; esac
  [ "$arm" = "arm" ] && continue
  n_arms=$((n_arms+1))
  tb=$(git -C "$REPO" rev-parse --verify -q "${branch}^{commit}")
  ta=$(git -C "$REPO" rev-parse --verify -q "${anchor}^{commit}")
  [ -n "$tb" ] && [ -n "$ta" ] && n_aud=$((n_aud+1))
done < "$TAB0"
o=$(bash "$CHK" 2>&1); r=$?
n_pass=$(printf '%s\n' "$o" | grep -c '①②血统/构建树 通')
n_unrev=$(printf '%s\n' "$o" | grep -c '①②血统/构建树 未审')
want 0 "$r" "T2 真仓在册表 ⇒ rc=0（本机审得到 ${n_aud}/${n_arms} 支）" "$o" ""
want 0 "$([ "$n_pass" = "$n_aud" ] && [ $((n_pass + n_unrev)) = "$n_arms" ] && echo 0 || echo 1)" \
  "T2b 审到的条数=本机可见条数（通=${n_pass} 未审=${n_unrev} 审得到=${n_aud} 在册=${n_arms}）" "$o" ""

# T3 臂名不存在 ⇒ rc=2
o=$(bash "$CHK" --arm NOPE_ARM 2>&1); want 2 "$?" "T3 臂名不存在要判前置不满足" "$o" "臂名不存在"

# T4 表缺文件 ⇒ rc=2
o=$(bash "$CHK" --table "$TD/nope.tsv" 2>&1); want 2 "$?" "T4 表缺文件要判前置不满足" "$o" "缺臂登记表"

# T5 --list 只念表不判定（同一张坏表也不该拖成 rc=2）
printf 'arm\tbranch\tanchor\tmd5_cuphy\tmd5_ldpc\tboard_dir\tbuild_repro_ref\n' > "$TD/bad.tsv"
printf 'X\tnope/branch\tdeadbeef\tzzzzzzzz\t00000000\tnope\t§0\n' >> "$TD/bad.tsv"
o=$(bash "$CHK" --table "$TD/bad.tsv" --list 2>&1); want 0 "$?" "T5 --list 不做判定" "$o" "在册臂：1 支"
o=$(bash "$CHK" --table "$TD/bad.tsv" 2>&1); want 2 "$?" "T5b 同一张坏表真判定时必须 rc=2" "$o" ""

# ---- 合成仓：血统与构建树继承 ----
R=$TD/repo1; mkrepo "$R"
ANCHOR=$(git -C "$R" rev-parse HEAD)
git -C "$R" checkout -qb arm/x
TAB=$TD/t_ok.tsv; mktab "$TAB" A arm/x "$ANCHOR" 11111111 22222222 libs_arm/A "§x"
o=$(bash "$CHK" --repo "$R" --table "$TAB" 2>&1); want 0 "$?" "T6 锚点==tip ⇒ 通" "$o" "构建树自锚点无改动"

# T7 锚点之后改了 kernel（构建树漂移）⇒ rc=1 且话术含"待重放"
echo "__more__" > "$R/cuPHY/src/b.cu"; git -C "$R" add -A; git -C "$R" commit -qm "kernel 改动"
o=$(bash "$CHK" --repo "$R" --table "$TAB" 2>&1); want 1 "$?" "T7 锚点后动过 cuPHY ⇒ 降级待重放" "$o" "待重放"

# T8 锚点之后只动文档 ⇒ 仍算通（继承成立）
git -C "$R" reset -q --hard "$ANCHOR"; echo "doc2" > "$R/docs/y.md"; git -C "$R" add -A; git -C "$R" commit -qm "只动 docs"
o=$(bash "$CHK" --repo "$R" --table "$TAB" 2>&1); want 0 "$?" "T8 只动非产物路径 ⇒ 继承成立" "$o" "无改动"

# T9 血统断裂（孤儿分支，锚点不是祖先）⇒ rc=1
git -C "$R" checkout -q --orphan orphanb
echo "orphan" > "$R/docs/z.md"; git -C "$R" add -A; git -C "$R" commit -qm orphan
TAB2=$TD/t_anc.tsv; mktab "$TAB2" A orphanb "$ANCHOR" 11111111 22222222 libs_arm/A "§x"
o=$(bash "$CHK" --repo "$R" --table "$TAB2" 2>&1); want 1 "$?" "T9 锚点不是分支祖先 ⇒ 血统断裂" "$o" "血统断裂"

# ---- 实档 md5 那一维 ----
git -C "$R" checkout -q arm/x
TAB3=$TD/t_md5.tsv
mkdir -p "$R/../ref/libs_arm/A"
printf 'REAL-A' > "$R/../ref/libs_arm/A/libcuphy.so"
printf 'REAL-B' > "$R/../ref/libs_arm/A/libcuphy_ldpc.so"
M1=$(md5sum "$R/../ref/libs_arm/A/libcuphy.so"      | cut -c1-8)
M2=$(md5sum "$R/../ref/libs_arm/A/libcuphy_ldpc.so" | cut -c1-8)
mktab "$TAB3" A arm/x "$ANCHOR" "$M1" "$M2" libs_arm/A "§x"
o=$(bash "$CHK" --repo "$R" --table "$TAB3" --ref-root "$R/../ref" 2>&1); want 0 "$?" "T10 实档 md5 相符 ⇒ 通并写清真身" "$o" "实档相符"

mktab "$TAB3" A arm/x "$ANCHOR" 89e1ff7c 7206838a libs_arm/A "§x"
o=$(bash "$CHK" --repo "$R" --table "$TAB3" --ref-root "$R/../ref" 2>&1); want 1 "$?" "T11 实档 md5 与表不符 ⇒ 拦" "$o" "实档与表不符"

# T12 旧写法负控（对应 12-28 复核意见抓到的那一类"取第一条"的洞）：
#     同一臂两行且 md5 互异时，"取第一条"的老逻辑会拿第一条与实档比 ⇒ 相符 ⇒ 静默放行，第二条互异被吞掉。
TABD=$TD/t_dupmd5.tsv
printf 'arm\tbranch\tanchor\tmd5_cuphy\tmd5_ldpc\tboard_dir\tbuild_repro_ref\n' > "$TABD"
printf 'A\tarm/x\t%s\t%s\t%s\tlibs_arm/A\t§x\n' "$ANCHOR" "$M1" "$M2" >> "$TABD"
printf 'A\tarm/x\t%s\t89e1ff7c\t7206838a\tlibs_arm/A\t§x\n' "$ANCHOR"        >> "$TABD"
old_m=$(awk -F'\t' '$1=="A"{print $4; exit}' "$TABD")
real_m=$(md5sum "$R/../ref/libs_arm/A/libcuphy.so" | cut -c1-8)
if [ "$old_m" = "$real_m" ]; then
  ok "T12 负控成立：旧写法取第一条 ⇒ 与实档相符 ⇒ 放行（第二行互异被静默吞掉）"
else
  bad "T12 负控桩失效：旧写法这次没放行"
fi
o=$(bash "$CHK" --repo "$R" --table "$TABD" --ref-root "$R/../ref" 2>&1)
want 2 "$?" "T12b 同一枚桩新工装判表坏（不许二选一）" "$o" "臂名重复"

# T13 给了 --ref-root 但那两枚 .so 不在 ⇒ 那一维只能标未审，不算过也不算败
o=$(bash "$CHK" --repo "$R" --table "$TAB" --ref-root "$TD/empty_ref" 2>&1)
want 0 "$?" "T13 缺实档目录 ⇒ 那一维未审" "$o" "未审"

# T14 md5 前缀不像话 ⇒ rc=2
mktab "$TD/t_hex.tsv" A arm/x "$ANCHOR" zz111111 22222222 libs_arm/A "§x"
o=$(bash "$CHK" --repo "$R" --table "$TD/t_hex.tsv" 2>&1); want 2 "$?" "T14 md5 前缀写成非十六进制 ⇒ 表坏" "$o" "不像话"

# T15 臂名重复 ⇒ rc=2
mktab "$TD/t_dup.tsv" A arm/x "$ANCHOR" 11111111 22222222 libs_arm/A "§x"
printf 'A\tarm/x\t%s\t11111111\t22222222\tlibs_arm/A\t§x\n' "$ANCHOR" >> "$TD/t_dup.tsv"
o=$(bash "$CHK" --repo "$R" --table "$TD/t_dup.tsv" 2>&1); want 2 "$?" "T15 同一臂两行 ⇒ 表坏" "$o" "臂名重复"

# T16 列数不足 ⇒ rc=2
printf 'arm\tbranch\tanchor\tmd5_cuphy\tmd5_ldpc\tboard_dir\tbuild_repro_ref\n' > "$TD/t_short.tsv"
printf 'A\tarm/x\t%s\t11111111\n' "$ANCHOR" >> "$TD/t_short.tsv"
o=$(bash "$CHK" --repo "$R" --table "$TD/t_short.tsv" 2>&1); want 2 "$?" "T16 表行列数不足 ⇒ 表坏" "$o" "列数不足"

# T17 分支解析不出来 ⇒ rc=2
mktab "$TD/t_nobr.tsv" A nope/branch "$ANCHOR" 11111111 22222222 libs_arm/A "§x"
o=$(bash "$CHK" --repo "$R" --table "$TD/t_nobr.tsv" 2>&1); want 2 "$?" "T17 分支既不在本地也不在清单 ⇒ 前置不满足" "$o" "既不在本地也不在"

# T18 锚点解析不出来 ⇒ rc=2
mktab "$TD/t_noanc.tsv" A arm/x 000000000000000000000000000000000000dead 11111111 22222222 libs_arm/A "§x"
o=$(bash "$CHK" --repo "$R" --table "$TD/t_noanc.tsv" 2>&1); want 2 "$?" "T18 完整历史仓里锚点是假 SHA ⇒ 硬失败（不许降级成未审）" "$o" "锚点解析不出来"
# T18b 同一枚桩放进**浅克隆形状** ⇒ 那一维降级为未审（这正是 CI 的 checkout 形状，不能判红）
touch "$R/.git/shallow"
o=$(bash "$CHK" --repo "$R" --table "$TD/t_noanc.tsv" 2>&1); want 0 "$?" "T18b 浅克隆里锚点取不出 ⇒ 未审而不是判红" "$o" "未审"
mv "$R/.git/shallow" "$TD/shallow.used" 

# T20/T21 「这个 clone 看不见这支分支」与「这支分支从没 push 过」必须给出不同结论
#      （CI 那条 checkout 只拉当前分支 ⇒ 前者是常态；把它当硬失败 = 假阳性 = 从此没人听这道门）
git -C "$R" checkout -q arm/x
printf 'arm\tbranch\tanchor\tmd5_cuphy\tmd5_ldpc\tboard_dir\tbuild_repro_ref\n' > "$TD/t_ghost.tsv"
printf 'A\tarm/ghost\t%s\t%s\t%s\tlibs_arm/A\t§x\n' "$ANCHOR" "$M1" "$M2" >> "$TD/t_ghost.tsv"
printf '# 清单\narm/x\narm/ghost\n' > "$TD/branches_list.txt"
o=$(bash "$CHK" --repo "$R" --table "$TD/t_ghost.tsv" --ref-root "$R/../ref" --branches-file "$TD/branches_list.txt" 2>&1)
want 0 "$?" "T20 分支本地不可见但在清单里 ⇒ 那一维未审（不判红）" "$o" "未审"
printf '# 清单\narm/x\n' > "$TD/branches_nolist.txt"
o=$(bash "$CHK" --repo "$R" --table "$TD/t_ghost.tsv" --branches-file "$TD/branches_nolist.txt" 2>&1)
want 2 "$?" "T21 分支既不在本地也不在清单 ⇒ 表在撒谎" "$o" "既不在本地也不在"

# T22/T22b/T22c 末行那句『有未审』必须**由实际印出的字决定**（12-28 复核意见点的那处：
#      给了 --ref-root 且三件事全审到时，旧写法仍无条件喊『那一维本次没验』⇒ 读者以为这次什么都没验）
git -C "$R" checkout -q arm/x
mktab "$TAB3" A arm/x "$ANCHOR" "$M1" "$M2" libs_arm/A "§x"
o=$(bash "$CHK" --repo "$R" --table "$TAB3" --ref-root "$R/../ref" 2>&1)
want_not 0 "$?" "T22 三件事全审到 ⇒ 末行不许再喊本次没验" "$o" "本次没验"
if printf '%s' "$o" | grep -q '都真审到了'; then ok "T22b 全审到时改印逐条真审到"; else bad "T22b 全审到时缺那句印出的话"; fi
o=$(bash "$CHK" --repo "$R" --table "$TAB3" 2>&1)
want 0 "$?" "T22c 不给 --ref-root ⇒ 末行必须点名几条臂带着未审" "$o" "1 条臂至少有一维只印了"

# T19 表里的注释行不参与（缺省表有 5 行 # 注释，若被当数据行会当场 rc=2）
grep -c '^[[:space:]]*#' "$REPO/opt/notes/arm_registry_1228.tsv" | grep -qv '^0$' && ok "T19 缺省表带注释行且不被当数据行（T2 已证 rc=0）" || bad "T19 缺省表没有注释行 ⇒ 这一格没验到"

printf '%s\n' "${CASES[@]}"
echo "自检 $PASS/$((PASS+FAIL)) 合预期$([ $FAIL -gt 0 ] && echo '（有失败）' || echo '（**合成 git 仓自检，不是 GPU 实测**）')"
[ $FAIL -eq 0 ]
