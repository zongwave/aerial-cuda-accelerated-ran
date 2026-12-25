#!/usr/bin/env bash
# =============================================================================
# selftest_k52gate_1225.sh —— k52probe_1225.sh 的 **R7/P5 门**负例自检（合成档案，**0 板窗**，不碰 GPU）
#
# 为什么专门给这道门写自检：R7 是"棒5 不达标就不许烧 76 分钟板时"的唯一拦网。
# 写它的时候真踩到一枚静默放行——门里的数值判定是 `python … | tee -a $OUTLOG`，
# 后面接 `local num=$?` 拿到的是 **tee 的 0**，Python 那句 SystemExit(6) 被吃掉 ⇒ 数值门形同虚设。
# 所以本自检的**主案**就是那一枚：造一组"PDSCH max=340（应拦下）"的档案，
# 断言日志里出现"数值条件不满足"且**不许出现** score_run 那一行（出现 = 又被 tee 放行了）。
#
# 已知缺口（不许当作"正向路径也验过"）：**"准起"那条正向路径没有造**——
# 要把 GPU 守卫、so_attr、时钟流水全造真就变成造假档案，风险比收益大。
# 正向路径只能靠板上首棒实跑时看 R7 那行"准起"，届时原样贴日志。
#
# 用法：bash opt/scripts/selftest_k52gate_1225.sh        （WORK=… 可指定落盘处）
# 退出码：0=全部断言通过；1=有 FAIL
# =============================================================================
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/k52probe_1225.sh
[ -f "$SRC" ] || { echo "缺 $SRC"; exit 2; }
WORK=${WORK:-$HOME/wzong/workspace/airan/optwork/selftest_k52gate_$(date -u +%m%d_%H%M%S)}
P=$WORK/airan
mkdir -p "$P/runs31/clocks" "$P/tools" "$P/cmcc" "$P/libs_arm/C69onf13"
cp "$HERE/score_run.py" "$HERE/check_golden_run.py" "$P/tools/" 2>/dev/null || { echo "缺 score_run.py/check_golden_run.py"; exit 2; }
: > "$P/runs31/clocks/gpu4.csv"
printf 'stub: 不是真配置，只为了让脚本的"缺件检查"走过去\n' \
  > "$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml"
: > "$P/tools/run31.sh"
: > "$P/libs_arm/C69onf13/libcuphy.so"
: > "$P/libs_arm/C69onf13/libcuphy_ldpc.so"
md5_() { md5sum "$1" | awk '{print substr($1,1,8)}'; }
WANT_SO="$(md5_ "$P/libs_arm/C69onf13/libcuphy.so")+$(md5_ "$P/libs_arm/C69onf13/libcuphy_ldpc.so")"
GPU_ID=${GPU_ID:-0}
HAVE_UUID=$(nvidia-smi -i "$GPU_ID" --query-gpu=uuid --format=csv,noheader 2>/dev/null | tr -d " ")
if [ -z "${HAVE_UUID:-}" ]; then
  echo "本机读不到 GPU#$GPU_ID 的 uuid ⇒ **SKIP**（脚本的卡身份门在最前面，造不出到 R7 的路径）"
  echo "这不是 FAIL：门本身没被走到。请在任一有 nvidia-smi 的机器上重跑本自检。"
  exit 0
fi

# mk6 <前缀> <PDSCHmax> <PUSCH1max> <PUSCH2max> <PRACHmax>
mk6() {
  local pfx=$1 dl=$2 p1=$3 p2=$4 pr=$5
  python3 - "$P/runs31" "$pfx" "$dl" "$p1" "$p2" "$pr" <<'PY'
import json, os, sys
root, pfx, dl, p1, p2, pr = sys.argv[1:7]
dl, p1, p2, pr = float(dl), float(p1), float(p2), float(pr)
for i in range(1, 7):
    d = os.path.join(root, "%s_r%d" % (pfx, i))
    os.makedirs(d, exist_ok=True)
    v = lambda mx, n: [mx - 6.0 * k for k in range(n - 1)] + [mx]
    json.dump({"testConfig": {"stub": 1}, "50+00": {
        "PDSCH": v(dl, 28), "PUSCH1": v(p1, 4), "PUSCH2": v(p2, 4), "PRACH": v(pr, 4)}},
        open(os.path.join(d, "result.json"), "w"))
    open(os.path.join(d, "summary.txt"), "w").write("stub summary\n")
PY
}
ok=0; bad=0
ck() { if [ "$1" = ok ]; then ok=$((ok+1)); echo "  ok   $2"; else bad=$((bad+1)); echo "  FAIL $2"; fi; }

run_gate() {  # run_gate <前缀> <日志文件>
  C69PFX=$1 GPU_ID=$GPU_ID WANT_UUID=$HAVE_UUID WANT_SO=$WANT_SO DRY=1 \
  AIRAN_ON_31=$P WORKDIR_UNUSED=1 bash "$SRC" >"$2" 2>&1
  echo $? >> "$2.rc"
}

echo "== 案 A：PDSCH max=340（>332）⇒ 数值门必须拦住，且**不许**继续走到 score_run"
mk6 zK50c69A 340 1180 1140 345
LOGA=$WORK/A.log; run_gate zK50c69A "$LOGA"
grep -q "数值条件不满足" "$LOGA" && ! grep -q "score_run --need 6" "$LOGA" && ck ok "A 拦下且没往下走（tee 吞 rc 那枚坑已堵）" || ck bad "A 日志不符，见 $LOGA"
grep -q "池化 PDSCH max=340.0" "$LOGA" && ck ok "A 读数正确（池化取六轮最差 340.0）" || ck bad "A 读数不对"
# 回归：余量那一维的格式串顺序曾写反（worst=(名字,余量)）⇒ TypeError ⇒ 门静默变"不满足"，读数全丢
grep -q "最差余量=+35.0 @zK50c69A_r1/PDSCH" "$LOGA" && ck ok "A 余量读数正确（+35.0 且点名到 r1/PDSCH）" || ck bad "A 余量读数不对（格式串顺序？），见 $LOGA"

echo "== 案 B：PDSCH max=330 但最差余量 +30（<+35）⇒ 仍要拦住"
mk6 zK50c69B 330 1220 1140 345
LOGB=$WORK/B.log; run_gate zK50c69B "$LOGB"
grep -q "数值条件不满足" "$LOGB" && ck ok "B 拦在余量这一维" || ck bad "B 没拦，见 $LOGB"

echo "== 案 C：数值两维都过（max=330 余量+45）⇒ 放行到 score_run，由 score_run 决定（存根档案没有守卫/指纹 ⇒ 必然不 PASS）"
mk6 zK50c69C 330 1180 1140 345
LOGC=$WORK/C.log; run_gate zK50c69C "$LOGC"
grep -q "数值条件不满足" "$LOGC" && ck bad "C 不该停在数值门" || ck ok "C 过了数值门"
grep -q "R7 门：score_run --need 6 rc=[1-9]" "$LOGC" && ck ok "C 被 score_run 拦下（存根档案判 NA 是**对的**，门不靠我手写数字）" || ck bad "C 没被 score_run 拦下，见 $LOGC"

echo "== 案 D：档案根本不存在 ⇒ rc=4 无档可判"
LOGD=$WORK/D.log; run_gate zK50c69NOTHERE "$LOGD"
grep -q "缺 6 枚 summary.txt" "$LOGD" && ck ok "D 报'无档可判'（没有把'没档案'当成'不追加'或'追加'）" || ck bad "D 日志不符，见 $LOGD"

echo "== 案 E：串臂（so md5 不符）⇒ 在 R7 之前就 exit 2，连门都不该进"
LOGE=$WORK/E.log
C69PFX=zK50c69A GPU_ID=$GPU_ID WANT_UUID=$HAVE_UUID WANT_SO=deadbeef+deadbeef DRY=1 AIRAN_ON_31=$P bash "$SRC" >"$LOGE" 2>&1
rc=$?
{ [ "$rc" = 2 ] && ! grep -q "R7 门" "$LOGE"; } && ck ok "E 先被臂门挡下（rc=2，没进 R7）" || ck bad "E rc=$rc，见 $LOGE"

echo "== 案 F：把脚本顶上的 pipefail 去掉 ⇒ R7 必须**照样**拦（rc 的取法不许依赖 shell 选项）"
FMUT=$WORK/k52probe_no_pipefail.sh
sed 's/^set -uo pipefail$/set -uo /' "$SRC" > "$FMUT"
if grep -q "^set -uo pipefail$" "$FMUT"; then ck bad "F 变异没生效（set 行没被改掉）"; else
  mk6 zK50c69F 340 1180 1140 345
  LOGF=$WORK/F.log
  C69PFX=zK50c69F GPU_ID=$GPU_ID WANT_UUID=$HAVE_UUID WANT_SO=$WANT_SO DRY=1 AIRAN_ON_31=$P bash "$FMUT" >"$LOGF" 2>&1
  grep -q "数值条件不满足（rc=6）" "$LOGF" && ck ok "F 没有 pipefail 也照样拦" || ck bad "F 静默放行 = R7 还在依赖 pipefail，见 $LOGF"
fi

echo "== 案 G：**非 DRY 那条全流程**（MOCK=1 + SKIP_P5_GATE=1 ⇒ 不取锁/不碰调频/不起 bench）不许炸"
mk6 zK50c69G 330 1180 1140 345
python3 - "$P/runs31" zK52c69G <<'PY'
import json, os, sys
root, pfx = sys.argv[1:3]
for i in (1, 2):
    d = os.path.join(root, "%s_p%d" % (pfx, i)); os.makedirs(d, exist_ok=True)
    v = lambda mx, c: [float(mx) - 6.0 * k for k in range(c - 1)] + [float(mx)]
    json.dump({"testConfig": {"stub": 1}, "52+00": {"PDSCH": v(330, 28), "PUSCH1": v(1180, 4),
               "PUSCH2": v(1140, 4), "PRACH": v(345, 4)}}, open(os.path.join(d, "result.json"), "w"))
PY
LOGG=$WORK/G.log
# ⚠ LC_ALL=C：bash 报错文字跟着 locale 走（本机中文），只 grep 英文等于没检
PFX=zK52c69G ROUNDS=2 SKIP_P5_GATE=1 GATE_REASON="selftest G 案（只为走通非 DRY 路径）" MOCK=1 LC_ALL=C \
  GPU_ID=$GPU_ID WANT_UUID=$HAVE_UUID WANT_SO=$WANT_SO AIRAN_ON_31=$P bash "$SRC" >"$LOGG" 2>&1
grep -qE "can only be used in a function|只能在函数中使用|unbound variable|未绑定的变量|syntax error|语法错误" "$LOGG" \
  && ck bad "G 全流程炸了（shell 层错误），见 $LOGG" || ck ok "G 全流程没有 shell 层错误（真跑路径被这条路盖住）"
grep -q "显式 SKIP_P5_GATE=1" "$LOGG" && grep -q "理由：selftest G" "$LOGG" && ck ok "G 走显式跳门那条路，理由进了日志" || ck bad "G 没打跳门警告，见 $LOGG"
[ -s "$P/runs31/k52probe_1225/VERDICT" ] && ck ok "G 的 VERDICT 落盘（含出数前写死的 R4/R5 原文）" || ck bad "G 没有 VERDICT，见 $LOGG"

echo "自检 $ok/$((ok+bad))$([ "$bad" != 0 ] && echo '  ← 有 FAIL，别把 K=52 交出去')"
echo "  合成档案留在 $WORK（不删，便于复查）"
[ "$bad" = 0 ]
