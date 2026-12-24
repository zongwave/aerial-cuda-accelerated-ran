#!/usr/bin/env bash
# selftest_c9ncu_1224.sh —— c9ncu_1224.sh 的沙盒自检（**0 板窗、0 GPU**，只验编排与落档逻辑）
# 验六件事（任一条与预期不符 = 自检失败，宁可不排板）：
#   a 基线臂 libs/F13 缺失      ⇒ rc=2 不起（没有对照就没有归因）
#   b 候选臂 libs/C9onf13 缺失  ⇒ rc=2 且**不留** GATE_VERDICT（半开档案会被下游误读成判定）
#   c 门 rc=0                   ⇒ verdict=PASS_*
#   d 门 rc=5                   ⇒ verdict=INCONCLUSIVE_*（**不许**被读成过）
#   e 门 rc=1                   ⇒ verdict=DEAD_*
#   f GATE_VERDICT 内容         ⇒ 判据参数 / 预测值 / 位级门数字都在档里
#                                  （下游只读这一枚文件，不许靠 grep 人话）
#   g 传给 ncu_gate 的**就是**预登记那串阈值（0.93/95/0.94/no-spill/launch5）——
#     这条防的是"脚本头写着 0.93，命令行手滑写 0.96"这类最阴的自我放水
# 实现口径：AIRAN_ON_31 指到 optwork 下的临时树；GPU_ID=99 让锁落到 /tmp/gpu99.flock（空锁，不碰 gpu4）；
#           WIN_SLACK=1 ⇒ 空窗试探每次只睡 1s（三臂 ≈3s），MAXWAIT_H=1 兜底。
set -uo pipefail
NEVER="__selftest_never_busy_9x__"   # 沙盒里不许看宿主机在跑什么：空场是自检的前提
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BASE_TMP=${SELFTEST_ROOT:-$HOME/wzong/workspace/airan/optwork}   # 约定：代码/树不放 /tmp（锁与心跳除外）
mkdir -p "$BASE_TMP"
T=$(mktemp -d "$BASE_TMP/selftest_c9.XXXXXX")
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/tools" "$T/runs31" "$T/libs/F13" "$T/libs/C9onf13"
cp "$SRC/c9ncu_1224.sh" "$SRC/waitmark_1224.sh" "$T/tools/" 2>/dev/null || { echo "缺 c9ncu/waitmark 源文件"; exit 1; }
for d in F13 C9onf13; do echo dummy > "$T/libs/$d/libcuphy_ldpc.so"; echo dummy > "$T/libs/$d/libcuphy.so"; done
cat > "$T/tools/ncu_ul_1223.sh" <<'STUB'
#!/bin/bash
echo "STUB ncu_ul LIBDIR=${LIBDIR:-} OUT_DIR=${OUT_DIR:-}"
mkdir -p "${OUT_DIR:-.}"; echo "dummy" > "${OUT_DIR:-.}/sol_raw.csv"
STUB
cat > "$T/tools/ncu_gate_1224.py" <<'STUB'
#!/usr/bin/env python3
import os, sys
open(os.environ["GATE_ARGV"], "w").write(" ".join(sys.argv[1:]))
print("STUB gate argv=", " ".join(sys.argv[1:]))
print("JSON {\"stub\": true}")
sys.exit(int(os.environ.get("GATE_RC", "0")))
STUB
chmod +x "$T/tools/ncu_ul_1223.sh" "$T/tools/ncu_gate_1224.py"
GATE_ARGV=$T/gate.argv
run() { AIRAN_ON_31=$T GPU_ID=99 MAXWAIT_H=1 WIN_SLACK=1 UPSTREAM="" PATT_BUSY="$NEVER" \
        GATE_RC="$1" GATE_ARGV="$GATE_ARGV" bash "$T/tools/c9ncu_1224.sh" >/dev/null 2>&1; }
fails=0
chk() { if [ "$2" = "$3" ]; then echo "  ok   $1（$2）"; else echo "  FAIL $1：得到 [$2] 期望 [$3]"; fails=$((fails+1)); fi; }
V="$T/runs31/ncu_dl_c9onf13/GATE_VERDICT"

echo "[a] 基线臂缺失 ⇒ rc=2"
mv "$T/libs/F13/libcuphy_ldpc.so" "$T/hidden_base.so"
AIRAN_ON_31=$T GPU_ID=99 MAXWAIT_H=1 WIN_SLACK=1 PATT_BUSY="$NEVER" bash "$T/tools/c9ncu_1224.sh" >/dev/null 2>&1
chk "a 退出码" "$?" "2"
mv "$T/hidden_base.so" "$T/libs/F13/libcuphy_ldpc.so"

echo "[b] 候选臂缺失 ⇒ rc=2 且不留判定档"
mv "$T/libs/C9onf13/libcuphy_ldpc.so" "$T/hidden_cand.so"
AIRAN_ON_31=$T GPU_ID=99 MAXWAIT_H=1 WIN_SLACK=1 PATT_BUSY="$NEVER" bash "$T/tools/c9ncu_1224.sh" >/dev/null 2>&1
chk "b 退出码" "$?" "2"
chk "b 无 GATE_VERDICT" "$([ -f "$V" ] && echo yes || echo no)" "no"
mv "$T/hidden_cand.so" "$T/libs/C9onf13/libcuphy_ldpc.so"

for rc in 0 5 1; do
  case $rc in
    0) exp="PASS_比F13再省≥7%指令且快≥6%_可谈替换" ;;
    5) exp="INCONCLUSIVE_launch不足_补LC=8重采" ;;
    *) exp="DEAD_不替换F13" ;;
  esac
  python3 -c "import os,sys
try: os.remove(sys.argv[1])
except OSError: pass" "$V"
  echo "[$rc] 门 rc=$rc ⇒ $exp"
  run "$rc"
  chk "rc=$rc verdict" "$(sed -n 's/^verdict=//p' "$V" 2>/dev/null)" "$exp"
  chk "rc=$rc 记录 rc=" "$(sed -n 's/^rc=//p' "$V" 2>/dev/null)" "$rc"
done

echo "[f] 判定档必须自带判据、预测与位级门数字"
run 0
chk "f args 行=预登记那串" "$(grep -c '^args=--max-inst-ratio 0.93 --max-lsu 95 --max-dur-ratio 0.94 --require-no-spill --min-launch 5$' "$V")" "1"
chk "f 预测 inst 行" "$(grep -c '^predicted_inst_ratio=0.90+-0.01$' "$V")" "1"
chk "f 位级门=可达域行" "$(grep -c '^bitexact_gate=crcasm_equiv_1224.py coupled_reachable cases=1351680 mismatch=0 skipped=0$' "$V")" "1"
chk "f 位级门=自由扫描行" "$(grep -c '^bitexact_gate_free_sweep=crcasm_equiv_1224.py cases=1527040 mismatch=0' "$V")" "1"
chk "f 基线 U8 行数" "$(grep -c '^baseline_LDS_U8_plus_STS_U8_executed=790400$' "$V")" "1"
chk "f 两臂 md5 行" "$(grep -c '^lib_ldpc_md5=' "$V")$(grep -c '^baseline_ldpc_md5=' "$V")" "11"
chk "f src_branch 行" "$(grep -c '^src_branch=opt/cmcc-l20-c9crcasm@5625043$' "$V")" "1"

echo "[g] 真传给 ncu_gate 的参数 == 预登记值（防空头脚本/实参放水）"
argv=$(cat "$GATE_ARGV" 2>/dev/null)
chk "g 实参含 --max-inst-ratio 0.93" "$(case "$argv" in *"--max-inst-ratio 0.93"*) echo y;; *) echo n;; esac)" "y"
chk "g 实参含 --max-dur-ratio 0.94"  "$(case "$argv" in *"--max-dur-ratio 0.94"*) echo y;; *) echo n;; esac)" "y"
chk "g 实参含 --max-lsu 95"          "$(case "$argv" in *"--max-lsu 95"*) echo y;; *) echo n;; esac)" "y"
chk "g 实参含 --require-no-spill"    "$(case "$argv" in *"--require-no-spill"*) echo y;; *) echo n;; esac)" "y"
chk "g 核名过滤"                     "$(case "$argv" in *"--kernel crcDownlinkPdschCodeBlocksKernel"*) echo y;; *) echo n;; esac)" "y"

echo "==== selftest_c9ncu: $([ $fails = 0 ] && echo PASS || echo "FAIL($fails)") ===="
exit $fails
