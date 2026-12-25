#!/usr/bin/env bash
# selftest_run31_aff_1225.sh —— run31.sh 里那段 **AFF-HOOK** 的沙盒自检（0 板窗、0 GPU、0 特权）
#
# 验四件事：
#   a 真跑一次假 bench（形状照 .31 实测的进程树：父层 cmdline 带 numactl 前缀、子层 exe 是 bench 本体）
#     ⇒ 轮目录里长出 effective_affinity.txt，且**评分器自己**读出 numa4/4
#   b 采样上限           ⇒ 循环转 6 圈最多只留 3 份样本（AFF_N 闸门有效，别把档案写成日志）
#   c 工装不在           ⇒ 静默退回旧行为：不建档案、不报错、跑分照旧（取证是附加物，不是新硬门）
#   d 父层没有 numactl   ⇒ 档案里出现"未绑定"的说明但**没有** cpunodebind 字样，评分器照旧 未记
#
# 验的是**仓库里那几行字节**：自检用 sed 按 AFF-HOOK-BEGIN/END 标记把钩子原样抠出来跑，
# 不另抄一份（抄一份就等于测了个假东西）。
# 假 bench = gcc 现编的常驻 ELF（`/proc/pid/exe` 结尾必须正好是 cubb_gpu_test_bench）；
# 父层用 `: numactl --cpunodebind=4 --membind=4` 这条**空操作**还原"父 cmdline 里带前缀"这一
# 事实（本机不必装 numactl，也不必真跑 measure.py —— 钩子只看进程形状，不看谁拼的）。
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
RS="$SRC/run31.sh"
TOOL="$SRC/aff_capture_1225.sh"
[ -f "$RS" ] && [ -f "$TOOL" ] || { echo "缺 run31.sh / aff_capture_1225.sh"; exit 1; }
BASE_TMP=${SELFTEST_ROOT:-$HOME/wzong/workspace/airan/optwork}
mkdir -p "$BASE_TMP"
T=$(mktemp -d "$BASE_TMP/selftest_run31aff.XXXXXX")
trap 'pkill -f "cubb_gpu_test_benc[h]" 2>/dev/null; rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { echo "  ✓ $1"; PASS=$((PASS+1)); }
bad() { echo "  ✗ $1"; FAIL=$((FAIL+1)); }

# 按**成对标记**抠段（第一版写成 n==1 就一直取到第二个 BEGIN，把别人的循环尾巴也吞进来了 ⇒ eval 报语法错）
grab() {
  awk -v want="$1" '/AFF-HOOK-BEGIN/{n++; keep=(n==want)?1:0; next}
                    /AFF-HOOK-END/{keep=0; next}
                    keep{print}' "$RS"
}
B1=$(grab 1)
B2=$(grab 2)
[ -n "$B1" ] && [ -n "$B2" ] || { echo "抠不出 AFF-HOOK 两段（标记被改了？）"; exit 1; }
case "$B2" in *"done >"*) echo "抠段串了（第二段里出现了 done >）"; exit 1;; esac

P=$T; PERM=$T/perf; BIN=$T/bench/cubb_gpu_test_bench
mkdir -p "$PERM" "$T/bench"
# 假 bench 必须是**真 ELF**（脚本的 /proc/pid/exe 会指向解释器 /bin/bash，钩子就不认了），
# 还要**忽略 argv** 且常驻（拷 /bin/cat 不行：`-i` 不是 cat 的选项，直接报错退出）。
if ! command -v gcc >/dev/null 2>&1; then
  echo "这枚自检要 gcc 现编一枚假 bench（只在开发机上跑，0 板窗）；本机没有 gcc ⇒ 拒绝降级成假测试"
  exit 1
fi
printf '%s\n' '#include <unistd.h>' 'int main(void){for(;;) sleep(1); return 0;}' > "$T/fake_bench.c"
gcc -O0 -o "$BIN" "$T/fake_bench.c" || { echo "假 bench 编不出来"; exit 1; }
: > "$PERM/vectors-50.yaml"
MINE="cubb_gpu_test_bench -i $PERM/vectors"
export AFF_TOOL="$TOOL"

# launch <轮目录> <父层前缀>  —— 前缀里那串 numactl 走空操作 `:`，只为还原 cmdline 形状
launch() {
  local out=$1 prefix=$2
  mkdir -p "$out"
  OUT="$out"
  eval "$B1"                             # 钩子第一段：定义 AFF/AFF_TOOL/AFF_N（用的是仓库里的字节）
  sh -c "$prefix \"$BIN\" -i \"$PERM/vectors-50.yaml\" >\"$out/buffer-50.txt\" & wait" &
  echo $! > "$out/fake_sh.pid"
  # 关键：**六圈必须在同一个子 shell 里转**——真壳里第二段跑在常驻的守卫子 shell 内，
  # AFF_N 的自增跨圈存活；每圈另开子 shell 会把计数丢掉，测出来的"闸门失效"是假的（12-25 第一版就踩了）。
  ( for i in 1 2 3 4 5 6; do sleep 1; eval "$B2"; done )
}
read_aff() {
  python3 -c "import sys; sys.path.insert(0, sys.argv[1]); import score_run
print(score_run.affinity_identity(sys.argv[2])[0])" "$SRC" "$1" 2>/dev/null
}
stop() { local p; p=$(cat "$1/fake_sh.pid" 2>/dev/null); [ -n "$p" ] && kill "$p" 2>/dev/null
         pkill -f "$MINE" 2>/dev/null; sleep 1; }

echo "== a 正常形状：父层带 numactl 前缀 =="
launch "$T/round_a" ': numactl --cpunodebind=4 --membind=4;'
if pgrep -f "$MINE" >/dev/null; then ok "假 bench 起来了（exe=$(readlink /proc/$(pgrep -f "$MINE" | head -1)/exe 2>/dev/null | xargs basename 2>/dev/null)）"
else bad "假 bench 没起来，这一例整组无效"; fi
[ -s "$T/round_a/effective_affinity.txt" ] && ok "轮目录里长出了 effective_affinity.txt" \
  || bad "没写档案：$(ls -l "$T/round_a" 2>/dev/null | tr '\n' ' ')"
grep -q -- "--cpunodebind=4 --membind=4" "$T/round_a/effective_affinity.txt" 2>/dev/null \
  && ok "档案里有 numactl 前缀" || bad "档案里没有前缀"
[ "$(read_aff "$T/round_a")" = "numa4/4" ] && ok "评分器闭环读出 numa4/4" || bad "评分器读出 '$(read_aff "$T/round_a")'"
N=$(grep -c '^# ' "$T/round_a/effective_affinity.txt" 2>/dev/null)
[ "$N" = 3 ] && ok "循环 6 圈只留 3 份样本（闸门有效）" || bad "样本数=$N，应为 3"
stop "$T/round_a"

echo "== c 工装不在：静默退回旧行为 =="
AFF_TOOL_SAVED=$AFF_TOOL
export AFF_TOOL=$T/no_such_tool.sh
launch "$T/round_c" ': numactl --cpunodebind=4 --membind=4;'
[ ! -e "$T/round_c/effective_affinity.txt" ] && ok "工装不在 ⇒ 不建档案（旧行为，跑分不受影响）" \
  || bad "工装不在却建了档案"
stop "$T/round_c"; export AFF_TOOL=$AFF_TOOL_SAVED

echo "== d 父层没有 numactl（没给 --numa 的形状）=="
# 前缀用 `true;`（**不能用 `:`**：那会把后面的 bench 一起当成参数吃掉，这一例就变成"根本没跑"，
# 白测一次 —— 12-25 第一版就是这么假过的）
launch "$T/round_d" 'true;'
if [ ! -e "$T/round_d/effective_affinity.txt" ]; then
  bad "轮目录里没有档案：这一例没真正走到 rc=3 那条路（bench 起来了？$(pgrep -fc "$MINE" 2>/dev/null) 枚）"
fi
if [ -e "$T/round_d/effective_affinity.txt" ]; then
  ND=$(grep -c '^# ' "$T/round_d/effective_affinity.txt" 2>/dev/null || echo 0)
  [ "$ND" = 3 ] && ok "没绑核的轮也只留 3 段（按**尝试**计数 ⇒ 不会每 5s 刷一段）" \
    || bad "段数=$ND，应为 3（ rc=3 不计数就会刷满 1440 圈）"
  grep -q -- "cpunodebind" "$T/round_d/effective_affinity.txt" \
    && bad "**编出了** cpunodebind" || ok "档案里没有编造的前缀"
  [ "$(read_aff "$T/round_d")" = "未记" ] && ok "评分器照旧 未记" || bad "读出 '$(read_aff "$T/round_d")'"
fi
stop "$T/round_d"

echo
echo "selftest_run31_aff_1225: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = 0 ] || exit 1
