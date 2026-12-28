#!/bin/bash
# `golden_verdict_1228.sh` 的自检（**合成档案自检，不是 GPU 实测**；12-28，来源 issue #1 §4）
# 目标不是"证明新工装能过"，而是两件事：
#   ① 五种"看起来像位级过"的档案**必须**被拦（少一格 / 缺子通道 / 子通道 FAIL / 错臂 so / 守卫脏）；
#   ② 其中三种拿去喂**当年那段旧判据**（通配 + 只看 rc）确实会放行 ⇒ 那个洞是真的，不是想象出来的。
# ⚠ 桩的形状照抄 12-27 实测的 `zG50c69w_g1/so_attr`（键名/顺序/大小写都按原件），
#   否则"桩过了、真档案还是不过"这种自检毫无价值。
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
GV=$HERE/golden_verdict_1228.sh
[ -f "$GV" ] || { echo "缺 $GV"; exit 1; }
PASS=0; FAIL=0; CASES=()
ok()   { CASES+=("OK   $1"); PASS=$((PASS+1)); }
badc() { CASES+=("FAIL $1"); FAIL=$((FAIL+1)); }
PAIR=89e1ff7c+7206838a
C69=/home/ft/wzong/workspace/airan/libs_arm/C69onf13
F13=/home/ft/wzong/workspace/airan/libs/F13

# 旧**取值**写法原样搬来（`grep … | head -1`：对的那行排在前面就放行），只作负控用
old_head1_so() { # old_head1_so <rundir> <在册前缀> ⇒ 0 = 旧写法会认这条库记录
  local sa="$1/so_attr" want=$2 line
  line=$(grep -E "^$want [^[:space:]]*/libcuphy\.so([[:space:]]|$)" "$sa" | head -1)
  [ -n "$line" ]
}

# 旧判据原样搬来（issue #1 §4 点名的那两行），只作负控用
old_verdict() { local sa="$1/so_attr"
  [ -f "$sa" ] || return 1
  grep -qE '^rc=0 ' "$sa" && grep -qE '\[ref_check .* cells\] PASS' "$sa"; }

TD=$(mktemp -d); trap 'mv "$TD" "${TD}.used" 2>/dev/null || true' EXIT
mk() { # mk <用例名=目录名=破坏模式> [期望 K]  ⇒ 造 rundir，回显路径
  local name=$1 k=${2:-50} mode=$1
  mkdir -p "$TD/$name"
  {
    case $mode in
      sowrong) echo "81814e3a $F13/libcuphy.so";  echo "fb83ddf9 $F13/libcuphy_ldpc.so" ;;
      solost)  echo "89e1ff7c $C69/libcuphy.so" ;;                       # 缺 ldpc 那一行
      sodup)   echo "89e1ff7c $C69/libcuphy.so"                          # 同名库两条**互异** md5
                 echo "deadbeef $C69/libcuphy.so"
                 echo "7206838a $C69/libcuphy_ldpc.so" ;;
      sodupsame) echo "89e1ff7c $C69/libcuphy.so"                        # 同名库两条**相同**（不算歧义）
                 echo "89e1ff7c $C69/libcuphy.so"
                 echo "7206838a $C69/libcuphy_ldpc.so" ;;
      rcboth)  : ;;                                                      # 见下面 rc 行那段
      *)       echo "89e1ff7c $C69/libcuphy.so";  echo "7206838a $C69/libcuphy_ldpc.so" ;;
    esac
    case $mode in
      rcboth)  echo "rc=0 mode=golden K=$k tag=$name bench=82f41c66"      # 两条互异的本轮 rc 行
               echo "rc=1 mode=golden K=$k tag=$name bench=deadbeef" ;;
      *)       echo "rc=0 mode=golden K=$k tag=$name bench=82f41c66" ;;
    esac
    echo "WARNING: --enable_ref_check is enabled. Reference checks will skew latency results"
    case $mode in
      cells49)   echo "[ref_check 49 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)" ;;
      noprach)   echo "[ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS)" ;;
      prachfail) echo "[ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: FAIL)" ;;
      mixed)     echo "[ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)"
                 echo "[ref_check 50 cells] FAIL (PDSCH: PASS, PUSCH: FAIL, PRACH: PASS)" ;;
      norc)      echo "rc=1 mode=golden K=$k tag=$name bench=82f41c66" ;;
      *)         echo "[ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)" ;;
    esac
    echo "enable_ref_check is on, skip cell capacity check"
    case $mode in
      otherbad)  echo "gpu_guard uuid=GPU-98ff209b-feda on_target=34 other=[GPU-e0fe7391-8631 ]" ;;
      onzero)    echo "gpu_guard uuid=GPU-98ff209b-feda on_target=0 other=[]" ;;
      guardfail) echo "gpu_guard uuid=GPU-98ff209b-feda on_target=34 other=[]"
                 echo "!!! GPU_GUARD_FAIL 有进程不在 GPU#4 上，本轮作废" ;;
      noguard)   : ;;                                                     # 守卫整条缺失
      *)         echo "gpu_guard uuid=GPU-98ff209b-feda on_target=34 other=[]" ;;
    esac
  } > "$TD/$name/so_attr"
  echo "$TD/$name"
}
want_rc() { # want_rc <期望 rc> <用例名> <rundir> [want_pair] [K]
  local exp=$1 nm=$2 rd=$3 wp=${4-$PAIR} k=${5:-50} out rc
  out=$(bash "$GV" "$rd" "$wp" "$k" 2>&1); rc=$?
  if [ "$rc" = "$exp" ]; then ok "$nm（rc=$rc）"; else
    badc "$nm 期望 rc=$exp 实得 rc=$rc"; printf '%s\n' "$out" | sed 's/^/       | /'
  fi
}
oldsay() { # oldsay <期望 0=旧判据放行> <用例说明> <rundir>
  local exp=$1 nm=$2 rd=$3
  old_verdict "$rd"; local rc=$?
  if [ "$rc" = "$exp" ]; then ok "$nm"; else badc "$nm（旧判据实得 rc=$rc，期望 $exp）"; fi
}

# ── 正向：只有这一种该过
D=$(mk good);            want_rc 0 "正品：恰好 50 格 + 三子通道全 PASS + 本臂 so + 守卫干净" "$D"
oldsay 0 "负控前置：正品在旧判据下也过（连正向都对不上 ⇒ 桩造错了，后面的负控不作数）" "$D"
# ── 反向：位级三件各自坏掉都必须拦
D=$(mk norc);            want_rc 3 "rc≠0" "$D"
D=$(mk cells49);         want_rc 3 "少一格：[ref_check 49 cells] PASS" "$D"
oldsay 0 "负控 A：49 格在旧通配判据下确实被放行（洞 ① 真实存在）" "$D"
D=$(mk noprach);         want_rc 3 "缺子通道：只有 PDSCH/PUSCH" "$D"
oldsay 0 "负控 B：缺 PRACH 在旧判据下确实被放行（洞 ② 真实存在）" "$D"
D=$(mk prachfail);       want_rc 3 "子通道 FAIL：PRACH: FAIL" "$D"
D=$(mk mixed);           want_rc 3 "混排：同档一行 PASS 一行 FAIL" "$D"
D=$(mk sowrong);         want_rc 3 "错臂：so_attr 记的是 F13 那臂的两颗 so" "$D"
oldsay 0 "负控 C：错臂档案在旧判据下确实被放行（洞 ③ 真实存在）" "$D"
D=$(mk solost);          want_rc 3 "so 只有一行：缺 libcuphy_ldpc.so" "$D"
# ── 反向：**同名条目两条互不相同的记录**（12-28 issue #1 §4 点名的最后一条口子）
D=$(mk sodup);           want_rc 3 "so_attr 里 libcuphy.so 两条互异 md5（正品在前）⇒ 歧义不过" "$D"
D=$(mk rcboth);          want_rc 3 "so_attr 里两条互不相同的本轮 rc 行 ⇒ 哪一发算数说不清" "$D"
D=$(mk sodupsame);       want_rc 0 "正向对照：同名库两条**完全相同** ⇒ 去重后一条，不算歧义" "$D"
oldsay 0 "负控前置：sodup 桩在旧 rc+通配判据下本来会过（说明这格靠的是新加的取值门）" "$(mk sodup)"
#   旧**取值**写法的负控：拿"正品那行"当第一条去 grep ⇒ 旧写法认，新工装拦 ⇒ 洞是真的
D=$(mk sodup)
if old_head1_so "$D" 89e1ff7c; then ok "负控 D：旧「head -1 取第一条」在 sodup 桩上确实取到了正品那行（放行）"
else badc "负控 D 不成立：旧写法也没取到正品行 ⇒ 这格证明不了新旧差异"; fi

# ── 反向：守卫四种坏法
D=$(mk otherbad);        want_rc 3 "守卫：other=[别的卡]" "$D"
D=$(mk onzero);          want_rc 3 "守卫：on_target=0" "$D"
D=$(mk guardfail);       want_rc 3 "守卫：出现 GPU_GUARD_FAIL" "$D"
D=$(mk noguard);         want_rc 3 "守卫：整条 gpu_guard 记录缺失（读不出来 = 不过）" "$D"
# ── 反向：不许靠"改参数/换目录/缺档案"凑过
mkdir -p "$TD/noattr";   want_rc 2 "档案缺失：没有 so_attr" "$TD/noattr"
D=$(mk good);            want_rc 3 "期望 K 写 49 而档案是 50 ⇒ 不靠改参数凑过" "$D" "$PAIR" 49
D=$(mk good);            want_rc 2 "期望臂指纹给空串 ⇒ 不判 PASS" "$D" "" 50
D=$(mk good);            want_rc 2 "期望臂指纹写成非十六进制 ⇒ 不判 PASS" "$D" "zzzzzzzz+7206838a" 50
mkdir -p "$TD/zG50c69w_g9"
sed 's/^/ /' "$TD/good/so_attr" > "$TD/zG50c69w_g9/so_attr"   # 目录名 g9、且整档被缩进 ⇒ 两处都该拦
want_rc 3 "tag 对不上 + 行首多了空格（既不是本轮档案、也读不出键）" "$TD/zG50c69w_g9"
# ── 真档案正向复核：直接吃 12-27 归档里那两发真 golden 的 so_attr（离线重放，不是新实测）
REAL=${REAL_ARCH:-$HOME/wzong/workspace/silicraft/airan/evidence/patches1226/k50swg_1227}
if [ -d "$REAL" ]; then
  for pair in "zG50c69w_g1 89e1ff7c+7206838a" "zG50f13w_g1 81814e3a+fb83ddf9"; do
    set -- $pair
    want_rc 0 "真档案离线重放：$1 对得上本臂在册指纹" "$REAL/$1" "$2" 50
  done
  want_rc 3 "真档案反向重放：拿 C69 那发的 so_attr 冒充 F13 臂 ⇒ 必须拦" \
    "$REAL/zG50c69w_g1" "81814e3a+fb83ddf9" 50
else
  CASES+=("SKIP 真档案离线重放（没找到 $REAL，只跑了合成桩）")
fi

printf '%s\n' "${CASES[@]}"
echo "── selftest_golden_verdict_1228: PASS=$PASS FAIL=$FAIL ──"
[ "$FAIL" = 0 ] || exit 1
