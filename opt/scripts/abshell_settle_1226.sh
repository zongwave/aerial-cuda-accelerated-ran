#!/bin/bash
# abshell_settle_1226.sh —— 同窗 A/B 四发的**收账**（0 板窗，只在 .30 跑）
#
# 前置：板端 runs31/ab_shell_1226.log 末行已出现 AB_SHELL_DONE（四发跑完），否则本脚本直接 exit 3。
# 步骤 = 预登记 §3 的固定动作，一步不少：
#   ① scp -prp 取四发 + 批日志 + 那条 15s 流水（流水放 <root>/clocks/gpu4.csv）；
#   ② 逐发 score_run.py --need 1（D1；两枚壳**分开凑组**）+ 每枚壳再 --need 2 看分组是否自洽；
#   ③ cross_shell_check.py 逐发（缺省 + --strict-loo）**只作参考** —— 本棒主判据是 D2 配对差，不是那条带；
#   ④ ab_shell_dtable_1226.py 出 D1~D5 判决表（判据抄件与预登记不一致时以预登记为准）。
# 全文进 <root>/full_check.txt；末行 AB_SETTLE_RC=（只有 0 才可引用判决表）。
set -uo pipefail
B=${B:-ft@10.9.11.31}
BP=${BP:-/home/ft/wzong/workspace/airan}
REPO=${REPO:-$HOME/wzong/workspace/upstream/aerial-cuda-accelerated-ran}
ROOT=${ROOT:-$HOME/wzong/workspace/airan/RUN_ARCHIVE/abshell_1226}
TAGS=${TAGS:-"zK50f13s_ab1 cloneRepo_abB1_r1 zK50f13s_ab2 cloneRepo_abB2_r1"}
OUT=${OUT:-$ROOT/full_check.txt}
[ "${FORCE:-0}" = 1 ] || {
  ssh -o BatchMode=yes "$B" "tail -3 $BP/runs31/ab_shell_1226.log" 2>/dev/null | grep -q AB_SHELL_DONE || {
    echo "板端还没 AB_SHELL_DONE ⇒ 不收账（别把半截档案当四发）"; exit 3; }
}
mkdir -p "$ROOT/clocks"
for t in $TAGS; do
  ssh -o BatchMode=yes "$B" "test -f $BP/runs31/$t/result.json" || echo "WARN $t 没有 result.json（照实进 full_check，不隐藏）"
  scp -prp -q "$B:$BP/runs31/$t" "$ROOT/" || echo "WARN scp $t 失败"
done
scp -prp -q "$B:$BP/runs31/ab_shell_1226.log" "$ROOT/" || echo "WARN scp 批日志失败"
scp -prp -q "$B:$BP/runs31/ab_shell_1226/clocks/gpu4.csv" "$ROOT/clocks/" || echo "WARN scp 流水失败"
{
  echo "# 同窗 A/B 四发收账全文（生成 $(date -u '+%F %T') UTC）"
  echo "# 判据 = fork opt/notes/ab_shell_window_1226_prereg.md D1~D7（出数前落盘，事后不改字）"
  echo "# root=$ROOT  tags=$TAGS"
  echo; echo "===== ① 取档后 mtime（只认 mtime）====="
  for t in $TAGS; do echo "--- $t"; ls -l --time-style=full-iso "$ROOT/$t" 2>/dev/null | head -14; done
  echo; echo "===== ② D1 逐发 score_run --need 1 ====="
  for t in $TAGS; do echo "### $t"; python3 "$REPO/opt/scripts/score_run.py" "$ROOT/$t" --need 1; echo "rc=$?"; done
  echo; echo "===== ②b 每枚壳自己 --need 2（分组自洽）====="
  echo "### 自研壳两发"; python3 "$REPO/opt/scripts/score_run.py" "$ROOT/zK50f13s_ab1" "$ROOT/zK50f13s_ab2" --need 2; echo "rc=$?"
  echo "### 仓库壳两发"; python3 "$REPO/opt/scripts/score_run.py" "$ROOT/cloneRepo_abB1_r1" "$ROOT/cloneRepo_abB2_r1" --need 2; echo "rc=$?"
  echo; echo "===== ③ 跨壳带（仅参考，主判据是 D2 配对差）====="
  for t in $TAGS; do echo "### $t 缺省口径"; python3 "$REPO/opt/scripts/cross_shell_check.py" --root "$ROOT" --target "$t"; done
  for t in $TAGS; do echo "### $t 严口径 --strict-loo"; python3 "$REPO/opt/scripts/cross_shell_check.py" --root "$ROOT" --target "$t" --strict-loo; done
  echo; echo "===== ④ D1~D5 判决表 ====="
  python3 "$REPO/opt/scripts/ab_shell_dtable_1226.py" --root "$ROOT" --log "$ROOT/ab_shell_1226.log"
  echo "AB_SETTLE_RC=$?"
} > "$OUT" 2>&1
tail -40 "$OUT"
echo "全文 → $OUT（$(wc -l < "$OUT") 行）"
