#!/usr/bin/env bash
# selftest_pdsch_gain_1224.sh —— pdsch_gain_1224.py 的回归门（**0 板窗**，喂合成 score_run 打印）。
# 覆盖：K3 三档（达标/不足/判死）+ K4 漂移越界 + 样本不足 + 缺基线组
#      + **真取数通路**（12-25 补：前六例全走 --from-log，从没执行过 score()，
#        于是"板端 tools/ 平铺 ⇒ 找不到 score_run.py ⇒ TypeError 洗成 rc=1"这个洞自检看不见）
# 判分器不在这枚里（判定权仍在 score_run.py），这里只验"收益算术与预登记口径"没写歪。
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TOOL=$HERE/../tools/pdsch_gain_1224.py
T=${TMPDIR:-/tmp}/pdschg_selftest_$$
mkdir -p "$T"
# 自检的脚手架（假评分器是**代码**）不许留在 /tmp 里过夜
cleanup() { python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$T"; }
trap cleanup EXIT
rc=0

line() { # line <tag> <med> <max>
  printf '%-24s PASS PDSCH n=28 med %s max %s 余量+25.8 | PUSCH1 n=4 med 1120 max 1150 余量+100 | PUSCH2 n=4 med 1090 max 1140 余量+110 | PRACH n=4 med 300 max 330 余量+860\n' "$1" "$2" "$3"
}
mk() { # mk <file> <max列表…>（med 一律取 max−21.5，与 F13 归档里的间距一致）
  local f=$1; shift; local i=0 m
  : > "$f"
  for m in "$@"; do i=$((i+1)); line "r$i" "$(python3 -c "print('%.1f'%($m-21.5))")" "$m" >> "$f"; done
}
run() { # run <期望rc> <说明> <命令…>
  local want=$1 desc=$2; shift 2
  local out got
  out=$("$@" 2>&1); got=$?
  if [ "$got" = "$want" ]; then echo "  PASS [$desc] rc=$got"
  else echo "  FAIL [$desc] 期望 rc=$want 实得 rc=$got"; printf '%s\n' "$out" | sed 's/^/      /'; rc=1; fi
}

mk "$T/f13.txt"  349.2 348.2 347.1 348.2 347.1 347.1     # 归档 F13 六轮真值 ⇒ max 中位 347.65
mk "$T/c6_ok.txt" 337.4 338.0 336.9 337.1 338.2 336.8    # 中位 337.25 ⇒ Δ=10.4 ≥10 ⇒ rc0
mk "$T/c6_small.txt" 344.0 343.2 344.6 344.1 343.9 344.4 # 中位 344.05 ⇒ Δ=4.15 ⇒ rc1
mk "$T/c6_dead.txt" 350.0 349.4 350.6 350.1 349.9 350.4  # 中位 350.05 ⇒ Δ=−1.85 ⇒ rc2
mk "$T/ctrl_ok.txt" 348.0                                 # |Δc|=0.2 ⇒ 界内
mk "$T/ctrl_drift.txt" 352.5                              # |Δc|=4.3 > 3 ⇒ rc3
G="--c6 d1 d2 d3 d4 d5 d6 --f13 e1 e2 e3 e4 e5 e6"

run 0 "K3 达标（Δ=+10.4µs，界内对照）" python3 "$TOOL" $G \
    --from-log C6="$T/c6_ok.txt" --from-log F13="$T/f13.txt" \
    --ctrl c1 --from-log CTRL="$T/ctrl_ok.txt"
run 1 "K3 改善不足（Δ=+4.1µs）⇒ 不换臂" python3 "$TOOL" $G \
    --from-log C6="$T/c6_small.txt" --from-log F13="$T/f13.txt"
run 2 "K3 判死（Δ<0）" python3 "$TOOL" $G \
    --from-log C6="$T/c6_dead.txt" --from-log F13="$T/f13.txt"
run 3 "K4 漂移越界 ⇒ 只报不判（哪怕 K3 看着达标）" python3 "$TOOL" $G \
    --from-log C6="$T/c6_ok.txt" --from-log F13="$T/f13.txt" \
    --ctrl c1 --from-log CTRL="$T/ctrl_drift.txt"
run 4 "样本不足（C6 只给 5 份档案）⇒ 不可判定" python3 "$TOOL" \
    --c6 d1 d2 d3 d4 d5 --f13 e1 e2 e3 e4 e5 e6 \
    --from-log C6="$T/c6_ok.txt" --from-log F13="$T/f13.txt"
run 4 "缺基线组（没 --f13）" python3 "$TOOL" --c6 d1

# ---- 12-25 补：score() 这条取数通路本身 ----------------------------------------
# 假评分器：目录名 m<max> ⇒ 打一行 PDSCH 统计（只验"能不能取到数、取不到时是什么脸色"）
# 目录名必须**互不相同**（评分器按 tag 去重：同名 = 同一轮 ⇒ 会被判"样本不齐"，
# 而 F13 那六枚真值本来就有三枚同为 347.1 —— 第一版就栽在这里，是工具替我抓出来的）
cat > "$T/score_run.py" <<PY
import os, sys
for d in sys.argv[1:]:
    b = os.path.basename(d); v = float(b.split("_m")[1])
    print("%-24s PASS PDSCH n=28 med %.1f max %.1f 余量+25.8" % (b, v - 21.5, v))
PY
mkdirs() { local i=0 v; for v in "$@"; do i=$((i+1)); printf '%s/r%d_m%s' "$T" "$i" "$v"; printf ' '; done; }
C6R=$(mkdirs 337.4 338.0 336.9 337.1 338.2 336.8)      # 中位 337.25 ⇒ Δ=10.4
F13R=$(mkdirs 349.2 348.2 347.1 348.2 347.1 347.1)     # 中位 347.65

run 0 "真取数通路（不带 --from-log，走 --score-run 假评分器）" python3 "$TOOL" \
    --c6 $C6R --f13 $F13R --score-run "$T/score_run.py"
run 4 "--score-run 指向不存在的文件 ⇒ 用法错，不许崩成 rc=1 冒充 K3 判定" python3 "$TOOL" \
    --c6 $C6R --f13 $F13R --score-run "$T/根本不存在.py"

# 板端平铺布局：工具与评分器同目录，且命令行**没给** --score-run
mkdir -p "$T/flat" && cp "$TOOL" "$T/flat/pdsch_gain_1224.py" && cp "$T/score_run.py" "$T/flat/score_run.py"
run 0 "平铺布局自动发现（同目录 score_run.py，未给 --score-run）" python3 "$T/flat/pdsch_gain_1224.py" --c6 $C6R --f13 $F13R
run 0 "环境变量 SCORE_RUN 指路（跑分棒钉评分器的那条路）" env SCORE_RUN="$T/score_run.py" \
    python3 "$T/flat/pdsch_gain_1224.py" --c6 $C6R --f13 $F13R

[ "$rc" = 0 ] && echo "selftest_pdsch_gain_1224：全部通过（0 板窗）" || echo "selftest_pdsch_gain_1224：**有 FAIL**"
exit $rc
