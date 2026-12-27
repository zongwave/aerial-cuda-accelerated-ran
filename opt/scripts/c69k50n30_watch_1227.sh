#!/bin/bash
# =============================================================================
# c69k50n30_watch_1227.sh —— 批次 c69k50n30_1227 的**逐轮早警**（作废判据要在第 1~2 轮就发现，不能等 7.5h 跑完）
#
# 预登记 opt/notes/c69k50n30_prereg_1227.md §2 末行：
#   「新轮只要有一发落不进在册那组指纹，本批作废重来」。
# 这条如果不主动查，代价是整批 12 轮 ≈7.5h 板时白花。所以每轮一收摊就地用**在册判分器**核一次身份：
#   python3 tools/score_run.py --need 1 --clocks-csv runs31/clocks/gpu4.csv <rundir>
# 判据、门槛、时钟流水全部沿用在册那把尺；本脚本**不判读、不改判、不写任何结论**，只做三件事：
#   ① 比指纹是否等于预登记 §2 那一串；② 摘该轮最差余量；③ 不一致就落一条告警文件。
# 轮没收摊不查（只 poll summary.txt 是否存在），python 每轮最多跑一次 ⇒ 对测量窗的扰动可忽略。
#
# ⚠ 本脚本名里不能出现 c69k50n30_1227.sh 这个模式串（pgrep 自匹配，已踩过三次）—— 所以叫 watch。
# 用法（.31）：setsid nohup bash tools/c69k50n30_watch_1227.sh >>runs31/c69k50n30_watch.log 2>&1 </dev/null &
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
OUT=${OUT:-$P/runs31/c69k50n30_watch}
CK=$P/runs31/clocks/gpu4.csv
PREFIX=${PREFIX:-zE50c69n}
N=${N:-12}
BASE='so=libcuphy.so=89e1ff7c+libcuphy_ldpc.so=7206838a bench=82f41c66 K=50 cfg=eff:d50a4ff0 gpu=GPU-98ff209b-feda-e5d4-2 harness=md5:35c1b051 clock=boost aff=numa4/4'
mkdir -p "$OUT"
log() { echo "$(date -u +%FT%TZ) [WATCH] $*"; }
alive() { pgrep -f 'c69k50n30[_]1227[.]sh' >/dev/null 2>&1; }
check() {
  local j=$1 d="$P/runs31/${PREFIX}_b$1" o fp marg rc
  [ -f "$OUT/.done_b$j" ] && return 0
  [ -f "$d/summary.txt" ] && [ -f "$d/result.json" ] || return 0
  o="$OUT/fp_b$j.txt"
  python3 "$P/tools/score_run.py" --need 1 --clocks-csv "$CK" "$d" > "$o" 2>&1
  rc=$?
  # 只取「按指纹分组」下面那一行的规范化指纹（id[...] 那行是同一枚指纹的**啰嗦写法**，不能拿来比对）
  fp=$(awk '/按指纹分组/{f=1;next} f && /so=libcuphy/{i=index($0,"⇒"); s=(i?substr($0,1,i-1):$0); gsub(/^ +/,"",s); gsub(/ +$/,"",s); print s; exit}' "$o")
  ng=$(awk '/按指纹分组/{f=1;next} f && /so=libcuphy/{c++} END{print c+0}' "$o")
  marg=$(grep -m1 -o '最差余量 [+-][0-9.]*µs' "$o")
  if [ "$fp" = "$BASE" ] && [ "$ng" = "1" ]; then st=指纹一致; else st="FP_MISMATCH"; fi
  [ "$rc" -ne 0 ] && st="$st RC=$rc"
  printf '%s %s_b%s || %s || %s || rc=%s\n' "$(date -u +%FT%TZ)" "$PREFIX" "$j" "$st" "${marg:-无余量行}" "$rc" >> "$OUT/fp_table.txt"
  if [ "${st#FP_MISMATCH}" != "$st" ]; then
    { echo "$(date -u +%FT%TZ) ${PREFIX}_b$j 落不进在册指纹组 ⇒ 按预登记 §2 本批作废判据触发"; echo "实测: $fp"; echo "应为: $BASE"; echo "该轮指纹分组行数: $ng（应为 1；>1 = 混进了第二组指纹）"; } >> "$OUT/FP_MISMATCH_ALERT.txt"
    log "⚠ ${PREFIX}_b$j 指纹不一致 ⇒ 作废判据已触发（见 $OUT/FP_MISMATCH_ALERT.txt）"
  else
    log "核 ${PREFIX}_b$j：$st ${marg:-} rc=$rc"
  fi
  : > "$OUT/.done_b$j"
}
log "开始逐轮早警（在册那把尺；判读仍归预登记 §4）"
while alive; do
  for j in $(seq 1 "$N"); do check "$j"; done
  sleep 180
done
log "驱动已退出 ⇒ 补查最后几轮"
for j in $(seq 1 "$N"); do check "$j"; done
log "完成 $(ls "$OUT"/fp_b*.txt 2>/dev/null | wc -l)/$N 轮核身；表在 $OUT/fp_table.txt"
