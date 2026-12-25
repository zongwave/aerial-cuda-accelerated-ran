#!/bin/bash
# check_ship31.sh —— **.31 版**的出货件自检（K=50 候选 = E 臂整栈）。
#   存在理由：老自检 `airan/patches/check_chain.sh --ship` 锚的四个目录全在 **.12** 上，
#   .12 下线后它在 .31 上只会 FAIL ⇒ 迁移后"出货件完好 + 不蹭别的树"这件事没人管了。
#   本脚本全部只读、**不占 GPU**，随时可跑（跑分前后都该跑一遍）。
# 用法：bash check_ship31.sh [manifest 路径]     缺省同目录 ship_manifest_k50E.txt
set -uo pipefail
P=$HOME/wzong/workspace/airan
E2=$P/E2/acar
HERE=$(cd "$(dirname "$0")" && pwd)
MAN=${1:-$HERE/ship_manifest_k50E.txt}
GPU_ID=${GPU_ID:-4}
fail=0
ok()   { echo "OK    $*"; }
bad()  { echo "FAIL  $*"; fail=1; }
chk() { # chk <文件> <md5 前8或全32> <标签>
  local want=${2##*$'\t'} got; got=$(md5sum "$1" 2>/dev/null | cut -c1-8); want=${2:0:8}
  [ -f "$1" ] || { bad "$3  文件不存在：$1"; return; }
  if [ "$got" = "$want" ]; then ok "$3  $got"; else bad "$3  got=$got want=$want  ($1)"; fi
}
# 六件出货件：库在 libs/E，bench 在 bench_clone
while read -r h n; do
  case "${h:-#}" in ''|'#'*) continue;; esac
  case "$n" in
    cubb_gpu_test_bench) chk "$P/bench_clone/cubb_gpu_test_bench/$n" "$h" "出货 bench" ;;
    *)                   chk "$P/libs/E/$n" "$h" "出货库 $n" ;;
  esac
done < <(grep -vE '^\s*(#|$)' "$MAN")

# —— 这三件必须是"产过 PASS 的那三件"：拿两轮 golden 的原始档案交叉核对 ——
for rec in "$P/runs31/cloneE2_golden_k49/provenance.txt" "$P/runs31/cloneE_k50_rc/so_attr"; do
  [ -f "$rec" ] || { bad "缺 golden 档案 $rec"; continue; }
  miss=""
  for h in $(grep -vE '^\s*(#|$)' "$MAN" | awk '{print substr($1,1,8)}'); do
    case "$h" in 82f41c66|639ca66a|e5db91ea) grep -q "$h" "$rec" || miss="$miss $h";; esac
  done
  if [ -z "$miss" ]; then ok "清单里那三件与 golden 档案一致：$(basename "$(dirname "$rec")")"; else bad "golden 档案里没有这几个 md5：$miss（$rec）"; fi
done

# —— 不蹭别的树：ldd 逐条断言解析落点 ——
export LD_LIBRARY_PATH=$P/libs/E:$HOME/acar-prefix/usr/lib/aarch64-linux-gnu:\
$HOME/acar-prefix/usr/lib/aarch64-linux-gnu/hdf5/serial/lib:$HOME/acar-prefix/lib:\
$HOME/acar-prefix-trt/usr/lib/aarch64-linux-gnu:$P/cuda128/lib
LDD=$(ldd "$P/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench" 2>/dev/null)
echo "$LDD" | grep -q "not found" && bad "ldd 有 not found：$(echo "$LDD" | awk '$3=="not found"{print $1}' | sort -u | tr '\n' ' ')" || ok "ldd 无 not found（CUDA12 运行库从 $P/cuda128/lib 供）"
for l in libcuphy.so libcuphy_ldpc.so libnvlog.so libaerial_utils.so libfmtlog-shared.so; do
  line=$(echo "$LDD" | grep -E "^\s*$l " | head -1)
  case "$line" in
    *"$P/libs/E/$l"*) ok "ldd 解析到 libs/E：$l" ;;
    *) bad "ldd 里 $l 没解析到 libs/E：[$line]" ;;
  esac
done
stray=$(echo "$LDD" | grep -E "libcuphy|libnvlog|aerial_utils|fmtlog" | grep -v "$P/libs/E/" | head -3)
[ -z "$stray" ] && ok "五件自研库没有一件来自别的树" || bad "蹭到别的树：$stray"

# —— 源侧：E2 worktree 必须是 GitHub tip 且跟踪文件干净 ——
HEAD=$(git -C "$E2" rev-parse HEAD 2>/dev/null || echo none)
WANT=$(sed -n 's/^tip_wanted=//p' "$P/E2/build_stamp.src" 2>/dev/null)
[ -n "$WANT" ] && [ "$HEAD" = "$WANT" ] && ok "E2 HEAD=${HEAD:0:7} == 记录在案的 GitHub tip" || bad "E2 HEAD=${HEAD:0:7} want=${WANT:-<无记录>}"
TD=$(git -C "$E2" status --porcelain 2>/dev/null | grep -vc '^??' || true)
[ "${TD:-1}" = 0 ] && ok "E2 跟踪文件干净（?? 是 bench 自产的 vectors/__pycache__，不算）" || bad "E2 跟踪文件被改 $TD 处 ⇒ 不是裸 clone 产物"

# —— 输入：CMCC 三份向量的 sha256 指纹（BUILD_REPRO.md 记的那三个）——
declare -A W=( [PEAK54_REF_DL_PDSCH_gNB_CUPHY_s0p0.h5]=e7354c06e55a9ffe \
               [PEAK54_REF_UL_PUSCH_gNB_CUPHY_s0p0.h5]=75a47541c71ec0fd \
               [TVnr_ULMIX_4417_PRACH_gNB_CUPHY_s0p0.h5]=1969aa20496b3343 )
for f in "${!W[@]}"; do
  got=$(sha256sum "$P/cmcc/$f" 2>/dev/null | cut -c1-16)
  [ "$got" = "${W[$f]}" ] && ok "输入指纹 $f $got" || bad "输入指纹 $f got=$got want=${W[$f]}"
done

# —— 口径档案：nvcc of record、不锁频 ——
N=$(sed -n 's/^nvcc=//p' "$P/E2/build_stamp.txt" 2>/dev/null)
[ "${N#V12.8}" != "$N" ] && ok "nvcc of record=$N（E 臂实际用的那支，别信 PATH 上那支 nvcc，它是 V13.0.88）" || bad "nvcc of record=$N（应为 V12.8.x）"
echo
[ $fail -eq 0 ] && echo "SHIP31 OK —— K=50 候选（E 臂）出货件完好、来源可追、不蹭别的树" || echo "SHIP31 FAIL —— 上面 FAIL 项逐条修掉之前，别拿这套件去跑分/交付"
exit $fail
