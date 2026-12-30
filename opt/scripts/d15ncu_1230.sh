#!/bin/bash
# =============================================================================
# d15ncu_1230.sh —— D15 三段式**第②段**：NCU 逐核归因门（device #6，12-30 换机后）
#
# 【判据不在这里】全部预登记在 opt/notes/d15ncu_pre_1230.md §4（出数前写死，跑完不许改字）；
#   本文件只把那些参数**原样递给门**，一处阈值都不自己解释。
#   判定只认各输出目录里的 GATE_VERDICT_*（`ncu_gate_1224.py` 的 rc），本文件不复制阈值。
#
# 【为什么又写一支，而不是复用 c6nf13ncu_1224.sh】三件事都变了，凑不到一支里：
#   1) **卡换了**：缺省 GPU_ID=6，起跑前必须拿 UUID **正查** index（§5.5.117：换机当天 index 与 PCI 域
#      当天就变了，run31.sh 那套"从 index 反查 UUID"会把轮子静默跑到别人卡上）。
#   2) **锁有两把**：容量链（dev6run_1230.sh）用 /tmp/dev6.lock，ncu 老工装与 clock_guard 用
#      /tmp/gpu6.flock。只握一把 = 另一条链可以踩进来。本脚本**两把都握**（外层 dev6.lock，内层 gpu6.flock），
#      并且给内层传 HOLDS_LOCK=1（flock 的锁挂在打开的文件描述上，同族再探同一文件必然 EWOULDBLOCK
#      ——12-24 那三棒"目录里没有 sol_raw.csv"的真因，见 ncu_ul_1223.sh 头部）。
#   3) **基线必须在 #6 重采**：老机老卡那枚 `ncu_dl_c6f13base`（245µs/6 枚/lsu 63 %）只能当量级参考，
#      **跨机时长比不许当 H3 用** ⇒ 这里**没有** REUSE_BASE_DIR 逃生口子。
#
# 【采什么】KNAME=fused_dl_rm_and_modulation（**不是** `...<0>`）：这一趟要把 `<0>` 与 `<1>` 一起收进同一份档，
#   `<1>` 在不在这个工作点发射，就看这份档里有没有它——这是 §2 那条"三选一"的实测那一半。
#   扰码那颗另走一臂**负探针**（LC=1 SECSRC=0 WARM=40）：按名去采，采空（ncu_ul 自带硬门会改判 rc=9
#   且 CSV 里没有目标核）在**本段**的语义 = "本工作点不发射"，与"候选退化"(rc=1)、"采集没起来"(rc=8) 分开写。
#
# 【时钟】ncu_ul_1223.sh 自己按 yaml `freq: 1980` sudo 锁频、trap 里 -rgc。⇒ **这段窗口不是 boost 口径**，
#   档案里要注明；runs31/clocks/gpu6.csv 会留下这段下沉台阶，别混进容量轮判读。
#
# 用法：( setsid nohup bash ~/wzong/workspace/airan/optwork/d15ncu_1230.sh \
#           > ~/wzong/workspace/airan/runs31/d15ncu_1230.log 2>&1 </dev/null & )
#       GPU_ID / WANT_UUID / K / LC / MAXWAIT_H / LOAD_MAX 可覆盖（缺省 6 / 在册 UUID / 50 / 6 / 6 / 26）
# 只读两臂目录，绝不写它们。
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-6}
WANT_UUID=${WANT_UUID:-GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec}   # 序列号 1325023057309
NUMA_ID=${NUMA_ID:-1}
VK=${K:-50}
LC=${LC:-6}
LOAD_MAX=${LOAD_MAX:-26}
BASE_LIB=$P/libs/F13
CAND_LIB=$P/libs/d15
BASE_OUT=$P/runs31/ncu_dl_f13_1230
CAND_OUT=$P/runs31/ncu_dl_d15_1230
PROBE_OUT=$P/runs31/ncu_probe_scrambling_d15_1230
LOCKD=/tmp/dev${GPU_ID}.lock        # 容量链那把（dev6run_1230.sh:38）
LOCKF=/tmp/gpu${GPU_ID}.flock       # ncu 工装 + clock_guard 那把
OUTLOG=$P/runs31/d15ncu_1230.log
GATE=$P/tools/ncu_gate_1224.py
NCUUL=$P/tools/ncu_ul_1223.sh
CAP_KNAME=fused_dl_rm_and_modulation
SCR_KNAME=fused_post_rm_scrambling
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-6} * 3600 ))
log() { echo "$(date -u +%FT%TZ) [D15NCU] $*" | tee -a "$OUTLOG"; }

# ---- §4.1 靶心那七条（H2/H3/H4/H5/H6/H7；H1 同 grid 由门自己 rc=4 硬判）----
# ---- §4.2 另外两颗：同一套但**去掉 H3 时长门**（预登记写了不设，别临时加）----
K0='fused_dl_rm_and_modulation<0>'
K1='fused_dl_rm_and_modulation<1>'
K2='fused_post_rm_scrambling<1>'
G0=(--max-inst-ratio 1.03 --max-lsu 85 --max-dur-ratio 0.95
    --require-no-spill --min-launch 5 --max-regs 56 --min-occ-limit-blocks 4)
G_NOH3=(--max-inst-ratio 1.03 --max-lsu 85 --require-no-spill --min-launch 5
        --max-regs 56 --min-occ-limit-blocks 4)

preflight() {   # 形状照抄 dev6run_1230.sh:20-30（UUID 正查，不靠 index/PCI）
  local Q IDX BUS CARD_NODE FREE L5
  Q=$(nvidia-smi --query-gpu=index,uuid,memory.free --format=csv,noheader 2>/dev/null) || return 1
  [ -n "$Q" ] || return 1
  IDX=$(echo "$Q" | awk -F', ' -v u="$WANT_UUID" '$2==u{print $1}')
  [ -n "$IDX" ] || { log "preflight: 在册 UUID $WANT_UUID 不在 nvidia-smi 里 ⇒ 不起"; return 1; }
  [ "$IDX" = "$GPU_ID" ] || { log "preflight: $WANT_UUID 现在在 index $IDX，不是 $GPU_ID ⇒ 拒绝起跑"; return 1; }
  BUS=$(nvidia-smi -i "$GPU_ID" --query-gpu=pci.bus_id --format=csv,noheader | tr 'A-Z' 'a-z')
  CARD_NODE=$(cat /sys/bus/pci/devices/${BUS#0000}/numa_node 2>/dev/null)
  [ "$CARD_NODE" = "$NUMA_ID" ] || { log "preflight: numa_node=$CARD_NODE != $NUMA_ID ⇒ 不起"; return 1; }
  FREE=$(echo "$Q" | awk -F', ' -v i="$GPU_ID" '$1==i{print $3}' | tr -dc '0-9')
  [ "${FREE:-0}" -ge 16000 ] || { log "preflight: GPU#$GPU_ID 空闲 ${FREE} MiB 不够 ⇒ 不起"; return 1; }
  nvidia-smi --query-compute-apps=gpu_uuid,pid --format=csv,noheader | grep -q "$WANT_UUID" \
    && { log "preflight: GPU#$GPU_ID 上已有进程 ⇒ 不起"; return 1; }
  L5=$(awk '{print $1}' /proc/loadavg)
  awk -v a="$L5" -v b="$LOAD_MAX" 'BEGIN{exit !(a<b)}' || { log "preflight: load5=$L5 >= $LOAD_MAX"; return 1; }
  [ -s "$HOME/.sudo_pw" ] || { log "preflight: 缺 ~/.sudo_pw，而 RmProfilingAdminOnly=$(awk '/RmProfilingAdminOnly/{print $2;exit}' /proc/driver/nvidia/params 2>/dev/null) ⇒ 采不到计数器，不起"; return 1; }
  log "preflight ok: uuid=$WANT_UUID index=$GPU_ID numa=$CARD_NODE free=${FREE}MiB load5=$L5 host=$(hostname)"
  return 0
}

wait_window() {   # 两把锁都连击 3 次 + preflight 复检
  local _ ok
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起"; return 3; }
    preflight || { sleep 60; continue; }
    ok=1
    for _ in 1 2 3; do
      { flock -n "$LOCKD" -c true && flock -n "$LOCKF" -c true; } || { ok=0; break; }
      sleep 10
    done
    [ "$ok" = 1 ] && return 0
    sleep 30
  done
}

run_ncu_arm() {   # $1=lib $2=out $3=KNAME $4=LC $5=SECSRC $6=WARM $7=标签
  local lib=$1 out=$2 kn=$3 lc=$4 sec=$5 warm=$6 tag=$7
  mkdir -p "$out"
  log "$tag：ncu 采集 LIB=$lib K=$VK LC=$lc KNAME=$kn SECSRC=$sec WARM=$warm ⇒ $out"
  flock "$LOCKD" -c "flock $LOCKF -c \"HOLDS_LOCK=1 LIBDIR=$lib KNAME=$kn LC=$lc SECSRC=$sec WARM=$warm OUT_DIR=$out GPU_ID=$GPU_ID VECTORS_K=$VK bash $NCUUL\"" 2>&1 | tee -a "$OUTLOG"
  log "$tag：ncu_ul rc=${PIPESTATUS[0]}（0=采到 / 9=按名采空 / 其余见 ncu_ul_1223.sh 头部）"
}

# ---- 前置：两臂必须在，门与工装身份先印出来（sync 状态也在这里留痕）----
for NEED in "$BASE_LIB" "$CAND_LIB"; do
  [ -f "$NEED/libcuphy_ldpc.so" ] || { echo "缺臂 $NEED ⇒ 不起（没有对照就没有归因）"; exit 2; }
done
[ -f "$GATE" ] || { echo "缺判定门 $GATE"; exit 2; }
[ -f "$NCUUL" ] || { echo "缺采集工装 $NCUUL"; exit 2; }
log "开跑：基线=libs/F13($(md5sum $BASE_LIB/libcuphy_ldpc.so|cut -c1-8)) 候选=libs/d15($(md5sum $CAND_LIB/libcuphy_ldpc.so|cut -c1-8)) K=$VK GPU=#$GPU_ID"
log "工装身份：ncu_ul=$(md5sum $NCUUL|cut -c1-8) gate=$(md5sum $GATE|cut -c1-8) bench=$(md5sum $P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench|cut -c1-8)"
log "门自检（同步后必跑一次）：$(python3 "$GATE" --selftest 2>&1 | tail -1)"
log "预登记判据见 opt/notes/d15ncu_pre_1230.md §4；本文件不解释阈值，只递参数"
# PREFLIGHT_ONLY=1：只验"头部 + preflight + 门自检 + 锁能不能连击"，一核也不采。
#   为什么要留这个口子：这一棒一次要占 30+ 分钟板时，头部有个语法/引用错就是白烧；
#   12-24 那三棒"跑了半小时发现没锁上频"就是这么来的（见 ncu_ul_1223.sh 头部 HOLDS_LOCK 那段）。
if [ "${PREFLIGHT_ONLY:-0}" = 1 ]; then
  preflight || { log "PREFLIGHT_ONLY：preflight 不过"; exit 2; }
  _l1=0; _l2=0
  flock -n "$LOCKD" -c true && _l1=1
  flock -n "$LOCKF" -c true && _l2=1
  log "PREFLIGHT_ONLY：锁连击 dev=${_l1} flock=${_l2}（都该是 1）；不起 ncu，不收摊时钟"
  exit 0
fi

# ---- 两臂背对背（H3 是时长比 ⇒ 同一窗口、同一档时钟）----
wait_window || exit 3
run_ncu_arm "$BASE_LIB" "$BASE_OUT" "$CAP_KNAME" "$LC" 1 200 "base(F13)"
[ -s "$BASE_OUT/sol_raw.csv" ] || { log "base：sol_raw.csv 不存在 ⇒ 不可判定，整棒终止（不是候选的问题）"; exit 3; }
grep -q "$CAP_KNAME" "$BASE_OUT/sol_raw.csv" || { log "base：档里没有 fused_dl_rm_* ⇒ 不可判定，整棒终止"; exit 3; }

wait_window || exit 3
run_ncu_arm "$CAND_LIB" "$CAND_OUT" "$CAP_KNAME" "$LC" 1 200 "cand(D15)"
[ -s "$CAND_OUT/sol_raw.csv" ] || { log "cand：sol_raw.csv 不存在 ⇒ 不可判定（与候选无关）"; exit 3; }

# ---- 负探针：扰码那颗按名去采（只跑候选臂；采空 = 本工作点不发射）----
wait_window || exit 3
run_ncu_arm "$CAND_LIB" "$PROBE_OUT" "$SCR_KNAME" 1 0 40 "probe(scrambling<1>)"

# ---- 判定：三颗逐个判，谁也不许替谁说话 ----
GATE_MD5=$(md5sum "$GATE" | cut -d' ' -f1)
verdict_head() {   # $1=slug $2=kernel过滤词 $3=阈值串
  { echo "ts=$(date -u +%FT%TZ)"
    echo "arm_candidate=libs/d15   arm_base=libs/F13"
    echo "cand_ldpc_md5=$(md5sum $CAND_LIB/libcuphy_ldpc.so | cut -d' ' -f1)"
    echo "base_ldpc_md5=$(md5sum $BASE_LIB/libcuphy_ldpc.so | cut -d' ' -f1)"
    echo "gate=ncu_gate_1224.py  gate_md5=$GATE_MD5"
    echo "base=$BASE_OUT/sol_raw.csv   cand=$CAND_OUT/sol_raw.csv"
    echo "kernel=$2   vectors_k=$VK   gpu=$GPU_ID   clock=lgc1980(yaml freq)"
    echo "args=$3"
    echo "prereg=opt/notes/d15ncu_pre_1230.md S4"
  }
}
judge() {   # $1=slug $2=kernel $3..=门参数
  local slug=$1 kn=$2; shift 2
  local f="$CAND_OUT/GATE_VERDICT_$slug"
  log "判定 $slug：--kernel $kn $*"
  python3 "$GATE" --base "$BASE_OUT/sol_raw.csv" --cand "$CAND_OUT" --kernel "$kn" "$@" --json \
      > "$CAND_OUT/gate_stdout_$slug.txt" 2>&1
  local rc=$?
  { verdict_head "$slug" "$kn" "$*"; echo "rc=$rc";
    case "$rc" in
      0) echo "verdict=PASS_七条全过_收益可记在这颗核上" ;;
      1) echo "verdict=DEAD_门槛不过_收益记不到这颗核上" ;;
      2) echo "verdict=NOT_LAUNCHED_本工作点未采到该核(与预登记一致则读作'不发射'，不是候选判死)" ;;
      3) echo "verdict=TOOL_OR_ARCHIVE_数读不出来_先查档与门同步" ;;
      4) echo "verdict=NOT_COMPARABLE_grid 不同_口径没对齐" ;;
      5) echo "verdict=INCONCLUSIVE_launch 不足_补 LC=8 重采" ;;
      8) echo "verdict=NO_DATA_采集没出数_重采_不是候选判死" ;;
      9) echo "verdict=USAGE_OR_SYNC_门或档不对_不是候选判死" ;;
    esac
    grep "^JSON " "$CAND_OUT/gate_stdout_$slug.txt" | head -1
    sed -n '1,40p' "$CAND_OUT/gate_stdout_$slug.txt"
  } > "$f" 2>&1
  log "判定 $slug rc=$rc ⇒ $f"
  eval "RC_$slug=$rc"
}
judge k0_rmILb0EE "$K0" "${G0[@]}";     RC0=$RC_k0_rmILb0EE
judge k1_rmILb1EE "$K1" "${G_NOH3[@]}"; RC1=$RC_k1_rmILb1EE
judge k2_scramblingILb1EE "$K2" "${G_NOH3[@]}"; RC2=$RC_k2_scramblingILb1EE
PROBE_HAS=0; grep -q "$SCR_KNAME" "$PROBE_OUT/sol_raw.csv" 2>/dev/null && PROBE_HAS=1

# ---- 合成结论（只按预登记的三条读法写，不自造口径）----
{ echo "ts=$(date -u +%FT%TZ)   host=$(hostname)   gpu=#$GPU_ID   uuid=$WANT_UUID"
  echo "prereg=opt/notes/d15ncu_pre_1230.md（§4 阈值出数前写死，本文件只报数）"
  echo "rc(rm<0>)=$RC0   rc(rm<1>)=$RC1   rc(scrambling<1>)=$RC2   scrambling_负探针_采到=$PROBE_HAS"
  echo "gate_md5=$GATE_MD5  ncu_ul_md5=$(md5sum $NCUUL|cut -d' ' -f1)"
  echo "clock=ncu 段锁在 yaml freq=1980（trap 已 -rgc）⇒ 本段不是 boost 口径，不进容量判读"
  echo "--- 三分类（互不替）---"
  echo "① 位级 golden：见 runs31/nshG50d15_1（已 PASS，不由本段担保）"
  echo "② 容量 @K=50 十轮：325.6（已入库，不由本段担保）"
  echo "③ 本段 = 归因：只看 rc(rm<0>) 那一行"
  if [ "$RC0" = 0 ]; then
    echo "结论：H1~H7 全过 ⇒ 19.5µs/槽 可归到 fused_dl_rm_and_modulation<0>；**臂登记表仍不加 D15**（anchor 未做），升 K=50/换臂仍由用户裁定"
  elif [ "$RC0" = 1 ]; then
    echo "结论：时长门（或某条硬门）不过 ⇒ 抽取件那 −20.8µs/槽 **没在这颗核上兑现** ⇒ 不登记、不排 n=30、不换臂；golden 与十轮容量读数各自仍成立"
  else
    echo "结论：rc=$RC0 ⇒ **不可判定**（档/样本/口径问题），不写进任何判决，重采再判"
  fi
  [ "$RC1" = 2 ] && [ "$RC2" = 2 ] && [ "$PROBE_HAS" = 0 ] \
    && echo "另外两颗：采不到 + 负探针采空 ⇒ 与本工作点分派（dl_rate_matching.cu:3255-3290 三选一）一致 ⇒ 读作'不发射'，其静态差异不参与计时"
  [ "$RC1" != 2 ] && echo "⚠ rm<1> 真采到了（rc=$RC1）⇒ 预登记 §2 那条分派判断需要重查（这比收益结论更要紧）"
  [ "$RC2" != 2 ] && echo "⚠ scrambling<1> 真采到了（rc=$RC2）⇒ 同上"
} > "$CAND_OUT/D15_NCU_VERDICT_1230.txt" 2>&1
log "合成结论落 $CAND_OUT/D15_NCU_VERDICT_1230.txt"
cat "$CAND_OUT/D15_NCU_VERDICT_1230.txt" | tee -a "$OUTLOG"
log "收摊（时钟已由 ncu_ul 的 trap 还原；核对 runs31/clocks/gpu6.csv 里那段 1980 台阶）"
