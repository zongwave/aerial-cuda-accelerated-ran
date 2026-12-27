#!/bin/bash
# 等 c69k50n30_1227 收摊（12 轮齐 + mtime 对账完成 + 三次读数到位），然后自动跑预登记 §4 的判读执行器。
# 执行器正本 = fork opt/scripts/c69k50n30_judread_1227.py（**先于数据入库**，commit 1360c05）⇒ 这里只是调用，不是新写判据。
# 只读：不碰 GPU、不改档案。输出落 optwork/judread_c69k50n30_1228.txt（交人复核，不自动写任何结论文档）。
set -uo pipefail
F=$HOME/wzong/workspace/upstream/aerial-cuda-accelerated-ran
S=$HOME/wzong/workspace/airan/optwork/stage_c69k50n30_1227
OUT=$HOME/wzong/workspace/airan/optwork/judread_c69k50n30_1228.txt
LOG=$HOME/wzong/workspace/airan/optwork/wait_judread.log
die(){ echo "$(date -u +%FT%TZ) [WAIT] $*" | tee -a "$LOG"; exit 1; }
echo "$(date -u +%FT%TZ) [WAIT] 开始等待收摊" >> "$LOG"
# 触发条件只看**判读真正需要的东西**：12 轮各自的 result.json + summary.txt 都在本地且成对。
# 板上 collect 的三次读数拿不到也照跑（judread 自己从 result.json 出数，不依赖 summary 读数），
# 否则 collect 一旦出岔，这个等位件会白等到超时，02:00 反而没有表可看。
ready() {
  local i n=0
  for i in $(seq 1 12); do
    [ -s "$S/runs/zE50c69n_b${i}/result.json" ] && [ -s "$S/runs/zE50c69n_b${i}/summary.txt" ] && n=$((n+1))
  done
  [ "$n" -ge 12 ]
}
for i in $(seq 1 400); do
  n=$(ls -d "$S"/runs/zE50c69n_b* 2>/dev/null | wc -l)
  if ready; then
    echo "$(date -u +%FT%TZ) [WAIT] 12 轮的 result.json+summary 齐 ⇒ 跑判读执行器（读数缺失也照跑，只在表里标缺）" >> "$LOG"
    break
  fi
  sleep 120
  [ "$i" = 400 ] && die "等满 ~13h 仍未齐（$n/12）⇒ 手动查 stage_pull 与板上 collect"
done
{
  echo "# c69k50n30_1227 判读执行器输出（$(date -u +%FT%TZ) 自动生成）"
  echo "# 命令（正本 fork@1360c05 起就在仓，先于数据）："
  echo "# python3 opt/scripts/c69k50n30_judread_1227.py --root <k50c69_1225> --root <c69k50pow_1227> --root <本批 12 轮> --pool-expect 30"
  echo
} > "$OUT"
cd "$F" || die "缺 fork 工作树"
python3 opt/scripts/c69k50n30_judread_1227.py \
  --root ~/wzong/workspace/silicraft/airan/evidence/patches1225/k50c69_1225 \
  --root ~/wzong/workspace/silicraft/airan/evidence/patches1226/c69k50pow_1227 \
  --root "$S/runs" --pool-expect 30 >> "$OUT" 2>&1
echo "JUDREAD_RC=$?" >> "$OUT"
{ echo; echo "## 本批三次判分读数（板上 collect 自动产出，原样搬运）"
  for f in score_need6_g1t6.txt score_need6_g7t12.txt score_need12_all12.txt round_table.txt; do
    echo; echo "### $f"; cat "$S/readings/$f" 2>/dev/null || echo "(缺)"; done
  echo; echo "## 逐轮指纹核对（watch）"; cat "$S/watch/fp_table.txt" 2>/dev/null || echo "(watch 表未搬，见 .31:runs31/c69k50n30_watch/)"
} >> "$OUT"
echo "$(date -u +%FT%TZ) [WAIT] 判读表已生成：$OUT" >> "$LOG"
