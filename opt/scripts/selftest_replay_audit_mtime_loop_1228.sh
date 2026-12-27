#!/bin/bash
# selftest_replay_audit_mtime_loop_1228.sh —— 硬门 ⑦ 的**循环完整性**自检：0 板窗、不碰真卡、CI 可跑。
#
# 为什么专门开这一支（12-27 22:0x UTC 实测抓到的事故）：
#   mtime_reconcile() 的名单是一个 here-string 喂给 `while IFS= read -r t`，而循环体里那句 ssh **没带 -n**
#   ⇒ ssh 继承了循环的 stdin，把名单剩下的部分**整口吃掉** ⇒ 循环只走第一轮就自然结束。
#   更糟的是旧版汇总是 if/else 推出来的（没 FAIL 没 NOTE ⇒ "全部一致"）⇒ 屏幕上照样印
#   "⇒ 全部一致（±2s）"，看起来是 N 轮全对上，实际只审了 1 轮。档案里的实证：
#   patches1226/c69k51xsh_1226/full_check.txt（六轮只印 zK51c69_r1 一行）、
#   patches1226/f13k50xsh_1226/full_check.txt（只印 zK50f13s_r1 一行）。
#
# 已有自检 selftest_replay_pguard_1225.sh 挡不住这一类：它的 stub ssh **不读 stdin**，
# 所以"名单被吞"这个失手形状对它根本不存在（T4b 只有两轮，被吞后仍报"全部一致"）。
# 本自检的关键就是换一个**会吃 stdin 的 stub ssh**，把真实机理复刻出来。
#
# 四个用例：
#   G1 结构门：mtime_reconcile() 里每条 ssh 必须带 -n，且计数器自证那段必须还在（不依赖 ssh，CI 必跑）
#   G2 正例  ：3 轮两边都在 ⇒ 必须出现 **3 行** OK 且汇总写 "3/3 轮全部一致"
#   G3 反例  ：3 轮只有本地有、"板上"全没 ⇒ 必须 **3 行** NOTE + "0/3"，且**绝不**出现"全部一致"
#   G4 负控  ：把副本里那条 stat ssh 的 -n 摘掉（=复刻 12-27 的 bug）⇒ 必须被计数器抓住
#              （"只走了 1/3 轮"），**绝不**出现"全部一致"，且整脚本 rc=9
# 用法：bash opt/scripts/selftest_replay_audit_mtime_loop_1228.sh    退出码 0 = 四例全如预期
set -uo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
TARGET=$REPO/opt/scripts/replay_k50_audit_1225.sh
[ -f "$TARGET" ] || { echo "找不到 $TARGET"; exit 2; }
TMP=$(mktemp -d)
trap 'trap - EXIT; chmod -R u+w "$TMP" 2>/dev/null; python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$TMP"' EXIT
BIN=$TMP/bin; BOARD_DIR=$TMP/board/runs31; LOCAL=$TMP/local
mkdir -p "$BIN" "$BOARD_DIR" "$LOCAL"
ROUNDS="lt1,lt2,lt3"
ROUNDS_ARR=(lt1 lt2 lt3)

# ---- 本地档案：三轮 + 带表头的时钟流水（⑦ 只看 summary.txt 的 mtime，内容无所谓）
printf 'ts_utc,gpu,sm_clock_MHz\n2026-12-27T00:00:00Z,4,2500\n' > "$LOCAL/gpu4.csv"
for t in "${ROUNDS_ARR[@]}"; do
  mkdir -p "$LOCAL/$t"
  printf 'synthetic summary %s\n' "$t" > "$LOCAL/$t/summary.txt"
  printf 'ffffffff libcuphy.so\n'      > "$LOCAL/$t/so_attr"
done
find "$LOCAL" -type f -exec touch -d '3 hours ago' {} +

# ---- stub ssh：**会吃 stdin**（这就是事故机理本身）；其余只实现 stat -c %Y 那一种调用
cat > "$BIN/ssh" <<'EOS'
#!/bin/bash
have_n=0; cmd=""
for a in "$@"; do
  case "$a" in
    -n) have_n=1 ;;
    -*) ;;
    *) case "$a" in *" "*) cmd=$a ;; esac ;;
  esac
done
[ "$have_n" = 1 ] || cat >/dev/null          # 不带 -n ⇒ 把循环的 stdin（剩下那串名单）吃掉
path=$(printf '%s\n' "$cmd" | sed -n 's/.*stat -c %Y \([^ ]*\).*/\1/p')
[ -n "$path" ] || exit 0
stat -c %Y "$path" 2>/dev/null || exit 1
EOS
chmod +x "$BIN/ssh"

fail=0
chk() { # $1=描述  $2=条件真值(0/1)
  if [ "$2" = 0 ]; then echo "   ✓ $1"; else echo "   ✗ $1"; fail=1; fi
}
chk_absent() { # $1=描述  $2=输出  $3=不许出现的串 —— 汇总句是否被误印，靠"grep 不到"来判
  if printf '%s\n' "$2" | grep -q "$3"; then
    echo "   ✗ $1（实际印出了「$3」）"; fail=1
  else
    echo "   ✓ $1"
  fi
}
run() { # $1=脚本  $2=本地档案根
  env PATH="$BIN:$PATH" BOARD=fakeboard RUNS31=$BOARD_DIR \
    bash "$1" --local "$2" --rounds "$ROUNDS" --golden none --xshell none \
         --build-check off --no-clock-audit 2>&1
}

echo "== G1 结构门：循环体里的 ssh 必须带 -n，计数器自证必须在场 =="
body=$(awk '/^mtime_reconcile\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$TARGET")
chk "取到了 mtime_reconcile() 函数体（$(printf '%s\n' "$body" | grep -c .) 行）" \
    "$([ -n "$body" ] && echo 0 || echo 1)"
# 只认**命令行位置**上的 ssh（`ssh -…`）：那句 FAIL 提示里也写着"ssh 必须带 -n"，按词匹配会自己咬自己。
ssh_lines=$(printf '%s\n' "$body" | grep -v '^[[:space:]]*#' | grep -c 'ssh -' || true)
chk "函数体内有 ssh 调用（$ssh_lines 条，>=1）" "$([ "$ssh_lines" -ge 1 ] && echo 0 || echo 1)"
no_n=$(printf '%s\n' "$body" | grep -v '^[[:space:]]*#' | grep 'ssh -' | grep -vc ' -n ' || true)
chk "这些 ssh **全部**带 -n（漏 -n 的有 $no_n 条）" "$([ "${no_n:-0}" = 0 ] && echo 0 || echo 1)"
printf '%s\n' "$body" | grep -qF '[ "$n" -ne "$want" ]'; chk "计数器自证那段在场（n≠want ⇒ 判 bad）" "$?"
[ "$fail" = 0 ] || { echo "G1 没过，后面不用跑"; exit 1; }

echo "== G2 正例：三轮两边都在 ⇒ 必须逐轮三行 OK，汇总写 3/3 =="
for t in "${ROUNDS_ARR[@]}"; do
  mkdir -p "$BOARD_DIR/$t"
  printf 'board summary %s\n' "$t" > "$BOARD_DIR/$t/summary.txt"
  touch -r "$LOCAL/$t/summary.txt" "$BOARD_DIR/$t/summary.txt"   # mtime 对齐 = 模拟带 -p 的拷贝
done
out=$(run "$TARGET" "$LOCAL")
n_ok=$(printf '%s\n' "$out" | grep -c '^   OK   lt' || true)
chk "OK 行数 == 3（实得 $n_ok）" "$([ "$n_ok" = 3 ] && echo 0 || echo 1)"
printf '%s\n' "$out" | grep -q '3/3 轮全部一致'; chk "汇总由计数器驱动（出现「3/3 轮全部一致」）" "$?"

echo "== G3 反例：板上三轮全取不到 ⇒ 三行 NOTE + 0/3，且不许出现「全部一致」 =="
mv "$BOARD_DIR" "$TMP/board_eaten"   # 板上目录整块挪走 = 那一侧原件没了
mkdir -p "$BOARD_DIR"
out=$(run "$TARGET" "$LOCAL")
n_note=$(printf '%s\n' "$out" | grep -c 'NOTE lt' || true)
chk "NOTE 行数 == 3（实得 $n_note ⇒ 少于 3 就说明名单被吞）" "$([ "$n_note" = 3 ] && echo 0 || echo 1)"
printf '%s\n' "$out" | grep -q '0/3 轮对上一致'; chk "汇总写「0/3 轮对上一致」" "$?"
chk_absent "屏幕上没有「全部一致」（被吞的正是这一句）" "$out" "全部一致"

echo "== G4 负控：复刻 12-27 的 bug（摘掉 stat ssh 的 -n）⇒ 必须由计数器抓住 =="
# 把 G3 挪走的"板上原件"照 G2 那样放回来：负控要和事故当时的形状一致（两边都在、只有 -n 的区别），
# 否则"OK 行数为 0"会因为板上没档而**白过**，测不到"只审第一轮"这个真正的失手形状。
for t in "${ROUNDS_ARR[@]}"; do
  mkdir -p "$BOARD_DIR/$t"
  printf 'board summary %s\n' "$t" > "$BOARD_DIR/$t/summary.txt"
  touch -r "$LOCAL/$t/summary.txt" "$BOARD_DIR/$t/summary.txt"
done
BROKEN=$TMP/replay_broken.sh
python3 - "$TARGET" "$BROKEN" <<'PY'
import io, sys
src, dst = sys.argv[1], sys.argv[2]
s = io.open(src, encoding="utf-8").read()
needle = 'r=$(ssh -n -o BatchMode=yes'
assert s.count(needle) == 1, "锚点不唯一，负控没做成：%d" % s.count(needle)
io.open(dst, "w", encoding="utf-8").write(s.replace(needle, 'r=$(ssh -o BatchMode=yes'))
PY
chk "负控副本已生成（stat ssh 的 -n 被摘掉）" "$([ -s "$BROKEN" ] && echo 0 || echo 1)"
out=$(run "$BROKEN" "$LOCAL"); rc_b=$?
n_ok=$(printf '%s\n' "$out" | grep -c '^   OK   lt' || true)
chk "bug 复现：两边都有档却只审出 $n_ok 行 OK（应 <3，事故当时是 1 行）" "$([ "$n_ok" -lt 3 ] && echo 0 || echo 1)"
printf '%s\n' "$out" | grep -q '只走了 1/3 轮'; chk "计数器抓住并报「只走了 1/3 轮」" "$?"
chk_absent "带 bug 时也不许印「全部一致」" "$out" "全部一致"
chk "⑦ 审不明白 ⇒ 整脚本 rc=9（实得 rc=$rc_b）" "$([ "$rc_b" = 9 ] && echo 0 || echo 1)"

echo "== G5 补审工装：reaudit_mtime_1228.sh 的行数门（行数≠名单 ⇒ 必须说\"没审全\"）=="
REAUDIT=$REPO/opt/scripts/reaudit_mtime_1228.sh
if [ ! -f "$REAUDIT" ]; then
  echo "   SKIP 没有 $REAUDIT（这一格跟着补审工装一起走，缺件不算代码坏了）"
else
  # 造一份"当时的复算输出"原文（含口径行与档案目录行）+ 一个假档案目录，喂给补审工装
  SRC=$TMP/src_old
  mkdir -p "$SRC"
  for t in "${ROUNDS_ARR[@]}"; do
    mkdir -p "$SRC/$t"
    printf 'archived %s\n' "$t" > "$SRC/$t/summary.txt"
    touch -d '4 hours ago' "$SRC/$t/summary.txt"
    mkdir -p "$BOARD_DIR/$t"
    printf 'board %s\n' "$t" > "$BOARD_DIR/$t/summary.txt"
    touch -r "$SRC/$t/summary.txt" "$BOARD_DIR/$t/summary.txt"
  done
  printf 'ts_utc,gpu\n2026-12-27T00:00:00Z,4\n' > "$SRC/gpu4.csv"
  HIST=$SRC/historical_check.txt
  printf '口径：轮次=[%s]  need=3  轮数=3  golden=none  跨壳=none  对照=none  构建侧=off\n' "$ROUNDS" > "$HIST"
  printf '档案目录 %s    时钟流水 %s/gpu4.csv（1 行采样）\n' "$SRC" "$SRC" >> "$HIST"
  out=$(BOARD=fakeboard RUNS31=$BOARD_DIR SCRATCH=$TMP/reaudit_scratch PATH="$BIN:$PATH" \
        bash "$REAUDIT" "$HIST" 2>&1); rc_r=$?
  chk "补审工装对合成档案出「3/3 全部逐轮对上」（rc=$rc_r）" \
      "$(printf '%s\n' "$out" | grep -q '3/3 全部逐轮对上' && echo 0 || echo 1)"
  # 把板上一个目录挪走 ⇒ 那一轮取不到 mtime ⇒ 必须降级成"部分补审"且 rc=1（不许冒充 N/N）
  mv "$BOARD_DIR/lt2" "$TMP/board_lt2_gone"
  out=$(BOARD=fakeboard RUNS31=$BOARD_DIR SCRATCH=$TMP/reaudit_scratch2 PATH="$BIN:$PATH" \
        bash "$REAUDIT" "$HIST" 2>&1); rc_r=$?
  chk "少一轮 ⇒ 报「部分补审」并 rc=1（实得 rc=$rc_r）" \
      "$( { printf '%s\n' "$out" | grep -q '部分补审'; } && [ "$rc_r" = 1 ] && echo 0 || echo 1)"
  printf '%s\n' "$out" | grep -q '3/3 全部逐轮对上'; chk "少一轮时不许再印 N/N（命中=$?）" "$([ $? -eq 1 ] && echo 0 || echo 1)"
fi

echo ""
if [ "$fail" = 0 ]; then
  echo "✓ 硬门 ⑦ 的循环完整性 + 补审工装的行数门可用：5/5 —— 名单被吞会报 FAIL，不会再印「全部一致」"
else
  echo "✗ 有用例没过（见上面 ✗）"
fi
exit $fail
