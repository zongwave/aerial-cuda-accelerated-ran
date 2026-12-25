#!/usr/bin/env bash
# =============================================================================
# k52probe_1225.sh —— **K=52 两轮探针**（叠臂 C69onf13，boost），将 K=52 的裁决口径在**看到数之前**写死
#
# 为什么要单独一支脚本（而不是等出数后现敲命令）：本项目的老规矩是"预登记判据出数后不许改字"。
# 如果 K=52 的判据等到 C69@K=50 六轮出来之后再写，那它就只是给已知结果补的解释。
#
# 前置（不由本脚本决定）：棒5 的 P5 判定为"追加"才准上板 ——
#   C69@K=50 六轮全 PASS 且 PDSCH max ≤332 且最差余量 ≥+35µs。不满足 ⇒ 本脚本 **exit 2 不起**
#   （水位不够就别烧 76 分钟板时）；确有理由硬起要显式 FORCE=1 并在日志里写理由。
#
# 预登记判据（**此刻写死，出数后不许改字**）：
#   R0 口径 = **boost**；yaml 用冻结配置 `pp54_a103_pool92_x_q56s36K50_qH.yaml`（md5 109695bd）**逐字节不动**，
#      K=52 只从命令行给 ⇒ 不新增/不修改任何 CMCC 测试项。本腿**只出容量证据，不出位级**：
#      位级 golden 是 K=50 那枚（`zG50c69_g1`），要谈 K=52 交付必须另跑 K=52 的 `--enable_ref_check` 轮。
#   R1 每轮硬条件 = `score_run.py` 内建门槛，一条不复制、不放宽、不在这里重写
#      （四链齐 + 样本 28/4/4/4 + 逐 slot max + 最差余量 ≥15µs + 守卫 on_target>0 且 other=[] + 指纹 + 时钟实测）。
#   R2 容量判定 = `score_run.py --need 2` 的 rc。两轮 PASS 才叫"K=52 站得住"，单轮只算探针。
#   R3 臂 = `libs_arm/C69onf13`（预期 so=89e1ff7c+7206838a）；起棒前实测 md5 并打印，**串臂直接 exit 2**。
#   R4 **事前预言**（依据 §5.5.35 + notes §7 的三对斜率区间，不是拍脑袋）：
#      `PDSCH` max 348~372 / `PUSCH1` max **1208~1274** / `PUSCH2` 1169~1271；
#      binding 通道（余量最小那条）**预测是上行**（PUSCH1 或 PUSCH2），不是 PDSCH。
#      ⇒ 若两轮 binding 都在下行 ⇒ R4 被推翻（说明 (b) 那对斜率的 +46µs/小区是噪声，回到 (c) 的世界）。
#   R5 决策树（同样出数前写死）：
#      ① 两轮全 PASS 且 binding=上行 ⇒ **上限由上行决定** ⇒ 下一棒板窗给 **UL 链归因**
#         （K=52 的 nsys，PUSCH 链逐核 vs K=50 同帧差分），并追加 K=53 两轮；
#      ② 两轮全 PASS 且 binding=下行 ⇒ 回"下行主战场"，追加 K=53 两轮；
#      ③ 任一轮 FAIL 且失败链=上行 ⇒ **K=52 由上行判死**，K=51 是当前上限；下一棒给 UL 链，**不再磨下行核**；
#      ④ 任一轮 FAIL 且失败链=下行 ⇒ 与 §5.5.34 一致，回 PDSCH 尾部（槽2/槽7）；
#      ⑤ 两轮 binding 不一致 或 落 R4 区间外 ⇒ 灰带：**只报数，不追加**，交用户裁定。
#   R6 复算在本地做：`scp -p` 取档 + `replay_k50_audit_1225.sh --rounds zK52c69_p1,zK52c69_p2 --golden none`
#      （`--golden none` ⇒ 总判必然写"未审 ⑥位级同库"，**不许**把它念成"位级也过了"）。
#
#   R7 **前置门（P5 门）**：本脚本自己重算棒5 的数字，不读别人写的结论 ——
#      `zK50c69_r1..r6` 六轮齐 + `score_run.py --need 6` rc=0 + 池化 `PDSCH` max ≤332 + 全局最差余量 ≥+35µs
#      + `check_golden_run.py zG50c69_g1` rc=0。任一不满足 ⇒ **exit 2 不起**（棒5 的 P5 判"不追加"就不烧这 76 分钟）。
#      ⇒ 因此可以现在就把它排在队尾（夜里不用等人醒来）；确要跳过门用 SKIP_P5_GATE=1 并写 GATE_REASON。
#
# 用法（.31；板窗一条 FIFO，加棒走 enqueue_1224.sh 接力，不插队）：
#   UPSTREAM="<棒5 pid>" MAXWAIT_H=20 ENQ_CMD="bash tools/k52probe_1225.sh" \
#     setsid nohup bash tools/enqueue_1224.sh >>runs31/enqueue_1224.log 2>&1 </dev/null &
#   演习（0 板窗、不碰锁不碰卡）：DRY=1 bash tools/k52probe_1225.sh
# 板时预算：2 × ~38min ≈ **76 分钟**
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
LIB=${LIB:-$P/libs_arm/C69onf13}
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}
K=${K:-52}
ROUNDS=${ROUNDS:-2}
BENCHDIR=${BENCHDIR:-$P/bench_clone}
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/k52probe_1225.log
VERD=$P/runs31/k52probe_1225/VERDICT
PFX=${PFX:-zK52c69}
WANT_SO=${WANT_SO:-89e1ff7c+7206838a}
PW=$(cat $HOME/.sudo_pw)
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-20} * 3600 ))
SETTLE=${SETTLE:-10}
# ⚠ 名单里**不许**出现本脚本自己的名字（pgrep -af 匹配整条 cmdline ⇒ 自匹配＝互等成环）
PATT_BUSY='f13k50_1224\.sh|f13chain_1224\.sh|c69k50cap_1225\.sh|k51chain_1225\.sh|cap_k51_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
MOCK=${MOCK:-0}   # MOCK=1：走完轮次循环但不取锁/不碰调频/不起 bench（只给自检用）
DRY=${DRY:-0}
log() { echo "$(date -u +%FT%TZ) [K52] $*" | tee -a "$OUTLOG"; }
q()  { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
others_busy() { pgrep -af "$PATT_BUSY" 2>/dev/null | awk -v me=$$ '$1 != me' | grep -q .; }
rgc() { printf '%s\n' "$PW" | sudo -S -p '' nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1; echo $?; }
md5_() { md5sum "$1" 2>/dev/null | awk '{print substr($1,1,8)}'; }

[ -s "$YAML" ] || { echo "缺冻结配置 $YAML ⇒ 不起"; exit 2; }
[ -f "$P/tools/run31.sh" ] || { echo "缺 $P/tools/run31.sh ⇒ 不起"; exit 2; }
[ -f "$LIB/libcuphy.so" ] && [ -f "$LIB/libcuphy_ldpc.so" ] || { echo "缺 $LIB ⇒ 不起"; exit 2; }
WANT_UUID=${WANT_UUID:-GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648}
HAVE_UUID=$(nvidia-smi -i "$GPU_ID" --query-gpu=uuid --format=csv,noheader 2>/dev/null | tr -d " ")
if [ "${HAVE_UUID:-}" != "$WANT_UUID" ]; then
  echo "GPU#$GPU_ID uuid=[${HAVE_UUID:-读不到}] ≠ [$WANT_UUID] ⇒ **不起**（锁键护不到真卡 = 绕开板窗互斥）"; exit 2
fi
CUR_A=$(md5_ "$LIB/libcuphy.so"); CUR_B=$(md5_ "$LIB/libcuphy_ldpc.so")
if [ "$CUR_A+$CUR_B" != "$WANT_SO" ] && [ "${FORCE:-0}" != 1 ]; then
  echo "$LIB 实测 so=$CUR_A+$CUR_B ≠ 期望 $WANT_SO ⇒ **不起**（串臂的数不可与 C69 各档混比；确要跑请 FORCE=1 并写理由）"
  exit 2
fi
mkdir -p "$P/runs31/k52probe_1225"
log "计划：臂 $(basename "$LIB")=$CUR_A+$CUR_B  K=$K  轮=$ROUNDS  tag=${PFX}_p1..p${ROUNDS}  口径=boost"
log "      yaml=$(basename "$YAML")($(md5_ "$YAML")) 壳=run31.sh($(md5_ "$P/tools/run31.sh")) 判分=score_run.py($(md5_ "$P/tools/score_run.py"))"
log "      预登记判据 R0~R6 见脚本头（此刻已落盘，出数后不许改字）"
log "      R4 预言：PDSCH 348~372 / PUSCH1 1208~1274 / PUSCH2 1169~1271；binding 预测=上行"
wait_window() {
  while :; do
    [ "$(date +%s)" -ge "$DEADLINE" ] && { log "等到上限仍没空窗 ⇒ 不起（宁可不测也不抢卡）"; return 3; }
    others_busy && { sleep 30; continue; }
    local ok=1 _
    for _ in 1 2 3; do flock -n "$LOCKF" -c true || { ok=0; break; }; sleep "$SETTLE"; done
    [ "$ok" = 1 ] && return 0
    log "锁还在别人手里 ⇒ 再等 30s"; sleep 30
  done
}
unlock() {
  if [ "$MOCK" = 1 ]; then log "MOCK=1 ⇒ 不取锁、不碰调频（只给自检走全流程用）"; return 0; fi
  wait_window || return 3
  local now=$(q) r=$(rgc); sleep "$SETTLE"; local after=$(q)
  if [ "$r" = 0 ]; then log "还原默认调频（-rgc）rc=0；clocks.sm=${now}MHz → ${after}MHz（boost 口径）"
  else log "⚠ -rgc rc=$r ⇒ 可能不在 boost 上；判分器的时钟实测硬门会拆穿，别手改判据"; fi
  return 0
}
round() {
  local tag=$1
  if [ -s "$P/runs31/$tag/summary.txt" ]; then log "$tag 已有 summary.txt ⇒ **拒绝覆盖已到手档案**（换 tag 续跑）"; return 7; fi
  if [ "$MOCK" = 1 ]; then log "MOCK=1 ⇒ 本轮不起 bench（读数直接用已到手档案）"; return 0; fi
  flock "$LOCKF" -c "BENCHDIR=$BENCHDIR GPU_ID=$GPU_ID bash $P/tools/run31.sh cap $YAML $K $tag $LIB" 2>&1 | tee -a "$OUTLOG"
  return "${PIPESTATUS[0]}"
}
# readout <tag> —— 四链 max/余量 + 本轮 binding（R4/R5 都按这条读数判）
readout() {
  python3 - "$P/runs31/$1" <<'PY' 2>&1 | tee -a "$OUTLOG"
import json, os, sys
BUD = {"PDSCH": 375.0, "PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0}
N = {"PDSCH": 28, "PUSCH1": 4, "PUSCH2": 4, "PRACH": 4}
d = sys.argv[1]
try:
    j = json.load(open(os.path.join(d, "result.json")))
except Exception as e:
    print("[R4] %s: result.json 读不了（%s）⇒ 该轮无读数" % (os.path.basename(d), e)); raise SystemExit(0)
keys = [k for k in j if k not in ("testConfig", "constraints") and isinstance(j[k], dict)]
merged = {}
for k in keys:
    for ch, v in j[k].items():
        if ch in BUD and isinstance(v, list):
            merged.setdefault(ch, []).extend([x for x in v if isinstance(x, (int, float))])
parts, worst = [], None
for ch in ("PDSCH", "PUSCH1", "PUSCH2", "PRACH"):
    a = [x for x in merged.get(ch, []) if x <= 1e5]
    if len(a) != N[ch]:
        parts.append("%s n=%d!=%d" % (ch, len(a), N[ch])); continue
    mx = max(a); mg = BUD[ch] - mx
    parts.append("%s max=%.1f 余量%+.1f" % (ch, mx, mg))
    if worst is None or mg < worst[1]:
        worst = (ch, mg)
print("[R4] %s: %s" % (os.path.basename(d), " | ".join(parts)))
if worst:
    side = "上行" if worst[0].startswith("PUSCH") else ("下行" if worst[0] == "PDSCH" else "PRACH")
    print("[R5] %s: binding = %s(%s) 最差余量 %+.1fµs（门槛 +15µs）"
          % (os.path.basename(d), worst[0], side, worst[1]))
PY
}

# ---- R7：P5 门（现场重算棒5 的数字；棒5 判"不追加"就不烧这 76 分钟板时） ----
p5_gate() {
  local pfx=${C69PFX:-zK50c69} i tag dir miss=0
  local dirs=()
  for i in $(seq 1 6); do
    tag="${pfx}_r$i"; dir="$P/runs31/$tag"
    [ -s "$dir/summary.txt" ] || miss=$((miss+1))
    dirs+=("$dir")
  done
  if [ "$miss" != 0 ]; then log "R7 门：$pfx 六轮里缺 $miss 枚 summary.txt ⇒ 无档可判"; return 4; fi
  # ⚠ 同 k53probe：先落文件拿 rc，再 tee —— 别让门 depends on `pipefail`（详见 OPTIMIZATIONS §5.5.38）
  local rf="$P/runs31/k52probe_1225/readout_$$.txt"
  python3 - "${dirs[@]}" <<'PY' >"$rf" 2>&1
import json, os, sys
BUD = {"PDSCH": 375.0, "PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0}
N = {"PDSCH": 28, "PUSCH1": 4, "PUSCH2": 4, "PRACH": 4}
dl_max, worst, bad = None, None, []
for d in sys.argv[1:]:
    try:
        j = json.load(open(os.path.join(d, "result.json")))
    except Exception as e:
        bad.append("%s 读不动(%s)" % (os.path.basename(d), e)); continue
    keys = [k for k in j if k not in ("testConfig", "constraints") and isinstance(j[k], dict)]
    merged = {}
    for k in keys:
        for ch, v in j[k].items():
            if ch in BUD and isinstance(v, list):
                merged.setdefault(ch, []).extend([x for x in v if isinstance(x, (int, float))])
    for ch in BUD:
        a = [x for x in merged.get(ch, []) if x <= 1e5]
        if len(a) != N[ch]:
            bad.append("%s %s n=%d!=%d" % (os.path.basename(d), ch, len(a), N[ch])); continue
        mg = BUD[ch] - max(a)
        if ch == "PDSCH":
            dl_max = max(a) if dl_max is None else max(dl_max, max(a))
        if worst is None or mg < worst[1]:
            worst = (os.path.basename(d) + "/" + ch, mg)
if bad:
    print("[R7] 档案口径问题：%s" % "; ".join(bad[:6])); raise SystemExit(5)
print("[R7] C69@K=50 六轮：池化 PDSCH max=%s 全局最差余量=%s（门：max<=332 且余量>=+35）"
      % (("%.1f" % dl_max) if dl_max is not None else "无",
         ("%+.1f @%s" % (worst[1], worst[0])) if worst else "无"))   # ⚠ worst=(名字,余量)：顺序写反 = TypeError = 门静默变"不满足"
raise SystemExit(0 if (dl_max is not None and dl_max <= 332.0 and worst and worst[1] >= 35.0) else 6)
PY
  local num=$?
  tee -a "$OUTLOG" < "$rf"
  # 三种非 0 要分开念：6=数值不达标 5=档案口径不符 其它=**脚本自己崩了**（这枚真踩过，别再冒充"不达标"）
  if [ "$num" = 6 ]; then log "R7 门：数值条件不满足（rc=6）"; return 1; fi
  if [ "$num" = 5 ]; then log "R7 门：档案口径不符（rc=5，详见上面 [R7] 行）"; return 1; fi
  [ "$num" != 0 ] && { log "R7 门：**读数异常 rc=$num** ⇒ 按不满足处理（这不是数值不达标，先修脚本再谈上板）"; return 1; }
  python3 "$P/tools/score_run.py" --need 6 --clocks-csv "$P/runs31/clocks/gpu4.csv" "${dirs[@]}" \
    >"$P/runs31/k52probe_1225/p5_score.txt" 2>&1
  local s=$?
  [ "$s" != 0 ] && { log "R7 门：score_run --need 6 rc=$s（详见 runs31/k52probe_1225/p5_score.txt）"; return 1; }
  python3 "$P/tools/check_golden_run.py" --clocks-csv "$P/runs31/clocks/gpu4.csv" \
    "$P/runs31/${GATE_GOLD:-zG50c69_g1}" >"$P/runs31/k52probe_1225/p5_golden.txt" 2>&1
  local g=$?
  [ "$g" != 0 ] && { log "R7 门：golden rc=$g（详见 runs31/k52probe_1225/p5_golden.txt）"; return 1; }
  log "R7 门：C69@K=50 六轮 + golden 全部满足 P5 的\"追加\"条件 ⇒ 准起"
  return 0
}

if [ "${SKIP_P5_GATE:-0}" = 1 ]; then
  log "⚠ 显式 SKIP_P5_GATE=1 ⇒ **跳过 R7/P5 门**；理由：${GATE_REASON:-没写（这行日志本身就是缺陷证据）}"
else
  p5_gate; GRC=$?
  if [ "$GRC" != 0 ]; then
    if [ "$DRY" = 1 ]; then
      log "DRY：R7 门当前 rc=$GRC（棒5 档案还没到手时这是正常的，不代表脚本坏）"
    else
      log "R7 门未过（rc=$GRC）⇒ **不起 K=52**：棒5 的 P5 判据不满足，就不烧这 76 分钟"
      exit 2
    fi
  fi
fi

if [ "$DRY" = 1 ]; then log "DRY=1 ⇒ 演习到此为止：不取锁、不碰调频、不起 bench（0 板窗）"; exit 0; fi

unlock || exit 3
PASS=0
for i in $(seq 1 "$ROUNDS"); do
  tag="${PFX}_p$i"
  log "第 $i/$ROUNDS 轮 $tag 起跑（K=$K）"
  round "$tag"; rc=$?
  readout "$tag"
  # 判分行 = 以 tag 开头那一行（**不能拿 tail -1**：score_run 结尾还有硬门说明与指纹分组两行）
  got=$(python3 "$P/tools/score_run.py" --need 1 --clocks-csv "$P/runs31/clocks/gpu4.csv" \
          "$P/runs31/$tag" 2>&1 | awk -v t="$tag" '$1==t {print $2}' | head -1)
  log "$tag score_run 判定：${got:-没打到判分行（判分器崩了？按不 PASS 记）}"
  if [ "$rc" = 0 ] && [ "$got" = "PASS" ]; then PASS=$((PASS+1)); fi
done
log "两轮里 PASS=$PASS/$ROUNDS ⇒ 正式判定只认下面这条 score_run --need 的 rc"
TAGS=(); for i in $(seq 1 "$ROUNDS"); do TAGS+=("$P/runs31/${PFX}_p$i"); done
python3 "$P/tools/score_run.py" --need "$ROUNDS" --clocks-csv "$P/runs31/clocks/gpu4.csv" \
  "${TAGS[@]}" 2>&1 | tee -a "$OUTLOG"
NEED_RC=${PIPESTATUS[0]}
{
  echo "K=$K 臂=$(basename "$LIB") so=$CUR_A+$CUR_B 轮=$ROUNDS PASS=$PASS/$ROUNDS score_run(--need $ROUNDS) rc=$NEED_RC"
  echo "R4 预言（出数前写）：PDSCH 348~372 / PUSCH1 1208~1274 / PUSCH2 1169~1271；binding 预测=上行"
  echo "R5 决策树（出数前写）：见脚本头；binding=上行⇒ 板窗给 UL 链；binding 不一致或越界⇒灰带只报数"
  echo "本腿只出容量证据；位级要谈 K=$K 交付必须另跑 --enable_ref_check 轮（R6：replay --golden none ⇒ ⑥ 必然未审）"
} > "$VERD" 2>&1
log "VERDICT 落 $VERD（rc=$NEED_RC）；下一步按 R5 走，不在此处自封档位"
exit "$NEED_RC"
