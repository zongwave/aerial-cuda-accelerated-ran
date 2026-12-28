#!/usr/bin/env bash
# k50_archive_replay_hardgate_1227.sh —— 把**最严的硬门**压到仓内档案原件上复算（离线，0 板窗）
#
# 为什么需要它（12-26/12-27 两轮复审提的同一件事）：
#   复审指出「6/7 是有实验档案支持的结果，但自动评分器还不足以独立保证它们符合全部交付条件」。
#   硬门 A（样本数 28·4·4·4）与硬门 B（GPU 守卫必须存在且自证）后来都升成了硬门，
#   但「升完之后，在册那几批**只靠仓库里的档案**还能不能重算出同一个结论」没人实跑过。
#   本脚本就是把这句话变成一条命令：不连板卡、不读 /tmp、不读板端目录，只吃 git 里的原件。
#
# 口径（三枚都不许放宽）：
#   * 不带 --allow-*（硬门 A/B/C 全开）；
#   * 新档案带 --require-clock-audit（窗口必须被时钟流水覆盖）；老批次档案旁边没有流水的用默认（缺流水 ⇒ 硬门 D 关闭，如实记）；
#   * --need 与当初判读用的轮数一致，分组按指纹（同 so/bench/K/卡/配置/壳/口径/亲和）——
#     复审提的「多轮是否同一组二进制 + 同一份 YAML」由**分组**自动落实：不同壳必然不同 harness ⇒ 永远进不了同一组。
#
# 12-28 扩案（同一支脚本，**R1~R7 的期望一字未改**，只是往后追加）：12-27/12-28 新入库的四批档案
#   （`c69k50n30_1227` 同指纹 12 轮、`k50swg_1227` 同窗位级批里的容量锚与 golden 轮、`c69k49_1228` K=49 八发）
#   也纳入同一道门，并加了一条**负控 R12**：把 K=49 那八发（C69 六发 + F13 两发）混在一起要 `--need 8`
#   ⇒ **必须判不过**，因为 `--need` 按指纹分组，两枚 `.so` 永远进不了同一组。这条是"分组不能被人凑数绕过"的正面证据。
#
# 用法：
#   ARCHIVE_ROOT=<silicraft checkout>/airan/evidence/patches1226 \
#     bash opt/scripts/k50_archive_replay_hardgate_1227.sh
# 退出码：0 = 全部案子的 rc / FAIL 轮名 / 期望话术与预期一致；1 = 有任何一项不符；2 = 档案根给错了。
set -uo pipefail

: "${ARCHIVE_ROOT:?必须给 ARCHIVE_ROOT=…/evidence/patches1226}"
HERE="$(cd "$(dirname "$0")" && pwd)"
SR="$HERE/score_run.py"
[[ -d "$ARCHIVE_ROOT" ]] || { echo "档案根不存在：$ARCHIVE_ROOT" >&2; exit 2; }
[[ -f "$SR" ]] || { echo "找不到评分器：$SR" >&2; exit 2; }

OUTDIR="${OUTDIR:-/tmp}"
mkdir -p "$OUTDIR" || { echo "OUTDIR 建不出来：$OUTDIR" >&2; exit 2; }

fails=0
ncase=0
# case <名字> <期望rc> <期望出现的判死轮名|-> <档案子目录> <轮次目录…>
case_run() {
  local name="$1" want_rc="$2" want_fail="$3" sub="$4"; shift 4
  ncase=$((ncase + 1))
  local dir="$ARCHIVE_ROOT/$sub" out rc
  if [[ ! -d "$dir" ]]; then
    printf '%-46s SKIP 档案子目录不存在 %s\n' "$name" "$sub"; fails=$((fails + 1)); return
  fi
  out="$(cd "$dir" && timeout 300 python3 "$SR" "${RUNARGS[@]}" "$@" 2>&1)"; rc=$?
  local ok=1 why=""
  if [[ "$rc" != "$want_rc" ]]; then ok=0; why="rc=$rc 期望 $want_rc"; fi
  if [[ "$want_fail" != "-" ]] && ! grep -q "^$want_fail *FAIL" <<<"$out"; then
    ok=0; why="$why 判死轮 $want_fail 没判成 FAIL"
  fi
  if [[ "$want_fail" == "-" ]] && grep -qE "^[A-Za-z0-9_]+ +FAIL" <<<"$out"; then
    ok=0; why="$why 冒出不该有的 FAIL"
  fi
  if [[ -n "${WANTPAT:-}" ]] && ! grep -qE -- "$WANTPAT" <<<"$out"; then
    ok=0; why="$why 期望话术 <$WANTPAT> 没出现"
  fi
  local group; group="$(grep -o 'so=libcuphy\.so=[0-9a-f]*+libcuphy_ldpc\.so=[0-9a-f]*.*harness=[^ ]* clock=[a-z0-9]*' <<<"$out" | head -1 | cut -c1-96)"
  if [[ $ok == 1 ]]; then
    printf '%-46s OK  rc=%s  %s\n' "$name" "$rc" "$group"
  else
    printf '%-46s MISMATCH  %s\n' "$name" "$why"; fails=$((fails + 1))
  fi
  printf '%s\n' "$out" > "$OUTDIR/$name.txt"
}

echo "== 档案根 $ARCHIVE_ROOT"
echo

# 1) C69@K=50 自研壳十二轮（棒 27 批次）：最严口径应当 12/12
RUNARGS=(--need 12 --require-clock-audit)
case_run R1_c69k50pow_n12 0 - c69k50pow_1227 zE50c69p_b1 zE50c69p_b2 zE50c69p_b3 zE50c69p_b4 \
  zE50c69p_b5 zE50c69p_b6 zE50c69p_b7 zE50c69p_b8 zE50c69p_b9 zE50c69p_b10 zE50c69p_b11 zE50c69p_b12

# 2) F13@K=50 第二批安静窗六轮：应当 6/6
RUNARGS=(--need 6 --require-clock-audit)
case_run R2_f13quiet2_n6 0 - f13k50quiet2_1226 zE50f13q2_b1 zE50f13q2_b2 zE50f13q2_b3 \
  zE50f13q2_b4 zE50f13q2_b5 zE50f13q2_b6

# 3) F13@K=50 第一批六轮：b2 真超预算 ⇒ 必须仍是 FAIL（门没被放宽咬住的证据）
case_run R3_f13quiet1_b2_stillFAIL 1 zE50f13q_b2 f13k50quiet_1226 zE50f13q_b1 zE50f13q_b2 \
  zE50f13q_b3 zE50f13q_b4 zE50f13q_b5 zE50f13q_b6

# 4) 交付档 K=49 当代复现两轮（时钟流水在子目录顶层 ⇒ 显式给）
RUNARGS=(--need 2 --clocks-csv gpu4.csv --require-clock-audit)
case_run R4_k49repro_n2 0 - k49repro_1226 zK49f13_r1 zK49f13_r2

# 5) C69@K=50 跨壳三发（仓库壳）：容量 3/3（一致性另判，见 §5.5.58）
RUNARGS=(--need 3 --clocks-csv gpu4.csv)
case_run R5_c69xsh_n3 0 - c69xsh_1226 cloneRepo_c69b_k50_r1 cloneRepo_c69c_k50_r1 cloneRepo_c69c_k50_r2

# 6) F13@K=50 跨壳两发（仓库壳）：容量 2/2
RUNARGS=(--need 2)
case_run R6_f13xsh_n2 0 - f13k50xsh_1226 cloneRepo_f13e_k50_r1 cloneRepo_f13e_k50_r2

# 7) 同窗交替四发：仓库壳那一发越线 379.9µs ⇒ 必须仍是 FAIL，且两壳落在**不同指纹组**
RUNARGS=(--need 1 --clocks-csv clocks/gpu4.csv)
case_run R7_abshell_abB2_stillFAIL 1 cloneRepo_abB2_r1 abshell_1226 zK50f13s_ab1 zK50f13s_ab2 \
  cloneRepo_abB1_r1 cloneRepo_abB2_r1

# ------------------------------------------------------------------ 12-28 追加的四个案子
# 8) C69@K=50 自研壳**再 12 轮**（批次 `c69k50n30_1227`）：同一指纹 12/12 PASS（在册 `score_need12_all12.txt` rc=0）
RUNARGS=(--need 12 --require-clock-audit); WANTPAT=""
case_run R8_c69n30_n12 0 - c69k50n30_1227 zE50c69n_b1 zE50c69n_b2 zE50c69n_b3 zE50c69n_b4 \
  zE50c69n_b5 zE50c69n_b6 zE50c69n_b7 zE50c69n_b8 zE50c69n_b9 zE50c69n_b10 zE50c69n_b11 zE50c69n_b12

# 9) 同窗位级批 `k50swg_1227` 里的**容量锚**两发各自 `--need 1`：必须 PASS（在册结果 §3 G2 两锚落带内）
RUNARGS=(--need 1 --require-clock-audit); WANTPAT=""
case_run R9a_k50swg_anchor_c69 0 - k50swg_1227 zE50c69w_a1
case_run R9b_k50swg_anchor_f13 0 - k50swg_1227 zE50f13w_a1

# 10) **同一批里的 golden 轮在容量口径必须是 NA**（位级只证位级，不许冒充容量轮 ⇒ 位级轮不进分母这条得自己会响）
RUNARGS=(--need 1 --require-clock-audit); WANTPAT="无有效样本|NA"
case_run R10_k50swg_golden_isNA_notPASS 1 - k50swg_1227 zG50c69w_g1

# 11) K=49 取证批 `c69k49_1228`：C69 六发 `--need 6` 与 F13 两发 `--need 2` 各自成组 ⇒ 与在册"八发全 PASS"一致
RUNARGS=(--need 6 --require-clock-audit); WANTPAT=""
case_run R11a_k49_c69_n6 0 - c69k49_1228 zF49c69_b1 zF49c69_b2 zF49c69_b3 zF49c69_b4 zF49c69_b5 zF49c69_b6
RUNARGS=(--need 2 --require-clock-audit); WANTPAT=""
case_run R11b_k49_f13_n2 0 - c69k49_1228 zF49f13_a1 zF49f13_a2

# 12) **负控**：同一批八发混在一起要 `--need 8` ⇒ 必须 rc=1（两枚 .so = 两组指纹，分组永不相加 ⇒ 凑不出来）
RUNARGS=(--need 8 --require-clock-audit); WANTPAT="组"
case_run R12_k49_mixed8_mustNotReach 1 - c69k49_1228 zF49c69_b1 zF49c69_b2 zF49c69_b3 zF49c69_b4 \
  zF49c69_b5 zF49c69_b6 zF49f13_a1 zF49f13_a2

echo
echo "== 逐案输出已存到 $OUTDIR/R*.txt（复算全文，判读时引用它）"
if [[ $fails == 0 ]]; then
  echo "ALL OK —— ${ncase} 个案子与在册判定逐条一致（硬门全开，0 放宽，0 板窗）"
  exit 0
fi
echo "MISMATCH $fails 项 —— 不要改脚本迁就结论，先查档案"
exit 1
