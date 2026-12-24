#!/usr/bin/env bash
# selftest_c6k50cap_1224.sh —— c6k50cap_1224.sh 的**前置硬门**自检（**0 板窗，绝不碰 GPU**）。
# 只验一件事：归因门没放行时，这枚脚本必须**在抢板锁之前**拒绝起跑（exit 2），
# 而不是等拿到锁、烧掉半小时才发现"候选根本没资格上容量轮"（候选 4 那 4h 板时的教训）。
# 真机命令全用 PATH 上的假 nvidia-smi/假 sudo 顶掉 ⇒ 在构建机上跑也不会动到别人在用的卡。
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$HERE/c6k50cap_1224.sh
T=$(mktemp -d /tmp/c6cap_self.XXXXXX)
mkdir -p "$T/tools" "$T/runs31" "$T/bin" "$T/libs/C6onf13" "$T/libs/F13" "$T/cmcc"
for L in C6onf13 F13; do : > "$T/libs/$L/libcuphy.so"; : > "$T/libs/$L/libcuphy_ldpc.so"; done
: > "$T/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml"
printf '#!/bin/sh\necho 1980\n'            > "$T/bin/nvidia-smi"
printf '#!/bin/sh\nexit 0\n'               > "$T/bin/sudo"
chmod +x "$T/bin/nvidia-smi" "$T/bin/sudo"
export PATH="$T/bin:$PATH"
export AIRAN_ON_31="$T"
rc=0
run() { # run <期望rc> <说明> [env=值 …]
  local want=$1 desc=$2; shift 2
  local out got
  out=$(env "$@" MAXWAIT_H=0 STAGES=none bash "$SCRIPT" 2>&1); got=$?
  if [ "$got" = "$want" ]; then echo "  PASS [$desc] rc=$got"
  else echo "  FAIL [$desc] 期望 rc=$want 实得 rc=$got"; printf '%s\n' "$out" | sed 's/^/      /'; rc=1; fi
}

run 2 "没有归因门档案 ⇒ 不起"                          GATE=$T/runs31/ncu_dl_c6f13/GATE_VERDICT
printf 'rc=1 verdict=DEAD_不替换F1\n' > "$T/runs31/ncu_dl_c6f13_tmp"
mkdir -p "$T/runs31/ncu_dl_c6f13"; mv "$T/runs31/ncu_dl_c6f13_tmp" "$T/runs31/ncu_dl_c6f13/GATE_VERDICT"
run 2 "归因门 rc=1（判死）⇒ 不许烧 5 小时板时"           GATE=$T/runs31/ncu_dl_c6f13/GATE_VERDICT
printf 'rc=8 verdict=没料_重采\n' > "$T/runs31/ncu_dl_c6f13/GATE_VERDICT"
run 2 "归因门 rc=8（采空）⇒ 也不算放行"                 GATE=$T/runs31/ncu_dl_c6f13/GATE_VERDICT
printf 'verdict=忘了写 rc\n'      > "$T/runs31/ncu_dl_c6f13/GATE_VERDICT"
run 2 "归因门读不出 rc ⇒ 拒跑（宁可少跑不可跑错）"       GATE=$T/runs31/ncu_dl_c6f13/GATE_VERDICT
printf 'rc=0 verdict=PASS\n'      > "$T/runs31/ncu_dl_c6f13/GATE_VERDICT"
run 2 "门放行但缺 yaml ⇒ 仍不起（配置必须与归档六轮同一份）" \
    GATE=$T/runs31/ncu_dl_c6f13/GATE_VERDICT YAML=$T/cmcc/NOPE.yaml
mv "$T/libs/F13/libcuphy_ldpc.so" "$T/libs/F13/libcuphy_ldpc.so.off"
run 2 "门放行但缺基线臂 F13 ⇒ 不起"                     GATE=$T/runs31/ncu_dl_c6f13/GATE_VERDICT
mv "$T/libs/F13/libcuphy_ldpc.so.off" "$T/libs/F13/libcuphy_ldpc.so"
run 0 "四样齐（门 rc=0 + 两臂 + yaml）⇒ 通过前置检查"    GATE=$T/runs31/ncu_dl_c6f13/GATE_VERDICT
out=$(env AIRAN_ON_31=$T GATE=$T/runs31/ncu_dl_c6f13/GATE_VERDICT MAXWAIT_H=0 STAGES=g50 \
      bash "$SCRIPT" 2>&1); got=$?
[ "$got" = 3 ] && echo "  PASS [等不到空窗 ⇒ rc=3 不抢卡，也没跑任何一轮]" \
  || { echo "  FAIL [空窗超时期望 rc=3 实得 $got]"; printf '%s\n' "$out" | sed 's/^/      /'; rc=1; }
grep -q "已核" "$T/runs31/c6k50cap_1224.log" \
  && echo "  PASS [放行路径留了看板行] " || { echo "  FAIL [放行路径没留看板行]"; rc=1; }
rm -rf "$T"
[ "$rc" = 0 ] && echo "selftest_c6k50cap_1224：全部通过（0 板窗）" || echo "selftest_c6k50cap_1224：**有 FAIL**"
exit $rc
