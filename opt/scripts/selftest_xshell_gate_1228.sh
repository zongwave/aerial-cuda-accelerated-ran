#!/usr/bin/env bash
# =============================================================================
# selftest_xshell_gate_1228.sh —— 开门口径件 xpair_gate_1228.sh 的自检
#
# 全部走**注入**：LOAD_SRC 指向一个假 load 源（读变量 LOADV）、now_epoch 换成脚本化时间源，
# 不碰 /proc/loadavg、不碰锁、不碰 GPU、不写临时文件。⇒ **合成注入自检，不是板上实测**。
# 每条用例都必须在**真件**上跑（source 同一个文件），这里不许复制第二份判据逻辑。
# =============================================================================
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
LIB="$HERE/xpair_gate_1228.sh"
[ -f "$LIB" ] || { echo "缺门件正本 $LIB ⇒ 自检无从跑起"; exit 2; }
T0=1700000000
P=0; F=0
ok() { printf 'OK    %s\n' "$1"; P=$((P+1)); }
no() { printf 'FAIL  %s（%s）\n' "$1" "$2"; F=$((F+1)); }

# run_case <脚本体>：干净子 shell 里 source 门件后执行；体内用 LOADV=<数> 改假 load
run_case() {
  LOAD_SRC=fake_load bash -uo pipefail -c "
    fake_load() { echo \"\${LOADV:-99}\"; }
    . '$LIB'
    $1
  "
}
# 时间源脚本化：tshift <秒> ⇒ 之后 now_epoch 返回 T0+秒
TSH='now_epoch() { echo $(( %d + TS )); }'

# ── T1 只安静 5 分钟（要求 10）⇒ 不开门 ──────────────────────────────────────
if run_case "QUIET_MIN=10; LOADV=20; TS=0;  $(printf "$TSH" $T0); quiet_ready
             TS=$((5*60)); quiet_ready"; then
  no T1 "只安静 5min 竟然开了门"
else ok "T1 只安静 5/10min ⇒ 不开门"; fi

# ── T2 连续安静满 10 分钟 ⇒ 开门 ─────────────────────────────────────────────
if run_case "QUIET_MIN=10; LOADV=20; TS=0;  $(printf "$TSH" $T0); quiet_ready
             TS=$((10*60)); quiet_ready"; then
  ok "T2 连续安静满 10min ⇒ 开门"
else no T2 "满 10min 仍不开门"; fi

# ── T3 中途破线 ⇒ 计数归零：安静 5min → 高载 → 再安静 9min 仍不够 ──────────────
if run_case "QUIET_MIN=10; LOADV=20; TS=0;  $(printf "$TSH" $T0); quiet_ready
             LOADV=99; TS=$((5*60)); quiet_ready
             LOADV=20; TS=$((6*60)); quiet_ready
             TS=$((15*60)); quiet_ready"; then
  no T3 "破线后没归零，把旧窗口累计进来了"
else ok "T3 中途破线 ⇒ 安静计数归零（再安静 9min 仍不开门）"; fi

# ── T4 破线之后重新连续满 10 分钟 ⇒ 开门（归零点没算错）───────────────────────
if run_case "QUIET_MIN=10; LOADV=20; TS=0;  $(printf "$TSH" $T0); quiet_ready
             LOADV=99; TS=$((5*60)); quiet_ready
             LOADV=20; TS=$((6*60)); quiet_ready
             TS=$((16*60)); quiet_ready"; then
  ok "T4 破线后重新连续满 10min ⇒ 开门"
else no T4 "归零点算错，重新安静满 10min 也不开"; fi

# ── T10 外部扰动（别人在跑分 / 锁在别人手里）⇒ quiet_reset 归零 ────────────────
# 没有这一条的后果：QUIET_SINCE 只跟 load5 走 ⇒ 别人连跑两小时分的那一刻，计数还停在两小时之前，
# 他一收摊我们立刻开门，"连续安静"等于没等。这里直接测门件给的 quiet_reset。
if run_case "QUIET_MIN=10; LOADV=20; TS=0;  $(printf "$TSH" $T0); quiet_ready
             TS=$((8*60)); quiet_ready
             quiet_reset
             TS=$((9*60)); quiet_ready
             TS=$((18*60)); quiet_ready"; then
  no T10 "quiet_reset 没起作用：归零后又把归零之前的窗口累计进来了"
else ok "T10 扰动后 quiet_reset ⇒ 计数从归零点重算（再安静 9min 仍不开门）"; fi
# ── T10b 归零之后重新连续满 10 分钟 ⇒ 仍能开门（归零不许把门焊死）───────────────
if run_case "QUIET_MIN=10; LOADV=20; TS=0;  $(printf "$TSH" $T0); quiet_ready
             TS=$((8*60)); quiet_ready
             quiet_reset
             TS=$((9*60)); quiet_ready
             TS=$((19*60)); quiet_ready"; then
  ok "T10b 归零点之后重新连续满 10min ⇒ 开门"
else no T10b "归零点算错，重新安静满 10min 也不开"; fi


# ── T11 缺省 QUIET_MIN=2 可用（这条是给"为什么不是 10"兜底的）──────────────────
# 实测这台机器连续 <26 最长只有 8.6min（正文 §5.5.109），所以缺省必须落在这台机器给得出的范围里，
# 否则门永远不开、整晚白等。这里用注入的时间源确认缺省值下 1min 不开、2min 就开。
if run_case "LOADV=20; TS=0; $(printf "$TSH" $T0); quiet_ready
             TS=$((60)); quiet_ready"; then
  no T11 "缺省 QUIET_MIN 下只安静 1min 就开门了（缺省值可能被改小或归零逻辑失效）"
else ok "T11 缺省 QUIET_MIN=2：只安静 1min ⇒ 不开门"; fi
if run_case "LOADV=20; TS=0; $(printf "$TSH" $T0); quiet_ready
             TS=$((2*60)); quiet_ready"; then
  ok "T11b 缺省 QUIET_MIN=2：连续安静满 2min ⇒ 开门（缺省值在这台机器可达的区间内）"
else no T11b "缺省 QUIET_MIN=2 却满 2min 不开门"; fi

# ── T5 load5 恰等于阈值 ⇒ 不过（与仓库壳的 exit !(l<q) 同一条式子）─────────────
if run_case "LOADV=26; LOADMAX=26; load_ok"; then no T5 "load5==阈值 被判成过"
else ok "T5 load5 恰等于 LOADMAX ⇒ 严格小于才算过"; fi

# ── T6 Q5 相邻线：89min 在窗口内、91min 破线 ──────────────────────────────────
A=$(run_case "Q5_ADJ_MIN=90; now_epoch(){ echo $((T0+89*60)); }; q5_line_ok $T0; echo \$?")
B=$(run_case "Q5_ADJ_MIN=90; now_epoch(){ echo $((T0+91*60)); }; q5_line_ok $T0; echo \$?")
if [ "$A" = 0 ] && [ "$B" != 0 ]; then ok "T6 Q5 相邻线：89min 允许 / 91min 放弃整批（实测 rc=$A/$B）"
else no T6 "89min rc=$A（应为 0）、91min rc=$B（应非 0）"; fi

# ── T7 第一发没有上一发 ⇒ 不受 Q5 约束 ───────────────────────────────────────
C=$(run_case "Q5_ADJ_MIN=90; now_epoch(){ echo $((T0+999999)); }; q5_line_ok 0; echo \$?")
[ "$C" = 0 ] && ok "T7 第一发（无上一发）不受 Q5 约束" || no T7 "第一发被 Q5 挡住（rc=$C）"

# ── T8 三个缺省值钉死（改这三个数 = 改口径，必须像 §5.5.109 那样拿实测分布来改）─────
DEF=$(run_case 'echo "$LOADMAX/$QUIET_MIN/$Q5_ADJ_MIN"' | tail -1)
[ "$DEF" = "26/2/90" ] && ok "T8 缺省口径钉住 26/2/90（实测 $DEF）" || no T8 "实测 $DEF（应为 26/2/90）"

# ── T9 两壳阈值不许分叉（门对称化的根）───────────────────────────────────────
# 仓库壳 `cap_repoN_1223.sh` 若在本机可见就真比；不可见只写"未审"，不假装过。
# 搜索范围只限给定目录，绝不扫全盘（踩过一次）。
CAND=""
for d in "${XG_REPO_DIR:-}" "$HERE" "$HOME/wzong/workspace/airan/tools"; do
  [ -n "$d" ] && [ -f "$d/cap_repoN_1223.sh" ] && { CAND="$d/cap_repoN_1223.sh"; break; }
done
if [ -n "$CAND" ]; then
  RQ=$(grep -oE '^QMAX=\$\{QMAX:-[0-9]+\}' "$CAND" | grep -oE '[0-9]+' | head -1)
  if [ "$RQ" = "26" ]; then ok "T9 两壳阈值同值（门件 26 = $(basename "$CAND") 的 QMAX 缺省）"
  else no T9 "$CAND 的 QMAX 缺省是 ${RQ:-读不到}，与门件 26 分叉"; fi
else
  echo "NOTE  给定目录里没有 cap_repoN_1223.sh ⇒ T9 那一维未审（板上以 tools/ 副本为准）"
  ok "T9 未审（没有可比对的仓库壳副本，不假装过）"
fi

echo ""
echo "自检 $((P+F)) 格：合预期 $P ／ 不合 $F（**合成注入自检，不是板上实测**）"
[ "$F" = 0 ] || exit 1
