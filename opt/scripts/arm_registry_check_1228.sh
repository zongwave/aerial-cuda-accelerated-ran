#!/bin/bash
# arm_registry_check_1228.sh —— 每一支"还在用"的臂，它的库能不能从这个仓库的某一支分支**编译出来**（离线门，0 板窗）
#
# 为什么要有它（12-28）：`repro_anchor_check_1225.sh` 只回答**交付支**那一支（缺省锚点 F13merge=4333d24，
# 比的是当前 HEAD）。而 K=50 的候选臂 C69 活在**另一支分支**上 ⇒ 那支既没有锚点、也没有任何门在守：
# 有人往臂支上追加一个 commit 改了 kernel，或者表里的 md5 与板上实际在跑分的那枚对不上，
# **今天没有任何一条命令会响**。这道门补的就是这一格。
#
# 三件事分开判（谁也不许替谁作证）：
#   ①血统：anchor 是那支分支 tip 的祖先（不是 ⇒ 表在撒谎或分支被重写过）
#   ②构建树继承：自 anchor 起，影响产物的路径一个字没动（动了 ⇒ "clone 这支 = 板上那枚"降级为**待重放**）
#   ③实档：给了 --ref-root 就把板上/本地臂目录里两枚 .so 的 md5 前 8 位与表比（不符 ⇒ 判不过）
# **读不出来的维度只标"未审"，不算通过也不算失败**（例：CI 上没有那块盘 ⇒ ③未审）。
#
# 用法: bash opt/scripts/arm_registry_check_1228.sh [--arm 名] [--repo DIR] [--table FILE] [--ref-root DIR] [--list]
# 退出码: 0 = 在册各臂①②（以及给了 --ref-root 时的③）全过 /
#        1 = 任一臂血统断裂、构建树漂移、或实档 md5 不符 /
#        2 = 用法或前置不满足（表缺、表坏、分支或锚点解析不出、臂名不存在）
set -uo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
TABLE=""
ONLY=""
REFROOT=""
BRANCHES=""
LIST=0
while [ $# -gt 0 ]; do
  case "$1" in
    --repo)     REPO=$2; shift 2 ;;
    --table)    TABLE=$2; shift 2 ;;
    --arm)      ONLY=$2; shift 2 ;;
    --ref-root)     REFROOT=$2; shift 2 ;;
    --branches-file) BRANCHES=$2; shift 2 ;;
    --list)     LIST=1; shift ;;
    *) echo "未知参数：$1（可用 --arm/--repo/--table/--ref-root/--branches-file/--list）"; exit 2 ;;
  esac
done
[ -z "$TABLE" ]    && TABLE=$REPO/opt/notes/arm_registry_1228.tsv
[ -z "$BRANCHES" ] && BRANCHES=$REPO/opt/BRANCHES.txt
[ -f "$TABLE" ] || { echo "缺臂登记表：$TABLE"; exit 2; }
git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 || { echo "不是 git 工作树：$REPO"; exit 2; }

# 影响产物的路径清单 —— 必须与 repro_anchor_check_1225.sh 里的 PATHS **逐字相同**，
# 否则两支门会对同一个 commit 给出不同结论（这条由 selftest_arm_registry_1228.sh 的比对格守）。
PATHS=(cuPHY cuPHY-CP testBenches aerial_common cmake opt/cmake
       opt/scripts/build_repro.sh opt/scripts/configure_repro.sh opt/scripts/mk_allreg126.sh)

# --list 只念表，不做任何判定（免得"看一眼名单"被一次不相干的坏行拖成 rc=2）
if [ $LIST -eq 1 ]; then
  echo "臂登记表：$TABLE"
  grep -v '^[[:space:]]*#' "$TABLE" | sed 's/^/   /'
  n=$(grep -v '^[[:space:]]*#' "$TABLE" | tail -n +2 | grep -c .)
  echo "在册臂：${n} 支"
  exit 0
fi

NFIELDS=7
bad=0; prereq=0; rows=0; seen_any=0
unaudited=0   # 本次有几条臂至少有一维只印了『未审』⇒ 末行的措辞由它决定，不许无条件喊
declare -A seen_arm=()

while IFS=$'\t' read -r arm branch anchor m1 m2 boarddir ref sec_rest || [ -n "${arm:-}" ]; do
  # 注释行与表头不参与；列数不对直接判表坏
  case "${arm:-}" in ''|'#'*) continue ;; esac
  [ "$arm" = "arm" ] && continue
  n=$(printf '%s\n' "$arm" "$branch" "$anchor" "$m1" "$m2" "$boarddir" "$ref" | grep -c .)
  if [ "$n" -lt "$NFIELDS" ]; then
    echo "BAD 表里有一行列数不足 $NFIELDS：$arm | $branch | $anchor | $m1 | $m2 | $boarddir | $ref"; prereq=1; continue
  fi
  if [ -n "${seen_arm[$arm]:-}" ]; then
    echo "BAD 臂名重复：$arm（同一臂两行会让人各取一行）"; prereq=1; continue
  fi
  seen_arm[$arm]=1
  rows=$((rows+1))
  [ -n "$ONLY" ] && [ "$ONLY" != "$arm" ] && continue
  seen_any=1

  say_bad() { printf 'BAD   arm=%-6s %s\n' "$arm" "$1"; bad=1; }
  say_ok()  { printf 'OK    arm=%-6s %s\n' "$arm" "$1"; }

  # 表本身的形状：md5 前缀必须是 8 位小写十六进制（拼错一位就等于这道门永远不响）
  for pair in "libcuphy.so=$m1" "libcuphy_ldpc.so=$m2"; do
    v=${pair#*=}
    printf '%s' "$v" | grep -Eq '^[0-9a-f]{8}$' \
      || { echo "BAD 表里 ${pair%%=*} 的 md5 前缀不像话（要 8 位小写十六进制）：'$v' ⇒ 表坏"; prereq=1; }
  done
  [ $prereq -eq 1 ] && continue

  # **为什么这里要分"看不见"和"不存在"**（12-28，与 check_doc_refs 同一课）：
  # CI 那条 checkout 只拉当前分支（实测远端跟踪 ref 只有 1 条），pristine `--depth 1 -b` 也一样 ⇒
  # 臂支在这两种形状下都解析不出来。若把它当成硬失败，这道门会因为**读者怎么 clone**而变红（假阳性），
  # 而假阳性的下场是被人加豁免、从此谁都不听它。规则与 opt/BRANCHES.txt 那条一致：
  #   分支在 BRANCHES.txt 里（仓库内容，任何 clone 都看得见）但本地解析不出 ⇒ **①②未审**（大声标，不算过也不算败）；
  #   既不在本地也不在清单里 ⇒ 那就是"从没 push 过"⇒ 表在撒谎 ⇒ rc=2。
  in_list=0
  [ -f "$BRANCHES" ] && grep -qxF "$branch" "$BRANCHES" && in_list=1
  tip=$(git -C "$REPO" rev-parse --verify -q "${branch}^{commit}")
  if [ -z "$tip" ]; then
    if [ $in_list -eq 1 ]; then lineage="未审（这个 clone 看不见 ${branch}；清单里有 ⇒ 只缺 ref，不是撒谎）"
    else echo "BAD 分支既不在本地也不在 $BRANCHES：$branch（臂 $arm）⇒ 表在撒谎或这支从没 push 过"; prereq=1; continue; fi
  fi
  anc=""
  [ -n "$tip" ] && anc=$(git -C "$REPO" rev-parse --verify -q "${anchor}^{commit}")
  if [ -n "$tip" ] && [ -z "$anc" ]; then
    # 浅克隆里"锚点取不出"是**正常形状**（CI 的 checkout 就是 fetch-depth 1）⇒ 那一维只能未审；
    # 但在**完整历史**的仓里取不出 = 表里的锚点是拼错的或被人 gc 掉的假 SHA ⇒ 必须硬失败，
    # 否则"随便写一个锚点"就等于把这道门拆了（这是未审语义唯一容易被钻的地方，所以钉死在这里）。
    if [ "$(git -C "$REPO" rev-parse --is-shallow-repository)" = "true" ]; then
      lineage="未审（浅克隆 ⇒ 锚点 ${anchor} 取不出，这一维本次没法判）"
    else
      echo "BAD 锚点解析不出来：$anchor（臂 $arm，且这不是浅克隆）⇒ 表里的锚点是假 SHA"; prereq=1; continue
    fi
  fi
  if [ -n "$tip" ] && [ -n "$anc" ]; then
    # ①血统
    if ! git -C "$REPO" merge-base --is-ancestor "$anc" "$tip" 2>/dev/null; then
      say_bad "血统断裂：锚点 ${anchor:0:7} 不是 ${branch}（${tip:0:7}）的祖先 ⇒ 表在撒谎或分支被重写过"
      continue
    fi
    # ②构建树继承
    drift=$(git -C "$REPO" diff --stat "$anc" "$tip" -- "${PATHS[@]}" | tail -1)
    if [ -n "$drift" ]; then
      say_bad "构建树自锚点起有改动（${drift}）⇒ 「clone ${branch} = 板上那枚」**降级为待重放**：重跑 repro_build_sass_1225.sh --branch ${branch} 再把新锚点写回表"
      continue
    fi
    lineage="通（锚点 ${anchor:0:7} 是 ${tip:0:7} 的祖先）· 构建树自锚点无改动"
  fi
  # ③实档（可选维度）
  idt="实档未审（没给 --ref-root）"
  if [ -n "$REFROOT" ]; then
    d="$REFROOT/$boarddir"
    if [ -f "$d/libcuphy.so" ] && [ -f "$d/libcuphy_ldpc.so" ]; then
      a1=$(md5sum "$d/libcuphy.so"      | cut -c1-8)
      a2=$(md5sum "$d/libcuphy_ldpc.so" | cut -c1-8)
      if [ "$a1" != "$m1" ] || [ "$a2" != "$m2" ]; then
        say_bad "实档与表不符：$d 实为 $a1+$a2，表里写 $m1+$m2 ⇒ 板上在跑分的那枚不是这支分支编出来的（或表过时）"
        continue
      fi
      idt="实档相符（$a1+$a2）"
    else
      idt="实档未审（$d 里没有那两枚 .so）"
    fi
  fi
  out="①②血统/构建树 $lineage · ③$idt · 逐指令核过：$ref"
  # 末行的措辞必须由**实际印出的字**决定，不能无条件喊『有未审』：
  # 给了 --ref-root 且三件事都真审到时，那句提醒会让读者以为本次什么都没验（12-28 复核意见点过的小瑕疵）。
  case "$out" in *未审*) unaudited=$((unaudited+1)) ;; esac
  say_ok "$out"
done < "$TABLE"

if [ -n "$ONLY" ] && [ $seen_any -eq 0 ]; then
  echo "臂名不存在：$ONLY"; exit 2
fi
[ $prereq -eq 1 ] && { echo "⇒ 表或前置不满足，这次判定不成立"; exit 2; }
if [ $bad -eq 1 ]; then
  echo "⇒ 有臂的「clone 即复现」不成立或待重放 ⇒ 别引用它说交付库能从仓库编出来"
  exit 1
fi
if [ $unaudited -gt 0 ]; then
  echo "⇒ 在册 $rows 臂：没有一条血统/实档判据被打破。但**本次有 ${unaudited} 条臂至少有一维只印了'未审'，那一维本次没验**（常见原因：这个 clone 看不见臂支、浅克隆取不出锚点、没给 --ref-root）⇒ 别读成已验。"
else
  echo "⇒ 在册 $rows 臂：没有一条血统/实档判据被打破，且**三件事（①血统 ②构建树继承 ③实档 md5）逐条都真审到了**（没有一维印'未审'）。仍不等于位级或性能通过——那不在本题口径内（位级判据见 BUILD_REPRO 与板上 [ref_check 50 cells]）。"
fi
exit 0
