#!/bin/bash
# selftest_repro_build_sass_1225.sh —— repro_build_sass_1225.sh 的**前置条件门**自检（0 编译、0 板窗）
#
# 真跑一次要 20 分钟编译，不能每次改脚本都重编；但"拒绝在缺条件时假装开始跑"这件事可以廉价地验。
# 四个形状都是"脚本本该拦住、但很容易写成继续往下跑"的地方：
#   T1 未知参数        ⇒ rc=2（不许把拼错的 --ref-dir 当成默认值往下走 20 分钟）
#   T2 没有 nvcc       ⇒ rc=2（在 .31 上误跑：那里没有 CUDA 12.8）
#   T3 WORK 目录已存在 ⇒ rc=2 且**不动那个目录**（12-25 教训：被中断的 git clone 会递归删目标目录，
#      同名目录复用 = 可能踩到别人正在用的构建树）
#   T4 基准 .so 缺一个 ⇒ rc=2（缺基准就没有比对，绝不能"少比一枚也算过"）
set -uo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
TARGET=$REPO/opt/scripts/repro_build_sass_1225.sh
TMP=$(mktemp -d)
trap 'trap - EXIT; chmod -R u+w "$TMP" 2>/dev/null; python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$TMP"' EXIT
CUDA_REAL=$(command -v nvcc >/dev/null 2>&1 && dirname "$(command -v nvcc)" || echo /usr/local/cuda-12.8)
[ -x "$CUDA_REAL/bin/nvcc" ] || CUDA_REAL=/usr/local/cuda-12.8
fail=0
chk() {  # $1=期望rc $2=期望子串 $3=用例名  其余=命令
  local want=$1 wantstr=$2 name=$3 out rc
  shift 3
  out=$("$@" 2>&1); rc=$?
  if [ "$rc" != "$want" ]; then echo "   ✗ $name：rc=$rc（期望 $want）"; printf '%s\n' "$out" | tail -3 | sed 's/^/     | /'; fail=1; return; fi
  if [ -n "$wantstr" ] && ! printf '%s\n' "$out" | grep -q "$wantstr"; then
    echo "   ✗ $name：没出现「$wantstr」"; printf '%s\n' "$out" | tail -3 | sed 's/^/     | /'; fail=1; return
  fi
  echo "   ✓ $name（rc=$rc）"
}
echo "== T1 未知参数 =="
chk 2 "未知参数" "未知参数被拒" env CUDA=$CUDA_REAL bash "$TARGET" --ref-drr /nope
echo "== T2 没有 nvcc =="
chk 2 "没有 " "缺 CUDA 被拒" env CUDA=$TMP/nosuch bash "$TARGET" --ref-dir /nope
echo "== T3 WORK 已存在 =="
mkdir -p "$TMP/exists"
chk 2 "目录已存在" "拒绝复用别人的目录" env CUDA=$CUDA_REAL WORK=$TMP/exists bash "$TARGET" --ref-dir /nope
[ -d "$TMP/exists" ] && echo "   ✓ 那个目录还在（只拒绝，不删）" || { echo "   ✗ 它把已存在的目录删了"; fail=1; }
echo "== T4 基准缺一枚 =="
mkdir -p "$TMP/ref" && : > "$TMP/ref/libcuphy.so"
chk 2 "基准缺" "缺基准 .so 被拒" env CUDA=$CUDA_REAL WORK=$TMP/w4 bash "$TARGET" --ref-dir "$TMP/ref"
echo ""
[ $fail -eq 0 ] && echo "✓ 前置门 4/4：条件不齐时一律 rc=2 停下，不会假装开始复现" \
                || { echo "✗ 有前置门没拦住"; exit 1; }
