#!/bin/bash
# 把 c69k50n30_1227 的暂存区装配成 silicraft 档案目录（布局逐字对齐在册先例 c69k50pow_1227/）。
# 纪律：只在 .30 跑；对 .31 只读（本脚本根本不连 .31）；档案 append-only ⇒ 目录已存在就拒绝覆盖；
#       判分与判读一律用 fork 正本，本脚本只做搬运 + 清单，不产生任何结论。
# 用法：bash build_archive_c69k50n30_1228.sh            # 装配 + 出 manifest + 报 INDEX 用的两个数
set -uo pipefail
S=${S:-$HOME/wzong/workspace/airan/optwork/stage_c69k50n30_1227}
ARCH=${ARCH:-$HOME/wzong/workspace/silicraft/airan/evidence/patches1226/c69k50n30_1227}
PRE=${PRE:-$HOME/wzong/workspace/airan/optwork/corpus_pre_c69n30_1227.txt}
JUD=${JUD:-$HOME/wzong/workspace/airan/optwork/judread_c69k50n30_1228.txt}
[ -d "$S/runs" ] || { echo "缺暂存区 $S ⇒ 不出档案"; exit 2; }
[ -e "$ARCH" ] && { echo "档案目录已存在：$ARCH ⇒ 拒绝覆盖（append-only；要重出请先看已入库的那一份）"; exit 2; }
n=0; for i in $(seq 1 12); do [ -s "$S/runs/zE50c69n_b${i}/result.json" ] && n=$((n+1)); done
[ "$n" = 12 ] || { echo "只齐 $n/12 轮 ⇒ 不出档案"; exit 2; }
[ -f "$S/integrity_check.txt" ] || echo "⚠ 没有 integrity_check.txt（搬运件未逐文件对账）⇒ 出档前先补对账"
[ -f "$S/integrity_check.txt" ] && { NB=$(awk 'NR>1 && $NF=="NO"' "$S/integrity_check.txt" | wc -l); echo "逐文件对账不一致条目=$NB"; [ "$NB" != 0 ] && { echo "有 NO 条目 ⇒ 先修搬运再出档"; exit 2; }; }
mkdir -p "$ARCH"
cp -a "$S"/runs/zE50c69n_b* "$ARCH"/
for i in $(seq 1 12); do [ -d "$S/probes/zE50c69n_b${i}_probe1s" ] && cp -a "$S/probes/zE50c69n_b${i}_probe1s" "$ARCH"/; done
[ -f "$S/logs/c69k50n30_1227.log" ] && cp -a "$S/logs/c69k50n30_1227.log" "$ARCH"/driver_log.txt
[ -d "$S/readings" ] && cp -a "$S"/readings/*.txt "$ARCH"/ 2>/dev/null
for f in score_need6_g1t6.txt score_need6_g7t12.txt score_need12_all12.txt round_table.txt; do
  [ -f "$S/$f" ] && [ ! -f "$ARCH/$f" ] && cp -a "$S/$f" "$ARCH"/
done
[ -f "$S/mtime_check.txt" ] && cp -a "$S/mtime_check.txt" "$ARCH"/
[ -f "$S/integrity_check.txt" ] && cp -a "$S/integrity_check.txt" "$ARCH"/
[ -f "$S/watch/fp_table.txt" ] && mkdir -p "$ARCH/watch" && cp -a "$S"/watch/* "$ARCH/watch"/
[ -f "$PRE" ] && cp -a "$PRE" "$ARCH"/corpus_pre_batch.txt
[ -f "$JUD" ] && cp -a "$JUD" "$ARCH"/out_judread_prereg_section4.txt
# 时钟流水切片：只取本批窗口（首轮起跑前 10min ~ 末轮收摊后 10min），带表头
mkdir -p "$ARCH/clocks"
# 窗口端点按 result.json 的 **mtime 数值**取最小/最大（不能按目录名排序：b10 会排在 b2 前面）
TMIN=$(for i in $(seq 1 12); do stat -c %Y "$ARCH/zE50c69n_b${i}/result.json"; done | sort -n | head -1)
TMAX=$(for i in $(seq 1 12); do stat -c %Y "$ARCH/zE50c69n_b${i}/result.json"; done | sort -n | tail -1)
A=$(date -u -d "@$(( TMIN - 600 ))" +%Y-%m-%dT%H:%M:%SZ)
B=$(date -u -d "@$(( TMAX + 600 ))" +%Y-%m-%dT%H:%M:%SZ)
head -1 "$S/clocks/gpu4.csv" > "$ARCH/clocks/gpu4.csv"
awk -F, -v a="$A" -v b="$B" 'NR>1 && $1>=a && $1<=b' "$S/clocks/gpu4.csv" >> "$ARCH/clocks/gpu4.csv"
echo "时钟切片窗口 $A ~ $B，行数=$(($(wc -l < "$ARCH/clocks/gpu4.csv")-1))"
cat > "$ARCH/commands.sh" <<'CMD'
# 复现命令（跑分本体在 .31 GPU#4，判分/判读在 .30；判定权只在 opt/scripts/score_run.py）
# 脚本正本全在 fork（zongwave/aerial-cuda-accelerated-ran @ opt/cmcc-l20），本目录不放脚本副本。

## 0 预登记与工装（**先 push 才起跑**；判读表出数前定死，事后只追加）
opt/notes/c69k50n30_prereg_1227.md            §0~§6 口径与判读表（含 §2 作废判据、§4 三档）
opt/notes/c69k50n30_prereg_1227.md            §7/§8/§9 追加：落档安排 / 判读执行器 / 批次前基线
opt/notes/k50_corpus_pre_c69n30_1227.md       批次前基线（本目录 corpus_pre_batch.txt 的说明与差异条款）
opt/scripts/c69k50n30_1227.sh                 编排（DRY=1 四道身份门；CAPPFX=zE50c69n，ROUNDS=12）
opt/scripts/c69k50n30_watch_1227.sh           逐轮核指纹 ⇒ 作废判据在第 1 轮就响
opt/scripts/c69k50n30_collect_1227.sh         驱动退出后自动出三次判分读数
opt/scripts/c69k50n30_judread_1227.py         §4 判读表执行器（1360c05，先于数据入库）
opt/scripts/selftest_c69k50n30_judread_1227.py 23/23（**合成档案自检，不是 GPU 实测**）

## 1 板上（.31，单张 L20 GPU#4，boost）
md5sum tools/run31.sh                # 35c1b051…（不许改，本批一字未动）
DRY=1 bash tools/c69k50n30_1227.sh   # 身份门：so=89e1ff7c+7206838a / cfg=109695bd / 壳=35c1b051 / bench=82f41c66
bash tools/c69k50n30_1227.sh         # 正式 12 轮 zE50c69n_b1..b12

## 2 判分（.30；--clocks-csv ⇒ 硬门 D）
B=<本目录>
python3 opt/scripts/score_run.py $B/zE50c69n_b{1,2,3,4,5,6} --need 6  --clocks-csv $B/clocks/gpu4.csv  # → score_need6_g1t6.txt
python3 opt/scripts/score_run.py $B/zE50c69n_b{7,8,9,10,11,12} --need 6 --clocks-csv $B/clocks/gpu4.csv # → score_need6_g7t12.txt
python3 opt/scripts/score_run.py $B/zE50c69n_b{1..12} --need 12 --clocks-csv $B/clocks/gpu4.csv        # → score_need12_all12.txt

## 3 预登记 §4 判读（执行器，不手算）
python3 opt/scripts/c69k50n30_judread_1227.py \
  --root <silicraft>/airan/evidence/patches1225/k50c69_1225 \
  --root <silicraft>/airan/evidence/patches1226/c69k50pow_1227 \
  --root <本目录> --pool-expect 30                                    # → out_judread_prereg_section4.txt

## 4 池级对差（与批次前基线唯一允许差 12 行；条款见 k50_corpus_pre_c69n30_1227.md §3）
python3 opt/scripts/k50_corpus_sheet_1227.py --mode corpus --evidence <silicraft checkout>

## 5 跨壳一致性在扩大后的池上重算（配方 = ../c69xshn18_1227/commands.sh）
python3 opt/scripts/cross_shell_check.py --root <重放根：30 轮自研壳 + 3 发仓库壳> --target <三发之一> [--strict-loo]
CMD
echo "已装配：$ARCH"
( cd "$ARCH" && find . -type f ! -name manifest.md5 | sort | xargs md5sum > manifest.md5 )
NF=$(find "$ARCH" -type f | wc -l)
KB=$(find "$ARCH" -type f -printf '%s\n' | awk '{s+=$1} END{printf "%.0f", s/1024}')
echo "本目录文件数=$NF  体积=${KB}KB（INDEX 的 patches1226 计数与 total_mb 要照抄 patch_ref_check_1225.py 的实测值，不是这两个数）"
echo "README.md 还没写：判读结果出来后手写（含 §4 落点、两个分母、买不到什么）"
