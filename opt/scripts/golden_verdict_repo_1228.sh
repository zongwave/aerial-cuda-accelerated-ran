#!/bin/bash
# 仓库自带壳跑出来的 golden 档案的**位级机械判据**（12-28 新增）
#
# 分工：`golden_verdict_1228.sh` 吃**自研壳** tools/run31.sh 写的 `so_attr`；
#   这一支吃**仓库自带壳** opt/scripts/run_cmcc_bench.sh 写的 `summary.txt` + `provenance.txt`。
#   为什么要另写一支而不是直接套那支：仓库壳**根本不写 so_attr**（那是 run31.sh 的记法）
#   ⇒ 直接套用会把 12-22 那两轮合法的历史 golden 一律判成「缺档案」。那是**换尺**，不是收紧。
#
# 被点名的两处弱判据（改造前原样）：
#   clone_repro_golden.sh:106   grep -q "ref_check $K cells] PASS" "$OUT/summary.txt"
#   chain_golden50_1223.sh:60   has_pat "ref_check $K cells] PASS" && has_pat "other=\[\]"
# 三个洞：
#   ① 前缀匹配 ⇒ `[ref_check 50 cells] PASS (PDSCH: FAIL, …)` 也算过（三条子通道一个字没核）；
#   ② **从不核 provenance 里那两颗 .so** ⇒ 「裸 clone + 仓库默认值复现」可以其实是别的二进制跑出来的；
#   ③ 从不核时钟口径行与跑分卡 uuid ⇒ 锁频跑的、或换了卡的，都能被记成交付口径。
#
# 判据（读不出来 = 不过）：
#   R0 `summary.txt` 与 `provenance.txt` 都在（缺 ⇒ rc=2）
#   R1 `summary.txt` 有 `^rc=0 mode=golden K=<K> `；该行若带 `tag=` ⇒ 必须等于目录名
#   R2 有一行**恰好** `[ref_check <K> cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)`；
#      summary/run.log 里出现任何 `ref_check … FAIL` ⇒ 一律不过
#   R3 `provenance.txt` 的两颗 .so == 在册那臂；**没给期望臂 ⇒ 不给 PASS（rc=6，身份未定）**
#      可选核 `e2_head=<sha>` 与 bench（给了才核）；全部按**前缀**比 ⇒ 给 8 位或整串 md5 都对得上
#   R4 `gpu_guard on_target=N other=[]`：N>=1、other 为空、且全档无 `GPU_GUARD_FAIL`
#   R5 `summary.txt` 有 `lock_clocks=0`（0 = 交付口径不锁频 = boost）
#   R6 summary 里的跑分卡 uuid == 在册那张（缺省 GPU-98ff209b…，可用环境变量 WANT_GPU 覆盖）
#
# 退出码：0 全过｜2 档案缺失/读不出来｜3 任一要件不过（打印是哪一件）｜6 位级跑通了但**身份未定**
# 用法（命令行）：
#   bash golden_verdict_repo_1228.sh <rundir> <want_pair 形如 639ca66a+e5db91ea> [K=50] [want_head] [want_bench]
# 注：`want_pair`/`want_head`/`want_bench` 写 8 位（在册记法）或整串 md5 都行 —— 一律前缀比。

# ── 12-28 issue #1 §4 追补：同名条目出现**互不相同**的记录 ⇒ 一律不过（fail-closed）
#   旧写法一律 `grep … | head -1`：只要“对的那行”排在前面，后面再跟一条不同 md5 也照样放行。
#   取值先去重：0 条 = 读不出来 = 不过｜>=2 条互异 = 歧义 = 不过｜恰好 1 条才继续比值。
gv_unique_records() { printf '%s\n' "$1" | grep '[0-9a-zA-Z]' | sort -u; }

gv_record_verdict() {  # <取值多行> <在册值> <要件号> <名称> <exact|prefix>
  local raw=$1 want=$2 id=$3 nm=$4 how=${5:-prefix} vals n got
  vals=$(gv_unique_records "$raw"); n=$(printf '%s\n' "$vals" | grep -c .)
  if [ "$n" -ge 2 ]; then
    echo "✗ $id 同一档里 $nm 有 $n 条**互不相同**的记录（$(printf '%s ' $vals)）⇒ 身份有歧义，fail-closed"
    echo "    （旧 `head -1` 取第一条：对的那行排在前面就放行 —— 12-28 issue #1 §4 点名的口子）"
    return 1
  fi
  if [ "$n" = 0 ]; then
    echo "✗ $id 档案里读不出 $nm 的记录 ⇒ 读不出来 = 不过"
    return 1
  fi
  got=$vals
  if { [ "$how" = exact ] && [ "$got" = "$want" ]; } \
     || { [ "$how" = prefix ] && [ "${got:0:${#want}}" = "$want" ]; }; then
    echo "✓ $id $nm = ${got:0:8}"
    return 0
  fi
  echo "✗ $id $nm = ${got:0:8} ≠ 在册 $want ⇒ 位级证据不屬於这臂"
  return 1
}

golden_verdict_repo() {   # <rundir> <want_pair> [want_k] [want_head] [want_bench]
  local rd=${1:-} want=${2:-} k=${3:-50} whead=${4:-} wbench=${5:-}
  local want_gpu=${WANT_GPU:-GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648}
  local sm pv tag bad=0 line uuid got on other undetermined=0
  sm="$rd/summary.txt"; pv="$rd/provenance.txt"; tag=$(basename "${rd%/}")
  if [ ! -f "$sm" ] || [ ! -f "$pv" ]; then
    echo "✗ R0 缺 $(basename "$sm") 或 $(basename "$pv") ⇒ 六件一件都无从核对（读不出来 = 不过）"
    if [ -f "$rd/so_attr" ] && [ ! -f "$sm" ]; then
      echo "    提示：这一档只有自研壳 run31.sh 写的 so_attr ⇒ 该用 golden_verdict_1228.sh（两支判据不通用，别硬套）"
    fi
    [ -f "$sm" ] || echo "    实测：没有 $sm"
    [ -f "$pv" ] || echo "    实测：没有 $pv"
    return 2
  fi
  local wa=${want%%+*} wb=${want##*+}
  # ⚠ 必须**先拆两半再校验**：整串里有那个 `+`，它不在 [0-9a-f] 里 ⇒ 拿整串校验会把正品判成坏参数
  #   （第一版就踩在这里：正品直接 rc=2）。`-` 或空 = 明确声明不核身份 ⇒ 走 rc=6。
  case "${want//-/}" in
    "" ) undetermined=1 ;;
  esac
  if [ "$undetermined" = 0 ]; then
    case "$wa$wb" in
      "" | *[!0-9a-f]* ) echo "✗ R0 期望臂指纹没给对（want_pair=$want，要 十六进制+十六进制，或明确给 - 表示不核身份）"; return 2 ;;
    esac
  fi

  # ---- R1：这一发是不是「本轮、golden、K=<K>、rc=0」
  #   ⚠ 12-28 issue #1 §4：同档出现多条**互不相同**的 rc 行 = 歧义 ⇒ 不过（旧 `head -1` 取第一条）
  local r1uniq r1n ltag
  r1uniq=$(grep -E "^rc=[0-9]+ +mode=golden K=$k([[:space:]]|$)" "$sm" | sort -u)
  r1n=$(printf '%s\n' "$r1uniq" | grep -c '^rc=')
  if [ "$r1n" -ge 2 ]; then
    echo "✗ R1 同一档里有 $r1n 条**互不相同**的 mode=golden K=$k 记录 ⇒ 哪一发算数说不清，fail-closed"
    printf '%s\n' "$r1uniq" | sed 's/^/    | /'
    bad=1
  elif [ "$r1n" != 1 ]; then
    echo "✗ R1 没有 rc=0 mode=golden K=$k 这行 ⇒ 身份对不上（rc≠0 / 非 golden / K 不符）"
    echo "    实测 rc 行：$(grep -E '^rc=' "$sm" | head -1 || echo '(无)')"
    bad=1
  elif ! printf '%s\n' "$r1uniq" | grep -q '^rc=0'; then
    echo "✗ R1 那一行是 $(printf '%s' "$r1uniq" | awk '{print $1}')，不是 rc=0 ⇒ 不过"; bad=1
  else
    line=$r1uniq
    if printf '%s' "$line" | grep -q 'tag=' ; then
      ltag=$(printf '%s' "$line" | sed -n 's/.*tag=\([^[:space:]]*\).*/\1/p')
      if [ "$ltag" = "$tag" ]; then echo "✓ R1 ${line}"; else
        echo "✗ R1 档案自述 tag=$ltag 但目录名是 $tag ⇒ 拿错目录，不过"; bad=1
      fi
    else
      echo "✓ R1 ${line}"
    fi
  fi

  # ---- R2：恰好 K 格 + 三条子通道逐条 PASS（洞 ①）
  if grep -qE "^\[ref_check $k cells\] PASS \(PDSCH: PASS, PUSCH: PASS, PRACH: PASS\)[[:space:]]*$" "$sm"; then
    echo "✓ R2 [ref_check $k cells] PASS 且 PDSCH/PUSCH/PRACH 逐条 PASS"
  else
    echo "✗ R2 没有『恰好 $k 格 + 三子通道全 PASS』那一行 ⇒ 位级不过（旧前缀匹配会在这里放行）"
    echo "    实测 ref_check 行：$(grep -hE '\[ref_check' "$sm" "$rd/run.log" 2>/dev/null | head -2 | tr '\n' '|' || echo '(无)')"
    bad=1
  fi
  if grep -hqE '\[ref_check [0-9]+ cells\] FAIL' "$sm" "$rd/run.log" 2>/dev/null; then
    echo "✗ R2b summary/run.log 里出现 ref_check … FAIL ⇒ 无论有没有 PASS 行一律不过"; bad=1
  fi

  # ---- R3：运行时两颗 .so = 在册那臂（洞 ②）
  #   一律按**前缀**比：provenance 记整串 md5，在册记法只有 8 位 ⇒ 两种写法都要能对上，
  #   但不能反过来（拿 8 位的在册值去"匹配"整串里的任意位置 = 又是前缀匹配的洞）。
  if [ "$undetermined" = 1 ]; then
    echo "! R3 未给在册臂指纹 ⇒ 身份未定：位级可以算跑通，但**不许**记成某臂的位级证据"
    echo "    provenance 实测：$(grep -hE 'libcuphy(_ldpc)?\.so' "$pv" | awk '{printf "%s ", substr($1,1,8)}')"
  else
    local wa=${want%%+*} wb=${want##*+}
    gv_record_verdict "$(grep -E '^[0-9a-f]+ +[^[:space:]]*/libcuphy\.so([[:space:]]|$)' "$pv" | awk '{print $1}')" \
      "$wa" R3a "运行时 libcuphy.so" prefix || bad=1
    gv_record_verdict "$(grep -E '^[0-9a-f]+ +[^[:space:]]*/libcuphy_ldpc\.so([[:space:]]|$)' "$pv" | awk '{print $1}')" \
      "$wb" R3b "运行时 libcuphy_ldpc.so" prefix || bad=1
    if [ -n "$whead" ]; then
      gv_record_verdict "$(sed -n 's/^e2_head=\([0-9a-f]*\).*/\1/p' "$pv")" \
        "$whead" R3c "源树 e2_head" prefix || bad=1
    fi
    if [ -n "$wbench" ]; then
      gv_record_verdict "$(grep -E '^[0-9a-f]+ +[^[:space:]]*/cubb_gpu_test_bench$' "$pv" | awk '{print $1}')" \
        "$wbench" R3d "bench" prefix || bad=1
    fi
  fi

  # ---- R4：守卫
  local r4uniq r4n
  r4uniq=$(grep -E '^gpu_guard\b' "$sm" | sort -u); r4n=$(printf '%s\n' "$r4uniq" | grep -c '^gpu_guard')
  if [ "$r4n" -ge 2 ]; then
    echo "✗ R4 同一档里有 $r4n 条**互不相同**的 gpu_guard 记录 ⇒ 哪一条算数说不清，fail-closed"
    printf '%s\n' "$r4uniq" | sed 's/^/    | /'
    bad=1
  elif [ -z "$r4uniq" ]; then
    echo "✗ R4 抓不到 gpu_guard 记录 ⇒ on_target/other 无从核对（读不出来 = 不过）"; bad=1
  else
    line=$r4uniq
    on=$(printf '%s\n' "$line" | sed -n 's/.*on_target=\([0-9][0-9]*\).*/\1/p')
    other=$(printf '%s\n' "$line" | sed -n 's/.*other=\[\([^]]*\)\].*/\1/p')
    if [ "${on:-0}" -ge 1 ] 2>/dev/null && [ -z "${other// /}" ] \
       && ! grep -hq 'GPU_GUARD_FAIL' "$sm" "$rd/run.log" 2>/dev/null; then
      echo "✓ R4 ${line##*gpu_guard }"
    else
      echo "✗ R4 守卫不过：on_target=${on:-缺} other=[${other}]（要 on_target>=1、other 空、全档无 GPU_GUARD_FAIL）"; bad=1
    fi
  fi

  # ---- R5：口径行（锁频跑的不许记成交付口径）
  if grep -q 'lock_clocks=0' "$sm"; then
    echo "✓ R5 lock_clocks=0（交付口径 = boost 不锁频）"
  else
    echo "✗ R5 没有 lock_clocks=0 ⇒ 口径不是 boost（或压根没记）⇒ 不许记成交付口径位级证据"
    echo "    实测 clocks 行：$(grep -E 'clocks_sm|lock_clocks' "$sm" | head -1 || echo '(无)')"; bad=1
  fi

  # ---- R6：跑分卡
  local uuidv nuuid
  uuidv=$(grep -Eo 'GPU-[0-9a-f-]{8,}' "$sm" | sort -u); nuuid=$(printf '%s\n' "$uuidv" | grep -c 'GPU-')
  if [ "$nuuid" -ge 2 ]; then
    echo "✗ R6 summary 里出现 $nuuid 个**互不相同**的 uuid（$(printf '%s ' $uuidv)）⇒ 跑分卡有歧义，fail-closed"; bad=1
  elif [ "$nuuid" = 0 ]; then
    echo "✗ R6 summary 里读不出跑分卡 uuid ⇒ 单卡这条证不了（读不出来 = 不过）"; bad=1
  elif [ "$uuidv" = "$want_gpu" ]; then
    echo "✓ R6 跑分卡 = $uuidv"
  else
    echo "✗ R6 跑分卡 $uuidv ≠ 在册 $want_gpu ⇒ 不是那张单卡（确属换卡请显式给 WANT_GPU，别改档案）"; bad=1
  fi

  [ "$bad" = 0 ] || { echo "⇒ 位级门不过：$tag（上面带 ✗ 的每一件都得由人读档案后才能改口）"; return 3; }
  if [ "$undetermined" = 1 ]; then
    echo "⇒ 位级 R1/R2/R4/R5/R6 全过，但 R3 身份未定 ⇒ 结论停在 rc=6，别写进交付包：$tag"; return 6
  fi
  echo "⇒ 位级门 R1~R6 全过（机械判据，无需人工解释）：$tag"
  return 0
}

if [ "${BASH_SOURCE[0]:-$0}" = "$0" ]; then
  golden_verdict_repo "$@"
  exit $?
fi
