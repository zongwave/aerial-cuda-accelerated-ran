#!/bin/bash
# 把 c69k49_1228 的暂存区装配成 silicraft 档案目录（布局对齐在册先例 c69k50n30_1227/）。
# 纪律：只在 .30 跑；对 .31 只读（本脚本根本不连 .31）；档案 append-only ⇒ 目录已存在就拒绝覆盖；
#       判分与判读一律用 fork 正本，本脚本只做搬运 + 清单，不产生任何结论。
# 用法：bash build_archive_c69k49_1228.sh
set -uo pipefail
S=${S:-$HOME/wzong/workspace/airan/optwork/stage_c69k49_1228}
ARCH=${ARCH:-$HOME/wzong/workspace/silicraft/airan/evidence/patches1226/c69k49_1228}
JUD=${JUD:-$HOME/wzong/workspace/airan/optwork/judread_c69k49_1228.txt}
TAGS=(zF49c69_b1 zF49c69_b2 zF49c69_b3 zF49c69_b4 zF49c69_b5 zF49c69_b6 zF49f13_a1 zF49f13_a2)
NEED=${#TAGS[@]}
[ -d "$S/runs" ] || { echo "缺暂存区 $S ⇒ 不出档案"; exit 2; }
[ -e "$ARCH" ] && { echo "档案目录已存在：$ARCH ⇒ 拒绝覆盖（append-only）"; exit 2; }
n=0; for t in "${TAGS[@]}"; do [ -s "$S/runs/$t/result.json" ] && n=$((n+1)); done
[ "$n" = "$NEED" ] || { echo "只齐 $n/$NEED 轮 ⇒ 不出档案（C69 六轮 + F13 两发，缺一样都不出）"; exit 2; }
# 同窗对照是这批的**形状**：两组指纹缺任何一组，§4 第 3/4 行都出不了口 ⇒ 这里就拦住，别等判读时才发现
NC69=0; NF13=0
for t in "${TAGS[@]}"; do
  a=$(grep -o '[0-9a-f]\{8\} \S*libcuphy_ldpc\.so' "$S/runs/$t/so_attr" 2>/dev/null | awk '{print $1}' | head -1)
  case "$a" in 7206838a) NC69=$((NC69+1));; fb83ddf9) NF13=$((NF13+1));; *) echo "⚠ $t 的 ldpc 指纹=$a（既不是 C69 也不是 F13 ⇒ 诱饵或错臂）";; esac
done
echo "按 so_attr 分臂：C69=$NC69（要 6）F13=$NF13（要 2）"
{ [ "$NC69" = 6 ] && [ "$NF13" = 2 ]; } || { echo "分臂数不符 ⇒ 不出档案（判读表 §4 的两组都不完整）"; exit 2; }
if [ -f "$S/integrity_check.txt" ]; then
  NB=$(awk 'NR>1 && $NF=="NO"' "$S/integrity_check.txt" | wc -l)
  echo "逐文件对账不一致条目=$NB"; [ "$NB" != 0 ] && { echo "有 NO 条目 ⇒ 先修搬运再出档"; exit 2; }
else
  echo "⚠ 没有 integrity_check.txt ⇒ 出档前先补逐文件对账"; exit 2
fi
[ -f "$S/mtime_check.txt" ] || { echo "⚠ 缺 mtime_check.txt ⇒ 先补"; exit 2; }
mkdir -p "$ARCH"
cp -a "$S"/runs/zF49c69_b* "$S"/runs/zF49f13_a* "$ARCH"/
for t in "${TAGS[@]}"; do [ -d "$S/probes/${t}_probe1s" ] && cp -a "$S/probes/${t}_probe1s" "$ARCH"/; done
[ -f "$S/logs/c69k49_1228.log" ] && cp -a "$S/logs/c69k49_1228.log" "$ARCH"/driver_log.txt
[ -d "$S/readings" ] && cp -a "$S"/readings/*.txt "$ARCH"/ 2>/dev/null
cp -a "$S/mtime_check.txt" "$S/integrity_check.txt" "$ARCH"/
[ -f "$JUD" ] && cp -a "$JUD" "$ARCH"/out_judread_prereg_section4.txt
mkdir -p "$ARCH/clocks"
# 窗口端点按 result.json 的 **mtime 数值**取最小/最大（按目录名排序会 b10<b2；这批只到 b6，仍按数值走）
TMIN=$(for t in "${TAGS[@]}"; do stat -c %Y "$ARCH/$t/result.json"; done | sort -n | head -1)
TMAX=$(for t in "${TAGS[@]}"; do stat -c %Y "$ARCH/$t/result.json"; done | sort -n | tail -1)
A=$(date -u -d "@$(( TMIN - 600 ))" +%Y-%m-%dT%H:%M:%SZ)
B=$(date -u -d "@$(( TMAX + 600 ))" +%Y-%m-%dT%H:%M:%SZ)
[ -f "$S/clocks/gpu4.csv" ] || { echo "缺时钟流水 ⇒ 不出档（硬门 D 要它）"; exit 2; }
head -1 "$S/clocks/gpu4.csv" > "$ARCH/clocks/gpu4.csv"
awk -F, -v a="$A" -v b="$B" 'NR>1 && $1>=a && $1<=b' "$S/clocks/gpu4.csv" >> "$ARCH/clocks/gpu4.csv"
echo "时钟切片窗口 $A ~ $B，行数=$(($(wc -l < "$ARCH/clocks/gpu4.csv")-1))"
cat > "$ARCH/commands.sh" <<'CMD'
# 复现命令（跑分本体在 .31 GPU#4，判分/判读在 .30；判定权只在 opt/scripts/score_run.py）
# 脚本正本全在 fork（zongwave/aerial-cuda-accelerated-ran @ opt/cmcc-l20），本目录不放脚本副本。

## 0 预登记与工装（先 push 才起跑；判读表出数前定死，事后只追加）
opt/notes/c69k49_prereg_1228.md              §1~§7 口径与判读表（§4 那张表 + §6 作废判据 + §13 驱动重启边界）
opt/scripts/c69k49_1228.sh                   编排（PLAN = C69:b1 b2 b3 → F13:a1 → C69:b4 b5 b6 → F13:a2；同窗对照是形状不是可选项）
opt/scripts/clock_gate_1228.sh               时钟门（-rgc rc=0 且回查 Applications==Default，否则不起该轮）
opt/scripts/golden_verdict_1228.sh           golden 位级机械四项（**本批不跑 golden**，prereg §7 单列要单独点头）
opt/scripts/c69k49_judread_1228.py           §4 判读表执行器（上下界标签于 b74e2d0 修正，**阈值一字未改**）
opt/scripts/selftest_c69k49_judread_1228.py  17/17（**合成档案自检，不是 GPU 实测**）
opt/tools/stage_pull_c69k49_1228.sh          .31 只读增量搬运（收摊只认驱动 pid，不认同名匹配数）

## 1 板上（.31，单张 L20 GPU#4 = 用户口径 GPU5，boost 口径）
md5sum tools/run31.sh                # 35c1b051…（不许改，本批一字未动）
DRY=1 bash tools/c69k49_1228.sh      # 身份门：C69=89e1ff7c+7206838a / F13=81814e3a+fb83ddf9 / cfg=109695bd(有效 d50a4ff0) / 壳=35c1b051 / bench=82f41c66
START_ACK=C bash tools/c69k49_1228.sh

## 2 判分（判定权在这三条；两组指纹**绝不合并**）
B=<本目录>
python3 opt/scripts/score_run.py $B/zF49c69_b{1..6} --need 6 --clocks-csv $B/clocks/gpu4.csv --require-clock-audit   # → score_need6_c69.txt
python3 opt/scripts/score_run.py $B/zF49f13_a1 --need 1 --clocks-csv $B/clocks/gpu4.csv --require-clock-audit        # → score_need1_f13a1.txt
python3 opt/scripts/score_run.py $B/zF49f13_a2 --need 1 --clocks-csv $B/clocks/gpu4.csv --require-clock-audit        # → score_need1_f13a2.txt

## 3 预登记 §4 判读（执行器，不手算、不放宽）
python3 opt/scripts/c69k49_judread_1228.py --root <本目录> \
  --baseline-root <silicraft>/airan/evidence/patches1226/k49repro_1226          # → out_judread_prereg_section4.txt
CMD
( cd "$ARCH" && find . -type f ! -name manifest.md5 | sort | xargs md5sum > manifest.md5 )
NF=$(find "$ARCH" -type f | wc -l)
KB=$(find "$ARCH" -type f -printf '%s\n' | awk '{s+=$1} END{printf "%.0f", s/1024}')
echo "已装配：$ARCH  文件数=$NF 体积=${KB}KB（INDEX 计数要照抄 patch_ref_check_1225.py 的实测值，不是这两个数）"
echo "README.md 还没写：判读结果出来后手写（含 §4 落点、Δ、两组指纹不合并、买不到什么）"
