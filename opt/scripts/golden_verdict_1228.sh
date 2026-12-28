#!/bin/bash
# golden 轮**位级判据**的机械可判版（12-28 新增，来源 = GitHub issue #1 复核意见 §4）
#
# 被复核到的形状（`k50swg_1227.sh` 旧 `golden_verdict()`）：
#     grep -E '^rc=0 ' "$sa" && grep -E '\[ref_check .* cells\] PASS' "$sa"
# 三个洞：
#   ① `[ref_check .* cells]` 是**通配** ⇒ `[ref_check 49 cells] PASS`（少一格）也算位级过；
#   ② 只匹配到 `[ref_check 50 cells] PASS` 这半句，**三个子通道一个字没核** ⇒
#      `(PDSCH: PASS, PUSCH: PASS)`（缺 PRACH）或 `(… PRACH: FAIL)` 照样放行；
#   ③ **从不核对运行时 `.so` 指纹** ⇒ 拿 F13 那臂跑出来的 golden 可以被记成 C69 臂的位级证据。
# 后果与"时钟门"同型：不是崩，是**证据悄悄降级**——档案里写着 G1 三件齐，实际只核了 rc。
#
# 本工装把三件都变成机械判据，且**读不出来 = 不过**（fail-closed）：
#   C1 `so_attr` 里有 `rc=0 mode=golden K=<K> tag=<本轮目录名>`（tag 从目录名取 ⇒ 拿错目录也算不过）
#   C2 有一行**恰好** `[ref_check <K> cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)`；
#      同一文件里出现任何 `ref_check … FAIL` ⇒ 直接不过（防一行 PASS 一行 FAIL 混排）
#   C3 运行时两行 `<md5> …/libcuphy.so`、`<md5> …/libcuphy_ldpc.so` 与**指定那臂**的在册指纹相等
#   C4 守卫 `on_target>=1` 且 `other=[]` 且没有 `GPU_GUARD_FAIL`
# 退出码：0 四件齐｜2 档案缺失/读不出来｜3 任一要件不过（打印到底是哪件）
#
# 用法 A（被壳 source，沿用 clock_gate 那套约定）：
#     [ -f "$P/tools/golden_verdict_1228.sh" ] || { echo "缺工装 ⇒ 不起"; exit 2; }
#     . "$P/tools/golden_verdict_1228.sh"
#     golden_verdict "$P/runs31/$T" "$WANT_C69" 50
# 用法 B（命令行，对着档案目录直接判）：
#     bash golden_verdict_1228.sh <rundir> <want_pair 形如 89e1ff7c+7206838a> [K=50]
# ⚠ 这里比的是 so_attr 里记的 **8 位 md5 前缀**（run31.sh 的记法），不是整串 md5；
#   同机诱饵目录（`libs_arm/_probe_broken_1226/`）走的是**起轮前的身份门**，不在本判据职责内。

golden_verdict() {   # golden_verdict <rundir> <want_pair> [want_k]
  local rd=${1:-} want=${2:-} k=${3:-50}
  local bad=0 tag sa g on other want_a want_b line
  if [ ! -f "$rd/so_attr" ]; then
    echo "✗ C0 缺 $rd/so_attr ⇒ 四件一件都无从核对（读不出来 = 不过）"
    return 2
  fi
  sa="$rd/so_attr"; tag=$(basename "${rd%/}")
  want_a=${want%%+*}; want_b=${want##*+}
  case "$want_a$want_b" in "" | *[!0-9a-f]*)
    echo "✗ C0 期望臂指纹没给对（want_pair=$want，要 十六进制+十六进制）⇒ 不过"; return 2 ;;
  esac

  # ---- C1：这一发到底是不是"本轮、golden、K=<K>、rc=0"
  line=$(grep -E "^rc=0 mode=golden K=$k tag=$tag([[:space:]]|$)" "$sa" | head -1)
  if [ -n "$line" ]; then
    echo "✓ C1 ${line%% *} ${line##*mode=}"
  else
    echo "✗ C1 没有 rc=0 mode=golden K=$k tag=$tag 这行 ⇒ 身份对不上（rc≠0 / 非 golden / K 不符 / 拿错目录）"
    echo "    实测 rc 行：$(grep -E '^rc=' "$sa" | head -1 || echo '(无)')"
    bad=1
  fi

  # ---- C2：恰好 K 格 + 三条子通道逐条 PASS（旧判据的 ①② 就堵在这里）
  if grep -qE "^\[ref_check $k cells\] PASS \(PDSCH: PASS, PUSCH: PASS, PRACH: PASS\)[[:space:]]*$" "$sa"; then
    echo "✓ C2 [ref_check $k cells] PASS 且 PDSCH/PUSCH/PRACH 三条子通道逐条 PASS"
  else
    echo "✗ C2 没有『恰好 $k 格 + 三子通道全 PASS』那一行 ⇒ 位级不过（旧通配判据会在这里放行）"
    echo "    实测 ref_check 行：$(grep -E '\[ref_check' "$sa" | head -2 | tr '\n' '|' || echo '(无)')"
    bad=1
  fi
  if grep -qE '\[ref_check [0-9]+ cells\] FAIL' "$sa"; then
    echo "✗ C2b 同档出现 ref_check … FAIL ⇒ 无论有没有 PASS 行，一律不过"
    bad=1
  fi

  # ---- C3：运行时 .so = 指定那臂（旧判据的 ③）
  local c3=0
  line=$(grep -E "^$want_a [^[:space:]]*/libcuphy\.so([[:space:]]|$)" "$sa" | head -1)
  if [ -n "$line" ]; then echo "✓ C3a 运行时 libcuphy.so = $want_a"; else
    echo "✗ C3a 运行时 libcuphy.so ≠ 在册 $want_a ⇒ 位级证据不屬於这臂"
    echo "    实测：$(grep -E '^[0-9a-f]+ .*/libcuphy\.so' "$sa" | head -1 || echo '(无该行)')"
    c3=1
  fi
  line=$(grep -E "^$want_b [^[:space:]]*/libcuphy_ldpc\.so([[:space:]]|$)" "$sa" | head -1)
  if [ -n "$line" ]; then echo "✓ C3b 运行时 libcuphy_ldpc.so = $want_b"; else
    echo "✗ C3b 运行时 libcuphy_ldpc.so ≠ 在册 $want_b ⇒ 位级证据不屬於这臂"
    echo "    实测：$(grep -E '^[0-9a-f]+ .*/libcuphy_ldpc\.so' "$sa" | head -1 || echo '(无该行)')"
    c3=1
  fi
  [ "$c3" = 0 ] || bad=1

  # ---- C4：守卫（与 score_run.py 同向，只收紧不放宽）
  g=$(grep -E 'gpu_guard\b' "$sa" | tail -1)
  if [ -z "$g" ]; then
    echo "✗ C4 抓不到 gpu_guard 记录 ⇒ on_target/other 无从核对（读不出来 = 不过）"; bad=1
  else
    on=$(printf '%s\n' "$g" | sed -n 's/.*on_target=\([0-9][0-9]*\).*/\1/p')
    other=$(printf '%s\n' "$g" | sed -n 's/.*other=\[\([^]]*\)\].*/\1/p')
    if [ "${on:-0}" -ge 1 ] 2>/dev/null && [ -z "${other// /}" ] \
       && ! grep -q 'GPU_GUARD_FAIL' "$sa"; then
      echo "✓ C4 ${g##*gpu_guard }"
    else
      echo "✗ C4 守卫不过：on_target=${on:-缺} other=[${other}]（要求 on_target>=1、other 为空、无 GPU_GUARD_FAIL）"
      bad=1
    fi
  fi

  [ "$bad" = 0 ] && { echo "⇒ G1 四件齐（位级 PASS 的机械判据全过）：$tag"; return 0; }
  echo "⇒ G1 不过：$tag（上面带 ✗ 的每一件都得由人读档案后才能改口，脚本不代人下结论）"
  return 3
}

# 命令行模式（被 source 时不会进来）
if [ "${BASH_SOURCE[0]:-$0}" = "$0" ]; then
  golden_verdict "$@"
  exit $?
fi
