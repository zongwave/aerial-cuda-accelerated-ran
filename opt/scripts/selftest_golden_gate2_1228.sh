#!/bin/bash
# 「两条既有 golden 路径已换成机械判据」的静态 + 行为自检（12-28；**0 GPU / 0 板窗**）
# 为什么单开一门：`selftest_golden_verdict_repo_1228.sh` 只验**判据本身**；
#   判据写好了但**没被装上**、或者装上又被下一个人改回一句 grep —— 那一门一概看不见。
# 行为负控用 `HOME=<空目录>` 跑那两只壳：`P=$HOME/wzong/workspace/airan` ⇒ 工装必然缺失
#   ⇒ 必须**在碰 GPU 之前**就 exit 2（不是等到 bench 起不来才发现）。
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PASS=0; FAIL=0; CASES=()
ok()   { CASES+=("OK   $1"); PASS=$((PASS+1)); }
badc() { CASES+=("FAIL $1"); FAIL=$((FAIL+1)); }
CL=$HERE/clone_repro_golden.sh
CH=$HERE/chain_golden50_1223.sh
GV=$HERE/golden_verdict_repo_1228.sh
for f in "$CL" "$CH" "$GV"; do
  [ -f "$f" ] && ok "工装在仓：$(basename "$f")" || badc "缺 $f"
done
# ── 静态：装载点 + 旧弱判据必须已经不在
for f in "$CL" "$CH"; do
  grep -q 'tools/golden_verdict_repo_1228.sh' "$f" \
    && ok "$(basename "$f")：装载了机械判据" || badc "$(basename "$f")：没装载机械判据"
  grep -qE 'exit 2' "$f" \
    && ok "$(basename "$f")：缺工装直接 exit 2" || badc "$(basename "$f")：缺工装没有硬退"
done
# ⚠ 只查**非注释行**：这两处旧写法在注释里是有意留档的（写明「原来这里是什么、为什么换」），
#   整文件匹配会把注释里的引用当成"还留着"（第一版就被自己的注释绊了一次）。
code_only() { grep -vE '^[[:space:]]*#' "$1"; }
code_only "$CL" | grep -qF 'grep -q "ref_check $K cells] PASS"' \
  && badc "clone_repro_golden.sh：旧的前缀匹配还留在**代码**里（判定权没交出来）" \
  || ok "clone_repro_golden.sh：旧前缀匹配已从代码里摘除（注释里留档）"
code_only "$CH" | grep -qF 'has_pat "ref_check $K cells] PASS"' \
  && badc "chain_golden50_1223.sh：旧的 has_pat 还留在**代码**里" \
  || ok "chain_golden50_1223.sh：旧 has_pat 已从代码里摘除（注释里留档）"
grep -qF 'golden_verdict_repo "$OUT"' "$CL" \
  && ok "clone_repro_golden.sh：判定调用点在跑完 bench 之后" || badc "clone_repro_golden.sh：没有调用点"
grep -qF 'golden_verdict_repo "$D"' "$CH" \
  && ok "chain_golden50_1223.sh：判定调用点在" || badc "chain_golden50_1223.sh：没有调用点"
# ── 行为：工装缺失 ⇒ 两只壳必须在起跑前 exit 2（拿 HOME 换掉整棵树，0 副作用）
TD=$(mktemp -d); trap 'mv "$TD" "${TD}.used" 2>/dev/null || true' EXIT
mkdir -p "$TD/wzong/workspace/airan/tools"
for f in "$CL" "$CH"; do
  out=$(HOME="$TD" timeout 60 bash "$f" 49 2>&1); rc=$?
  if [ "$rc" = 2 ] && printf '%s' "$out" | grep -q '位级判据不能是通配'; then
    ok "$(basename "$f")：工装缺失 ⇒ rc=2 且话说明白了（没走到 bench）"
  else
    badc "$(basename "$f")：工装缺失时期望 rc=2 实得 rc=$rc"; printf '%s\n' "$out" | sed 's/^/       | /' | head -6
  fi
done
# ── 负控：这枚「空 HOME」桩在**旧版**上本来会怎么走？旧版没有工装门 ⇒ 它会往下走到裸源树检查
#   （本机没有 E2 worktree ⇒ rc=1）。这格是证明「rc=2 是新增的那道门给的，不是环境本身给的」。
sed '/golden_verdict_repo_1228.sh/,+2d' "$CL" > "$TD/no_gate_clone.sh"
out=$(HOME="$TD" timeout 60 bash "$TD/no_gate_clone.sh" 49 2>&1); rc=$?
[ "$rc" = 2 ] && badc "负控不成立：删掉工装门之后仍然 rc=2 ⇒ 这道门根本没起作用" \
  || ok "负控：把工装门删掉，同一枚桩不再 rc=2（实得 rc=$rc）⇒ rc=2 确实是这道门给的"
printf '%s\n' "${CASES[@]}"
echo "── selftest_golden_gate2_1228: PASS=$PASS FAIL=$FAIL ──"
[ "$FAIL" = 0 ] || exit 1
