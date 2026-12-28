#!/bin/bash
# `clock_gate_1228.sh` 的自检（**合成桩自检，不是 GPU 实测**，12-28，来源 issue #1 §3/§4 的 fail-open 复核）
# 覆盖：正常通过 / -rgc rc≠0 / rc=0 但没印 All done / 还原后仍被锁 / 读不出来 ⇒ 四种不过都必须拦；
# 外加一条**负控**：把当年那段旧写法（吞 rc + 无条件 return 0）拿同一枚"仍被锁"的桩跑一遍，
# 证明旧工装确实会放行业次（这就是复核意见说的那个洞，不是想象出来的）。
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
CASES=(); PASS=0; FAIL=0
ok()   { CASES+=("OK   $1"); PASS=$((PASS+1)); }
bad()  { CASES+=("FAIL $1"); FAIL=$((FAIL+1)); }

TD=$(mktemp -d); trap 'mv "$TD" "${TD}.used" 2>/dev/null || true' EXIT
SB=$TD/stub; mkdir -p "$SB"
cat > "$SB/sudo" <<'EO'
#!/bin/bash
# 只剥 sudo 的口令相关开关，其余原样转给真命令；剥完是空 ⇒ 明确报错，绝不"什么都不做也算过"
while [ $# -gt 0 ]; do
  case "$1" in
    -S) shift ;;
    -p) shift 2 ;;
    --) shift; break ;;
    *) break ;;
  esac
done
[ $# -gt 0 ] || { echo "stub sudo: 没有可执行的命令" >&2; exit 99; }
exec "$@"
EO
cat > "$SB/nvidia-smi" <<'EO'
#!/bin/bash
# MODE: ok | rc | noalldone | locked | na
args="$*"
case "$args" in
  *-rgc*)
    case "$MODE" in
      rc)        echo "The user provided is not authorized to perform requested operation" >&2; exit 4 ;;
      noalldone) echo "No units are available for the operation" ; exit 0 ;;
      *)         echo "All done." ; exit 0 ;;
    esac ;;
esac
case "$args" in
  *clocks.applications.graphics*) echo "$APPS" ; exit 0 ;;
  *clocks.sm*)                    echo 2475    ; exit 0 ;;
esac
case "$args" in
  *-q*)
    printf '    Applications Clocks\n        Graphics                          : %s MHz\n' "$APPS"
    printf '    Default Applications Clocks\n        Graphics                          : %s MHz\n' "$DEF"
    exit 0 ;;
esac
exit 0
EO
chmod +x "$SB/nvidia-smi" "$SB/sudo"

run_gate() { # run_gate <MODE> <APPS> <DEF> ⇒ 打印 "rc|日志"
  MODE=$1 APPS=$2 DEF=$3 PATH="$SB:$PATH" bash -c '
    set -uo pipefail
    GPU_ID=4; PW=x; L=""
    log() { L="$L
[$*]"; }
    . "'"$HERE"'/clock_gate_1228.sh"
    clock_gate; rc=$?
    printf "%s|%s" "$rc" "$L"'
}

out=$(run_gate ok 2520 2520);        rc=${out%%|*}
[ "$rc" = 0 ] && case_ok=1 || case_ok=0
[ $case_ok = 1 ] && printf '%s' "$out" | grep -q "时钟门过" && ok "正常（Apps=Default=2520）⇒ rc=0 并印「时钟门过」" || bad "正常档应 rc=0：$out"

out=$(run_gate rc 2520 2520);        rc=${out%%|*}
[ "$rc" = 4 ] && printf '%s' "$out" | grep -q "不起这一轮" && ok "-rgc rc≠0 ⇒ rc=4 且明说不起这一轮" || bad "rc≠0 档应 rc=4：$out"

out=$(run_gate noalldone 2520 2520); rc=${out%%|*}
[ "$rc" = 4 ] && ok "rc=0 但没印 All done ⇒ 仍算失败（rc=4）" || bad "noalldone 档应 rc=4：$out"

out=$(run_gate locked 1980 2520);    rc=${out%%|*}
[ "$rc" = 5 ] && printf '%s' "$out" | grep -q "还被锁着" && ok "还原后 Apps=1980≠Default=2520 ⇒ rc=5 并点出「还被锁着」" || bad "locked 档应 rc=5：$out"

out=$(run_gate na N/A 2520);         rc=${out%%|*}
[ "$rc" = 5 ] && ok "读不出来（Apps=N/A）⇒ 也拦（fail-closed，rc=5）" || bad "N/A 档应 rc=5：$out"

# 负控：当年那段旧写法在同一枚"仍被锁"的桩下会放行
oldout=$(MODE=locked APPS=1980 DEF=2520 PATH="$SB:$PATH" bash -c '
  set -uo pipefail
  GPU_ID=4; PW=x
  q() { nvidia-smi -i "$GPU_ID" --query-gpu=clocks.sm --format=csv,noheader,nounits; }
  log() { echo "[$*]"; }
  printf "%s\n" "$PW" | sudo -S -p "" nvidia-smi -i "$GPU_ID" -rgc >/dev/null 2>&1
  log "已请求还原默认调频（-rgc）；clocks.sm=1000MHz → $(q)MHz（boost 口径）"
  exit 0')
oldrc=$?
[ "$oldrc" = 0 ] && printf '%s' "$oldout" | grep -q "boost 口径" \
  && ok "负控：旧写法在同一枚「仍被锁」桩下 rc=0 且日志写 boost 口径 ⇒ 复核意见说的洞成立（旧工装确实放行）" \
  || bad "负控没复现当年的形状：$oldout"

# 结构性：两个跑分批次的壳都必须挂这道门，且缺 helper 时拒绝起批
for f in c69k49_1228.sh k50swg_1227.sh; do
  grep -qF '. "$P/tools/clock_gate_1228.sh"' "$HERE/$f" && grep -qF 'clock_gate || return $?' "$HERE/$f" \
    && ok "$f 挂了时钟门（缺 helper 直接 exit 2，且 unlock 只看 clock_gate 的 rc）" || bad "$f 没挂上时钟门"
done
for f in clock_gate_1228.sh c69k49_1228.sh k50swg_1227.sh; do
  bash -n "$HERE/$f" && ok "$f 语法过" || bad "$f 语法不过"
done

printf '%s\n' "${CASES[@]}"
echo "selftest_clock_gate_1228: $PASS/$((PASS+FAIL))（**合成桩自检，不是 GPU 实测**）"
[ "$FAIL" = 0 ]
