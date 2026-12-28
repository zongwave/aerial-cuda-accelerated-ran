#!/usr/bin/env bash
# G8（同窗跨壳配对）四发出数后的**离线**判读链（0 板窗）：只从板上读，只往本机写。
# 五步：① 拉档 ② Q1 按指纹组打分 ③ Q2/Q3 同窗配对 ④ Q4 跨壳带外 ⑤ 邻居读数（只解释，不判分）
#
# 单一实现：`optwork/xpair_post_1228.sh` 只是指向本件的薄壳；判据与措辞只在这里有一份。
# 彩排口径：`PULL=0 STAGE=<隔离目录>`，用已入档的真档案走完 ②③④——
#   ⚠ 彩排绝不许用真 STAGE（放假轮目录会污染真 Q1 的分母）。
#
# 为什么第 2 步不用轮名猜组：Q1 的分组口径是"**哪支壳跑的**"，
# 档案里的 `repo_provenance.txt` 才是那支壳自己写的凭据（自研壳写 `harness_provenance.txt`），
# 比目录名可靠；分组只决定分数进哪一格的分子，两组**永不合并**。
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=${REPO:-$(dirname "$HERE")}                 # 缺省 = 本件所在仓库（clone 后直接能跑）
STAGE=${STAGE:-$HOME/wzong/workspace/airan/optwork/xpair_stage_1228}
BOARD=${BOARD:-ft@10.9.11.31:~/wzong/workspace/airan/runs31}
PULL=${PULL:-1}                                  # 0 = 不连板，STAGE 里已有档（彩排用）
ARM=${ARM:-C69} K=${K:-50} NEED=${NEED:-2}       # NEED 是"每组至少几发 PASS"，预登记 Q1 = 2
CLOCKS_REL=${CLOCKS_REL:-clocks/gpu4.csv}
SCORE_PIN=${SCORE_PIN:-31797b94}                 # 在册正本 score_run.py（板上那份旧副本 600cc6a6 会静默关掉硬门 D）
PFX=xpair_${ARM}_k${K}
SCORE=$REPO/opt/scripts/score_run.py
bad=0
RCS=()
note_rc() { RCS+=("$1=$2"); }   # 每步的实际 rc 都要留痕

[ -f "$SCORE" ] || { echo "缺正本 score_run.py：$SCORE ⇒ 不许用板上旧副本"; exit 2; }
CUR_SCORE=$(md5sum "$SCORE" | cut -c1-8)
if [ "$CUR_SCORE" != "$SCORE_PIN" ]; then
  echo "⚠ score_run.py 实测 $CUR_SCORE ≠ 在册正本 $SCORE_PIN ⇒ 先对账（是有意换版本还是拿错了目录）"
fi
if [ "$PULL" != 1 ] && [ "$STAGE" = "$HOME/wzong/workspace/airan/optwork/xpair_stage_1228" ]; then
  echo "拒跑：PULL=0（彩排）却指着真 STAGE ⇒ 假轮目录会污染真 Q1 分母。请 STAGE=<隔离目录>"
  exit 2
fi
mkdir -p "$STAGE/clocks"

if [ "$PULL" = 1 ]; then
  echo "# ① 拉档（只读板）：$BOARD"
  for d in ${PFX}_own1 ${PFX}_own2 ${PFX}_repo1 ${PFX}_repo1_r1 \
           ${PFX}_repo2 ${PFX}_repo2_r1 ${PFX}_nbr; do
    rsync -a --ignore-missing-args "$BOARD/$d/" "$STAGE/$d/" 2>/dev/null
  done
  rsync -a "$BOARD/$CLOCKS_REL" "$STAGE/clocks/gpu4.csv" 2>/dev/null
else
  echo "# ① 跳过拉档（PULL=$PULL ⇒ 彩排：STAGE=$STAGE 里已有档）"
fi

# ② Q1：按"哪支壳跑的"分两组，各 --need $NEED，两壳都带硬门 D（绝不合并）
own=(); repo=()
for d in "$STAGE"/*/; do
  b=$(basename "$d")
  case "$b" in ${PFX}_nbr|clocks) continue ;; esac
  [ -f "$d/summary.txt" ] || continue
  if [ -f "$d/repo_provenance.txt" ]; then repo+=("$d"); else own+=("$d"); fi
done
for grp in own repo; do
  if [ "$grp" = own ]; then arr=("${own[@]:-}"); else arr=("${repo[@]:-}"); fi
  dirs=""; for d in "${arr[@]}"; do [ -n "$d" ] && dirs="$dirs ${d%/}"; done
  echo "### Q1 组=$grp 目录:$dirs"
  if [ -z "$dirs" ]; then
    echo "⚠ $grp 组一支档案都没认出来 ⇒ Q1 这一格只能是 MISSING，不许拿另一组的数顶上"
    bad=1; continue
  fi
  python3 "$SCORE" --need "$NEED" --clocks-csv "$STAGE/clocks/gpu4.csv" \
      --require-clock-audit $dirs | tee -a "$STAGE/q1_${grp}.txt"
  rc_q1=${PIPESTATUS[0]}                  # ⚠ 必须先落到变量：中间夹一条 echo 就把 PIPESTATUS 冲掉了
  echo "rc=$rc_q1" | tee -a "$STAGE/q1_${grp}.txt"
  note_rc "Q1_$grp" "$rc_q1"              # 非 0 常常只是"这一组里有轮真超预算"，那是数据结论，不是链坏了
done

# ③ Q2/Q3：同窗配对判读（正本口径 = opt/notes/xshell_pair_prereg_1228.md §2）
python3 "$REPO/opt/scripts/xshell_pair_judread_1228.py" --root "$STAGE" --arm "$ARM" --k "$K"
rc_j=$?; echo "judread rc=$rc_j"; note_rc "Q2Q3_judread" "$rc_j"
[ "$rc_j" = 0 ] || bad=1

# ④ Q4：跨壳带外检查。同臂基线组由 score_run.identity() 在同一个 --root 里机械判出，
#    所以这里只给"跨壳那一轮"是谁——**仓库壳那两发**才是被检对象，不是 own。
#    缺省口径与 --strict-loo 两口径都要跑，只跑一个不算过。**不许传 --min-margin**（缺省 15.0）。
if [ ${#repo[@]} -gt 0 ] && [ -f "$REPO/opt/scripts/cross_shell_check.py" ]; then
  for d in "${repo[@]}"; do
    [ -n "$d" ] || continue
    for mode in "" "--strict-loo"; do
      echo "### Q4 cross_shell_check target=$(basename "${d%/}") 口径：${mode:-缺省}"
      python3 "$REPO/opt/scripts/cross_shell_check.py" --root "$STAGE" \
          --target "$(basename "${d%/}")" ${mode:+$mode} 2>&1 | tail -14
    done
  done
else
  echo "### Q4 不作数：仓库壳那两发没认出来 ⇒ 跨壳带外这一环没跑过就别写已跑"
  bad=1
fi

# ⑤ 邻居读数：解释量，不是判据；入参给**目录**，形状容错（含 12-28 前那层嵌套）由读数器负责
found=0; rc_n=2
for d in "$STAGE"/*_nbr; do
  [ -d "$d" ] || continue
  found=1
  echo "### 邻居读数：$d（coverage 下限 0.90；低于它只能写"取样不足"，不许写"无邻居"）"
  python3 "$REPO/opt/scripts/neighbor_report_1228.py" "$d" --json-out "$d/report.json" \
      | tee "$STAGE/neighbor_read.txt"
  rc_n=${PIPESTATUS[0]}; [ "$rc_n" = 0 ] || bad=1
done
note_rc "邻居读数" "$([ "$found" = 1 ] && echo "$rc_n" || echo "无档案")"
[ "$found" = 1 ] || echo "### 邻居读数：本批没有取样档案 ⇒ 只能写**未取证**，不许写整机干净"

echo "── xpair_post 收摊：${RCS[*]}"
echo "   上面这些 rc 是**各步自己**的返回码：Q1 非 0 通常只是那一组里有轮真超预算（数据结论）；"
echo "   这里判 $([ "$bad" = 0 ] && echo '链是通的（各步都跑到了）' || echo '链有缺档/失败（见上面 ⚠）')。"
echo "   ⚠ 本脚本不产出 PASS/FAIL，也不改任何在册分母；打分只认 score_run.py 那一行。"
[ "$bad" = 0 ]
