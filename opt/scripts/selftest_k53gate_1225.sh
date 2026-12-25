#!/usr/bin/env bash
# =============================================================================
# selftest_k53gate_1225.sh —— k53probe_1225.sh 的 **G1 门**负例自检（合成档案，**0 板窗**，不碰 GPU）
#
# 为什么专门给这道门写自检：G1 是"K=52 没站住就不许烧 76 分钟板时"的唯一拦网，而它的上一代（k52probe 的 R7）
# 一次自检就抓出两枚**静默放行**（`$?` 拿到 tee 的 0 / 读数行格式串顺序写反崩掉被念成"不达标"）——见 §5.5.37。
# 所以这一代从第一天就带着：① 数值不达标必须拦且**不许继续往下走**；② **读数异常不许冒充"数值不达标"**。
#
# 已知缺口（不许当作"正向路径也验过"）：**"准起"之后真跑 bench 那条路没有造**——
# 要把 GPU 守卫、so_attr、时钟流水全造真就变成造假档案，风险比收益大。
# 正向只能靠板上首棒 G1 那行"准起"日志，届时原样贴出来。
#
# 用法：bash opt/scripts/selftest_k53gate_1225.sh        （WORK=… 可指定落盘处）
# 退出码：0=全部断言通过；1=有 FAIL；2=前置缺失
# =============================================================================
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/k53probe_1225.sh
[ -f "$SRC" ] || { echo "缺 $SRC"; exit 2; }
WORK=${WORK:-$HOME/wzong/workspace/airan/optwork/selftest_k53gate_$(date -u +%m%d_%H%M%S)}
P=$WORK/airan
mkdir -p "$P/runs31/clocks" "$P/tools" "$P/cmcc" "$P/libs_arm/C69onf13"
cp "$HERE/score_run.py" "$HERE/check_golden_run.py" "$P/tools/" 2>/dev/null || { echo "缺 score_run.py/check_golden_run.py"; exit 2; }
: > "$P/runs31/clocks/gpu4.csv"
printf 'stub: 不是真配置，只为了让脚本的"缺件检查"走过去\n' > "$P/cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml"
: > "$P/tools/run31.sh"
: > "$P/libs_arm/C69onf13/libcuphy.so"
: > "$P/libs_arm/C69onf13/libcuphy_ldpc.so"
md5_() { md5sum "$1" | awk '{print substr($1,1,8)}'; }
WANT_SO="$(md5_ "$P/libs_arm/C69onf13/libcuphy.so")+$(md5_ "$P/libs_arm/C69onf13/libcuphy_ldpc.so")"
GPU_ID=${GPU_ID:-0}
HAVE_UUID=$(nvidia-smi -i "$GPU_ID" --query-gpu=uuid --format=csv,noheader 2>/dev/null | tr -d " ")
if [ -z "${HAVE_UUID:-}" ]; then
  echo "本机读不到 GPU#$GPU_ID 的 uuid ⇒ **SKIP**（脚本的卡身份门在最前面，造不出到 G1 的路径）"
  echo "这不是 FAIL：门本身没被走到。请在任一有 nvidia-smi 的机器上重跑本自检。"; exit 0
fi

# mk2 <前缀> <PDSCHmax> <PUSCH1max> <PUSCH2max> <PRACHmax> [只造第1轮]
mk2() {
  local pfx=$1 dl=$2 p1=$3 p2=$4 pr=$5 only=${6:-0}
  python3 - "$P/runs31" "$pfx" "$dl" "$p1" "$p2" "$pr" "$only" <<'PY'
import json, os, sys
root, pfx, dl, p1, p2, pr, only = sys.argv[1:8]
n = 1 if only == "1" else 2
for i in range(1, n + 1):
    d = os.path.join(root, "%s_p%d" % (pfx, i)); os.makedirs(d, exist_ok=True)
    v = lambda mx, c: [float(mx) - 6.0 * k for k in range(c - 1)] + [float(mx)]
    json.dump({"testConfig": {"stub": 1}, "53+00": {
        "PDSCH": v(dl, 28), "PUSCH1": v(p1, 4), "PUSCH2": v(p2, 4), "PRACH": v(pr, 4)}},
        open(os.path.join(d, "result.json"), "w"))
    open(os.path.join(d, "summary.txt"), "w").write("stub summary\n")
PY
}
ok=0; bad=0
ck() { if [ "$1" = ok ]; then ok=$((ok+1)); echo "  ok   $2"; else bad=$((bad+1)); echo "  FAIL $2"; fi; }
run_gate() {  # run_gate <K52前缀> <日志文件> [额外 env]
  K52PFX=$1 GPU_ID=$GPU_ID WANT_UUID=$HAVE_UUID WANT_SO=${3:-$WANT_SO} DRY=1 \
  AIRAN_ON_31=$P bash "$SRC" >"$2" 2>&1
  echo $? > "$2.rc"
}

echo "== 案 A：K=52 根本没跑（零枚档案）⇒ 报'无档可判'，不许当成'不达标'也不许当成'达标'"
LOGB=$WORK/A.log; run_gate zK52c69NOTHERE "$LOGB"
grep -q "缺 2 枚 summary.txt ⇒ 无档可判" "$LOGB" && ck ok "A 报'无档可判'" || ck bad "A 日志不符，见 $LOGB"

echo "== 案 B：只跑了 1 轮 ⇒ 仍拦（两轮齐才叫 K=52 站住）"
mk2 zK52c69B 330 1180 1140 345 1
LOGB=$WORK/B.log; run_gate zK52c69B "$LOGB"
grep -q "缺 1 枚 summary.txt" "$LOGB" && ck ok "B 拦在'两轮不齐'" || ck bad "B 日志不符，见 $LOGB"

echo "== 案 C：两轮齐但 PDSCH max=368（余量 +7 < +15）⇒ 拦在数值，且**不许**继续走到 score_run"
mk2 zK52c69C 368 1180 1140 345
LOGC=$WORK/C.log; run_gate zK52c69C "$LOGC"
grep -q "K=52 数值不达标（rc=6）" "$LOGC" && ck ok "C 拦在数值门" || ck bad "C 没拦，见 $LOGC"
! grep -q "score_run --need 2" "$LOGC" && ck ok "C 拦下后没往下走（tee 吞 rc 那枚坑没复发）" || ck bad "C 又被放行到 score_run = tee 复发，见 $LOGC"
grep -q "PDSCH max=368.0" "$LOGC" && grep -q "binding = PDSCH（下行）" "$LOGC" && ck ok "C 读数与 binding 都对（点名 PDSCH/下行）" || ck bad "C 读数不对，见 $LOGC"

echo "== 案 D：档案形状不对（result.json 顶层是 list）⇒ 必须报'读数异常'，**不许**冒充'数值不达标'"
mk2 zK52c69D 330 1180 1140 345
printf '[1, 2, 3]' > "$P/runs31/zK52c69D_p1/result.json"
LOGD=$WORK/D.log; run_gate zK52c69D "$LOGD"
grep -q "读数异常 rc=" "$LOGD" && ck ok "D 报'读数异常'" || ck bad "D 没报读数异常，见 $LOGD"
# ⚠ 断言只钉**判据行的固定前缀**，不抓解释性文字："读数异常"那行自带"这不是数值不达标"，
#    拿裸词去 grep 会自打（本轮真踩：D 案一开始就是这么误判成 FAIL 的）。
! grep -q "数值不达标（rc=6）" "$LOGD" && ck ok "D 没把'脚本崩了'念成'数值不达标'（§5.5.37 那枚红线的回归）" || ck bad "D 把崩溃念成了不达标，见 $LOGD"

echo "== 案 E：数值达标（330/1180/1140/345）⇒ 放行到 score_run，由 score_run 决定（存根档案没守卫/指纹 ⇒ 必然不 PASS）"
mk2 zK52c69E 330 1180 1140 345
LOGE=$WORK/E.log; run_gate zK52c69E "$LOGE"
grep -q "数值不达标（rc=6）" "$LOGE" && ck bad "E 不该停在数值门" || ck ok "E 过了数值门"
grep -q "G1 门：score_run --need 2 rc=[1-9]" "$LOGE" && ck ok "E 被 score_run 拦下（门不靠我手写数字）" || ck bad "E 没被 score_run 拦下，见 $LOGE"

echo "== 案 F：串臂（so md5 不符）⇒ 在 G1 之前就 exit 2，连门都不该进"
LOGF=$WORK/F.log; run_gate zK52c69E "$LOGF" deadbeef+deadbeef
rc=$(cat "$LOGF.rc")
{ [ "$rc" = 2 ] && ! grep -q "G1 门" "$LOGF"; } && ck ok "F 先被臂门挡下（rc=2，没进 G1）" || ck bad "F rc=$rc，见 $LOGF"

echo "== 案 G：把脚本顶上的 pipefail 去掉（模拟将来有人动 set 行）⇒ 门必须**照样**拦在数值"
GMUT=$WORK/k53probe_no_pipefail.sh
sed 's/^set -uo pipefail$/set -uo /' "$SRC" > "$GMUT"
if grep -q "^set -uo pipefail$" "$GMUT"; then ck bad "G 变异没生效（set 行没被改掉）"; else
  mk2 zK52c69G 368 1180 1140 345
  LOGG=$WORK/G.log
  K52PFX=zK52c69G GPU_ID=$GPU_ID WANT_UUID=$HAVE_UUID WANT_SO=$WANT_SO DRY=1 AIRAN_ON_31=$P bash "$GMUT" >"$LOGG" 2>&1
  grep -q "数值不达标（rc=6）" "$LOGG" && ck ok "G 没有 pipefail 也照样拦（rc 取法与 shell 选项无关）" || ck bad "G 静默放行 = 门还在依赖 pipefail，见 $LOGG"
fi

echo "== 案 H：**非 DRY 那条全流程**（MOCK=1 + FORCE_GATE=1 ⇒ 不取锁/不碰调频/不起 bench）不许炸"
mk2 zK53c69H 330 1180 1140 345
LOGH=$WORK/H.log; RCH=$WORK/H.rc
# ⚠ LC_ALL=C：bash 的报错文字跟着 locale 走（本机是中文），只 grep 英文等于没检
PFX=zK53c69H MOCK=1 FORCE_GATE=1 GATE_REASON="selftest H 案（合成档案，只为走通非 DRY 路径）" LC_ALL=C \
  GPU_ID=$GPU_ID WANT_UUID=$HAVE_UUID WANT_SO=$WANT_SO AIRAN_ON_31=$P bash "$SRC" >"$LOGH" 2>&1
echo $? > "$RCH"
if grep -qE "can only be used in a function|只能在函数中使用|unbound variable|未绑定的变量|syntax error|语法错误" "$LOGH"; then
  ck bad "H 全流程炸了（shell 层错误），见 $LOGH"
else
  ck ok "H 全流程没有 shell 层错误（函数体外 local 那枚只在真跑路径上现形的坑被这条路盖住）"
fi
grep -q "显式 FORCE_GATE=1" "$LOGH" && grep -q "理由：selftest H" "$LOGH" && ck ok "H 走的是显式跳门那条路，且理由被打进日志" || ck bad "H 没打出 FORCE_GATE 警告，见 $LOGH"
grep -q "拒绝覆盖已到手档案" "$LOGH" && ck ok "H 撞到'已有档案拒覆盖'那道保护" || ck bad "H 没走拒覆盖分支，见 $LOGH"
[ -s "$P/runs31/k53probe_1225/VERDICT" ] && ck ok "H 的 VERDICT 落盘（含 PASS=n/2 与出数前写死的预言原文）" || ck bad "H 没有 VERDICT，见 $LOGH"
[ "$(cat "$RCH")" != 0 ] && ck ok "H 最终以非 0 收场（存根档案判分器不可能给 PASS ⇒ 门不靠我手写数字）" || ck bad "H 竟然 rc=0 ⇒ 判分器被绕过了，见 $LOGH"

echo "自检 $ok/$((ok+bad))$([ "$bad" != 0 ] && echo '  ← 有 FAIL，别把 K=53 交出去')"
echo "  合成档案留在 $WORK（不删，便于复查）"
[ "$bad" = 0 ]
