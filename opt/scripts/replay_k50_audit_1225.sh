#!/bin/bash
# replay_k50_audit_1225.sh —— 把"K=50 交付证据再过一遍四道硬门"这条复算收成一条命令（0 板窗，只读）。
#
# 为什么要脚本化（12-25）：BUILD_REPRO.md 里那段复算命令是给人照着敲的，敲错一步不会报错、只会**静默降强度**。
# 最阴的一步就是 scp 不带 -p：老档案的时钟窗口兜底靠 mtime（目录最旧 ≈ 开跑、summary.txt ≈ 收摊），
# 不带 -p ⇒ 全部 mtime 变成拷贝时刻 ⇒ 窗口取不到 ⇒ 硬门 D 退化成 NOCOVER，而 NOCOVER **只是 NOTE 不判 FAIL**
# ⇒ 屏幕上照样是"PASS 6/6"，只有逐行读才看得出时钟那一维根本没审。本脚本把 -p 写死，并把 D 的启用状态
# 单独摘出来报一遍，让"审没审时钟"这件事必须出现在输出里。
#
# 判据一条都不在这里复制：全部转调仓内 score_run.py / check_golden_run.py / cross_shell_check.py。
#
# 用法：
#   bash opt/scripts/replay_k50_audit_1225.sh                 # 默认 = 老那批 K=50（zE50f13_b1..b6），逐字不变
#   bash opt/scripts/replay_k50_audit_1225.sh --local DIR     # 档案已在本地（DIR 下有各轮目录与 gpu4.csv）
#                                                              #   12-26 起 --local **也审 ⑦**：只要板上原件还在就逐轮对 mtime；
#                                                              #   够不着板子（第三方 clone）才降级成"⑦未审"，且必须显式 --no-board-check
#   ... 再加 --no-clock-audit                                  # 档案来自 **git clone/checkout**（mtime 已塌）时用：
#                                                              #   ② 不审且必须进"未审"清单，别报成档案坏了
#   bash opt/scripts/replay_k50_audit_1225.sh \
#        --rounds zK50f13s_r1,zK50f13s_r2,...  --golden zG50f13_g1 [--xshell TAG|none] [--ctrl TAG|none]
# 12-25 加参数化的理由：**默认名单写死 = 新批次来了只能手敲四道门**，而手敲正是本脚本要消灭的东西。
# 棒4（F13@K50 当前壳 zK50f13s_r*）与棒5（叠加臂 zK50c69_r*）都要走同一条复算，判据一条不加一条不减。
#
# 顺手补上两条原来**根本没审**的硬门（都是"位级先于性能"这条纪律的机器化）：
#   ⑥ golden 与六轮必须是**同一枚 .so**：比 `so_attr` 里 libcuphy*.so 的 md5 集合。
#      不做这条，"golden 过了"可能是在替另一枚库背书——叠臂换的就是这两枚 .so。
#   ⑦ 取档案到底有没有带 -p：比对本地与板上 `summary.txt` 的 mtime，不一致直接 rc=9。
#      原先只在脚本头写了一句"必须 -p"的口头纪律，靠人记得 —— 而它失手的形状恰恰是**继续印 PASS**。
set -uo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
S=$REPO/opt/scripts
BOARD=${BOARD:-ft@10.9.11.31}
RUNS31=${RUNS31:-~/wzong/workspace/airan/runs31}
LOCAL=""
[ "${1:-}" = "--local" ] && { LOCAL=${2:-}; shift 2; }

# say/step/fail **必须**在参数解析之前定义：未知参数、--need 笔误这些**报错路径**本身就调 say，
# 定义在后面 ⇒ 报错信息还没印出来先炸 "say: 未找到命令"，把真正的诊断盖掉（12-25 实测踩到）。
say() { printf '%s\n' "$*"; }
step() { say ""; say "======== $* ========"; }
fail=0
MTIME_STATE=ok        # ok / partial / bad / na —— 总判里"⑦ 到底审没审"必须由它决定，不许靠印象
MTIME_N=0; MTIME_MISS=0

# mtime_reconcile —— 硬门 ⑦：本地档案与板上 summary.txt 的 mtime 是否一致（±2s）。
# 为什么 12-26 抽成函数并把名单扩大：
#   1) 原先只有"脚本自己去板上取档"那条分支审 ⑦；`--local`（档案已在本机）整维放弃。
#      而**跨壳那几发恰恰常常是先手工 scp -p 回来再 --local 复算的** ⇒ 最需要这一维的那批档案没人审。
#   2) 原先对账名单 = ROUNDS + GOLDEN，**跨壳轮与对照轮从来不在名单里** ⇒ 跨壳档案忘带 -p 不会被拦。
# 名单现在统一 = ROUNDS + GOLDEN + XSHELL + CTRL（none 剔除）；三种结果 ok / partial / bad 由调用方处置。
mtime_reconcile() {
  local t r l miss=0 n=0 list want
  list=$(for t in "${ROUNDS[@]}" "$GOLDEN" "$XSHELL" "$CTRL"; do [ "$t" = none ] || printf '%s\n' "$t"; done)
  want=$(printf '%s\n' "$list" | grep -c .)
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    n=$((n+1))
    # -n 是必需的，不是风格：这里的 stdin 是 while 循环那个 here-string，
    # ssh 不带 -n 会**把剩下的名单整口吃掉** ⇒ 只审第一轮，然后打印"全部一致"（12-27 实测抓到，
    # 见 opt/scripts/selftest_replay_audit_mtime_loop_1228.sh）
    r=$(ssh -n -o BatchMode=yes -o ConnectTimeout=8 "$BOARD" "stat -c %Y $RUNS31/$t/summary.txt 2>/dev/null" 2>/dev/null | tr -d '[:space:]')
    l=$(stat -c %Y "$D/$t/summary.txt" 2>/dev/null || echo "")
    if [ -z "$r" ] || [ -z "$l" ]; then
      say "   NOTE $t：有一边取不到 mtime（板上被清理？本地没落盘？）⇒ 这一轮的 ⑦ 没审"; miss=$((miss+1)); continue
    fi
    if [ $(( r > l ? r - l : l - r )) -gt 2 ]; then
      say "   FAIL $t：本地 mtime=$l 板上 mtime=$r ⇒ **这次拷贝没带 -p**，硬门 D 的时钟窗口会是假的"
      MTIME_STATE=bad
    else
      say "   OK   $t：两边 mtime 一致（差 $(( r > l ? r - l : l - r ))s）"
    fi
  done <<< "$list"
  MTIME_N=$n; MTIME_MISS=$miss
  # 计数器自证：**汇总句必须由"走了几轮"驱动，不能由"没报错"驱动**。
  # 12-27 那次事故（ssh 漏 -n 吃掉 here-string 剩下的名单）里，循环只走了 1 轮，而旧版汇总是 if/else 推出来的
  # （既没 FAIL 也没 NOTE ⇒ 直接印"全部一致（±2s）"）⇒ 屏幕照印满屏绿，实际 ⑦ 只审了名单第一项。
  # 补 -n 只修掉这一次的**成因**；下面这条比 -n 更值钱：以后任何在循环里读 stdin 的改动都会被 n≠want 当场抓住。
  if [ "$n" -ne "$want" ]; then
    say "   FAIL ⑦ 只走了 $n/$want 轮 ⇒ 名单被吞（循环体里有命令读了 stdin；ssh 必须带 -n）⇒ 这一维**不算审过**"
    MTIME_STATE=bad
    return
  fi
  if   [ "$MTIME_STATE" = bad ]; then say "   ⇒ 重取：scp -p；本次判定不作为交付依据"
  elif [ "$miss" -gt 0 ];        then MTIME_STATE=partial; say "   ⇒ $((n-miss))/$n 轮对上一致，$miss 轮无从对账 ⇒ 引用时必须带着「⑦ 部分未审」"
  else                                say "   ⇒ ${n}/${n} 轮全部一致（±2s）：mtime 保住了，硬门 D 的窗口兜底可信"
  fi
}
# 板上够不够得着：够不着不是档案坏了，是这一维根本审不了 —— 必须点名成"未审"而不是静默跳过
mtime_board_reachable() { ssh -n -o BatchMode=yes -o ConnectTimeout=8 "$BOARD" true 2>/dev/null; }

# 默认 = 12-24 那批 K=50 交付证据（不带参数时行为与逐字节等价于旧版）
ROUNDS_CSV_DEFAULT="zE50f13_b1,zE50f13_b2,zE50f13_b3,zE50f13_b4,zE50f13_b5,zE50f13_b6"
ROUNDS_CSV=${ROUNDS_CSV:-$ROUNDS_CSV_DEFAULT}
GOLDEN=${GOLDEN:-zG50f13_g1}
XSHELL=${XSHELL:-cloneRepo_f13_k50_r1}
CTRL=${CTRL:-none}
BUILDCHECK=${BUILDCHECK:-on}   # on=审"tip 编出来的 == 锚点上逐指令核过的那份交付库"；探针批可 off（审的是别的命题）
NEED=""
NOBOARD=${NOBOARD:-0} # 1 = 声明"不与板上对账 ⑦"（档案来自 git clone/checkout 时用；默认**要**对账）
NOCLK=${NOCLK:-0}     # 1 = 声明"这一批不审时钟实测"（档案来自 git checkout 时 mtime 必然塌，见 ② 的 NOTE）
while [ $# -gt 0 ]; do
  case "$1" in
    --rounds) ROUNDS_CSV=$2; shift 2 ;;
    --golden) GOLDEN=$2; shift 2 ;;
    --xshell) XSHELL=$2; shift 2 ;;
    --ctrl)   CTRL=$2; shift 2 ;;
    --build-check) BUILDCHECK=$2; shift 2 ;;
    --need)   NEED=$2; shift 2 ;;
    --no-clock-audit) NOCLK=1; shift ;;
    --no-board-check) NOBOARD=1; shift ;;
    *) say "未知参数：$1（可用 --rounds/--golden/--xshell/--ctrl/--build-check/--need/--no-clock-audit/--no-board-check/--local）"; exit 2 ;;
  esac
done
IFS=',' read -r -a ROUNDS <<< "$ROUNDS_CSV"
[ "${#ROUNDS[@]}" -ge 1 ] || { say "--rounds 是空的"; exit 2; }
[ -n "$NEED" ] || NEED=${#ROUNDS[@]}
[ "$NEED" -le "${#ROUNDS[@]}" ] || { say "--need($NEED) 比档案轮数(${#ROUNDS[@]}) 还大 ⇒ 必是笔误"; exit 2; }
say "口径：轮次=[${ROUNDS_CSV}]  need=$NEED  轮数=${#ROUNDS[@]}  golden=$GOLDEN  跨壳=$XSHELL  对照=$CTRL  构建侧=${BUILDCHECK}"

if [ -n "$LOCAL" ]; then
  D=$LOCAL
  [ -d "$D" ] || { say "本地目录不存在：$D"; exit 2; }
  CSV=${CSV:-$D/gpu4.csv}
else
  # 落盘根**不许**在 git 工作树里：档案副本一旦混进 `git status`，下一步就是手滑提交进 fork。
  OUTROOT=${OPTWORK:-$HOME/wzong/workspace/airan/optwork}
  [ -d "$(dirname "$OUTROOT")" ] || OUTROOT=/var/tmp
  D=$OUTROOT/audit_$(date -u +%m%d_%H%M)
  mkdir -p "$D" || exit 2
  step "取档案（**必须 -p**，理由见脚本头）"
  # shellcheck disable=SC2029
  WANT=("${ROUNDS[@]}")
  [ "$GOLDEN" = none ] || WANT+=("$GOLDEN")   # none = 本批位级不审（占位符不是目录名，不能喂给 scp）
  [ "$XSHELL" = none ] || WANT+=("$XSHELL")
  for t in "${WANT[@]}"; do
    scp -p -q -r "$BOARD:$RUNS31/$t" "$D/" || { say "取不到 $t"; exit 2; }
  done
  CSV=$D/gpu4.csv
  scp -p -q "$BOARD:$RUNS31/clocks/gpu4.csv" "$CSV" || { say "取不到时钟流水 ⇒ 硬门 D 无从谈起"; exit 2; }
  [ "$CTRL" = none ] || { scp -p -q -r "$BOARD:$RUNS31/$CTRL" "$D/" || say "NOTE 对照轮 $CTRL 没取到（对照不参与 --need，缺了只影响漂移判断）"; }
  step "⑦ 取档案到底有没有带 -p（本地 mtime vs 板上 mtime）"
  # 为什么单独审：硬门 D 对老档案退化成"用 mtime 反推时钟窗口"，而 NOCOVER 只是 NOTE 不判 FAIL ⇒
  # 丢了 -p 的人看到的是满屏 PASS，只有逐行读才发现时钟那一维没审。这里直接对账两边 mtime。
  mtime_reconcile
  [ "$MTIME_STATE" = bad ] && exit 9
fi
cd "$D" || exit 2
say "档案目录 $D    时钟流水 $CSV（$(($(wc -l < "$CSV") - 1)) 行采样）"

# --local 也审 ⑦（12-26 补）：档案已在本机不代表"没法审"—— 只要板上原件还在，就该对得上。
# 这一维失手的形状和其他几个一样：屏幕上仍是 PASS，只是少审了一维。
step "⑦ 取档案到底有没有带 -p（本地 mtime vs 板上 mtime）"
if [ -n "$LOCAL" ]; then
  if [ "$NOBOARD" = 1 ]; then
    say "   NOTE 按 --no-board-check 声明不与板上对账 ⇒ **这一维没审**（档案来自 git clone/checkout 时本来就该用它）"
    MTIME_STATE=na
  elif ! mtime_board_reachable; then
    say "   NOTE 连不上 $BOARD ⇒ **这一维没审**（不是档案坏了：本地档案此刻无从与板上对账）"
    MTIME_STATE=na
  else
    mtime_reconcile
    [ "$MTIME_STATE" = bad ] && exit 9
  fi
else
  say "   已在上面取档时审过（状态 $MTIME_STATE）"
fi

step "① 容量轮（硬门 A 样本数 / B 守卫自证 / C 指纹 / D 时钟实测，--need $NEED）"
python3 "$S/score_run.py" --need "$NEED" --clocks-csv "$CSV" "${ROUNDS[@]}" | tail -4
[ ${PIPESTATUS[0]} -eq 0 ] || { say "① 没过"; fail=1; }

step "② D 到底审没审（NOCOVER 只 NOTE，所以必须单独摘一遍）"
if [ "$NOCLK" = 1 ]; then
  # 为什么要有这个开关（12-25 实测）：**git checkout 不带 mtime** ⇒ 第三方 clone 下来的档案目录里所有
  # 文件 mtime = checkout 那一刻，硬门 D 的窗口兜底必然取不到 ⇒ ② 报 0/N 并 rc=1，
  # 看起来像"档案坏了"，实际是"这一维在这份拷贝上根本审不了"。与其让他撞墙后自己猜，
  # 不如给一条**必须显式声明**的路：审不了就明说审不了，总判里必须带着"②未审"。
  python3 "$S/score_run.py" --need "$NEED" --clocks-csv "$CSV" "${ROUNDS[@]}" >D_full.txt 2>&1
  [ $? -eq 0 ] || { say "   ① 的判读没过（没带 --require-clock-audit 也没过 ⇒ 不是 mtime 问题）"; fail=1; }
  say "   NOTE 本轮**按声明不审时钟实测**（--no-clock-audit）。这一维的持久证据是档案里**出档那次**跑出的"
  say "        D_full.txt（每轮一行「时钟实测对得上自述」），而本次运行**会把它覆盖**"
  say "        ⇒ 要么先把原 D_full.txt 留底，要么从板上 scp -p 重取原件再跑不带本开关的那条。"
else
python3 "$S/score_run.py" --need "$NEED" --clocks-csv "$CSV" --require-clock-audit "${ROUNDS[@]}" >D_full.txt 2>&1
RC_D=$?
grep -oE "时钟实测对得上自述（[^）]*）" D_full.txt | sed 's/^/   /'
N_AUDIT=$(grep -c "时钟实测对得上自述" D_full.txt)
if [ $RC_D -ne 0 ] || [ "$N_AUDIT" -lt ${#ROUNDS[@]} ]; then
  say "   ⇒ 只有 $N_AUDIT/${#ROUNDS[@]} 轮的时钟被实测审到（--require-clock-audit rc=$RC_D）"
  say "   ⇒ 多半是取档案时没带 -p，或采样流水没覆盖那段时间：此时**不许**引用'时钟口径已审'"
  fail=1
else
  say "   ⇒ ${#ROUNDS[@]}/${#ROUNDS[@]} 轮的 boost 口径都有独立采样背书"
fi
fi

step "③ 位级 golden（G1~G5）"
if [ "$GOLDEN" = none ]; then
  # 12-28：`--golden none` 以前照样把 check_golden_run.py 叫一遍，它回一句"没有可判定的轮目录"⇒ ③ 记 FAIL、
  # 总判变"✗ 有步骤没过"。可 K=52/K=53 探针那两条在册复算配方（k52probe_1225.sh R6 / k53probe_1225.sh G6）
  # 写的就是"必然未审"，而 ④⑤⑥ 三个开关也都是"声明不审 ⇒ 进未审清单"这一套。**声明不审 ≠ 没过**：
  # 现在 ③ 与它们对齐（不置 fail，但总判必须点名"未审 ③位级golden+⑥同库"）。
  # 缺 golden 又没声明的人不受影响：GOLDEN 的缺省值仍是 zG50f13_g1，会照旧判 FAIL。
  say "   本批按 --golden none 声明不审位级 ⇒ **这一维没审**：不许拿本输出说「位级也过了」"
else
  python3 "$S/check_golden_run.py" --clocks-csv "$CSV" "$GOLDEN" | tail -3
  [ ${PIPESTATUS[0]} -eq 0 ] || { say "③ 没过"; fail=1; }
fi

step "④ 跨壳：仓库自带壳那一轮与六轮是否同一把尺（含留一法带）"
if [ "$XSHELL" = none ]; then
  say "   本批没有跨壳档案（--xshell none）⇒ **这一维没审**：不许据此说「不同跑分壳也复现了」"
else
  python3 "$S/cross_shell_check.py" --root . --target "$XSHELL" --strict-loo | tail -6
  [ ${PIPESTATUS[0]} -eq 0 ] || { say "④ 没过"; fail=1; }
fi

step "⑤ 构建侧继承：tip 编译 == 锚点上逐指令核过的那份交付库？"
if [ "$BUILDCHECK" = off ]; then
  say "   本批按 --build-check off 跳过 ⇒ **这一维没审**：不许拿本输出说「clone 出来能复现交付库」"
else
  bash "$S/repro_anchor_check_1225.sh" | tail -3
  [ ${PIPESTATUS[0]} -eq 0 ] || { say "⑤ 等式已降级为待重放（构建树路径被动过）"; fail=1; }
fi

step "⑥ 位级与容量是不是同一枚 .so（golden 的 so_attr vs 各轮 so_attr）"
if [ "$GOLDEN" = none ]; then
  say "   没给 golden（--golden none）⇒ 位级那一维没审，本脚本**不能**被引用为「位级通过」的证据"
else
  SO_G=$(grep -h "^\([0-9a-f]\{8\}\) .*libcuphy" "$GOLDEN/so_attr" 2>/dev/null | awk '{print $1}' | sort | paste -sd+)
  say "   golden $GOLDEN : ${SO_G:-读不到 so_attr}"
  SO_BAD=0
  for t in "${ROUNDS[@]}"; do
    SOT=$(grep -h "^\([0-9a-f]\{8\}\) .*libcuphy" "$t/so_attr" 2>/dev/null | awk '{print $1}' | sort | paste -sd+)
    if [ "$SOT" != "$SO_G" ]; then say "   FAIL $t : ${SOT:-读不到} ≠ golden 的 ${SO_G:-读不到}"; SO_BAD=1
    else say "   OK   $t : $SOT"; fi
  done
  [ "$SO_BAD" = 0 ] || { say "   ⇒ golden 替不了这枚库：位级必须重跑，容量轮作废（位级先于性能）"; fail=1; }
fi
if [ "$CTRL" != none ] && [ -s "$CTRL/summary.txt" ]; then
  step "对照轮（窗口漂移原料，**不参与 --need**）：$CTRL"
  python3 "$S/score_run.py" --need 1 --clocks-csv "$CSV" "$CTRL" | tail -2
fi

say ""
# 总判**必须**把"没审的维度"摊开写：否则跳过 ④⑤ 之后仍印一行"全过（…跨壳留一法 + 构建继承…）"，
# 本脚本就成了它自己反对的那种工具——屏幕上写着 PASS，某一维其实压根没碰。
SKIPS=()
[ "$XSHELL" = none ]    && SKIPS+=("④跨壳")
[ "$BUILDCHECK" = off ] && SKIPS+=("⑤构建继承")
[ "$GOLDEN" = none ]    && SKIPS+=("③位级golden+⑥同库")
case "$MTIME_STATE" in
  na)      SKIPS+=("⑦mtime对账（未与板上对账：--no-board-check 或连不上 $BOARD）") ;;
  partial) SKIPS+=("⑦mtime对账（$MTIME_MISS/$MTIME_N 轮板上已取不到 ⇒ 那几轮未审）") ;;
esac
[ "$NOCLK" = 1 ]        && SKIPS+=("②时钟实测(--no-clock-audit 声明不审 ⇒ 多半是档案来自 git checkout)")
if [ $fail -ne 0 ]; then
  say "总判：✗ 有步骤没过 —— 见上面带 ✗/没过 字样的那一步"
  # 12-26 补：失败与缺维度是两件事。以前 fail 分支只报失败、不报未审 ⇒ 一个人修完那一维再跑，
  # 仍然看不出"⑦/④ 其实一直没审"；两份信息必须同时在场。
  if [ ${#SKIPS[@]} -gt 0 ]; then say "      且**未审：** ${SKIPS[*]}（修完失败项也别忘这一维仍是空的）"; fi
elif [ ${#SKIPS[@]} -gt 0 ]; then
  say "总判：△ 已审的维度全过，但**未审：** ${SKIPS[*]}"
  say "      ⇒ 引用本输出时不许声称这些维度已通过（缺维度 ≠ 通过）"
else
  say "总判：✓ 全过（四道硬门 + 时钟实审 + 位级同库 + 跨壳留一法 + 构建继承 + mtime 对账）"
fi
exit $fail
