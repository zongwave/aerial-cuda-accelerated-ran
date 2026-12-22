#!/usr/bin/env bash
# =============================================================================
# opt/scripts/rdeb.sh —— 无 root 装依赖：从 ubuntu-ports 拉 deb 再 dpkg-deb -x 进前缀
#
# 原件一直躺在 ~/acar-prefix/rdeb.sh（编译机本机上），这里 12-22 收进仓库，口径逐字未改，
# 只是加了这段出处说明。为什么值得进：它是"依赖三棵树怎么长出来的"唯一可执行的答案
# （见 opt/BUILD_REPRO.md『依赖三棵树』那一节）。
#
# ⚠ 诚实边界：**装过哪些包的清单没有被记下来**（~/.cache/debs 已清空，dpkg-deb -x 也不留痕）。
#   所以新机**不要**幻想"跑一遍 rdeb.sh 就能凑出 acar-prefix"——正解是整树 rsync +
#   `bash opt/scripts/check_env.sh` 按清单验收；rdeb.sh 只用于**补单个已知缺失包**。
#
# 用法：bash opt/scripts/rdeb.sh <deb 包名> [...]        （前缀 = $HOME/acar-prefix）
# =============================================================================
set -euo pipefail
M=https://mirrors.tuna.tsinghua.edu.cn/ubuntu-ports
D=jammy-updates; C=main; PFX=$HOME/acar-prefix; W=$HOME/.cache/debs
case "$D" in universe|restricted) C=$D; D=jammy-updates;; esac
mkdir -p $W $PFX
IDX=$W/${D}-${C}.xz
[ -f "$IDX" ] || curl -fsS --retry 3 -o "$IDX" $M/dists/$D/$C/binary-arm64/Packages.xz
for p in "$@"; do
  line=$(xzcat "$IDX" | awk -v pkg="$p" "BEGIN{RS=\"\n\n\"} /^Package: \$pkg\$/{f=1} f&&/^Filename: /{print \$2; exit}")
  [ -n "$line" ] || { echo "MISS $p in $D/$C"; exit 2; }
  f=$W/$(basename "$line")
  if [ ! -f "$f" ]; then echo "GET $line"; curl -fS --retry 3 -o "$f.part" $M/"$line" && mv "$f.part" "$f"; else echo "HIT $(basename $f)"; fi
  echo "EXT $(basename $f)"
  dpkg-deb -x "$f" "$PFX"
done
echo OK-PREFIX=$PFX
