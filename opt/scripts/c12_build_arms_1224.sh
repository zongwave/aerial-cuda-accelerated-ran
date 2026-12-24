#!/usr/bin/env bash
# =============================================================================
# c12_build_arms_1224.sh —— 候选 12（分段宽 CRC24A_SEG_WORDS 4→8/16/32）的**出臂**（纯 CPU，0 板窗）
#
# 为什么是"每臂一条分支 + 源码里写死字面量"，而不是命令行 -D：
#   opt/scripts/configure_repro.sh 顶部那条硬性约定明写拒绝把编译期定义从命令行追加
#   （CRC_FOLD_PREPARE / CUPHY_DL_CRC_CB_SEG / OPT1221_* 那三次事故的正根就是"文本没丢、
#    丢的是编译参数"）。所以本候选走仓库口径：**改动进源码，分支即臂**。
#
# 每一臂做四件事：① 从交付支 tip 切 opt/cmcc-l20-c12sN；② 只改 crc_seg24.cuh 那一行常量并提交；
#   ③ build_repro.sh lib 出一对 .so；④ 复制到 $OUTLIBS/C12sN/ 并打 md5 + 构建指纹日志。
#
# 位级：分段宽不变性已由 opt/tools/tbseg_inv_1224.py 离线穷尽（354 个 tbSize × SEG{8,16,32,64}
#   × DL-TB/UL-TB 两条核 ⇒ 全部逐位等于厂商逐字式，rc=0）。**位级在离线已过，板上只量时间。**
#
# 用法：ARMS="16 32" setsid nohup bash opt/scripts/c12_build_arms_1224.sh > ~/wzong/workspace/airan/optwork_seg_1224/build_arms.log 2>&1 </dev/null &
#   可覆盖：TIP（默认 opt/cmcc-l20） OUTLIBS（默认 ~/wzong/workspace/airan/libs_arm） CUDA JOBS
# =============================================================================
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TIP=${TIP:-opt/cmcc-l20}
ARMS=${ARMS:-"16 32"}
OUTLIBS=${OUTLIBS:-$HOME/wzong/workspace/airan/libs_arm}
CUDA=${CUDA:-/usr/local/cuda-12.8}
JOBS=${JOBS:-48}
SEG_FILE=cuPHY/src/cuphy/crc/crc_seg24.cuh
MSGDIR="$REPO/.git/msgbuf"
mkdir -p "$OUTLIBS" "$MSGDIR"
cd "$REPO"
git rev-parse --verify "$TIP" >/dev/null || { echo "找不到交付支 $TIP"; exit 2; }
[ -z "$(git status --porcelain)" ] || { echo "工作树不干净 ⇒ 不出臂（臂必须等于某一次提交）"; exit 2; }

for SEG in $ARMS; do
  BR="opt/cmcc-l20-c12s${SEG}"
  echo "=== [arm $SEG] 切分支 $BR（自 $TIP）==="
  git checkout -q -B "$BR" "$TIP" || { echo "切分支失败"; exit 2; }
  grep -q "constexpr uint32_t CRC24A_SEG_WORDS = 4u;" "$SEG_FILE" || { echo "锚点没找到：$SEG_FILE 里的 4u 常量"; exit 2; }
  sed -i "s/constexpr uint32_t CRC24A_SEG_WORDS = 4u;/constexpr uint32_t CRC24A_SEG_WORDS = ${SEG}u;/" "$SEG_FILE"
  cat > "$MSGDIR/c12s${SEG}.txt" <<MSG
perf(crc): 候选 12 s${SEG} —— TB 分段宽 CRC24A_SEG_WORDS 4→${SEG}（表 B 第 3 贵的 DL-TB 的段尾环乘摊薄）

靶子（逐 SASS 行动态归因，不是猜）：crcDownlinkPdschTransportBlockKernel 576.1 instr/warp 里
**28.9%** 落在 crc_seg24.cuh:171-172 那条 24 步串行移位链（= 每段一次的环乘收尾），
再 24.7% 是 MulLut/ADV32 的查表，入站取词 18.8%。段越宽，"每字摊一次环乘"越薄：
SEG=4 时每 128 字付 2 次环乘，SEG=${SEG} 时付 2/( ${SEG}/4 ) 次。

位级（离线穷尽，0 板窗）：opt/tools/tbseg_inv_1224.py rc=0
  354 个 tbSize × SEG{8,16,32,64} × DL-TB/UL-TB ⇒ 全部逐位等于分段化之前的厂商逐字式；
  含 DL 末字特例（tabVal==1、归全局 lane 0）与两条核各自的 segEnd 裁剪。
本臂只动这一个常量 ⇒ 生产语义不变。CB 核那侧的分段宽是另一个旋钮 CUPHY_DL_CRC_CB_SEG，
**不动**（CB 每块 ≤264 字，SEG=4 已只用 66/128 条 lane，再宽就是拿占用率换指令，§5.5.14 已试过）。

同时改到的：UL-TB(crcUplinkPuschTransportBlockKernel) 共用同一常量 ⇒ 它也一并按 ${SEG} 分段；
两处 launch grid（crc.cu:485 / :1454 / :1947）都由同一常量导出，格子自动跟着变。

⚠ 静态指令条数不是门，本臂的收益全在动态侧；判据见 opt/scripts/c12ncu_1224.sh 头部的预登记。
MSG
  git add "$SEG_FILE"
  git -c user.name=zongwave -c user.email=zongwave@hotmail.com commit -q -F "$MSGDIR/c12s${SEG}.txt" \
      --author="zongwave <zongwave@hotmail.com>" || { echo "提交失败"; exit 2; }
  SHA=$(git rev-parse --short HEAD)
  echo "=== [arm $SEG] 提交 $SHA ⇒ 构建 build-c12s${SEG} ==="
  BT="$REPO/build-c12s${SEG}"
  if ! CUDA="$CUDA" BUILD="$BT" JOBS="$JOBS" bash opt/scripts/build_repro.sh lib \
        > "$OUTLIBS/c12s${SEG}_build.log" 2>&1; then
    echo "[arm $SEG] 构建失败 ⇒ $OUTLIBS/c12s${SEG}_build.log（尾 25 行）"; tail -25 "$OUTLIBS/c12s${SEG}_build.log"; exit 1
  fi
  mkdir -p "$OUTLIBS/C12s${SEG}"
  cp -f "$BT/cuPHY/src/cuphy/libcuphy.so" "$BT/cuPHY/src/cuphy/libcuphy_ldpc.so" "$OUTLIBS/C12s${SEG}/"
  { echo "arm=C12s${SEG}"; echo "branch=$BR"; echo "commit=$SHA"; echo "tip=$TIP@$(git rev-parse --short "$TIP")"
    echo "diff=$(git diff --stat "$TIP" "$BR" | tail -1)"
    echo "built_utc=$(date -u +%FT%TZ)"; echo "nvcc=$($CUDA/bin/nvcc --version | tail -1)"
    md5sum "$OUTLIBS/C12s${SEG}/libcuphy.so" "$OUTLIBS/C12s${SEG}/libcuphy_ldpc.so"
  } > "$OUTLIBS/C12s${SEG}/PROVENANCE.txt" 2>&1
  cat "$OUTLIBS/C12s${SEG}/PROVENANCE.txt"
done
git checkout -q "$TIP"
echo "ALL_ARMS_DONE（工作树已切回 $TIP）"
