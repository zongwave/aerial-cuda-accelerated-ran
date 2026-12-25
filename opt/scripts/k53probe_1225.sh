#!/usr/bin/env bash
# =============================================================================
# k53probe_1225.sh —— **K=53 两轮探针**（叠臂 C69onf13，boost），判据在**看到数之前**落盘
#
# 与 k52probe 的关系：这是接力链的**下一棒**，只有 K=52 两轮都 PASS 才准起（G1 门自己重算，不读别人写的结论）。
# 为什么值得花这 76 分钟：**本轮的预言是"它应当 FAIL"**。
#   §5.5.35 的外推说"上行每小区涨 40~78µs、K≈52 先撞 PUSCH1"。如果 K=53 真的在 PUSCH 上断掉，
#   那就是**第一个实测上限点**（"K=52 是上限"从外推变成证据）；如果 K=53 反而 PASS，
#   那就是**外推法被证伪**（斜率在 K>51 段变缓）⇒ 之后只能逐级实测，不许再用两点直线谈上限。
#   两个结果都值钱，所以判据必须现在写死，出数后不许改字。
#
# 预登记判据（**此刻写死**）：
#   G0 口径 = **boost**；yaml 用冻结配置 `pp54_a103_pool92_x_q56s36K50_qH.yaml`（md5 109695bd）**逐字节不动**，
#      K=53 只从命令行给 ⇒ 不新增/不修改任何 CMCC 测试项。本腿**只出容量证据，不出位级**。
#   G1 **前置门**（现场重算 K=52 的档案，不看 k52probe 的日志结论）：`zK52c69_p1,p2` 两枚 summary.txt 齐
#      + 数值读数不崩 + `score_run.py --need 2` rc=0。任一不满足 ⇒ **exit 2 不起**
#      （K=52 已经判死 ⇒ K=51/52 就是上限，再花 76 分钟跑 K=53 是纯浪费）。确要跳过用 FORCE_GATE=1 并写理由。
#   G2 臂 = `libs_arm/C69onf13`（so=89e1ff7c+7206838a）；起棒前实测 md5，**串臂直接 exit 2**。
#   G3 **事前预言**（`opt/tools/pdsch_pos_1225.py` 现算，水位取 C69@K=51 池化 max，斜率借 F13 K50→51 的
#      max 基与 mean 基两端，12-25 14:5x UTC 落盘，**不是拍脑袋**）：
#        `PDSCH`  349~359（门槛 360 ⇒ 预言**仍过**，但只剩贴线）
#        `PUSCH1` **1261~1274**（门槛 1235 ⇒ 预言 **FAIL**）
#        `PUSCH2` 1239~1295（门槛 1235 ⇒ 预言 **FAIL**，比 PUSCH1 更贴线）
#        `PRACH`  402~417（门槛 1181 ⇒ 过）
#      ⇒ **binding 预测 = 上行，且预测两轮都 FAIL**。这是反向预言：蒙对"过不去"比蒙对"过得去"更难。
#   G4 判读（出数前写死）：
#      ① 任一轮 FAIL 且失败链 ∈ {PUSCH1,PUSCH2} ⇒ **预言成立** ⇒ 上限 = K=52（以棒6 两轮 PASS 为准），
#         上限由**上行**决定 ⇒ 下一份板窗给 **UL 链归因**（PUSCH 逐核 vs K=52 同帧差分），**不再磨下行核**；
#      ② 两轮都 PASS ⇒ **预言被推翻**（斜率变缓）⇒ 两点外推作废，追加 K=54 逐级实测；
#      ③ 任一轮 FAIL 且失败链 = PDSCH ⇒ 与 §5.5.34 一致（下行尾部先断）⇒ 回 PDSCH 槽2/槽7；
#      ④ 两轮 binding 不一致 ⇒ 灰带：**只报数，不追加**，交用户裁定。
#   G5 位级：本腿无 K=53 的 golden ⇒ 复算必须 `--golden none`，总判那行**必然**写"未审 ⑥位级同库"，
#      不许把它念成"位级也过了"。
#   G6 复算在本地做：`scp -p` 取档 + `replay_k50_audit_1225.sh --rounds zK53c69_p1,zK53c69_p2 --golden none`。
#
# ⚠ 本脚本的读数门**继承** k52probe 的两枚教训（§5.5.37）：
#   `python … | tee` 之后一律取 `${PIPESTATUS[0]}`；非 0 读数**分三类念**（6=数值不达标 / 5=档案口径不符 /
#   其它=**读数异常**）——"脚本自己崩了"绝不能冒充"数值不达标"。
#
# 用法（.31；板窗一条 FIFO，加棒走 enqueue_1224.sh 接力，不插队）：
#   UPSTREAM="<上一棒 pid>" MAXWAIT_H=20 ENQ_CMD="bash tools/k53probe_1225.sh" \
#     setsid nohup bash tools/enqueue_1224.sh >>runs31/enqueue_1224.log 2>&1 </dev/null &
#   演习（0 板窗）：DRY=1 bash tools/k53probe_1225.sh
# 板时预算：2 × ~38min ≈ **76 分钟**
# =============================================================================
set -uo pipefail
P=${AIRAN_ON_31:-$HOME/wzong/workspace/airan}
GPU_ID=${GPU_ID:-4}
LIB=${LIB:-$P/libs_arm/C69onf13}
YAML=${YAML:-$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml}
K=${K:-53}
ROUNDS=${ROUNDS:-2}
BENCHDIR=${BENCHDIR:-$P/bench_clone}
LOCKF=/tmp/gpu${GPU_ID}.flock
OUTLOG=$P/runs31/k53probe_1225.log
VERD=$P/runs31/k53probe_1225/VERDICT
PFX=${PFX:-zK53c69}
WANT_SO=${WANT_SO:-89e1ff7c+7206838a}
PW=$(cat $HOME/.sudo_pw 2>/dev/null)
DEADLINE=$(( $(date +%s) + ${MAXWAIT_H:-20} * 3600 ))
SETTLE=${SETTLE:-10}
# ⚠ 名单里**不许**出现本脚本自己的名字（pgrep -af 匹配整条 cmdline ⇒ 自匹配＝互等成环）
PATT_BUSY='f13k50_1224\.sh|f13chain_1224\.sh|c69k50cap_1225\.sh|k51chain_1225\.sh|k52probe_1225\.sh|cap_k51_1223\.sh|cubb_gpu_test_bench/cubb_gpu_test_bench|/ncu '
MOCK=${MOCK:-0}   # MOCK=1：走完轮次循环但不取锁/不碰调频/不起 bench（只给 selftest 用；真跑不许带）
DRY=${DRY:-0}
log() { echo "$(date -u +%FT%TZ) [K53] $*" | tee -a "$OUTLOG"; }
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
  echo "$LIB 实测 so=$CUR_A+$CUR_B ≠ 期望 $WANT_SO ⇒ **不起**（串臂的数不可与 C69 各档混比）"; exit 2
fi
mkdir -p "$P/runs31/k53probe_1225"
log "计划：臂 $(basename "$LIB")=$CUR_A+$CUR_B  K=$K  轮=$ROUNDS  tag=${PFX}_p1..p${ROUNDS}  口径=boost"
log "      yaml=$(basename "$YAML")($(md5_ "$YAML")) 壳=run31.sh($(md5_ "$P/tools/run31.sh")) 判分=score_run.py($(md5_ "$P/tools/score_run.py"))"
log "      预登记判据 G0~G6 见脚本头（此刻已落盘，出数后不许改字）"
log "      G3 反向预言：PUSCH1 1261~1274 / PUSCH2 1239~1295（门槛 1235）⇒ **预测两轮都 FAIL 在上行**；PDSCH 349~359 仍过"

# ---- 读数（K=53 轮本身用；也是 K=52 门的读数器）：口径逐条抄 score_run.py ----
# readout <dir>... —— 打印每链 max/余量 + binding；退出码 0=数值过 / 6=不达标 / 5=口径不符 / 其它=异常
# ⚠ rc 的取法：**先把 python 的输出重定向到文件、立刻 $? 取 rc，之后才 tee 进日志**。
#   为什么不写成 `python … | tee` 再 `${PIPESTATUS[0]}`：本函数是**被当成管道元素调用的函数**，
#   调用处那条管道只有一个元素 ⇒ PIPESTATUS[0] = 函数返回值，跟内层 python 没关系；
#   那种写法能不能拿到真 rc 完全取决于脚本顶上的 `pipefail`（实测：去掉 pipefail 就静默放行，见 §5.5.38）。
#   先把 rc 钉死在局部变量里，才既不依赖 pipefail、也不依赖 PIPESTATUS。
readout() {
  local rf="$P/runs31/k53probe_1225/readout_$$.txt"
  python3 - "$@" <<'PY' >"$rf" 2>&1
import json, os, sys
BUD = {"PDSCH": 375.0, "PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0}
N = {"PDSCH": 28, "PUSCH1": 4, "PUSCH2": 4, "PRACH": 4}
NEED = float(os.environ.get("GATE_MARGIN", "15.0"))
pooled, worst, bad = {}, None, []
for d in sys.argv[1:]:
    try:
        j = json.load(open(os.path.join(d, "result.json")))
    except Exception as e:
        bad.append("%s 读不动(%s)" % (os.path.basename(d), e)); continue
    if not isinstance(j, dict):
        # 故意**不**兜住：JSON 顶层不是对象 = 档案不是我认识的档案 ⇒ 让它抛，
        # 由调用方按"读数异常"报，而不是混进"数值不达标"（§5.5.37 那枚坑的回归点）
        raise TypeError("result.json 顶层不是对象：%s" % type(j).__name__)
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
        mx = max(a); mg = BUD[ch] - mx
        pooled[ch] = mx if ch not in pooled else max(pooled[ch], mx)
        if worst is None or mg < worst[1]:
            worst = (os.path.basename(d) + "/" + ch, mg)
if bad:
    print("[RD] 档案口径问题：%s" % "; ".join(bad[:6])); raise SystemExit(5)
if not pooled:
    print("[RD] 一条链都没读到数 ⇒ 无读数"); raise SystemExit(5)
parts = ["%s max=%.1f 余量%+.1f" % (c, pooled[c], BUD[c] - pooled[c]) for c in ("PDSCH", "PUSCH1", "PUSCH2", "PRACH") if c in pooled]
print("[RD] 池化：%s ｜ 最差 %+.1f @%s（门槛 +%.0fµs）"
      % (" | ".join(parts), worst[1], worst[0], NEED))
side = "上行" if worst[0].split("/")[-1].startswith("PUSCH") else ("下行" if worst[0].split("/")[-1] == "PDSCH" else "PRACH")
print("[RD] binding = %s（%s）" % (worst[0].split("/")[-1], side))
ok = all((BUD[c] - pooled[c]) >= NEED for c in pooled) and len(pooled) == 4
raise SystemExit(0 if ok else 6)
PY
  local rc=$?
  tee -a "$OUTLOG" < "$rf"
  return "$rc"
}

# ---- G1：K=52 前置门（现场重算，不读 k52probe 写的任何结论） ----
k52_gate() {
  local pfx=${K52PFX:-zK52c69} i tag dir miss=0
  local dirs=()
  for i in 1 2; do tag="${pfx}_p$i"; dir="$P/runs31/$tag"; [ -s "$dir/summary.txt" ] || miss=$((miss+1)); dirs+=("$dir"); done
  if [ "$miss" != 0 ]; then log "G1 门：$pfx 两轮里缺 $miss 枚 summary.txt ⇒ 无档可判（K=52 还没跑或没跑完）"; return 4; fi
  GATE_MARGIN=15.0 readout "${dirs[@]}"; local num=$?   # readout 内部已把 rc 钉死，这里拿到的是真 rc
  if [ "$num" = 6 ]; then log "G1 门：K=52 数值不达标（rc=6）⇒ K=52 判死 ⇒ **不起 K=53**"; return 1; fi
  if [ "$num" = 5 ]; then log "G1 门：K=52 档案口径不符（rc=5）⇒ 先修档案/口径，**不起 K=53**"; return 1; fi
  [ "$num" != 0 ] && { log "G1 门：**读数异常 rc=$num** ⇒ 按不满足处理（这不是数值不达标，先修脚本再谈上板）"; return 1; }
  python3 "$P/tools/score_run.py" --need 2 --clocks-csv "$P/runs31/clocks/gpu4.csv" "${dirs[@]}" \
    >"$P/runs31/k53probe_1225/g1_score.txt" 2>&1
  local s=$?
  [ "$s" != 0 ] && { log "G1 门：score_run --need 2 rc=$s（详见 runs31/k53probe_1225/g1_score.txt）⇒ 不起"; return 1; }
  log "G1 门：K=52 两轮读数达标且 score_run 判 PASS ⇒ 准起 K=$K"
  return 0
}

if [ "${FORCE_GATE:-0}" = 1 ]; then
  log "⚠ 显式 FORCE_GATE=1 ⇒ **跳过 G1**；理由：${GATE_REASON:-没写（这行日志本身就是缺陷证据）}"
else
  k52_gate; GRC=$?
  if [ "$GRC" != 0 ]; then
    if [ "$DRY" = 1 ]; then log "DRY：G1 门当前 rc=$GRC（K=52 档案还没到手时这是正常的，不代表脚本坏）"
    else log "G1 门未过（rc=$GRC）⇒ **不起 K=$K**：K=52 没站住，就不烧这 76 分钟"; exit 2; fi
  fi
fi
if [ "$DRY" = 1 ]; then log "DRY=1 ⇒ 演习到此为止：不取锁、不碰调频、不起 bench（0 板窗）"; exit 0; fi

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

unlock || exit 3
PASS=0
for i in $(seq 1 "$ROUNDS"); do
  tag="${PFX}_p$i"
  log "第 $i/$ROUNDS 轮 $tag 起跑（K=$K）"
  round "$tag"; rc=$?
  GATE_MARGIN=15.0 readout "$P/runs31/$tag"; rrcc=$?   # ⚠ 这里在**函数体外**，写 `local` 会 "can only be used in a function" ⇒ rrcc 变未绑定 ⇒ set -u 直接退出（DRY 演习走不到这行，12-25 差点带到夜里）
  [ "$rrcc" != 0 ] && log "本轮读数 rc=$rrcc（6=不达标 / 5=口径不符 / 其它=读数异常）"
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
  echo "G3 反向预言（出数前写）：PUSCH1 1261~1274 / PUSCH2 1239~1295（门槛 1235）⇒ 预测 FAIL 在上行；PDSCH 349~359 仍过"
  echo "G4 判读（出数前写）：FAIL 在 PUSCH ⇒ 上限=K52、板窗给 UL 链；两轮 PASS ⇒ 外推作废、追 K=54；FAIL 在 PDSCH ⇒ 回槽2/槽7；binding 不一致 ⇒ 灰带只报数"
  echo "本腿只出容量证据（G5：K=$K 无 golden ⇒ replay --golden none ⇒ ⑥ 必然未审）"
} > "$VERD" 2>&1
log "VERDICT 落 $VERD（rc=$NEED_RC）；按 G4 走，不在此处自封档位"
exit "$NEED_RC"
