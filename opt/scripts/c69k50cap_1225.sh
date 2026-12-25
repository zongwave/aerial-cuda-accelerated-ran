#!/usr/bin/env bash
# =============================================================================
# c69k50cap_1225.sh —— 叠加臂 C69(=候选6+9 落在 F13 交付支上) 打 **K=50 boost 六轮** + 一枚 F13 对照轮
#
# 为什么是这一棒（用户 12-25 裁定："补 50 然后继续"）：
#   * 真瓶颈是**下行 PDSCH 尾部**：交付臂 F13 在 K=50 六轮 PDSCH max 恒 347.1~349.2µs（预算 375 ⇒ 余量 +25.8~+27.9），
#     而 K=51 的断点也在下行（`zK51c9_r1` 同轮 PDSCH 364.6/375 = +10.4 < 15 ⇒ 抹平上行台阶也换不到 K，§5.5.34）。
#   * C69 是**目前唯一在实测里把 PDSCH 尾部买回 ≥10µs 的臂**：C69@K=51 r1 PDSCH max **335.9**
#     比 F13@K=50 的 347~349 还低 ~12µs（同一冻结配置 109695bd、同一壳 35c1b051、同一张卡）。
#   * 但 C69@K=51 只有 2 轮且 **C69@K=50 的六轮容量档是空的** ⇒ 拿它谈交付没有资格。这一棒就是补这笔账。
#   * ⚠ 换交付臂 / 升档 = **用户裁定**，本脚本只出证据，不自封任何档位（交付档现状仍是 K=49 boost）。
#
# 预登记判据（**出数后不许改字**；先落盘再看数）：
#   P0 口径 = **boost**（与 K=49 交付档、K=50 全部证据同汇率）：每轮起跑前 `-rgc` 还原默认调频；
#      yaml 用冻结配置 `pp54_a103_pool92_x_q56s36K50_qH.yaml`（cfg md5=109695bd）**逐字节不动**，
#      K=50 由命令行给 ⇒ 不新增/不修改任何 CMCC 测试项。`freq:1980` **不是 CMCC 口径**，本棒一律不锁频。
#   P1 每轮硬条件 = `score_run.py` 内建门槛，**一条不复制、不放宽、不在这里重写**
#      （四链齐 + 样本 28/4/4/4 + 逐 slot max + 最差余量 ≥15µs + GPU 守卫 on_target>0 且 other=[] + 指纹齐 + 时钟实测与自述一致）。
#   P2 容量判定 = `score_run.py --need 6` 的 rc（同一指纹凑满 6 轮才算数）。
#   P3 位级先于性能，但**不重跑已通过的 golden**：复用 `runs31/zG50c69_g1`（check_golden_run rc=0），
#      条件是它的 `so_attr` 两枚 md5 与**当前** `libs_arm/C69onf13` 实测 md5 逐字节相等（89e1ff7c/7206838a）
#      且 `check_golden_run.py` 对那份档案**重判**仍 rc=0。任一不符 ⇒ 先跑 golden，不过则整腿判死。
#      （臂的 .so 嵌构建路径 ⇒ 只有同目录 md5 可比；跨目录比 md5 无意义，见 BUILD_REPRO。）
#   P4 **事前预测（写在看到任何 K=50 的 C69 容量数之前）**：
#      K50→K51 的 PDSCH 斜率按 F13 归档 + C69 自身两枚取 **+6~+12µs/小区** ⇒
#      C69@K=50 预期 **PDSCH max ≈324~330µs，最差余量 ≈+45~+51µs**（瓶颈仍是 PDSCH，不是 PUSCH1）。
#      若实测 PDSCH max >340 ⇒ 预测被推翻，且说明 K=51 那枚 335.9 是**窗口运气**而非臂的功劳。
#   P5 决策规则（同样出数前写死）：
#      * 六轮全 PASS 且 PDSCH max ≤332 且最差余量 ≥+35µs ⇒ 另起一棒 **K=52 两轮探针**（仍非交付档）；
#      * PDSCH max >340 ⇒ 不追加 K=52，C69 留在候选位，继续以 F13 为交付臂；
#      * 332 < max ≤ 340（灰色带）⇒ 只报数 + 等对照轮，**不追加**，交用户裁定；
#      * 任一轮 FAIL（含 PUSCH/PRACH 先断）⇒ 停止，原样报断点在哪条链。
#   P6 对照轮 `zK50f13_ctl1225`（F13，窗口尾端 1 轮）只回答"这两个小时窗口有没有漂"，
#      **不参与 --need**，也不与旧证据 zE50f13_b*/zK50f13s_r* 混档。
#   P7 出数后的复算在**本地**做：`scp -p` 取档案（不带 -p 会让硬门 D 静默退化成 NOTE 而屏幕仍印 PASS）
#      + `bash opt/scripts/replay_k50_audit_1225.sh`。本脚本不做交付结论，只落 `VERDICT`。
#
# 用法（.31；板窗只有一条 FIFO，加棒一律走 enqueue_1224.sh 接力，不插队）：
#   UPSTREAM="<棒4 pid>" MAXWAIT_H=26 \
#   ENQ_CMD="bash tools/c69k50cap_1225.sh" \
#   setsid nohup bash tools/enqueue_1224.sh >>runs31/enqueue_1224.log 2>&1 </dev/null &
#   分阶段：STAGES="gchk c50 ctrl"（gchk 位级复核 / c50 六轮 / ctrl 对照轮）
# 板时预算：6×~38min + 对照 1×~38min ≈ **4.5h**（golden 复用 ⇒ 省掉 ~1.2h）
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
LIBC69=${LIBC69:-$P/libs_arm/C69onf13}
LIBF13=${LIBF13:-$P/libs/F13}
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}
K=${K:-50}
ROUNDS=${ROUNDS:-6}
STAGES=${STAGES:-"gchk c50 ctrl"}
BENCHDIR=${BENCHDIR:-$P/bench_clone}
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/c69k50cap_1225.log
VERD=$P/runs31/c69k50cap_1225/VERDICT
GOLD_TAG=${GOLD_TAG:-zG50c69_g1}
PFX=${PFX:-zK50c69}
PW=$(cat $HOME/.sudo_pw)
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-26} * 3600 ))
SETTLE=${SETTLE:-10}
# ⚠ 名单里**不许**出现本脚本自己的名字（pgrep -af 匹配整条 cmdline ⇒ 自匹配＝互等成环）
PATT_BUSY='f13k50_1224\.sh|f13chain_1224\.sh|c9ncu_1224\.sh|c12ncu_1224\.sh|capqE_more_1223\.sh|cap_k51_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
log() { echo "$(date -u +%FT%TZ) [C69CAP] $*" | tee -a "$OUTLOG"; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
others_busy() { pgrep -af "$PATT_BUSY" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -q .; }
# rgc —— 还原默认调频**并报真假**：sudo 没口令/GPU id 写错都会让 -rgc 静默失败，
#        而 boost 口径全靠它；打印"已 -rgc"之前必须看 sudo 的 rc，否则日志会替我们撒一度谎。
rgc() { printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1; echo $?; }

# ---- 起棒前的实物核对（缺件/串臂一律不起，别烧板时） ----
[ -s "$YAML" ] || { echo "缺冻结配置 $YAML ⇒ 不起"; exit 2; }
[ -f "$P/tools/run31.sh" ] || { echo "缺 $P/tools/run31.sh ⇒ 不起"; exit 2; }
[ -f "$LIBC69/libcuphy.so" ] && [ -f "$LIBC69/libcuphy_ldpc.so" ] || { echo "缺 $LIBC69 ⇒ 不起"; exit 2; }
# ⚠ 卡身份门（12-25 演习里真踩到的坑）：锁键叫 /tmp/gpu${GPU_ID}.flock —— **GPU_ID 写错不等于跑不了，
#   而是拿着一把保护不到真卡的锁照跑**，于是板窗那条 FIFO 的互斥整个失效，两轮挤同一张卡上，
#   数字还全都"看着像 PASS"。所以起棒前必须把 uuid 钉死，不符直接 exit 2。
WANT_UUID=${WANT_UUID:-GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648}
HAVE_UUID=$(nvidia-smi -i "$GPU_ID" --query-gpu=uuid --format=csv,noheader 2>/dev/null | tr -d " ")
if [ "$HAVE_UUID" != "$WANT_UUID" ]; then
  echo "GPU#$GPU_ID 的 uuid=[${HAVE_UUID:-读不到}] ≠ 期望 [$WANT_UUID] ⇒ **不起**"
  echo "  理由：锁键 /tmp/gpu${GPU_ID}.flock 保护不到这张卡 ⇒ 等于绕开板窗互斥；单卡约束也无从核对。"
  exit 2
fi
mkdir -p "$P/runs31/c69k50cap_1225"

md5_() { md5sum "$1" 2>/dev/null | awk '{print substr($1,1,8)}'; }
CUR_A=$(md5_ "$LIBC69/libcuphy.so"); CUR_B=$(md5_ "$LIBC69/libcuphy_ldpc.so")

wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起（宁可不测也不抢卡）"; return 3; }
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep "$SETTLE"; done
    [ "$ok" = 1 ] && return 0
    log "锁还在别人手里（或余温未散）⇒ 再等 30s"; sleep 30
  done
}
unlock() {   # boost 口径的前提：把别人留下的锁解掉（留在 1980 上跑 = 串口径，整批白烧）
  wait_window || return 3
  local now=$(q) r=$(rgc)
  sleep "$SETTLE"
  local after=$(q)
  if [ "$r" = 0 ]; then
    log "还原默认调频（-rgc）rc=0；clocks.sm=${now}MHz → ${after}MHz（boost 口径）"
  else
    log "⚠ -rgc rc=$r（sudo 口令/id 不对？）clocks.sm=${now}MHz → ${after}MHz ⇒ 本臂可能**不在 boost 上**；判分器的时钟实测硬门会拆穿，别手改判据"
  fi
  return 0
}
# round <golden|cap> <K> <tag> <libdir>
round() {
  local mode=$1 k=$2 tag=$3 lib=$4
  if [ -s "$P/runs31/$tag/summary.txt" ]; then
    log "$tag 已有 summary.txt ⇒ **拒绝覆盖已到手档案**（要续跑请换 tag）"; return 7
  fi
  flock "$LOCKF" -c "BENCHDIR=$BENCHDIR GPU_ID=$GPU_ID bash $P/tools/run31.sh $mode $YAML $k $tag $lib" 2>&1 \
    | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}
# p5_lines <tag> —— 断点在哪条链（四链 max/余量），沿用 k51chain 那枚内联件
p5_lines() {
  python3 - "$P/runs31/$1" <<'PY' 2>&1 | tee -a "$OUTLOG"
import re, sys, os
d = sys.argv[1]; p = os.path.join(d, "summary.txt")
if not os.path.isfile(p):
    print("[P5] %s: 无 summary.txt ⇒ 该轮没料，断点未知" % os.path.basename(d)); raise SystemExit(0)
txt = open(p, errors="ignore").read()
pat = re.compile(r"(PUSCH1|PUSCH2|PRACH|PDSCH)\s+n=(\d+)\s+med\s+([\d.]+)/max\s+([\d.]+)\(\+?(-?[\d.]+)\)")
got, parts, worst = pat.findall(txt), [], None
for chain, nn, med, mx, marg in got:
    m = float(marg); parts.append("%s n=%s max=%s 余量%+.1f" % (chain, nn, mx, m))
    if worst is None or m < worst[1]: worst = (chain, m)
print("[P5] %s: " % os.path.basename(d) + (" | ".join(parts) if parts else "没匹配到四链行（原样贴一行）"))
if not parts: print("     RAW: " + txt.strip().splitlines()[0][:300])
if worst: print("[P5] %s: 断点候选 = %s（最差余量 %+.1fµs，门槛 +15µs）" % (os.path.basename(d), worst[0], worst[1]))
PY
}

log "开跑：臂 C69onf13=$(printf '%s+%s' "$CUR_A" "$CUR_B") K=$K 口径=boost ROUNDS=$ROUNDS"
log "      yaml=$(basename "$YAML")($(md5_ "$YAML")) 壳=run31.sh($(md5_ "$P/tools/run31.sh")) 判分=score_run.py($(md5_ "$P/tools/score_run.py")) 位级门=check_golden_run.py($(md5_ "$P/tools/check_golden_run.py"))"
log "      预登记判据 P0~P7 见脚本头部注释（出数后不改字）；预测 P4：PDSCH max ≈324~330，最差余量 ≈+45~+51µs"

# ---- P3：位级复核（复用已通过的 golden，但必须咬住"是不是这枚 .so"） ----
GOLD_OK=0
if [[ " $STAGES " == *" gchk "* ]]; then
  GA=$(sed -n 's|^\([0-9a-f]\{8\}\) .*libcuphy\.so$|\1|p' "$P/runs31/$GOLD_TAG/so_attr" 2>/dev/null | head -1)
  GB=$(sed -n 's|^\([0-9a-f]\{8\}\) .*libcuphy_ldpc\.so$|\1|p' "$P/runs31/$GOLD_TAG/so_attr" 2>/dev/null | head -1)
  log "P3 位级复用检查：$GOLD_TAG 的 so_attr=$GA+$GB / 当前臂实测=$CUR_A+$CUR_B"
  if [ "$GA" = "$CUR_A" ] && [ "$GB" = "$CUR_B" ]; then
    python3 "$P/tools/check_golden_run.py" "$P/runs31/$GOLD_TAG" 2>&1 | tail -8 | tee -a "$OUTLOG"
    if [ "${PIPESTATUS[0]}" = 0 ]; then
      GOLD_OK=1; log "P3 位级 PASS（同指纹复用，省一轮 golden ≈1.2h 板时）"
    else
      log "P3 复用档案重判不过 ⇒ 位级不认"
    fi
  else
    log "P3 so md5 与当前臂不一致 ⇒ 那份 golden 不代表这枚 .so，改跑新 golden"
  fi
  if [ "$GOLD_OK" != 1 ]; then
    unlock || { log "位级轮等不到空窗 ⇒ 不起容量轮"; printf 'rc=3 verdict=ABORT_等不到空窗\n' > "$VERD"; exit 3; }
    round golden "$K" zG50c69r2_g1 "$LIBC69" | cat >/dev/null
    python3 "$P/tools/check_golden_run.py" "$P/runs31/zG50c69r2_g1" 2>&1 | tail -8 | tee -a "$OUTLOG"
    [ "${PIPESTATUS[0]}" = 0 ] && GOLD_OK=1
  fi
  if [ "$GOLD_OK" != 1 ]; then
    log "**位级不过 ⇒ C69 在 K=$K 判死，容量轮不跑**（位级先于性能；叠加臂不许拿两枚单臂的位级结论拼接）"
    printf 'rc=1 verdict=DEAD_位级不过\n' > "$VERD"; exit 1
  fi
fi

# ---- P1/P2：六轮容量（同指纹凑数；rc=0 即停，缺轮如实报） ----
VR=9; n=0
if [[ " $STAGES " == *" c50 "* ]]; then
  while [ "$n" -lt "$ROUNDS" ]; do
    n=$((n+1)); TAG="${PFX}_r${n}"
    unlock || { log "等不到空窗 ⇒ 已跑 $n 轮就收摊"; break; }
    log "第 $n/$ROUNDS 轮 $TAG（K=$K）起跑"
    round cap "$K" "$TAG" "$LIBC69" | cat >/dev/null
    p5_lines "$TAG"
    TAGS=(); for i in $(seq 1 "$n"); do TAGS+=("$P/runs31/${PFX}_r${i}"); done
    V=$(python3 "$P/tools/score_run.py" --need "$ROUNDS" "${TAGS[@]}" 2>&1); VR=$?
    { echo "---- $(date -u +%FT%TZ) C69onf13 K=$K 已跑 $n 轮 verdict_rc=$VR"
      printf '%s\n' "$V"; } >> "$OUTLOG"
    log "已跑 $n 轮 ⇒ verdict_rc=$VR 〔rc 口径 0=满 $ROUNDS 轮都达标 / 5=样本不足 / 8=没料 / 9=门用错 / 其余=没达标〕"
    [ "$n" -ge "$ROUNDS" ] && break
  done
fi

# ---- P6：窗口尾端对照轮（F13，1 轮，不参与 --need） ----
if [[ " $STAGES " == *" ctrl "* ]]; then
  unlock || { log "对照轮等不到空窗 ⇒ 跳过（对照缺失只影响漂移判断，不影响 P2 的 rc）"; }
  log "对照轮 F13($(md5_ "$LIBF13/libcuphy.so")+$(md5_ "$LIBF13/libcuphy_ldpc.so")) zK50f13_ctl1225 起跑（窗口漂移原料，不参与 --need）"
  round cap "$K" zK50f13_ctl1225 "$LIBF13" | cat >/dev/null
  p5_lines zK50f13_ctl1225
fi

# ---- P7：只落原始事实，不自封档位；决策规则的算术在本地 audit 里做 ----
{ echo "== $(date -u +%FT%TZ) C69@K=$K 落档（判定源：score_run.py --need $ROUNDS rc=$VR；门槛不在这里复制）"
  echo "arm=C69onf13 so=${CUR_A}+${CUR_B} K=$K clock=boost yaml=$(basename "$YAML") cfg=$(md5_ "$YAML") harness=$(md5_ "$P/tools/run31.sh")"
  echo "golden_src=$GOLD_TAG golden_ok=$GOLD_OK rounds_used=$n/$ROUNDS verdict_rc=$VR"
  echo "P4 预测（出数前写）：PDSCH max 324~330 / 最差余量 +45~+51µs"
  echo "P5 决策（出数前写）：max<=332 且余量>=+35 ⇒ 追加 K=52 两轮探针；>340 ⇒ 不追加；灰色带只报数；任一轮 FAIL ⇒ 停止报断点"
  echo "交付档不由本脚本改（现 K=49 boost）；升档 = 用户裁定"
  echo "本地复算：scp -p 取 runs31/${PFX}_r* + zK50f13_ctl1225 ⇒ bash opt/scripts/replay_k50_audit_1225.sh"
} | tee "$VERD" | tee -a "$OUTLOG"
# "有没有上过卡"**用落盘档案判断**，不用变量：`round` 是 `... | cat` 起的 ⇒ 在子 shell 里，
# 任何计数器都传不回父进程（12-25 自己差点写的死代码）。档案口径还有个好处：中途被 kill 也认账。
RAN_ANY=0
for _t in "${PFX}_r"{1..6} zK50f13_ctl1225 "zG50c69r2_g1"; do
  [ -s "$P/runs31/$_t/summary.txt" ] && RAN_ANY=1
done
if [ "$RAN_ANY" = 1 ]; then
  R=$(rgc); log "收摊：本棒有落盘档案 ⇒ -rgc rc=$R，clocks.sm=$(q)MHz；VERDICT ⇒ $VERD"
else
  log "收摊：本棒**没上过卡**（一个 summary.txt 都没有）⇒ 不碰调频，免得把别人正在跑的轮的时钟顺手改了；VERDICT ⇒ $VERD"
fi
exit "$VR"
