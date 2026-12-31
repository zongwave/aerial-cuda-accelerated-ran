#!/bin/bash
# W2 臂语义门（棒 152 成文）——验"臂确是 W2 形"，堵 md5 门的自证盲区：
#   new_arm.md5 与臂产物同源（wuyi 从同一 .so 导出）⇒ 驱动 md5 门防漂移不防错形；
#   b132 run1 教训：-DCH_EST_MN_PRE 不进 nvcc，全量构建 rc=0 实为基线形，md5 全等照样绿。
# 语义身份唯一快验 = 靶模板 12 枚实例 REG 全 48（在册实测两臂 REG 分布完全分离：
#   W2 = 12×48；基线形 = 6×71+3×77+3×78，见 w2 页 §9 普查与 b152 对拍）。
# 用法: armcheck_w2arm_b152.sh <臂 libcuphy.so 路径>   # 只读（仅 cuobjdump），板上/本地皆可
set -uo pipefail
SO=${1:?用法: armcheck_w2arm_b152.sh "<臂 libcuphy.so>"}
[ -f "$SO" ] || { echo "REJECT: $SO 不存在"; exit 2; }
command -v cuobjdump >/dev/null || { echo "REJECT: 本机无 cuobjdump（编译环境件）"; exit 2; }
cuobjdump -res-usage "$SO" 2>/dev/null | awk '
  /Function .*ch_est32windowedChEstPreNoDftSOfdm/{want=1; next}
  want && /REG:/{match($0,/REG:[0-9]+/); r=substr($0,RSTART+4,RLENGTH-4); n++; h[r]++; want=0}
  END{
    printf "windowed 实例数=%d", n
    for (k in h) printf "  REG:%s×%d", k, h[k]
    printf "\n"
    if (n==12 && length(h)==1 && h[48]==12) {
      print "PASS: 臂为 W2 形（12×REG48；在册基线形=6×71+3×77+3×78，两臂完全分离）"; exit 0
    }
    print "REJECT: 非 W2 形 ⇒ 禁上板、禁导出 new_arm.md5（REG≠48=宏未 bake 进 nvcc；计数≠12=错树/错模板）"
    exit 1
  }'
