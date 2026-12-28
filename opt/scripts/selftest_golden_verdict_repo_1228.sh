#!/bin/bash
# `golden_verdict_repo_1228.sh` 的自检（**合成档案自检 + 历史档案离线重放，不是 GPU 实测**；12-28）
# 目标不是「证明新工装能过」，而是两件事：
#   ① 七种「看起来像位级过」的仓库壳档案**必须**被拦（子通道 FAIL / 缺子通道 / 错臂 so / 缺 ldpc 行 /
#      守卫脏 / 锁频口径 / 换卡）；
#   ② 其中三种拿去喂**当年那两处旧判据**（`grep "ref_check $K cells] PASS"` 前缀匹配、
#      以及 chain 的 `PASS && other=[]`）确实会放行 ⇒ 洞是实测出来的，不是想象出来的。
# ⚠ 桩的形状照抄 12-22 归档 `patches_mig31/cloneE2_golden_k49/{summary.txt,provenance.txt}`
#   （键名、顺序、空格、括号样式都按原件）——否则「桩过了而真档案不过」的自检毫无价值。
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
GV=$HERE/golden_verdict_repo_1228.sh
[ -f "$GV" ] || { echo "缺 $GV"; exit 1; }
PASS=0; FAIL=0; CASES=()
ok()   { CASES+=("OK   $1"); PASS=$((PASS+1)); }
badc() { CASES+=("FAIL $1"); FAIL=$((FAIL+1)); }
PAIR=639ca66a+e5db91ea
HEAD=a9341d12f098912eeb466642cf2278fa1e944062
BENCH=82f41c6675dbca7e998f856817c9b5da
GPU=GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648

# 两处旧判据原样搬来，只作负控用
old_clone() { grep -q "ref_check 50 cells] PASS" "$1/summary.txt" 2>/dev/null; }
old_chain() { grep -q "ref_check 50 cells] PASS" "$1/summary.txt" 2>/dev/null \
              && grep -q "other=\[\]" "$1/summary.txt" 2>/dev/null; }

TD=$(mktemp -d); trap 'mv "$TD" "${TD}.used" 2>/dev/null || true' EXIT
mk() { # mk <用例名=破坏模式> [期望 K]
  local mode=$1 k=${2:-50}
  mkdir -p "$TD/$mode"
  # ⚠ 一份档案里只准有**一行 rc=**。第一版给 tagswap/nouuid 同时写了正品行和破坏行，
  #   工装取第一行 ⇒ 桩自己根本没坏（自检当场报 FAIL）。破坏模式要**替换**那一行，不是追加。
  local rcline="rc=0 mode=golden K=$k gpu=4($GPU) numa=4 bench=82f41c66"
  case $mode in
    tagswap) rcline="rc=0 mode=golden K=$k tag=别的目录名 gpu=4($GPU) numa=4 bench=82f41c66" ;;
    nouuid)  rcline="rc=0 mode=golden K=$k numa=4 bench=82f41c66" ;;
    rcdup)   rcline="rc=0 mode=golden K=$k gpu=4($GPU) numa=4 bench=82f41c66
rc=1 mode=golden K=$k gpu=4($GPU) numa=4 bench=82f41c66" ;;   # 两条互异 ⇒ 歧义
  esac
  {
    echo "$rcline"
    case $mode in
      locked) echo "clocks_sm: before=1980MHz after=1980MHz  lock_clocks=1 (1=锁频)" ;;
      noclk)  : ;;
      *)      echo "clocks_sm: before=2520MHz after=2475MHz  lock_clocks=0 (0=交付口径不锁频)" ;;
    esac
    case $mode in
      otherbad)  echo "gpu_guard on_target=36 other=[GPU-55521753-b2de-a975-ef2d-9111e78c8c3e ]" ;;
      onzero)    echo "gpu_guard on_target=0 other=[]" ;;
      guardfail) echo "gpu_guard on_target=36 other=[]"
                 echo "!!! GPU_GUARD_FAIL 有进程不在 GPU#4 上，本轮作废" ;;
      noguard)   : ;;
      guarddup)  echo "gpu_guard on_target=36 other=[]"
                 echo "gpu_guard on_target=12 other=[GPU-55521753-b2de-a975-ef2d-9111e78c8c3e]" ;;
      *)         echo "gpu_guard on_target=36 other=[]" ;;
    esac
    echo "WARNING: --enable_ref_check is enabled. Reference checks will skew latency results; do not use for latency measurements."
    case $mode in
      prachfail) echo "[ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: FAIL)" ;;
      noprach)   echo "[ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS)" ;;
      mixed)     echo "[ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)"
                 echo "[ref_check 50 cells] FAIL (PDSCH: FAIL, PUSCH: PASS, PRACH: PASS)" ;;
      tagswap | nouuid)
                 echo "[ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)" ;;
      *)         echo "[ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)" ;;
    esac
    echo "enable_ref_check is on, skip cell capacity check"
  } > "$TD/$mode/summary.txt"
  case $mode in
    noprov)    : ;;                                        # 故意不写 provenance
    sowrong)   printf '%s\n' \
                 "$BENCH  /home/ft/wzong/workspace/airan/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench" \
                 "81814e3a9c1b2d3e4f5061728394a5b6  /home/ft/wzong/workspace/airan/libs/F13/libcuphy.so" \
                 "fb83ddf99c1b2d3e4f5061728394a5b6  /home/ft/wzong/workspace/airan/libs/F13/libcuphy_ldpc.so" \
                 > "$TD/$mode/provenance.txt" ;;
    solost)    printf '%s\n' \
                 "$BENCH  /home/ft/wzong/workspace/airan/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench" \
                 "639ca66aebf24881471e54f963adeb96  /home/ft/wzong/workspace/airan/libs/E/libcuphy.so" \
                 > "$TD/$mode/provenance.txt" ;;
    headbad)   printf '%s\n' \
                 "e2_head=0000000000000000000000000000000000000000" \
                 "639ca66aebf24881471e54f963adeb96  /home/ft/wzong/workspace/airan/libs/E/libcuphy.so" \
                 "e5db91eab85ac1d8b2eba0466a3213e4  /home/ft/wzong/workspace/airan/libs/E/libcuphy_ldpc.so" \
                 > "$TD/$mode/provenance.txt" ;;
    sodupconf) printf '%s\n' \
                 "e2_head=$HEAD" \
                 "$BENCH  /home/ft/wzong/workspace/airan/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench" \
                 "639ca66aebf24812371e54f963adeb96  /home/ft/wzong/workspace/airan/libs/E/libcuphy.so" \
                 "aaaaaaaa111122223333444455556666  /home/ft/wzong/workspace/airan/libs/E/libcuphy.so" \
                 "e5db91eab85ac1d8b2eba0466a3213e4  /home/ft/wzong/workspace/airan/libs/E/libcuphy_ldpc.so" \
                 > "$TD/$mode/provenance.txt" ;;
    sodupsame) printf '%s\n' \
                 "e2_head=$HEAD" \
                 "$BENCH  /home/ft/wzong/workspace/airan/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench" \
                 "639ca66aebf24812371e54f963adeb96  /home/ft/wzong/workspace/airan/libs/E/libcuphy.so" \
                 "639ca66aebf24812371e54f963adeb96  /home/ft/wzong/workspace/airan/libs/E/libcuphy.so" \
                 "e5db91eab85ac1d8b2eba0466a3213e4  /home/ft/wzong/workspace/airan/libs/E/libcuphy_ldpc.so" \
                 > "$TD/$mode/provenance.txt" ;;
    *)         printf '%s\n' \
                 "e2_head=$HEAD" \
                 "e2_tracked_dirty=0" \
                 "runner=/home/ft/wzong/workspace/airan/E2/acar/opt/scripts/run_cmcc_bench.sh（仓库自带，非自研壳）" \
                 "$BENCH  /home/ft/wzong/workspace/airan/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench" \
                 "639ca66aebf24812371e54f963adeb96  /home/ft/wzong/workspace/airan/libs/E/libcuphy.so" \
                 "e5db91eab85ac1d8b2eba0466a3213e4  /home/ft/wzong/workspace/airan/libs/E/libcuphy_ldpc.so" \
                 "config=opt/configs/cmcc_tdd_k${2:-50}.yaml（仓库自带那份，不是板上 yaml）" \
                 > "$TD/$mode/provenance.txt" ;;
  esac
  echo "$TD/$mode"
}
want_rc() { # want_rc <期望 rc> <用例名> <rundir> [want_pair] [K] [head] [bench]
  local exp=$1 nm=$2 rd=$3 wp=${4-$PAIR} k=${5:-50} wh=${6:-} wb=${7:-} out rc
  out=$(bash "$GV" "$rd" "$wp" "$k" "$wh" "$wb" 2>&1); rc=$?
  if [ "$rc" = "$exp" ]; then ok "$nm（rc=$rc）"; else
    badc "$nm 期望 rc=$exp 实得 rc=$rc"; printf '%s\n' "$out" | sed 's/^/       | /'
  fi
}
oldsay() { # oldsay <期望 0=旧判据放行> <说明> <rundir> <用哪支旧判据 clone|chain>
  local exp=$1 nm=$2 rd=$3 which=$4 rc=1
  [ "$which" = chain ] && { old_chain "$rd"; rc=$?; } || { old_clone "$rd"; rc=$?; }
  if [ "$rc" = "$exp" ]; then ok "$nm"; else badc "$nm（旧判据实得 rc=$rc，期望 $exp）"; fi
}

# ── 正向：正品六件全过（含 e2_head / bench 两枚可选件）
D=$(mk good);   want_rc 0 "正品：K=50 三子通道全 PASS + E 臂两颗 so + 守卫干净 + boost + 单卡" \
                  "$D" "$PAIR" 50 "$HEAD" "$BENCH"
oldsay 0 "负控前置：正品在两处旧判据下也确实放行（对不上 ⇒ 桩造错了，后面不作数）" "$D" clone
# ── 反向：位级那一件坏掉必须拦
D=$(mk prachfail); want_rc 3 "子通道 FAIL：PRACH: FAIL" "$D"
oldsay 0 "负控 A（clone_repro_golden.sh:106）：PRACH: FAIL 被前缀匹配放行 ⇒ 洞 ① 真实存在" "$D" clone
oldsay 0 "负控 A（chain_golden50_1223.sh:60）：同一枚桩被 PASS && other=[] 放行 ⇒ 洞 ① 两处同型" "$D" chain
D=$(mk noprach);   want_rc 3 "缺子通道：只有 PDSCH/PUSCH" "$D"
oldsay 0 "负控 B：缺 PRACH 在旧判据下确实被放行" "$D" clone
D=$(mk mixed);     want_rc 3 "混排：同档一行 PASS 一行 FAIL" "$D"
# ── 反向：身份那一件坏掉必须拦（洞 ②）
D=$(mk sowrong);   want_rc 3 "错臂：provenance 记的是 F13 那臂" "$D"
oldsay 0 "负控 C：错臂档案在两处旧判据下都被放行（它们压根没读 provenance）⇒ 洞 ② 真实存在" "$D" chain
D=$(mk solost);    want_rc 3 "provenance 只有 libcuphy.so，缺 libcuphy_ldpc.so" "$D"
D=$(mk headbad);   want_rc 3 "源树 e2_head 与在册 sha 不符（给了期望才核）" "$D" "$PAIR" 50 "$HEAD"
D=$(mk good);      want_rc 3 "bench 前缀对不上（给了才核）" "$D" "$PAIR" 50 "$HEAD" deadbeef
D=$(mk noprov);    want_rc 2 "档案缺失：没有 provenance.txt" "$D"
mkdir -p "$TD/ownshell"; echo "rc=0 mode=golden K=50 tag=ownshell bench=82f41c66" > "$TD/ownshell/so_attr"
out=$(bash "$GV" "$TD/ownshell" "$PAIR" 50 2>&1) || true
printf '%s' "$out" | grep -q '该用 golden_verdict_1228.sh' \
  && ok "拿到的若是自研壳的 so_attr 档案 ⇒ rc=2 且**指路另一支**（两支判据不通用，别硬套）" \
  || badc "只有 so_attr 的档案没有指路：$(printf '%s' "$out" | head -2 | tr '\n' '|')"
D=$(mk good);      want_rc 2 "期望臂指纹写成非十六进制 ⇒ 不判 PASS" "$D" "zzzzzzzz+e5db91ea" 50
D=$(mk good);      want_rc 6 "不给在册臂（want_pair=-）⇒ 停在「身份未定」，不给 PASS" "$D" "-" 50
D=$(mk good);      want_rc 3 "期望 K 写 49 而档案是 50 ⇒ 不靠改参数凑过" "$D" "$PAIR" 49
D=$(mk tagswap);   want_rc 3 "档案自述 tag 与目录名不符 ⇒ 拿错目录" "$TD/tagswap"
# ── 反向：守卫 / 口径 / 跑分卡
D=$(mk otherbad);  want_rc 3 "守卫：other=[别的卡]" "$D"
D=$(mk onzero);    want_rc 3 "守卫：on_target=0" "$D"
D=$(mk guardfail); want_rc 3 "守卫：出现 GPU_GUARD_FAIL" "$D"
D=$(mk noguard);   want_rc 3 "守卫：整条 gpu_guard 缺失（读不出来 = 不过）" "$D"
D=$(mk locked);    want_rc 3 "口径：lock_clocks=1（锁频跑的不许记成交付口径）" "$D"
D=$(mk noclk);     want_rc 3 "口径：压根没有 lock_clocks 行" "$D"
D=$(mk nouuid);    want_rc 3 "跑分卡：summary 读不出 uuid" "$D"
WANT_GPU=GPU-00000000-1111-2222-3333-444444444444 bash "$GV" "$D" "$PAIR" 50 >/dev/null 2>&1 \
  && badc "换卡：在册 uuid 对不上时必须拦" || ok "换卡：在册 uuid 对不上时被拦（rc≠0）"
# ── 反向：**同名条目两条互不相同的记录**（12-28 issue #1 §4 点名的最后一条口子）
#   旧写法 `grep … | head -1`：正品那行排在前面就放行 ⇒ 这四格在旧版上必然全过。
D=$(mk sodupconf); want_rc 3 "provenance 里 libcuphy.so 两条互异 md5（正品在前）⇒ 歧义不过" "$D" "$PAIR" 50
D=$(mk rcdup);     want_rc 3 "summary 里两条互不相同的 rc/mode=golden 行 ⇒ 哪一发算数说不清" "$D"
D=$(mk guarddup);  want_rc 3 "summary 里两条互不相同的 gpu_guard 行 ⇒ 歧义不过" "$D"
D=$(mk sodupsame); want_rc 0 "正向对照：同名库两条**完全相同**的记录 ⇒ 去重后一条，不算歧义" "$D" "$PAIR" 50
# ── 历史档案离线重放（不是新实测；缺档案仓就显式 SKIP，不静默）
REAL=${MIG31_ARCH:-$HOME/wzong/workspace/silicraft/airan/evidence/patches_mig31}
if [ -f "$REAL/cloneE2_golden_k49/summary.txt" ] && [ -f "$REAL/k50E_1223/cloneE2_golden_k50/summary.txt" ]; then
  want_rc 0 "真档案重放 12-22 K=49 裸 clone golden 对得上 E 臂在册指纹" \
    "$REAL/cloneE2_golden_k49" "$PAIR" 49 "$HEAD" 82f41c66
  want_rc 0 "真档案重放 12-23 K=50 裸 clone golden 对得上 E 臂在册指纹" \
    "$REAL/k50E_1223/cloneE2_golden_k50" "$PAIR" 50 "$HEAD" 82f41c66
  want_rc 3 "真档案反向重放：拿 K=50 那发冒充 F13 臂 ⇒ 必须拦" \
    "$REAL/k50E_1223/cloneE2_golden_k50" "81814e3a+fb83ddf9" 50
else
  CASES+=("SKIP 历史档案离线重放（没找到 $REAL，只跑了合成桩）")
fi

printf '%s\n' "${CASES[@]}"
echo "── selftest_golden_verdict_repo_1228: PASS=$PASS FAIL=$FAIL ──"
[ "$FAIL" = 0 ] || exit 1
