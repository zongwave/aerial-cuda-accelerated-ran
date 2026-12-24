#!/usr/bin/env bash
# selftest_pdsch_gain_1224.sh —— pdsch_gain_1224.py 的回归门（**0 板窗**，喂合成 score_run 打印）。
# 覆盖：K3 三档（达标/不足/判死）+ K4 漂移越界 + 样本不足 + 缺基线组。
# 判分器不在这枚里（判定权仍在 score_run.py），这里只验"收益算术与预登记口径"没写歪。
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TOOL=$HERE/../tools/pdsch_gain_1224.py
T=${TMPDIR:-/tmp}/pdschg_selftest_$$
mkdir -p "$T"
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

[ "$rc" = 0 ] && echo "selftest_pdsch_gain_1224：全部通过（0 板窗）" || echo "selftest_pdsch_gain_1224：**有 FAIL**"
exit $rc
