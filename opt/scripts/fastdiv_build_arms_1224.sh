#!/usr/bin/env bash
# fastdiv_build_arms_1224.sh —— 候选 6 的**静态编译门**（0 板窗）。
# 把 E_ref / A / B 三份 .cu 各编成一枚 cubin，打出静态指令数 + 关键助记符 + REG，回答两件事：
#   1) 那条运行期除法真的少了吗（MUFU.RCP / I2F.RP / IABS 的静态枚数、总条数）；
#   2) 变体 A 赌的"ptxas 会把 magic 除法 hoist 出符号循环"发生没有
#      —— 没发生的话 A 的 MUFU.RCP 比 E_ref **还多**（等于付两次除法），那就必须走 B。
# 硬话：静态条数只证明"编译器照做了"，**不证明变快**（§5.5.21 的 LATENT 教训），
#       真收益只能看板上同核 ncu 的 inst_executed / 时长。
#
# 为什么要"软链接目录"：这份 .cu 用引号 include **同目录**的 .hpp/.cuh，
# 把变体单独拷走编 ⇒ 头找不到 ⇒ 每个变体建一个"变体本体 + 同级文件全软链"的目录。
#
# 用法：bash opt/scripts/fastdiv_build_arms_1224.sh <variants_dir> <out_dir> [构建树] [flags.make 相对路径]
#   变体先由 opt/tools/cand6_fastdiv_variants_1224.py 生成。
set -euo pipefail
VAR="${1:?variants 目录}"; OUT="${2:?输出目录}"
TOOLS=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)          # 仓库 opt/
BT="${3:-/home/ft/wzong/workspace/upstream/aerial-cuda-accelerated-ran/build-tipctrl}"
FK="${4:-cuPHY/src/cuphy/CMakeFiles/cuphy_ldpc.dir/flags.make}"
ORIG=${ORIG:-/home/ft/wzong/workspace/upstream/acar-cand6-1224/cuPHY/src/cuphy/dl_rate_matching}
[ -f "$ORIG/dl_rate_matching.hpp" ] || { echo "找不到同级头文件目录 $ORIG（可用 ORIG= 覆盖）" >&2; exit 1; }
[ -f "$BT/$FK" ] || { echo "构建树没配置：$BT/$FK" >&2; exit 1; }
mkdir -p "$OUT"
ARMS=${ARMS:-E_ref A B C D}      # 想单跑一臂：ARMS=C bash ...
[ -f "$OUT/STATIC_GATE.tsv" ] || : >"$OUT/STATIC_GATE.tsv"
for v in $ARMS; do
    [ -f "$VAR/$v.cu" ] || { echo "缺 $VAR/$v.cu（先跑 cand6_fastdiv_variants_1224.py）" >&2; exit 1; }
    D="$OUT/src_$v"; mkdir -p "$D"
    ln -sf "$(readlink -f "$VAR/$v.cu")" "$D/dl_rate_matching.cu"
    f=
    for f in "$ORIG"/*; do
        case "$(basename "$f")" in dl_rate_matching.cu) continue;; esac
        [ -f "$f" ] && ln -sf "$f" "$D/$(basename "$f")"
    done
    echo "### $v 编译中（同交付 flags + -lineinfo，约 2 分钟）"
    if ! bash "$TOOLS/scripts/rebuild_lineinfo_1224.sh" "$BT" "$FK" "$D/dl_rate_matching.cu" "$OUT/$v.cubin" \
            >"$OUT/$v.build.log" 2>&1; then
        echo "[FAIL] $v 编译失败 ⇒ $OUT/$v.build.log" >&2; tail -25 "$OUT/$v.build.log" >&2; exit 1
    fi
    python3 "$TOOLS/tools/sass_fn_stats_1224.py" "$OUT/$v.cubin" fused_dl_rm_and_modulationILb0 \
        | sed "s#^#$v\t#" | tee -a "$OUT/STATIC_GATE.tsv"
done
echo "OK -> $OUT/STATIC_GATE.tsv（口径：静态条数只做编译器门，不当收益）"
