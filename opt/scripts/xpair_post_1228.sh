#!/usr/bin/env bash
# G8（同窗跨壳配对）四发出数后的**离线**判读链（0 板窗）：只从板上读，只往本机写。
# 五步：① 拉档 ② Q1 按指纹组打分 ③ Q2/Q3 同窗配对 ④ Q4 跨壳带外 ⑤ 邻居读数（只解释，不判分）
#   ① 与 ② 之间还有 **①b**：把“同臂历史池 ∪ 本批仓库壳那几发”用 symlink 装配成 Q4 重放根
#   （12-28 复核发现：旧实现把 Q4 的 --root 指到只装本批几发的 STAGE ⇒ 同臂基线恒不足 3 轮 ⇒ Q4 永远 NA。见 opt/OPTIMIZATIONS.md §5.5.115）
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
# HERE 已经在 opt/scripts 里，仓库根要往上两级（12-28 自检抓到：旧写法只上了一级 ⇒ 缺省去找 opt/opt/scripts/score_run.py ⇒ 拿 clone 直接跑的人当场 exit 2；
#   之前没露面是因为跑分链一直用 optwork 那只薄壳，里面显式传了 REPO。此处只修定位，判据一字未动）
REPO=${REPO:-$(cd "$HERE/../.." && pwd)}  # 缺省 = 本件所在仓库根（clone 后直接能跑）
STAGE=${STAGE:-$HOME/wzong/workspace/airan/optwork/xpair_stage_1228}
BOARD=${BOARD:-ft@10.9.11.31:~/wzong/workspace/airan/runs31}
PULL=${PULL:-1}                                  # 0 = 不连板，STAGE 里已有档（彩排用）
ARM=${ARM:-C69} K=${K:-50} NEED=${NEED:-2}       # NEED 是"每组至少几发 PASS"，预登记 Q1 = 2
CLOCKS_REL=${CLOCKS_REL:-clocks/gpu4.csv}
# —— Q4 重放根（12-28 复核发现的缺陷修复，见 opt/OPTIMIZATIONS.md §5.5.115）——
# cross_shell_check.py 的同臂基线是在**同一个 --root** 里机械扫出来的，规则第 4 条写着
# "基线组不足 3 轮 ⇒ NA"。本批 STAGE 只有 4~6 发，仓库壳那两发的同臂基线剔完同壳的那几发
# 必然不足 3 轮 ⇒ 旧实现 `--root "$STAGE"` 让 Q4 **结构上永远 NA**，永远承不了重。
# 预登记 xshell_pair_prereg_1228.md §2 的 Q4 早就写明基线是"**历史自研池**"；
# 在册先例 evidence/patches1226/c69xshn18_1227/commands.sh 与
# opt/scripts/build_archive_c69k50n30_1228.sh 的 Q4 配方也是同一个"重放根"口径。
# ⚠ 下面这些变量只决定**根有多宽**，一条判据都没动：不足 3 轮照样 NA，越带照样判出带外，
#    `--min-margin` 仍不传（缺省 15.0），缺省口径与 --strict-loo 两口径照旧都跑。
POOL_EVIDENCE=${POOL_EVIDENCE:-$HOME/wzong/workspace/silicraft/airan/evidence}
Q4ROOT=${Q4ROOT:-}                    # 非空 = 直接用这枚已经装好的重放根（高级用法，跳过 ①b 装配）
Q4_POOL=${Q4_POOL:-}                  # 非空 = 用这一串目录当同臂历史池（空格分隔，覆盖缺省登记表）
Q4_POOL_EXPECT=${Q4_POOL_EXPECT:-}    # 预登记在册的池轮数（只对账打印，不当硬门、不改判据）
Q4_ASSEMBLE_ONLY=${Q4_ASSEMBLE_ONLY:-0}   # 1 = 只装配重放根就退出（自检/对账用，不打分不连板）
SCORE_PIN=${SCORE_PIN:-31797b94}                 # 在册正本 score_run.py（板上那份旧副本 600cc6a6 会静默关掉硬门 D）
PFX=xpair_${ARM}_k${K}
SCORE=$REPO/opt/scripts/score_run.py
bad=0
RCS=()
note_rc() { RCS+=("$1=$2"); }   # 每步的实际 rc 都要留痕
q4_pool_default() {   # 只登记**有在册出处**的同臂历史池；没登记的臂 ⇒ 返回空，由调用方大声拒绝
  case "$1:$2" in
    # C69@K=50 判读池 n=30（预登记 c69k50n30_prereg_1227.md §4 与 out_judread_prereg_section4.txt 同一枚池）：
    #   6 发 zK50c69_r1..r6   ← evidence/patches1225/k50c69_1225/（同目录还有**位级轮 zG50c69_g1** ⇒ 装配口径入根 31 枚；
    #     判据 v2026-12-24c 第 5 条把它机械剔出基线 ⇒ 判读口径仍是在册的 n=30。两个数各有出处，不许互换。）
    #  12 发 zE50c69p_b1..b12 ← evidence/patches1226/c69k50pow_1227/
    #  12 发 zE50c69n_b1..b12 ← evidence/patches1226/c69k50n30_1227/
    # ⚠ 别把 K=51 的 c69k51_1226 或位级轮放进来：K 与 --enable_ref_check 由身份门自己挡。
    C69:50) echo "$POOL_EVIDENCE/patches1225/k50c69_1225 $POOL_EVIDENCE/patches1226/c69k50pow_1227 $POOL_EVIDENCE/patches1226/c69k50n30_1227" ;;
    *)      echo "" ;;
  esac
}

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

# ①b 装配 Q4 重放根 = 同臂历史池（自研壳轮）+ 本批**仓库壳**那几发（被检对象）
#     用 symlink 装配：不复制档案、不往真 STAGE 里放假轮目录（②的 Q1 分母因此一字不动）。
#     ⚠ 本批自研壳那两发**故意不入根**：预登记 Q4 的基线口径是"历史自研池"（在册 n=30），
#       把同窗那两发折进去会把在册分母悄悄改成 32 —— 那是两回事，要看同窗配对请读 ③ 的 Q2/Q3。
echo "# ①b 装配 Q4 重放根"
if [ -z "$Q4ROOT" ]; then
  Q4ROOT_BASE=${STAGE%/}_q4root
  if [ -n "$(ls -A "$Q4ROOT_BASE" 2>/dev/null)" ]; then
    BK=${Q4ROOT_BASE}.old_$(date -u +%Y%m%dT%H%M%SZ)
    echo "#   旧装配目录非空 ⇒ 整目录 mv 到 $BK（禁 rm：装配也是档案，不覆盖）"
    mv "$Q4ROOT_BASE" "$BK"
  fi
  Q4ROOT=$Q4ROOT_BASE
fi
mkdir -p "$Q4ROOT" || { echo "拒跑：Q4 重放根建不出来 $Q4ROOT"; exit 2; }
Q4_POOL_DIRS=$Q4_POOL
if [ -z "$Q4_POOL_DIRS" ]; then
  Q4_POOL_DIRS=$(q4_pool_default "$ARM" "$K")
  if [ -z "$Q4_POOL_DIRS" ]; then
    echo "⚠ 臂 $ARM:$K 没有登记过同臂历史池 ⇒ 请显式传 Q4_POOL=<目录…>（空格分隔）"
    echo "⚠ 现在只能拿空池装配 ⇒ Q4 这一环**不承重**（不许把 NA 写成跑过）"
    bad=1
  fi
fi
echo "#   重放根      ：$Q4ROOT"
echo "#   本批 STAGE  ：$STAGE"
echo "#   同臂历史池  ：${Q4_POOL_DIRS:-（空）}"

q4_link() {   # $1=来源目录 $2=标签 $3=只收仓库壳(1)/只收自研壳(0)
  local src="$1" tag="$2" only_repo="$3" b d tgt have seen=0 added=0
  if [ ! -d "$src" ]; then
    echo "⚠ $tag 目录不存在：$src ⇒ 这一枚不入库，Q4 根会比预登记的池窄"
    bad=1; return 1
  fi
  for d in "$src"/*/; do
    [ -d "$d" ] || continue
    b=$(basename "${d%/}")
    case "$b" in ${PFX}_nbr|clocks|_*|*_probe1s) continue ;; esac
    [ -f "$d/summary.txt" ] || continue          # 没有统计行的目录不是轮
    if [ "$only_repo" = 1 ] && [ ! -f "$d/repo_provenance.txt" ]; then continue; fi
    if [ "$only_repo" = 0 ] && [ -f "$d/repo_provenance.txt" ]; then continue; fi
    seen=$((seen+1))
    if [ -e "$Q4ROOT/$b" ] || [ -L "$Q4ROOT/$b" ]; then
      tgt=$(readlink -f "${d%/}" 2>/dev/null); have=$(readlink -f "$Q4ROOT/$b" 2>/dev/null)
      [ "$tgt" = "$have" ] && continue
      echo "⚠ 同名轮冲突 $b：已入 $have，又见 $tgt ⇒ 保留先前那枚（同名不同档要先说清是谁的轮）"
      bad=1; continue
    fi
    ln -s "${d%/}" "$Q4ROOT/$b" && added=$((added+1))
  done
  echo "#   $tag：$src 认出 $seen 枚，新入根 $added 枚"
  return 0
}
Q4_POOL_N=0
for p in $Q4_POOL_DIRS; do
  q4_link "$p" "历史池" 0
done
for l in "$Q4ROOT"/*/; do
  [ -d "$l" ] || continue
  [ -f "$l/repo_provenance.txt" ] && continue
  Q4_POOL_N=$((Q4_POOL_N+1))
done
q4_link "$STAGE" "本批（只取仓库壳那几发 = 被检对象）" 1
echo "#   重放根里的同臂自研壳轮 = $Q4_POOL_N 枚（预登记在册对账值 ${Q4_POOL_EXPECT:-未登记}）"
echo "#     两个口径不许混：**装配口径**只数目录里有没有统计行（位级轮照收入根，装配这一步不复制判据）；"
echo "#     判读口径的基线 n 由 cross_shell_check 机械剔除位级/缺形状轮之后给出，以判读输出为准。"
Q4_LOADS=1
if [ "$Q4_POOL_N" -lt 3 ]; then
  echo "⚠ 同臂自研壳轮只有 $Q4_POOL_N 枚（<3）⇒ 按 cross_shell_check 规则 4，Q4 只能判 NA：**根太窄，这一环不承重**"
  echo "⚠ 要它承重：把 $ARM:$K 的同臂历史池登记进 q4_pool_default，或显式传 Q4_POOL=…（判据本身不许动）"
  Q4_LOADS=0; bad=1
elif [ -n "$Q4_POOL_EXPECT" ] && [ "$Q4_POOL_N" != "$Q4_POOL_EXPECT" ]; then
  echo "⚠ 池内自研壳轮 $Q4_POOL_N 枚 ≠ 预登记在册 $Q4_POOL_EXPECT 枚 ⇒ 先查明是哪枚目录没入根（这条只提醒，不改判据）"
fi
if [ "$Q4_ASSEMBLE_ONLY" = 1 ]; then
  echo "①b 完成（Q4_ASSEMBLE_ONLY=1 ⇒ 不跑 ②③④⑤，一根分数都没打）：$Q4ROOT 同臂自研壳轮=$Q4_POOL_N 承重=$Q4_LOADS"
  # 退出码照抄装配质量：rc=0 装配无瑕疵 / rc=3 有缺档（池目录丢失、同名冲突、池太窄）——让门能直接接这一步
  [ "$bad" = 0 ] && exit 0 || exit 3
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
#    12-28 复核改正两处（都只补漏，不放宽判据）：
#      a) 根从 $STAGE 换成 ①b 装好的 $Q4ROOT（同臂历史池）——否则基线组恒不足 3 轮 ⇒ 永远 NA；
#      b) **全文入档**（预登记 §2 Q4 要求"照旧逐发跑、全文入档"）：旧实现只 `| tail -14`，
#         判定行以外的东西（基线组成份、被剔除的位级轮、留一法带）当场就丢了。
if [ ${#repo[@]} -gt 0 ] && [ -f "$REPO/opt/scripts/cross_shell_check.py" ]; then
  if [ "$Q4_LOADS" != 1 ]; then
    echo "### Q4 下面所有读数都是**没承重的**（同臂历史池不足 3 轮 ⇒ 规则 4 只能 NA）"
  fi
  for d in "${repo[@]}"; do
    [ -n "$d" ] || continue
    tgt=$(basename "${d%/}")
    for mode in "" "--strict-loo"; do
      case "$mode" in --strict-loo) mtag=strictloo ;; *) mtag=default ;; esac
      outf=$STAGE/q4_${tgt}_${mtag}.txt
      echo "### Q4 cross_shell_check target=$tgt 口径：${mode:-缺省} 根=$Q4ROOT（全文入 $outf）"
      python3 "$REPO/opt/scripts/cross_shell_check.py" --root "$Q4ROOT" \
          --target "$tgt" ${mode:+$mode} > "$outf" 2>&1
      rc_q4=$?
      tail -14 "$outf"
      echo "rc=$rc_q4" >> "$outf"
      note_rc "Q4_${tgt}_${mtag}" "$rc_q4"
      if [ "$rc_q4" = 2 ]; then
        echo "⚠ $tgt（$mtag）判 **NA** ⇒ 这一环没跑成（根太窄/身份不全/位级轮），**不许写成跑过**"
        [ "$Q4_LOADS" = 1 ] && bad=1
      fi
      # rc=1 有两种意思，判据自己分行写：① 本轮最差余量没到线 ② 逐通道落在同臂散布带外。
      # 两者都是**数据结论**（和 Q1 非 0 一样），不改 bad——把数据结论写成链坏了同样是误报。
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
