#!/bin/bash
# selftest_xpair_post_q4root_1228.sh —— 给 xpair_post_1228.sh 第 ①b 步（Q4 重放根装配）上硬门
#
# 要钉住的缺陷（12-28 复核发现，见 opt/OPTIMIZATIONS.md §5.5.115）：
#   旧实现第 ④ 步 `cross_shell_check.py --root "$STAGE"`，而 STAGE 只装本批 4~6 发。
#   同臂基线组要在**同一个 --root** 里由 score_run.identity() 扫出来，还要剔掉 harness 相同的轮
#   （harness 不同才是"跨壳"），本批那点档剔完必然不足 3 轮 ⇒ 按判据规则 4 只能 NA
#   ⇒ **G8 判读链的第 ④ 环结构上永远承不了重**，而预登记 §2 的 Q4 写的是"拿历史自研池当基线"。
#   这几支格就是防它回潮：装配不出来 ⇒ 自检当场红。
#
# 顺带钉的第二处（同一支脚本，同一轮自检抓到）：缺省 REPO 只往上跳了一级
#   ⇒ 拿 clone 直接跑的人第一步就 exit 2（跑分链一直显式传 REPO，所以没露面）。
#
# 纪律：只读 fork 里那支脚本；档案全在 mktemp 里合成；不连板（PULL=0）；不删任何目录（旧装配只 mv）。
# ⚠ 这是**合成档案自检**，不是 GPU 实测，不产出任何跨壳判定，也不动任何在册分母。
set -uo pipefail
F=$(cd "$(dirname "$0")/../.." && pwd)
S=$F/opt/scripts/xpair_post_1228.sh
XCHECK=$F/opt/scripts/cross_shell_check.py
SC=${SCRATCH:-$(mktemp -d)}
pass=0; fail=0; skip=0
ck(){ # ck <用例名> <期望rc> <期望子串> <实际rc> <文件>
  local name=$1 want=$2 pat=$3 got=$4 file=$5
  if [ "$got" != "$want" ]; then
    echo "FAIL  $name —— 期望 rc=$want，实得 rc=$got（输出见 $file）"; fail=$((fail+1)); return
  fi
  if [ -n "$pat" ] && ! grep -qF -- "$pat" "$file"; then
    echo "FAIL  $name —— 输出里找不到：$pat"; fail=$((fail+1)); return
  fi
  echo "OK    $name"; pass=$((pass+1))
}
run(){ # run <输出文件> <env 赋值…>  ⇒ 回显 rc；PULL=0 固定死：自检永远不连板
  local out=$1; shift
  env "$@" PULL=0 Q4_ASSEMBLE_ONLY=1 bash "$S" > "$out" 2>&1
  echo $?
}
mkown(){ mkdir -p "$1"; printf 'x\n' > "$1/summary.txt"; printf 'harness_md5=deadbeef\n' > "$1/harness_provenance.txt"; printf 'a\n' > "$1/so_attr"; }
mkrepo(){ mkdir -p "$1"; printf 'x\n' > "$1/summary.txt"; printf 'e2_head=a9341d1\n' > "$1/repo_provenance.txt"; printf 'a\n' > "$1/so_attr"; }

# ---- 1 合成归档树 -----------------------------------------------------------
EV=$SC/ev; POOL=$EV/pool1; POOL2=$EV/pool2; mkdir -p "$POOL" "$POOL2"
for i in 1 2 3; do mkown "$POOL/zC_r$i"; done
mkown "$POOL/zC_b1"                    # 正常容量轮
mkown "$POOL/zC_b1_probe1s"            # 探针目录：有 summary.txt 也不是轮（在册 n=30 的口径靠这条）
NPOOL=4                                # 上面真正算轮的枚数

# T1 宽池承重：历史池 4 枚入根；本批仓库壳那发入根；本批自研壳那发**不许**入根
ST=$SC/st1; mkdir -p "$ST/zown1" "$ST/zrepo1"; mkown "$ST/zown1"; mkrepo "$ST/zrepo1"
rc=$(run "$SC/t1.log" STAGE="$ST" ARM=ZZZ K=50 Q4_POOL="$POOL")
ck T1_宽池承重 0 "同臂自研壳轮 = $NPOOL 枚" "$rc" "$SC/t1.log"
if [ -e "${ST}_q4root/zrepo1" ]; then echo "OK    T1b_仓库壳那发入了根"; pass=$((pass+1)); else echo "FAIL  T1b_仓库壳那发入了根"; fail=$((fail+1)); fi
if [ -e "${ST}_q4root/zown1" ]; then echo "FAIL  T1c_本批自研壳轮进了 Q4 根（会把在册 n 悄悄改成加一）"; fail=$((fail+1)); else echo "OK    T1c_本批自研壳轮不入根"; pass=$((pass+1)); fi
if grep -qF "承重=1" "$SC/t1.log"; then echo "OK    T1d_承重标记为 1"; pass=$((pass+1)); else echo "FAIL  T1d_承重标记为 1"; fail=$((fail+1)); fi

# T1e 不传 REPO 也得找得到正本（clone 后直接跑的人第一步就碰这里）
rc=$(run "$SC/t1e.log" STAGE="$ST" ARM=ZZZ K=50 Q4_POOL="$POOL" REPO=)
if grep -qF "缺正本 score_run.py" "$SC/t1e.log"; then
  echo "FAIL  T1e_默认REPO定位（找不到正本 score_run.py）"; fail=$((fail+1))
else
  echo "OK    T1e_默认REPO定位"; pass=$((pass+1))
fi

# T2 探针目录不入根，但同名只差后缀的正常轮必须入根
if [ -e "${ST}_q4root/zC_b1" ] && [ ! -e "${ST}_q4root/zC_b1_probe1s" ]; then
  echo "OK    T2_探针目录不入根"; pass=$((pass+1))
else
  echo "FAIL  T2_探针目录不入根（zC_b1=$([ -e "${ST}_q4root/zC_b1" ] && echo 在 || echo 缺) 探针=$([ -e "${ST}_q4root/zC_b1_probe1s" ] && echo 混进来了 || echo 未混入)）"; fail=$((fail+1))
fi

# T3 池目录缺失 ⇒ 大声拒绝（不能静默把根变窄）
rc=$(run "$SC/t3.log" STAGE="$ST" ARM=ZZZ K=50 Q4_POOL="$EV/does_not_exist")
ck T3_池目录缺失就红 3 "目录不存在" "$rc" "$SC/t3.log"

# T4 同名不同档 ⇒ 冲突点名，不静默覆盖
mkown "$POOL2/zC_r1"
ST4=$SC/st4; mkdir -p "$ST4/zrepo1"; mkrepo "$ST4/zrepo1"
rc=$(run "$SC/t4.log" STAGE="$ST4" ARM=ZZZ K=50 Q4_POOL="$POOL $POOL2")
ck T4_同名冲突点名 3 "同名轮冲突 zC_r1" "$rc" "$SC/t4.log"

# T5 池只有 2 枚 ⇒ 不足 3 轮：必须自己喊"不承重"（旧实现下这一格是默不作声的 NA）
POOL5=$EV/pool5; mkdir -p "$POOL5"; mkown "$POOL5/zE_r1"; mkown "$POOL5/zE_r2"
ST5=$SC/st5; mkdir -p "$ST5/zrepo1"; mkrepo "$ST5/zrepo1"
rc=$(run "$SC/t5.log" STAGE="$ST5" ARM=ZZZ K=50 Q4_POOL="$POOL5")
ck T5_池太窄自己喊 3 "根太窄，这一环不承重" "$rc" "$SC/t5.log"

# T6 没登记历史池的臂 ⇒ 不许拿空池当"跑过了"
ST6=$SC/st6; mkdir -p "$ST6/zrepo1"; mkrepo "$ST6/zrepo1"
rc=$(run "$SC/t6.log" STAGE="$ST6" ARM=NOPE K=50)
ck T6_未登记的臂 3 "没有登记过同臂历史池" "$rc" "$SC/t6.log"

# T7 旧装配目录只 mv 不覆盖（禁 rm；装配过程也算档案）——同一枚 STAGE 连跑两次才看得出行为
ST7=$SC/st7; mkdir -p "$ST7/zrepo1"; mkrepo "$ST7/zrepo1"
run "$SC/t7a.log" STAGE="$ST7" ARM=ZZZ K=50 Q4_POOL="$POOL" >/dev/null
BEFORE=$(ls "${ST7}_q4root" | wc -l)
rc=$(run "$SC/t7.log" STAGE="$ST7" ARM=ZZZ K=50 Q4_POOL="$POOL")
ck T7_旧装配让位 0 "mv 到" "$rc" "$SC/t7.log"
if [ "$(ls "${ST7}_q4root" | wc -l)" = "$BEFORE" ]; then echo "OK    T7b_两次装配轮数一致（$BEFORE）"; pass=$((pass+1)); else echo "FAIL  T7b_两次装配轮数一致（前 $BEFORE 后 $(ls "${ST7}_q4root" | wc -l)）"; fail=$((fail+1)); fi
if ls -d "${ST7}_q4root.old_"* >/dev/null 2>&1; then echo "OK    T7c_旧装配整目录留档（没被覆盖）"; pass=$((pass+1)); else echo "FAIL  T7c_旧装配整目录留档"; fail=$((fail+1)); fi

# T7d 预登记在册数对不上 ⇒ 提醒（这条只提醒，所以 rc 仍 0，但必须印出来）
rc=$(run "$SC/t7d.log" STAGE="$SC/st7d" ARM=ZZZ K=50 Q4_POOL="$POOL" Q4_POOL_EXPECT=99)
ck T7d_在册轮数对不上就提醒 0 "≠ 预登记在册" "$rc" "$SC/t7d.log"

# ---- 2 真档案那一格：有 silicraft checkout 才跑，没有就明说 SKIP（CI 上没有那块盘）------
REG=${POOL_EVIDENCE:-$HOME/wzong/workspace/silicraft/airan/evidence}
if [ -d "$REG/patches1225/k50c69_1225" ] && [ -d "$REG/patches1226/c69k50pow_1227" ] \
   && [ -d "$REG/patches1226/c69k50n30_1227" ] && [ -d "$REG/patches1226/c69xsh_1226" ]; then
  ST8=$SC/st8; mkdir -p "$ST8"
  # 被检对象直接用入库那发仓库壳轮的 symlink（脚本只读不写，不往档案里落一个字）
  ln -s "$REG/patches1226/c69xsh_1226/cloneRepo_c69b_k50_r1" "$ST8/cloneRepo_c69b_k50_r1"
  # 装配口径 31 枚 = 30 发容量轮 + 位级轮 zG50c69_g1（判读口径 n=30 由 T9c 单独钉）
  rc=$(run "$SC/t8.log" STAGE="$ST8" ARM=C69 K=50 Q4_POOL_EXPECT=31 POOL_EVIDENCE="$REG")
  ck T8_在册登记表拼出三十一枚 0 "同臂自研壳轮 = 31 枚" "$rc" "$SC/t8.log"
  # T9 才是这一节真正要证的：换上真档案，Q4 判据拿得到基线、给的**不是 NA**
  python3 "$XCHECK" --root "${ST8}_q4root" --target cloneRepo_c69b_k50_r1 > "$SC/t9.log" 2>&1
  rc9=$?
  ck T9_真档案上Q4不再NA 0 "同臂基线" "$rc9" "$SC/t9.log"
  if grep -qE "^NA" "$SC/t9.log"; then
    echo "FAIL  T9b_真档案上仍判 NA ⇒ 根还是太窄"; fail=$((fail+1))
  else
    echo "OK    T9b_真档案上不再 NA"; pass=$((pass+1))
  fi
  if grep -qF "n=30" "$SC/t9.log"; then
    echo "OK    T9c_基线组就是在册那三十轮"; pass=$((pass+1))
  else
    echo "FAIL  T9c_基线组就是在册那三十轮"; fail=$((fail+1))
  fi
  # T9d 反向：同一枚仓库壳轮放回**只装本批**的窄根 ⇒ 必须 NA（证明旧实现确实承不了重）
  NARROW=$SC/narrow; mkdir -p "$NARROW"
  ln -s "$REG/patches1226/c69xsh_1226/cloneRepo_c69b_k50_r1" "$NARROW/cloneRepo_c69b_k50_r1"
  ln -s "$REG/patches1226/c69k50n30_1227/zE50c69n_b1" "$NARROW/zE50c69n_b1"
  ln -s "$REG/patches1226/c69k50n30_1227/zE50c69n_b2" "$NARROW/zE50c69n_b2"
  python3 "$XCHECK" --root "$NARROW" --target cloneRepo_c69b_k50_r1 > "$SC/t9d.log" 2>&1
  rc9d=$?
  ck T9d_窄根必判NA 2 "同臂容量基线不足 3 轮" "$rc9d" "$SC/t9d.log"
else
  echo "SKIP  T8/T9 需要 silicraft 档案 checkout（$REG 不在）⇒ CI 上按显式跳过计，不算通过也不算失败"
  skip=$((skip+1))
fi

echo "—— selftest_xpair_post_q4root_1228：通过 $pass，失败 $fail，显式跳过 $skip（合成档案自检，0 板窗）"
[ "$fail" = 0 ]
