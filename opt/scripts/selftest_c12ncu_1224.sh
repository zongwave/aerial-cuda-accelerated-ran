#!/usr/bin/env bash
# selftest_c12ncu_1224.sh —— c12ncu_1224.sh 的**沙盒自检**（0 板窗、0 GPU，只验编排与落档逻辑）
# 验九件事（任何一条与预期不符 = 自检失败，宁可不排板）：
#   a 基线臂缺失        ⇒ rc=2 不起，且不产生任何 GATE_VERDICT
#   b tools 缺件        ⇒ rc=2 不起
#   c 臂库缺失          ⇒ 跳过该臂，不产生 GATE_VERDICT
#   d DL=0 UL=0         ⇒ PASS
#   e DL=5              ⇒ INCONCLUSIVE（**不许**被读成过）
#   f DL=1              ⇒ DEAD
#   g DL=0 UL=1         ⇒ GUARD_FAIL_UL（DL 有收益也不算过 —— 保护门必须能咬人）
#   h DL=8              ⇒ NO_DATA（"没料"不等于"候选判死"）
#   i 判定档内容        ⇒ 两枚核名/两套判据/预测值/两个子 rc 都在档里（下游只读这一枚文件）
#   j 采集口径          ⇒ 一次采集必须用 KCAP=TransportBlock 且 LC=LCAP（两枚核同一份档案）
# 实现口径：AIRAN_ON_31 指向 optwork 下的临时树；GPU_ID=99 让锁文件落到 /tmp/gpu99.flock（空锁，不碰 gpu4）；
#           WIN_SLACK=1 ⇒ 空窗判定每圈 3s（自检唯一的时间成本）。
set -uo pipefail
NEVER="__selftest_never_busy_9x__"   # 沙盒里不许看宿主机在跑什么：空场是自检的前提
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BASE_TMP=${SELFTEST_ROOT:-$HOME/wzong/workspace/airan/optwork}   # 约定：代码/树不放 /tmp（锁与心跳除外）
mkdir -p "$BASE_TMP"
T=$(mktemp -d "$BASE_TMP/selftest_c12.XXXXXX")   # 自检自己的临时树，跑完删
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/tools" "$T/libs/F13" "$T/libs_arm/C12s16" "$T/libs_arm/C12s8"
cp "$SRC/c12ncu_1224.sh" "$SRC/waitmark_1224.sh" "$T/tools/" 2>/dev/null || { echo "缺 c12ncu/waitmark 源文件"; exit 1; }
for D in libs/F13 libs_arm/C12s16 libs_arm/C12s8; do echo dummy > "$T/$D/libcuphy_ldpc.so"; echo dummy > "$T/$D/libcuphy.so"; done
echo dummy > "$T/libs_arm/C12s16/PROVENANCE.txt"

# ---- 假 ncu 采集：只要被叫到，就在 OUT_DIR 里造一份"两枚核都在"的档案，并记下调用口径 ----
cat > "$T/tools/ncu_ul_1223.sh" <<'STUB'
#!/bin/bash
{ echo "CALL LIBDIR=${LIBDIR:-} OUT_DIR=${OUT_DIR:-} KNAME=${KNAME:-} LC=${LC:-} VK=${VECTORS_K:-} HOLDS=${HOLDS_LOCK:-0}" >> "${CALLS_LOG:-/dev/null}"; }
if [ "${FAKE_CAPTURE_FAIL:-0}" = 1 ]; then exit 9; fi
mkdir -p "${OUT_DIR:-/nonexistent}" 2>/dev/null
if [ "${FAKE_MISSING_UL:-0}" = 1 ]; then
  echo 'ID,Kernel Name' > "${OUT_DIR:-/nonexistent}/sol_raw.csv"
  echo '0,crcDownlinkPdschTransportBlockKernel' >> "${OUT_DIR:-/nonexistent}/sol_raw.csv"
else
  { echo 'ID,Kernel Name'
    echo '0,crcDownlinkPdschTransportBlockKernel'
    echo '1,crcUplinkPuschTransportBlockKernel'; } > "${OUT_DIR:-/nonexistent}/sol_raw.csv"
fi
exit 0
STUB
# ---- 假门：按 --kernel 决定回哪一枚 rc（真门的逻辑由它自己的 26 例自检负责）----
cat > "$T/tools/ncu_gate_1224.py" <<'STUB'
#!/usr/bin/env python3
import os, sys
k = sys.argv[sys.argv.index("--kernel") + 1]
rc = int(os.environ.get("GATE_RC_UL" if "Uplink" in k else "GATE_RC_DL", "0"))
print("STUB gate kernel=%s argv=%s" % (k, " ".join(sys.argv[1:])))
print("JSON {\"kernel\": \"%s\", \"stub\": true}" % k)
sys.exit(rc)
STUB
cat > "$T/tools/occ_stall_readout_1224.py" <<'STUB'
#!/usr/bin/env python3
import os, sys
print("STUB readout argv=", " ".join(sys.argv[1:]))
sys.exit(int(os.environ.get("INFO_RC", "0")))
STUB
chmod +x "$T/tools/ncu_ul_1223.sh" "$T/tools/ncu_gate_1224.py" "$T/tools/occ_stall_readout_1224.py"

V="$T/runs31/ncu_tb_c12s16/GATE_VERDICT"
run() { CALLS_LOG="$T/calls.log" AIRAN_ON_31=$T GPU_ID=99 MAXWAIT_H=1 WIN_SLACK=1 UPSTREAM="" \
        PATT_BUSY="$NEVER" GATE_RC_DL="${1:-0}" GATE_RC_UL="${2:-0}" ARMS="${3:-16}" \
        bash "$T/tools/c12ncu_1224.sh" >/dev/null 2>&1; }
vecho() { sed -n "s/^$1=//p" "$V" 2>/dev/null | head -1; }
dropv() { python3 -c 'import os,sys
try:
    os.remove(sys.argv[1])
except FileNotFoundError:
    pass' "$V"; }
fails=0
chk() { if [ "$2" = "$3" ]; then echo "  ok   $1（$2）"; else echo "  FAIL $1：得到 [$2] 期望 [$3]"; fails=$((fails+1)); fi; }

echo "[a] 基线臂缺失 ⇒ rc=2 且不留判定档"
mv "$T/libs/F13/libcuphy_ldpc.so" "$T/hidden.so"
run 0 0 16; chk "a 退出码" "$?" "2"
chk "a 无 GATE_VERDICT" "$([ -f "$V" ] && echo yes || echo no)" "no"
mv "$T/hidden.so" "$T/libs/F13/libcuphy_ldpc.so"

echo "[b] tools 缺件 ⇒ rc=2（工具不齐就跑 = 白烧板窗）"
mv "$T/tools/ncu_gate_1224.py" "$T/gate_hidden"
run 0 0 16; chk "b 退出码" "$?" "2"
mv "$T/gate_hidden" "$T/tools/ncu_gate_1224.py"; chmod +x "$T/tools/ncu_gate_1224.py"

echo "[c] 臂库缺失 ⇒ 跳过且不留判定档"
mv "$T/libs_arm/C12s16/libcuphy_ldpc.so" "$T/arm_hidden.so"
run 0 0 16; chk "c 无 GATE_VERDICT" "$([ -f "$V" ] && echo yes || echo no)" "no"
mv "$T/arm_hidden.so" "$T/libs_arm/C12s16/libcuphy_ldpc.so"

echo "[d] DL=0 UL=0 ⇒ PASS"
dropv
run 0 0 16
chk "d verdict" "$(vecho verdict)" "PASS_DL省≥15%且快≥10%_且UL未被搞坏_可谈替换"
chk "d rc" "$(vecho rc)" "0"

echo "[e] DL=5 ⇒ INCONCLUSIVE（不许读成过）"
run 5 0 16
chk "e verdict 前缀" "$(vecho verdict | cut -c1-12)" "INCONCLUSIVE"
chk "e rc" "$(vecho rc)" "5"

echo "[f] DL=1 ⇒ DEAD"
run 1 0 16
chk "f verdict" "$(vecho verdict)" "DEAD_不替换F13"
chk "f rc" "$(vecho rc)" "1"

echo "[g] DL=0 UL=1 ⇒ GUARD_FAIL_UL（保护门必须能咬人）"
run 0 1 16
chk "g verdict 前缀" "$(vecho verdict | cut -c1-14)" "GUARD_FAIL_UL_"
chk "g rc" "$(vecho rc)" "1"
chk "g 记录 rc_dl" "$(vecho rc_dl)" "0"
chk "g 记录 rc_ul" "$(vecho rc_ul)" "1"

echo "[h] DL=8 ⇒ NO_DATA（没料 ≠ 候选判死）"
run 8 8 16
chk "h verdict 前缀" "$(vecho verdict | cut -c1-7)" "NO_DATA"

echo "[h2] 采集失败（档案里没有 UL 那枚）⇒ 不落任何判定档"
dropv
export FAKE_MISSING_UL=1          # 必须 export：函数前缀赋值在 bash 下**不会**透传给子进程（自检自己先踩过）
run 0 0 16
unset FAKE_MISSING_UL
chk "h2 无 GATE_VERDICT" "$([ -f "$V" ] && echo yes || echo no)" "no"

echo "[i] 判定档必须自带判据与预测（下游只读这一枚文件，不能靠 grep 人话）"
run 0 0 16
chk "i args_dl 行"  "$(grep -c '^args_dl=--max-inst-ratio 0.85 --max-lsu 90 --max-dur-ratio 0.90' "$V")" "1"
chk "i args_ul 行"  "$(grep -c '^args_ul=--max-dur-ratio 1.02 .*--inst-not-registered' "$V")" "1"
chk "i 预测行"      "$(grep -c '^predicted_inst_ratio=0.72(s8)/0.58(s16)/0.51(s32)' "$V")" "1"
chk "i 两枚核名"    "$(grep -c '^kernel_dl=crcDownlinkPdschTransportBlockKernel' "$V")$(grep -c '^kernel_ul=crcUplinkPuschTransportBlockKernel' "$V")" "11"
chk "i 臂 md5 行"   "$(grep -c '^arm_ldpc_md5=' "$V")" "1"
chk "i 基线 md5 行" "$(grep -c '^baseline_ldpc_md5=' "$V")" "1"
chk "i 位级门行"    "$(grep -c '^bitexact_gate=tbseg_inv_1224.py rc=0' "$V")" "1"

echo "[j] 采集口径：每臂一次采集，KCAP=TransportBlock + LC=LCAP + 同 VECTORS_K"
: > "$T/calls.log"
run 0 0 "16 8"
chk "j 采集次数=1 基线+2 臂" "$(grep -c '^CALL ' "$T/calls.log")" "3"
chk "j 过滤词全是 TransportBlock" "$(grep -c 'KNAME=TransportBlock' "$T/calls.log")" "3"
chk "j LC 用了 LCAP 默认 40" "$(grep -c 'LC=40' "$T/calls.log")" "3"
chk "j 没漏 HOLDS_LOCK" "$(grep -c 'HOLDS=1' "$T/calls.log")" "3"
chk "j K=50 口径" "$(grep -c 'VK=50' "$T/calls.log")" "3"

echo "==== selftest_c12ncu: $([ $fails = 0 ] && echo PASS || echo "FAIL($fails)") ===="
exit $fails
