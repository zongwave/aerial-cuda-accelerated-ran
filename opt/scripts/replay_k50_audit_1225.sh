#!/bin/bash
# replay_k50_audit_1225.sh —— 把"K=50 交付证据再过一遍四道硬门"这条复算收成一条命令（0 板窗，只读）。
#
# 为什么要脚本化（12-25）：BUILD_REPRO.md 里那段复算命令是给人照着敲的，敲错一步不会报错、只会**静默降强度**。
# 最阴的一步就是 scp 不带 -p：老档案的时钟窗口兜底靠 mtime（目录最旧 ≈ 开跑、summary.txt ≈ 收摊），
# 不带 -p ⇒ 全部 mtime 变成拷贝时刻 ⇒ 窗口取不到 ⇒ 硬门 D 退化成 NOCOVER，而 NOCOVER **只是 NOTE 不判 FAIL**
# ⇒ 屏幕上照样是"PASS 6/6"，只有逐行读才看得出时钟那一维根本没审。本脚本把 -p 写死，并把 D 的启用状态
# 单独摘出来报一遍，让"审没审时钟"这件事必须出现在输出里。
#
# 判据一条都不在这里复制：全部转调仓内 score_run.py / check_golden_run.py / cross_shell_check.py。
#
# 用法：
#   bash opt/scripts/replay_k50_audit_1225.sh                 # 从 .31 取档案（scp -p）再判
#   bash opt/scripts/replay_k50_audit_1225.sh --local DIR     # 档案已在本地（DIR 下有 zE50f13_b* 与 gpu4.csv）
# 退出码：0 = 四步全过；非 0 = 任一步没过（含"时钟没审到"——本脚本按交付口径把 D 的 NOCOVER 当失败）
set -uo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
S=$REPO/opt/scripts
BOARD=${BOARD:-ft@10.9.11.31}
RUNS31=${RUNS31:-~/wzong/workspace/airan/runs31}
LOCAL=""
[ "${1:-}" = "--local" ] && { LOCAL=${2:-}; shift 2; }

ROUNDS=(zE50f13_b1 zE50f13_b2 zE50f13_b3 zE50f13_b4 zE50f13_b5 zE50f13_b6)
GOLDEN=zG50f13_g1
XSHELL=cloneRepo_f13_k50_r1
fail=0
say() { printf '%s\n' "$*"; }
step() { say ""; say "======== $* ========"; }

if [ -n "$LOCAL" ]; then
  D=$LOCAL
  [ -d "$D" ] || { say "本地目录不存在：$D"; exit 2; }
  CSV=${CSV:-$D/gpu4.csv}
else
  D=$REPO/optwork/audit_$(date -u +%m%d_%H%M)
  mkdir -p "$D" || exit 2
  step "取档案（**必须 -p**，理由见脚本头）"
  # shellcheck disable=SC2029
  for t in "${ROUNDS[@]}" "$GOLDEN" "$XSHELL"; do
    scp -p -q -r "$BOARD:$RUNS31/$t" "$D/" || { say "取不到 $t"; exit 2; }
  done
  CSV=$D/gpu4.csv
  scp -p -q "$BOARD:$RUNS31/clocks/gpu4.csv" "$CSV" || { say "取不到时钟流水 ⇒ 硬门 D 无从谈起"; exit 2; }
fi
cd "$D" || exit 2
say "档案目录 $D    时钟流水 $CSV（$(($(wc -l < "$CSV") - 1)) 行采样）"

step "① 容量六轮（硬门 A 样本数 / B 守卫自证 / C 指纹 / D 时钟实测，--need 6）"
python3 "$S/score_run.py" --need 6 --clocks-csv "$CSV" "${ROUNDS[@]}" | tail -4
[ ${PIPESTATUS[0]} -eq 0 ] || { say "① 没过"; fail=1; }

step "② D 到底审没审（NOCOVER 只 NOTE，所以必须单独摘一遍）"
python3 "$S/score_run.py" --need 6 --clocks-csv "$CSV" --require-clock-audit "${ROUNDS[@]}" >D_full.txt 2>&1
RC_D=$?
grep -oE "时钟实测对得上自述（[^）]*）" D_full.txt | sed 's/^/   /'
N_AUDIT=$(grep -c "时钟实测对得上自述" D_full.txt)
if [ $RC_D -ne 0 ] || [ "$N_AUDIT" -lt ${#ROUNDS[@]} ]; then
  say "   ⇒ 只有 $N_AUDIT/${#ROUNDS[@]} 轮的时钟被实测审到（--require-clock-audit rc=$RC_D）"
  say "   ⇒ 多半是取档案时没带 -p，或采样流水没覆盖那段时间：此时**不许**引用'时钟口径已审'"
  fail=1
else
  say "   ⇒ ${#ROUNDS[@]}/${#ROUNDS[@]} 轮的 boost 口径都有独立采样背书"
fi

step "③ 位级 golden（G1~G5）"
python3 "$S/check_golden_run.py" --clocks-csv "$CSV" "$GOLDEN" | tail -3
[ ${PIPESTATUS[0]} -eq 0 ] || { say "③ 没过"; fail=1; }

step "④ 跨壳：仓库自带壳那一轮与六轮是否同一把尺（含留一法带）"
python3 "$S/cross_shell_check.py" --root . --target "$XSHELL" --strict-loo | tail -6
[ ${PIPESTATUS[0]} -eq 0 ] || { say "④ 没过"; fail=1; }

step "⑤ 构建侧继承：tip 编译 == 锚点上逐指令核过的那份交付库？"
bash "$S/repro_anchor_check_1225.sh" | tail -3
[ ${PIPESTATUS[0]} -eq 0 ] || { say "⑤ 等式已降级为待重放（构建树路径被动过）"; fail=1; }

say ""
[ $fail -eq 0 ] && say "总判：✓ 五步全过（四道硬门 + 时钟实审 + 跨壳留一法 + 构建继承）" \
                || say "总判：✗ 有步骤没过 —— 见上面带 ✗/没过 字样的那一步"
exit $fail
