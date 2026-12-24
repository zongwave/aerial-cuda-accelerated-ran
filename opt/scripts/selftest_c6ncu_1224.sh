#!/usr/bin/env bash
# selftest_c6ncu_1224.sh —— c6ncu_1224.sh 的**沙盒自检**（0 板窗、0 GPU，只验编排与落档逻辑）
# 验六件事（任何一条与预期不符 = 自检失败，宁可不排板）：
#   a BASE 缺失            ⇒ rc=2 不起
#   b 臂库缺失             ⇒ 跳过，不产生 GATE_VERDICT
#   c 门 rc=0              ⇒ verdict=PASS
#   d 门 rc=5              ⇒ verdict=INCONCLUSIVE（**不许**被读成过）
#   e 门 rc=1              ⇒ verdict=DEAD
#   f GATE_VERDICT 内容     ⇒ 判据参数与预测值都在档里（下游只读这一枚文件，不能靠 grep 人话）
# 实现口径：AIRAN_ON_31 指向 optwork 下的临时树；GPU_ID=99 让锁文件落到 /tmp/gpu99.flock（空锁，不碰 gpu4）；
#           MAXWAIT_H=0 ⇒ 空窗判定立刻通过（flock -n 试三次各 sleep 10 ⇒ 每臂约 30s，是自检唯一的时间成本）。
set -uo pipefail
NEVER="__selftest_never_busy_9x__"   # 沙盒里不许看宿主机在跑什么：空场是自检的前提
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BASE_TMP=${SELFTEST_ROOT:-$HOME/wzong/workspace/airan/optwork}   # 约定：代码/树不放 /tmp（锁与心跳除外）
mkdir -p "$BASE_TMP"
T=$(mktemp -d "$BASE_TMP/selftest_c6.XXXXXX")   # 自检自己的临时树，跑完删
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/tools" "$T/runs31/ncu_dl_1223/fused_dl_rm_and_modulation" "$T/libs/C6"
cp "$SRC/c6ncu_1224.sh" "$SRC/waitmark_1224.sh" "$T/tools/" 2>/dev/null || { echo "缺 c6ncu/waitmark 源文件"; exit 1; }
echo dummy > "$T/runs31/ncu_dl_1223/fused_dl_rm_and_modulation/sol_raw.csv"
echo dummy > "$T/libs/C6/libcuphy_ldpc.so"; echo dummy > "$T/libs/C6/libcuphy.so"
cat > "$T/tools/ncu_ul_1223.sh" <<'STUB'
#!/bin/bash
echo "STUB ncu_ul LIBDIR=${LIBDIR:-} OUT_DIR=${OUT_DIR:-}"
STUB
cat > "$T/tools/ncu_gate_1224.py" <<'STUB'
#!/usr/bin/env python3
import os, sys
print("STUB gate argv=", " ".join(sys.argv[1:]))
print("JSON {\"stub\": true}")
sys.exit(int(os.environ.get("GATE_RC", "0")))
STUB
chmod +x "$T/tools/ncu_ul_1223.sh" "$T/tools/ncu_gate_1224.py"
run() { AIRAN_ON_31=$T GPU_ID=99 MAXWAIT_H=1 WIN_SLACK=1 UPSTREAM="" PATT_BUSY="$NEVER" GATE_RC="$1" ARMS="$2" bash "$T/tools/c6ncu_1224.sh" >/dev/null 2>&1; }
fails=0
chk() { if [ "$2" = "$3" ]; then echo "  ok   $1（$2）"; else echo "  FAIL $1：得到 [$2] 期望 [$3]"; fails=$((fails+1)); fi; }

echo "[a] BASE 缺失 ⇒ rc=2"
mv "$T/runs31/ncu_dl_1223/fused_dl_rm_and_modulation/sol_raw.csv" "$T/hidden.csv"
AIRAN_ON_31=$T GPU_ID=99 MAXWAIT_H=1 WIN_SLACK=1 PATT_BUSY="$NEVER" bash "$T/tools/c6ncu_1224.sh" >/dev/null 2>&1; chk "a 退出码" "$?" "2"
mv "$T/hidden.csv" "$T/runs31/ncu_dl_1223/fused_dl_rm_and_modulation/sol_raw.csv"

echo "[b] 臂库缺失 ⇒ 跳过且不留判定档"
mv "$T/libs/C6/libcuphy_ldpc.so" "$T/libs/hidden.so"
run 0 c6; chk "b 无 GATE_VERDICT" "$([ -f "$T/runs31/ncu_dl_c6/GATE_VERDICT" ] && echo yes || echo no)" "no"
mv "$T/libs/hidden.so" "$T/libs/C6/libcuphy_ldpc.so"

for rc in 0 5 1; do
  exp=$([ "$rc" = 0 ] && echo PASS || { [ "$rc" = 5 ] && echo INCONCLUSIVE_launch不足 || echo DEAD; })
  rm -f "$T/runs31/ncu_dl_c6/GATE_VERDICT"
  echo "[$rc] 门 rc=$rc ⇒ $exp"
  run "$rc" c6
  got=$(sed -n 's/^verdict=//p' "$T/runs31/ncu_dl_c6/GATE_VERDICT" 2>/dev/null)
  chk "rc=$rc verdict" "$got" "$exp"
  chk "rc=$rc 记录 rc=" "$(sed -n 's/^rc=//p' "$T/runs31/ncu_dl_c6/GATE_VERDICT")" "$rc"
done
echo "[f] 判定档带判据与预测"
run 0 c6
chk "f 有 args 行" "$(grep -c '^args=--max-inst-ratio 0.96' "$T/runs31/ncu_dl_c6/GATE_VERDICT")" "1"
chk "f 有预测行" "$(grep -c '^pred_inst_ratio=0.931' "$T/runs31/ncu_dl_c6/GATE_VERDICT")" "1"
chk "f 库 md5 行" "$(grep -c '^lib_ldpc_md5=' "$T/runs31/ncu_dl_c6/GATE_VERDICT")" "1"
echo "[g] 空场 ⇒ IDLE；ssh/setsid 启动器壳带脚本名 ⇒ 仍 IDLE"
cat > "$T/tools/busy_probe.sh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
source "$WM_SRC"
if others_busy_marked "${PROBE_PATT:-tprobe_9x1224}"; then echo BUSY; else echo IDLE; fi
STUB
chmod +x "$T/tools/busy_probe.sh"
cat > "$T/tprobe_9x1224_chain.sh" <<'CH'
#!/usr/bin/env bash
bash "$PROBE"
CH
chmod +x "$T/tprobe_9x1224_chain.sh"
probe() { WM_SRC="$T/tools/waitmark_1224.sh" PROBE="$T/tools/busy_probe.sh" bash "$T/tools/busy_probe.sh" 2>/dev/null | tail -1; }
chk "g0 空场" "$(probe)" "IDLE"
bash -c 'exec -a "setsid nohup bash tools/tprobe_9x1224.sh" sleep 15' >/dev/null 2>&1 &
LAUNCH=$!; sleep 1
chk "g 启动器壳（孤儿 bash -c 同类）不算占卡" "$(probe)" "IDLE"
kill $LAUNCH 2>/dev/null

echo "[h] 真在跑的兄弟（命令行带脚本名、无心跳）⇒ 必须仍判忙（负对照：别把眼睛修瞎）"
bash -c 'exec -a "bash tools/tprobe_9x1224.sh" sleep 15' >/dev/null 2>&1 &
WORKER=$!; sleep 1
chk "h 真兄弟仍判忙" "$(probe)" "BUSY"
kill $WORKER 2>/dev/null

echo "[i] 祖先的命令行里带脚本名（bash -c -> setsid -> bash 套链的常态）⇒ 不算别人占卡"
WM_SRC="$T/tools/waitmark_1224.sh" PROBE="$T/tools/busy_probe.sh" bash "$T/tprobe_9x1224_chain.sh" >"$T/anc.out" 2>/dev/null
chk "i 祖先不算忙" "$(tail -1 "$T/anc.out")" "IDLE"

echo "==== selftest_c6ncu: $([ $fails = 0 ] && echo PASS || echo "FAIL($fails)") ===="
exit $fails
