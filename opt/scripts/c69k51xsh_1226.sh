#!/bin/bash
# c69k51xsh_1226.sh —— 起 **C69 @K=51 跨跑分壳三发**（仓库自带壳），判据见
#   opt/notes/c69_k51_xshell_prereg_1226.md（P1~P7 出数前落盘）。
# 为什么还要一支这么薄的脚本：`cap_repoN_1223.sh` 的 CONFIG 缺省是 `cmcc_tdd_k$K.yaml`，
#   而仓库里只有 k49/k50 两份 ⇒ 直接 `K=51` 会被"缺仓库配置"弹回来（12-26 06:35 实测）。
#   补一份 cmcc_tdd_k51.yaml = **动测试配置**，绝对不做 ⇒ 正确做法是显式指认既有那份冻结件，
#   K 由命令行给（cells 不在 yaml 里，见预登记 §1 的口径澄清）。
# 用法（.31，板窗空闲时）：
#   setsid nohup bash tools/c69k51xsh_1226.sh >>runs31/c69k51xsh_1226.log 2>&1 </dev/null &
# 演习（不起轮，只看门与臂自足性）：DRY=1 时自行 `--gate` 后退出。
set -uo pipefail
P=${P:-$HOME/wzong/workspace/airan}
export K=${K:-51}
export LIBDIR=${LIBDIR:-../libs_arm/C69onf13}          # libcuphy 89e1ff7c + libcuphy_ldpc 7206838a
export RUNS=${RUNS:-3}
export TAG=${TAG:-cloneRepo_c69d_k51}
export CONFIG=${CONFIG:-$P/E2/acar/opt/configs/cmcc_tdd_k50.yaml}   # 既有冻结件，一字未改
export QMAX=${QMAX:-26} GPU_ID=${GPU_ID:-4} NUMA_ID=${NUMA_ID:-4}
export NOTLATER=${NOTLATER:-$(date -d "+5 hours" +%s)}               # 过点宁可空手
[ -f "$CONFIG" ] || { echo "缺 $CONFIG ⇒ 不起" >&2; exit 2; }
cd "$P" || exit 2
if [ "${DRY:-0}" = 1 ]; then bash tools/cap_repoN_1223.sh --gate; exit $?; fi
echo "$(date -u '+%F %T') [LAUNCH] CONFIG=$CONFIG($(md5sum "$CONFIG" | cut -c1-8)) K=$K RUNS=$RUNS TAG=$TAG 死线=$(date -u -d @$NOTLATER '+%m-%d %H:%M') UTC"
exec bash tools/cap_repoN_1223.sh
