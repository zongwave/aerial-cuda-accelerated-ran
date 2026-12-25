#!/usr/bin/env bash
# selftest_aff_1225.sh —— aff_capture_1225.sh 的**沙盒自检**（0 板窗、0 GPU、0 特权：假一棵 /proc 树）
# 验九件事（任何一条与预期不符 = 自检失败，宁可不部署）：
#   a 正常树（父 sh -c 带 numactl 4/4）      ⇒ rc=0，档案含 `--cpunodebind=4 --membind=4`
#   b **闭环**：评分器读同一份档案           ⇒ affinity_identity() 回 `numa4/4`（不是我自己数出来的）
#   c launcher 里没有 numactl                ⇒ rc=3，档案里**不许出现** cpunodebind（绝不编数），评分器=未记
#   d pid 读不到                             ⇒ rc=4 且**不创建**输出文件（空档案比不留更危险）
#   e 多次采样                               ⇒ 追加不覆盖（两段），评分器仍读第一条
#   f status 缺 Cpus_allowed_list            ⇒ 记 `未读到`，不许瞎填 CPU 表
#   g numactl 在**自己** cmdline 里（少包一层）⇒ rc=0（走 PIDARG 那一支）
#   h numa_maps 有 bind:4                    ⇒ 档案里带 numa_maps_policy 读数
#   i 真 /proc 自测（拿自己的 pid）           ⇒ 字段名没写错：Cpus_allowed_list 必须是真读数
#   j 轮内绑定变了（4→5）                       ⇒ 档案里必须有 AFF_CONFLICT（否则会被评分器第一条洗白）
#   k 命令行**光提到** `--cpunodebind=4` 却没有 `numactl` 这个程序 ⇒ 不许认（写进档案的必须严）
# 口径：代码/临时树放 optwork（不放 /tmp）；每例先删上一例留下的档案（dropv），
#       否则"文件存在"会被当成本例的结果。
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
AFF="$SRC/aff_capture_1225.sh"
[ -f "$AFF" ] || { echo "缺 aff_capture_1225.sh"; exit 1; }
BASE_TMP=${SELFTEST_ROOT:-$HOME/wzong/workspace/airan/optwork}
mkdir -p "$BASE_TMP"
T=$(mktemp -d "$BASE_TMP/selftest_aff.XXXXXX")
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { echo "  ✓ $1"; PASS=$((PASS+1)); }
bad() { echo "  ✗ $1"; FAIL=$((FAIL+1)); }
dropv() { python3 -c "import os,sys
for p in sys.argv[1:]:
    try: os.remove(p)
    except OSError: pass" "$@" 2>/dev/null; }

# mkpid <proc树根> <pid> <ppid> <name> <Cpus_allowed_list|-> <cmdline(用 | 分隔 argv，写成真 NUL)|-> [numa_maps行]
mkpid() {
  local root=$1 pid=$2 ppid=$3 name=$4 allowed=$5 cl=$6; shift 6
  mkdir -p "$root/$pid"
  { echo "Name:	$name"
    echo "Pid:	$pid"
    echo "PPid:	$ppid"
    [ "$allowed" = "-" ] || echo "Cpus_allowed_list:	$allowed"; } > "$root/$pid/status"
  if [ "$cl" != "-" ]; then
    local -a argv
    IFS='|' read -r -a argv <<< "$cl"
    python3 -c "import sys
open(sys.argv[1],'wb').write(b''.join(a.encode()+b'\0' for a in sys.argv[2:]))" \
      "$root/$pid/cmdline" "${argv[@]}"
  fi
  [ $# -eq 0 ] || printf '%s\n' "$@" > "$root/$pid/numa_maps"
}
# read_aff <轮目录> —— **用评分器自己的函数**读，不另写一份判据
read_aff() {
  python3 -c "import sys; sys.path.insert(0, sys.argv[1]); import score_run
print(score_run.affinity_identity(sys.argv[2])[0])" "$SRC" "$1" 2>/dev/null
}

echo "== a/b 正常树：父进程是 measure 现拼的 sh -c（带 numactl）=="
P=$T/a; A=$T/a_round; dropv "$A/effective_affinity.txt"; mkdir -p "$A"
mkpid "$P" 3910855 3908269 sh 0-127 "sh|-c|CUDA_VISIBLE_DEVICES=4 CUDA_DEVICE_MAX_CONNECTIONS=16 numactl --cpunodebind=4 --membind=4 /opt/bench/cubb_gpu_test_bench -i /perf/vectors-50.yaml >buffer-50.txt"
mkpid "$P" 3910856 3910855 cubb_gpu_test "0-127" "/opt/bench/cubb_gpu_test_bench|-i|/perf/vectors-50.yaml"
PROC_ROOT="$P" bash "$AFF" 3910856 "$A/effective_affinity.txt"
RC=$?
[ $RC -eq 0 ] && ok "rc=0（写成了带前缀的证据）" || bad "rc=$RC，应为 0"
grep -q -- "--cpunodebind=4 --membind=4" "$A/effective_affinity.txt" 2>/dev/null \
  && ok "档案里有 numactl 前缀原样一行" || bad "档案里没有 numactl 前缀"
[ "$(read_aff "$A")" = "numa4/4" ] && ok "评分器闭环读出 numa4/4" || bad "评分器读出 '$(read_aff "$A")'，应为 numa4/4"
grep -q "Cpus_allowed_list:	0-127" "$A/effective_affinity.txt" 2>/dev/null || grep -q "Cpus_allowed_list=0-127" "$A/effective_affinity.txt" 2>/dev/null \
  && ok "带内核侧 CPU 表读数" || bad "没带内核侧 CPU 表"

echo "== c launcher 里没有 numactl（没给 --numa 的形状）=="
P=$T/c; A=$T/c_round; dropv "$A/effective_affinity.txt"; mkdir -p "$A"
mkpid "$P" 100 99 sh 0-127 "sh|-c|CUDA_VISIBLE_DEVICES=4 /opt/bench/cubb_gpu_test_bench -i /perf/vectors-49.yaml"
mkpid "$P" 101 100 cubb_gpu_test "0-127" "/opt/bench/cubb_gpu_test_bench|-i|/perf/vectors-49.yaml"
PROC_ROOT="$P" bash "$AFF" 101 "$A/effective_affinity.txt"; RC=$?
[ $RC -eq 3 ] && ok "rc=3（读到进程但没有绑定证据）" || bad "rc=$RC，应为 3"
grep -q -- "cpunodebind" "$A/effective_affinity.txt" 2>/dev/null \
  && bad "**编出了** cpunodebind（越权造证据）" || ok "没绑定时绝不写出 cpunodebind"
[ "$(read_aff "$A")" = "未记" ] && ok "评分器照旧 未记（不冒充有证据）" || bad "评分器读出 '$(read_aff "$A")'"
grep -q "未做节点绑定" "$A/effective_affinity.txt" 2>/dev/null \
  && ok "档案写明了这是口径不是失败" || bad "档案没说明为什么没有前缀"

echo "== d pid 读不到 =="
A=$T/d_round; dropv "$A/effective_affinity.txt"; mkdir -p "$A"
PROC_ROOT="$P" bash "$AFF" 99999999 "$A/effective_affinity.txt" 2>/dev/null; RC=$?
[ $RC -eq 4 ] && ok "rc=4" || bad "rc=$RC，应为 4"
[ ! -e "$A/effective_affinity.txt" ] && ok "什么都没写（不留空档案）" || bad "**创建了空档案**"

echo "== e 多次采样：追加不覆盖 =="
P=$T/a; A=$T/a_round
PROC_ROOT="$P" bash "$AFF" 3910856 "$A/effective_affinity.txt"; RC=$?
[ $RC -eq 0 ] && [ "$(grep -c '^# ' "$A/effective_affinity.txt")" = "2" ] \
  && ok "第二段已追加（两份样本）" || bad "追加失败：段数=$(grep -c '^# ' "$A/effective_affinity.txt" 2>/dev/null)"
[ "$(read_aff "$A")" = "numa4/4" ] && ok "多段档案评分器仍读得出 numa4/4" || bad "多段档案把评分器读坏了"

echo "== f status 缺 Cpus_allowed_list =="
P=$T/f; A=$T/f_round; dropv "$A/effective_affinity.txt"; mkdir -p "$A"
mkpid "$P" 200 199 sh 0-127 "sh|-c|numactl --cpunodebind=5 --membind=5 /opt/bench/cubb_gpu_test_bench"
mkpid "$P" 201 200 cubb_gpu_test "-" "/opt/bench/cubb_gpu_test_bench"
PROC_ROOT="$P" bash "$AFF" 201 "$A/effective_affinity.txt"; RC=$?
[ $RC -eq 0 ] && grep -q "Cpus_allowed_list=未读到" "$A/effective_affinity.txt" \
  && ok "缺字段就写 未读到（不瞎填）" || bad "缺字段处理不对 rc=$RC：$(cat "$A/effective_affinity.txt" 2>/dev/null | tr '\n' ' ')"
[ "$(read_aff "$A")" = "numa5/5" ] && ok "CPU 表缺失不影响前缀取证（numa5/5）" || bad "读出 '$(read_aff "$A")'"

echo "== g numactl 在自己 cmdline 里（measure 少包一层 sh）=="
P=$T/g; A=$T/g_round; dropv "$A/effective_affinity.txt"; mkdir -p "$A"
mkpid "$P" 300 299 init 0-127 "-"
mkpid "$P" 301 300 cubb_gpu_test "0-63" "numactl|--cpunodebind=2|--membind=2|/opt/bench/cubb_gpu_test_bench"
PROC_ROOT="$P" bash "$AFF" 301 "$A/effective_affinity.txt"; RC=$?
[ $RC -eq 0 ] && grep -q -- "--cpunodebind=2 --membind=2" "$A/effective_affinity.txt" \
  && ok "父层没有就在自己身上找到（numa2/2）" || bad "少包一层的形状没兜住 rc=$RC"

echo "== h numa_maps 的内存策略读数 =="
P=$T/h; A=$T/h_round; dropv "$A/effective_affinity.txt"; mkdir -p "$A"
mkpid "$P" 400 399 sh 0-127 "sh|-c|numactl --cpunodebind=4 --membind=4 /opt/bench/cubb_gpu_test_bench"
mkpid "$P" 401 400 cubb_gpu_test "0-127" "/opt/bench/cubb_gpu_test_bench" "7f00 N0=1 N4=8 prefer:4 bind:4" "7f10 N4=3 bind:4"
PROC_ROOT="$P" bash "$AFF" 401 "$A/effective_affinity.txt"; RC=$?
grep -q "numa_maps_policy=" "$A/effective_affinity.txt" 2>/dev/null \
  && grep -q "bind:4" "$A/effective_affinity.txt" \
  && ok "带上了内存落位读数（bind:4）" || bad "numa_maps 读数没进档案 rc=$RC"

echo "== i 真 /proc 自测：字段名没写错 =="
A=$T/i_round; dropv "$A/effective_affinity.txt"; mkdir -p "$A"
bash "$AFF" $$ "$A/effective_affinity.txt"; RC=$?
case $RC in 0|3) ok "真 /proc 能读到（rc=$RC：这台机是否被 numactl 起的不重要）";; *) bad "真 /proc rc=$RC，只许 0/3";; esac
REAL=$(sed -n "s/^Cpus_allowed_list:[[:space:]]*//p" /proc/$$/status | head -1)
grep -q "Cpus_allowed_list=$REAL" "$A/effective_affinity.txt" 2>/dev/null \
  && ok "内核侧读数与 /proc 原样一致（$REAL）" || bad "内核侧读数对不上：档案=$(grep -o 'Cpus_allowed_list=[^ ]*' "$A/effective_affinity.txt" 2>/dev/null) 实际=$REAL"

echo "== j 轮内绑定变了：第二枚样本换成 node 5 =="
P=$T/j; A=$T/j_round; dropv "$A/effective_affinity.txt"; mkdir -p "$A"
mkpid "$P" 500 499 sh 0-127 "sh|-c|numactl --cpunodebind=4 --membind=4 /opt/bench/cubb_gpu_test_bench"
mkpid "$P" 501 500 cubb_gpu_test "0-127" "/opt/bench/cubb_gpu_test_bench"
PROC_ROOT="$P" bash "$AFF" 501 "$A/effective_affinity.txt" || bad "第一枚样本 rc 非 0"
sed -i "s/--cpunodebind=4 --membind=4/--cpunodebind=5 --membind=5/" "$P/500/cmdline"
PROC_ROOT="$P" bash "$AFF" 501 "$A/effective_affinity.txt"; RC=$?
grep -q "AFF_CONFLICT" "$A/effective_affinity.txt" 2>/dev/null \
  && ok "取值变了会写显式冲突标记（rc=$RC 仍算取到证据）" || bad "**没发现**轮内绑定变了（会被第一条洗白）"
[ "$(read_aff "$A")" = "numa4/4" ] && ok "评分器口径=第一条 numa4/4（冲突由标记交给人工）" || bad "读出 '$(read_aff "$A")'"

echo "== k 只有字样、没有 numactl 程序（有人命令行里打过这串字）=="
P=$T/k; A=$T/k_round; dropv "$A/effective_affinity.txt"; mkdir -p "$A"
mkpid "$P" 600 599 bash 0-127 "bash|-c|echo 记得加 --cpunodebind=4 --membind=4 再跑 /opt/bench/cubb_gpu_test_bench"
mkpid "$P" 601 600 cubb_gpu_test "0-127" "/opt/bench/cubb_gpu_test_bench"
PROC_ROOT="$P" bash "$AFF" 601 "$A/effective_affinity.txt"; RC=$?
[ $RC -eq 3 ] && ok "rc=3：光有字样不算证据" || bad "rc=$RC，应为 3（把命令行里的字样当成了绑定）"
[ "$(read_aff "$A")" = "未记" ] && ok "评分器照旧 未记" || bad "读出 '$(read_aff "$A")'：假证据进档案了"

echo
echo "selftest_aff_1225: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = 0 ] || exit 1
