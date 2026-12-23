#!/bin/bash
# probe1980_1223.sh —— 二分定位 lgc1980 口径的容量上限 K*
#
# 为什么要二分，而不是"拍一个点测一下"（12-23 13:3x）：
#   板上原本排了一枚 K=43 探针，但 K≈43 是拿**旧 kernel Era** 的 22/26 比例拍的，没有实测斜率支撑。
#   k_bound_1223.py 用三条独立估计给出的区间是 K*∈[32,40]（卡点通道都是 PUSCH1）：
#     E1 max 斜率 32 / E2 med 斜率 40 / E3 SM·µs 守恒 37
#   K=43 在区间**上界之外** ⇒ 只会得到 FAIL，而"更高的点 FAIL"根本不能定上限，白花一枚 37 分钟。
#   二分的每个点无论 PASS/FAIL 都把区间砍一半，同样板时买到的信息量高得多。
#
# 判定口径：**直接 import 验收判分器 score_run.score()**，门槛一字不改
#   （四通道齐 + 样本数 28/4/4/4 + 逐 slot max + 最差余量 >=15us + GPU 守卫 + 指纹齐）。
#   探针档不是验收档，但绝不允许探针用一套更松的判据——否则很容易自己把自己骗了。
set -uo pipefail
P=$HOME/wzong/workspace/airan
GPU_ID=${GPU_ID:-4}
YAML=$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml
PW=$(cat $HOME/.sudo_pw)
LOCKF=/tmp/gpu${GPU_ID}.flock
LO=${LO:-32}; HI=${HI:-40}; MAXPROBE=${MAXPROBE:-4}
FLOOR=${FLOOR:-22}   # 旧 Era 在 1980 实测过 22 档 ⇒ 低于它说明整条外推全错，别再往下探
LOG=$P/runs31/probe1980_1223.log
nv() { printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi "$@" >/dev/null 2>&1; }
# 时钟守卫（12-23 抓到 zE50lk_r8 被越权 -rgc 打成 boost 口径）：见 clock_guard_1223.sh 头部说明
source "$(dirname "${BASH_SOURCE[0]}")/clock_guard_1223.sh" \
  || { echo "缺 clock_guard_1223.sh ⇒ 不许动时钟（宁停不脏）"; exit 7; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
lock_free() { flock -n "$LOCKF" -c true; }
trap '{ nv_clock -rgc; echo "$(date -u +%T) trap 还原 clocks.sm=$(q)MHz"; }' EXIT
wait_lock() { local n=${1:-120} i=0; while ! lock_free; do i=$((i+1)); [ $i -gt $n ] && return 1; sleep 1; done; return 0; }

verdict() {   # $1=run 目录 -> 打印 "<PASS|FAIL|NA> <最差余量us>"
  RUNDIR=$1 python3 - <<'PY'
import importlib.util, os, re, sys
TOOLS = os.environ.get("TOOLS") or os.path.expanduser("~/wzong/workspace/airan/tools")
sys.path.insert(0, TOOLS)
import score_run as S
d = os.environ["RUNDIR"]
tag, rj, rundir = S.load_run(d)
if not rj:
    print("NA no-archive"); raise SystemExit

# 硬门 D（12-23 复审后加）：探针这一枚也必须被**实测时钟**核对，判据仍走
# clock_window.verdict()（单一事实源，与 clock_audit / score_run 同一份），但**后果换成 NA**——
# "自述锁频而实测对不上"属于**档案不合格**，不是"这个 K 跑不过"。判成 FAIL 会把二分区间
# 往错的方向夹（把一次测量事故读成容量结论），判成 NA 则不更新上下界、只重跑这一枚。
# 为什么探针原来没有这道门：它 import score_run 后直接调 score()，而 CLOCKS 只有 main() 会填
# ⇒ 走 score() 这条路门 D 天然是关的。这里显式补上，别让"验收有门、探针对账无门"。
_spec = importlib.util.spec_from_file_location(
    "clock_window_1223", os.path.join(TOOLS, "clock_window_1223.py"))
cw = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(cw)
csvp = S.find_clocks_csv([(tag, rj, rundir)])
rows = cw.rows_from_csv(csvp) if csvp else []
claim = S.clock_identity(rundir)[0]
if not rows:
    print("  [clock] 探针：读不到时钟流水 ⇒ 这一枚的 1980 口径**无法核对**（PASS 也只是自述）",
          file=sys.stderr)
else:
    st, en, how = cw.window(rundir, None, None)
    mm = cw.measure(rows, st, en) if st else None
    if mm is None:
        print("  [clock] 探针：流水没覆盖本轮窗口（%s）⇒ 口径无法核对" % how, file=sys.stderr)
    else:
        stt, why = cw.verdict(claim, mm[0], max(c for _, c in rows))
        print("  [clock] 探针 %s：实测均值 %.0fMHz（%d 采样）vs 自述 %s ⇒ %s %s"
              % (os.path.basename(rundir.rstrip("/")), mm[0], mm[3], claim, stt, why),
              file=sys.stderr)
        if stt == "MISMATCH":
            print("NA clock-mismatch"); raise SystemExit
        if stt == "UNKNOWN":
            print("NA clock-unknown"); raise SystemExit

out = S.score(tag, rj, rundir, 15.0, set())          # 与验收同一门槛，allow 为空
m = re.search(r"最差余量 ([-+][0-9.]+)", out[2])
print("%s %s" % (out[1], m.group(1) if m else "NA"))
PY
}

echo "==== 二分定位 lgc1980 上限：区间 [$LO,$HI]，最多 $MAXPROBE 枚，起步 $(date -u '+%F %T') ===="
nv_clock -rgc; sleep 2
lo_pass=""; hi_fail=""; LO_B=$LO; HI_B=$HI
for n in $(seq 1 "$MAXPROBE"); do
  [ "$LO_B" -gt "$HI_B" ] && { echo "候选区间 [$LO_B,$HI_B] 已夹完 ⇒ 收工"; break; }
  K=$(( (LO_B + HI_B + 1) / 2 ))          # 偏上取中：先确认"还能不能更高"
  TAG=zE${K}lk_p${n}
  wait_lock 120 || { echo "  等锁超时 ⇒ 放弃第 $n 枚"; break; }
  echo "---- 探针 $n: K=$K（候选 [$LO_B,$HI_B]）起跑 $(date -u '+%F %T') clocks.sm=$(q)MHz ----"
  KEEP_LOCK=1 GPU_ID=$GPU_ID bash $P/tools/lockrun_1223.sh cap "$YAML" "$K" "$TAG" "$P/libs/E" <<<"$PW"
  RC=$?
  V=$(verdict "$P/runs31/$TAG"); ST=${V%% *}; WM=${V##* }
  echo "---- 探针 $n: K=$K rc=$RC 判定=$ST 最差余量=${WM}us 收摊 $(date -u '+%F %T') ----"
  printf '%s\tK=%s\t%s\t%s\n' "$TAG" "$K" "$ST" "$WM" >> "$P/runs31/probe1980_1223.tsv"
  if [ "$ST" = "NA" ]; then
    [ "${NA_RETRY:-0}" = 1 ] && { echo "  NA 且已重试过 ⇒ 收工，别让坏档案吃光板窗"; break; }
    NA_RETRY=1; LO_B=$((K-1 > LO_B ? K-1 : LO_B)); HI_B=$((K+1 < HI_B ? K+1 : HI_B))
    continue                              # NA 是档案不合格，不是性能结论 ⇒ 不更新上下界
  fi
  NA_RETRY=0
  if [ "$ST" = "PASS" ]; then
    lo_pass=$K; LO_B=$((K + 1))
  else
    hi_fail=$K; HI_B=$((K - 1))
    # **锚点规则**：LO=32 只是外推下界，不是实测。若真值低于它，纯二分会把三枚全烧在
    # "全都 FAIL"上，一个实测 PASS 锚点都拿不到（离线用例"真值31"正是这个结局）。
    # 所以在拿到第一个 PASS 之前，每 FAIL 一次把下界**往外扩** ANCHOR_STEP 档，
    # 直到落出一个实测可过的点为止；下界不低于 FLOOR（旧 Era 在 1980 实测过 22 档，低于它说明模型全错）。
    if [ -z "$lo_pass" ] && [ "${ANCHOR_STEP:-6}" -gt 0 ]; then
      NEW_LO=$(( LO - ${ANCHOR_STEP:-6} ))
      [ "$NEW_LO" -ge "${FLOOR:-22}" ] && LO=$NEW_LO && [ "$LO_B" -gt "$LO" ] && LO_B=$LO
      echo "  （锚点规则：尚无任何实测 PASS ⇒ 下界扩到 $LO，避免三枚全落在不可过的区间里）"
    fi
  fi
done
nv_clock -rgc; sleep 2
echo "==== 二分结束 $(date -u '+%F %T') 实测最高通过 K=${lo_pass:-无} 最低失败 K=${hi_fail:-无} 剩余候选 [$LO_B,$HI_B] ===="
echo "     ⇒ 只有 lo_pass 是**实测**上限；hi_fail 只说明上面还有失败点。两者都缺就别对外报数。"
