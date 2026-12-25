#!/bin/bash
# selftest_ncu_perm_route_1224.sh —— 权限路由判据的真值表 + 接驳静态检查（**0 板窗**，不碰 GPU）
# 用法：bash opt/scripts/selftest_ncu_perm_route_1224.sh
set -uo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$D/ncu_perm_route_1224.sh" || { echo "缺 ncu_perm_route_1224.sh"; exit 1; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
P=0; T=0
chk() { T=$((T+1)); if [ "$1" = "$2" ]; then P=$((P+1)); echo "  PASS $3（=$1）"; else echo "  FAIL $3：期望 $2 实得 $1"; fi; }
params() { printf '%s\n' "$1" > "$W/params"; echo "$W/params"; }

echo "真值表（route = ncu 该走哪条路）"
F=$(params "RmProfilingAdminOnly: 1")
R=$(NVIDIA_PARAMS=$F UID_OVERRIDE=1000 ncu_perm_route); chk "$R" sudo "AdminOnly=1 + 非 root ⇒ 直接 sudo（不再陪跑 40 分钟）"
R=$(NVIDIA_PARAMS=$F UID_OVERRIDE=0    ncu_perm_route); chk "$R" nosu "AdminOnly=1 + 已是 root ⇒ 不需要 sudo -S"
F=$(params "RmProfilingAdminOnly: 0")
R=$(NVIDIA_PARAMS=$F UID_OVERRIDE=1000 ncu_perm_route); chk "$R" nosu "AdminOnly=0 ⇒ 保留免 sudo 这条路（换机器不残废）"
F=$(params "somethingElse: 7")
R=$(NVIDIA_PARAMS=$F UID_OVERRIDE=1000 ncu_perm_route); chk "$R" nosu "params 里没这一行 ⇒ 保守回退到先试免 sudo"
R=$(NVIDIA_PARAMS=$W/does_not_exist UID_OVERRIDE=1000 ncu_perm_route); chk "$R" nosu "params 文件读不到 ⇒ 保守回退（不瞎猜）"
R=$(NVIDIA_PARAMS=$W/does_not_exist UID_OVERRIDE=1000 ADMIN_ONLY_OVERRIDE=1 ncu_perm_route); chk "$R" sudo "ADMIN_ONLY_OVERRIDE 逃生口生效（沙盒/特殊环境）"

echo "接驳静态检查（防止改了判据忘了接脚本）"
S=$D/ncu_ul_1223.sh; BAD=""
grep -q 'source "$NCU_ROUTE_SRC"' "$S"            || BAD="$BAD 没source"
grep -q 'ncu_perm_route)" = sudo' "$S"            || BAD="$BAD 没用判据分流"
grep -q 'exit 8' "$S"                             || BAD="$BAD sudo不可用时没早退"
# "先试免 sudo" 只允许出现在 else 分支里：它在文件里必须**晚于**分流那行
L_ROUTE=$(grep -n 'ncu_perm_route)" = sudo' "$S" | head -1 | cut -d: -f1)
# 只看**运行时的 echo**，不看注释里的提及（注释里提"先试免 sudo"是解释历史，合法的）
L_NOSU=$(grep -n 'echo "== 先试免 sudo' "$S" | head -1 | cut -d: -f1)
[ -n "$L_ROUTE" ] && [ -n "$L_NOSU" ] && [ "$L_NOSU" -gt "$L_ROUTE" ] || BAD="$BAD 免sudo不在else分支"
# 陪跑真凶：不许再出现"无条件先跑一整臂再 grep 权限"的老写法
grep -q 'run_ncu_nosu > "$OUT/ncu_run.log"' "$S" || BAD="$BAD 免sudo没走函数"
chk "$([ -z "$BAD" ] && echo ok || echo bad)" ok "ncu_ul_1223.sh 接驳正确${BAD:+（$BAD）}"

echo "== $P/$T =="
[ "$P" = "$T" ] || exit 1
