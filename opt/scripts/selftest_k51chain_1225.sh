#!/bin/bash
# =============================================================================
# selftest_k51chain_1225.sh —— k51chain_1225.sh 的沙盒自检（**不碰 GPU、不碰板档案**）
#
# 要钉住的三条（都是"错了就白烧 4h 板窗"的那类）：
#   T1 位级判死 ⇒ 该臂的 K=51 容量腿**必须不跑**（P4 位级先于性能）。
#      这是真 bug 的回归位：老写法 ${STAGES// k51_c9 / } 在名单以该 token 收尾时替换落空，
#      于是 golden 判死之后 zK51c9_r1 照跑 —— 拿没过位级的 kernel 去量容量，整批作废。
#   T2 位级过关 ⇒ 容量腿照跑，且每轮都走 run31.sh cap（tag 前缀对、K 对）。
#   T3 目标 tag 已有 summary.txt ⇒ **拒绝覆盖**，且一次 bench 都不起。
#
# 工装全在 $HOME/wzong/workspace/airan/optwork 下（/tmp 不放代码），跑完删掉自己的树。
# 用法：bash opt/scripts/selftest_k51chain_1225.sh     ⇒ 全过 rc=0
#       KEEP_SANDBOX=1 bash ...                        ⇒ 留档案排查
# =============================================================================
set -uo pipefail
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CHAIN=$REPO/opt/scripts/k51chain_1225.sh
ROOT=${ROOT:-$HOME/wzong/workspace/airan/optwork/k51selftest_1225}
FAIL=0
CHAINLOG=$ROOT/runs31/k51chain_1225.log   # 链自己的看板日志（OUTLOG 的算法与此一致）
[ -f "$CHAIN" ] || { echo "缺 $CHAIN"; exit 2; }

say() { echo "[ST] $*"; }
chk() { # chk <用例名> <条件 rc>
  if [ "$2" = 0 ]; then say "PASS  $1"; else say "FAIL  $1"; FAIL=$((FAIL+1)); fi
}

fresh() { # 造一棵假的 $P（tools 全是桩）
  python3 -c 'import os,shutil,sys
t=sys.argv[1]
shutil.rmtree(t, ignore_errors=True) if os.path.isdir(t) else None
for d in ("runs31","logs","tools","bin","cmcc","libs/A","libs/B","libs/C"):
    os.makedirs(os.path.join(t,d), exist_ok=True)' "$ROOT"
  cp "$CHAIN" "$ROOT/tools/k51chain_1225.sh"
  # 冻结配置的桩：只要非空即可（脚本只 [ -s ]）
  printf 'cells: 50  # 沙盒假配置\n' > "$ROOT/cmcc/fake.yaml"
  for a in A B C; do printf 'fake-so\n' > "$ROOT/libs/$a/libcuphy.so"; printf 'fake-ldpc\n' > "$ROOT/libs/$a/libcuphy_ldpc.so"; done

  # ---- 桩：run31.sh —— 把调用记进 calls.txt；golden 轮的 rc 由 GOLDEN_RC 决定 ----
  cat > "$ROOT/tools/run31.sh" <<'STUB'
#!/bin/bash
mode=$1; K=$3; tag=$4
echo "$mode K=$K tag=$tag lib=$(basename "${5:-none}")" >> "$SBX_CALLS"
out="$SBX_P/runs31/$tag"; mkdir -p "$out"; : > "$out/.stamp"
if [ "$mode" = "golden" ]; then
  [ "${GOLDEN_RC:-0}" = 0 ] || { echo "golden 位级失配（沙盒注入）" > "$out/run.log"; exit "$GOLDEN_RC"; }
fi
printf '%s | ldpc=deadbeef | PUSCH1 n=4 med 1133.3/max 1150.0(+100.0) | PUSCH2 n=4 med 1099.1/max 1139.8(+110.2) | PRACH n=4 med 308.7/max 327.7(+868.3) | PDSCH n=28 med 325.1/max 347.1(+27.9) || 最差余量 +27.9µs PASS ||\n' "$tag" > "$out/summary.txt"
exit 0
STUB
  # ---- 桩：判分器 —— rc 由 SCORE_RC / GOLDEN_RC 决定 ----
  cat > "$ROOT/tools/check_golden_run.py" <<'STUB'
import os, sys
sys.exit(int(os.environ.get("GOLDEN_RC", "0")))
STUB
  cat > "$ROOT/tools/score_run.py" <<'STUB'
import os, sys
print("沙盒评分（伪造）")
with open(os.environ["SBX_CALLS"], "a") as f:
    f.write("score n_runs=%d\n" % (len(sys.argv) - 2))   # 减掉解释器与 --need 两枚
sys.exit(int(os.environ.get("SCORE_RC", "0")))
STUB
  # ---- 桩：nvidia-smi / sudo（脚本收尾要 -rgc、每轮要读 clocks.sm）----
  cat > "$ROOT/bin/nvidia-smi" <<'STUB'
#!/bin/bash
echo 2520
STUB
  cat > "$ROOT/bin/sudo" <<'STUB'
#!/bin/bash
exec "$@"
STUB
  chmod +x "$ROOT/tools/run31.sh" "$ROOT/bin/nvidia-smi" "$ROOT/bin/sudo"
}

run_case() { # run_case <STAGES> <GOLDEN_RC> <SCORE_RC>
  : > "$ROOT/calls.txt"
  CHAINLOG=$ROOT/runs31/k51chain_1225.log \
  SBX_P=$ROOT SBX_CALLS=$ROOT/calls.txt \
  AIRAN_ON_31=$ROOT GPU_ID=99 K=51 ROUNDS=2 MAXWAIT_H=1 SETTLE=1 \
  STAGES="$1" GOLDEN_RC="$2" SCORE_RC="$3" \
  YAML=$ROOT/cmcc/fake.yaml LIBF13=$ROOT/libs/A LIBC9=$ROOT/libs/B LIBC69=$ROOT/libs/C \
  BENCHDIR=$ROOT PATH="$ROOT/bin:$PATH" LOCKF=$ROOT/fake.lock \
    bash "$ROOT/tools/k51chain_1225.sh" > "$ROOT/case.log" 2>&1
  RC=$?; echo "$RC" > "$ROOT/case.rc"; return 0
}

echo "=== 沙盒：$ROOT ==="

# ---------------- T1：位级判死 ⇒ 容量腿必须不跑 ----------------
fresh; run_case "g50_c9 k51_c9" 1 0
grep -q "tag=zG50c9_g1" "$ROOT/calls.txt"; chk "T1a 位级轮确实跑了" $?
if grep -q "zK51c9" "$ROOT/calls.txt"; then chk "T1b 位级判死后 K51 容量腿**不许**跑（实际跑了！）" 1
else chk "T1b 位级判死后 K51 容量腿不跑" 0; fi
grep -q "STAGES 摘掉 k51_c9" "$ROOT/case.log"; chk "T1c 日志里有'摘掉 k51_c9'这句（不是静默跳过）" $?

# ---------------- T2：位级过关 ⇒ 容量腿照跑 ----------------
fresh; run_case "g50_c9 k51_c9" 0 0
grep -q "tag=zG50c9_g1" "$ROOT/calls.txt"; chk "T2a 位级轮跑过" $?
grep -q "cap K=51 tag=zK51c9_r1" "$ROOT/calls.txt"; chk "T2b 位级过关 ⇒ K51 容量腿起跑（K 与 tag 对）" $?
grep -q "\[P5\] zK51c9_r1: PUSCH1" "$ROOT/case.log"; chk "T2c P5 断点摘录真的产出了四链余量" $?
grep -q "断点候选 = PDSCH" "$ROOT/case.log"; chk "T2d P5 认出的断点 = PDSCH（最差 +27.9）" $?

# ---------------- T3：已有 summary ⇒ 拒覆盖不挡后面的轮 ----------------
#   SCORE_RC=1 ⇒ 判分没过门 ⇒ 循环应当继续到 r2（这才是"拒覆盖不等于整段趴窝"）
fresh; mkdir -p "$ROOT/runs31/zK51f13_r1"; printf 'old\n' > "$ROOT/runs31/zK51f13_r1/summary.txt"
run_case "k51_f13" 0 1
if grep -q "cap K=51 tag=zK51f13_r1" "$ROOT/calls.txt"; then chk "T3a 已到手档案不许被覆盖（实际起了 bench！）" 1
else chk "T3a 已到手档案 ⇒ 一次 bench 都不起" 0; fi
grep -q "拒绝覆盖" "$CHAINLOG"; chk "T3b 链自己的看板日志里写了拒绝覆盖（console 流被 | cat 吞掉是已知的，不算丢证据）" $?
grep -q "cap K=51 tag=zK51f13_r2" "$ROOT/calls.txt"; chk "T3c 后续轮 r2 照常跑" $?
grep -q "^old$" "$ROOT/runs31/zK51f13_r1/summary.txt"; chk "T3d 旧档案内容逐字未动" $?

# ---------------- T5：判分已达阈值 ⇒ 提前收摊，不多烧板窗 ----------------
fresh; run_case "k51_f13" 0 0
grep -q "cap K=51 tag=zK51f13_r1" "$ROOT/calls.txt"; chk "T5a 第 1 轮跑了" $?
if grep -q "cap K=51 tag=zK51f13_r2" "$ROOT/calls.txt"; then chk "T5b rc=0 之后不许再烧第 2 轮（实际又跑了！）" 1
else chk "T5b rc=0 ⇒ 提前收摊" 0; fi
[ "$(grep -c '^score ' "$ROOT/calls.txt")" = 1 ]; chk "T5c 只判了一次分（每轮判一次，不是最后判一次）" $?

# ---------------- T4：工装缺失 ⇒ 退出码要和"候选没过门"分开 ----------------
fresh
python3 -c 'import os,sys; os.remove(sys.argv[1])' "$ROOT/tools/run31.sh"
run_case "k51_f13" 0 0
RC=$(cat "$ROOT/case.rc")
[ "$RC" = 2 ]; chk "T4 缺 run31.sh ⇒ rc=2（用法错），不是被误判成'没达标'（实得 rc=$RC）" $?

# ---------------- T6：P6 腿 k50_f13s ⇒ 必须跑在 K=50、tag 前缀对、且不重跑 golden ----------------
fresh; run_case "k50_f13s" 0 1
ROUNDS50_SEE=$(grep -c "cap K=50 tag=zK50f13s_r" "$ROOT/calls.txt")
[ "$ROUNDS50_SEE" -ge 1 ]; chk "T6a k50_f13s 确实起了容量轮（实得 $ROUNDS50_SEE 轮）" $?
if grep -q "cap K=51 tag=zK50f13s" "$ROOT/calls.txt"; then chk "T6b 外层 K=51 也不许把这条腿带到 K=51 上（实际跑了 K=51！）" 1
else chk "T6b 外层 K=51 ⇒ 该腿仍钉在 K=50" 0; fi
if grep -q "golden" "$ROOT/calls.txt"; then chk "T6c 本腿不重跑 golden（位级已由 zG50* 背书，再跑是白烧板窗）" 1
else chk "T6c 本腿不起 golden 轮" 0; fi
grep -q "score n_runs=2" "$ROOT/calls.txt"; chk "T6d 判分器被叫到且轮数累计对（ROUNDS=2 沙盒）" $?
grep -q "run31.sh" "$ROOT/case.log"; chk "T6e 日志里写明了跑分壳 run31.sh 的 md5（交付欠账要能自证是哪只壳）" $?

# ---------------- T7：c50_c9 的防呆回归 ⇒ 忘记设 K=50 也必须跑在 K=50 ----------------
fresh; run_case "c50_c9" 0 1
if grep -q "cap K=51 tag=zE50c9" "$ROOT/calls.txt"; then chk "T7c50 c50_c9 忘了设 K ⇒ 拿 K=51 填 K=50 的档（实际发生了！）" 1
else chk "T7c50 c50_c9 恒跑 K=50（run_at 兜住，不受外层 K=51 影响）" 0; fi
grep -q "本腿临时把 K 定为 50" "$CHAINLOG"; chk "T7b 日志明说了这条腿把 K 定为 50（不是静默改全局）" $?

[ "${KEEP_SANDBOX:-0}" = 1 ] || python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$ROOT"
echo "==== selftest 结果：FAIL=$FAIL ===="
[ "$FAIL" = 0 ] || exit 1
