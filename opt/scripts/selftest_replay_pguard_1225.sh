#!/bin/bash
# selftest_replay_pguard_1225.sh —— 硬门⑦（scp 到底带没带 -p）的**负例**自检：0 板窗、不碰真卡。
#
# 为什么单独要有这个文件：一条从没 fired 过的硬门和没有硬门长得一模一样。
# ⑦ 的失手形状是"屏幕照样印 PASS、只有时钟那一维悄悄没审"，所以它的价值全在**能不能拦住**上；
# 拿真板档案去丢一次 -p 既不道德也不可复现 ⇒ 这里用假 ssh/scp 造一个"板上目录"，
# 走 replay_k50_audit_1225.sh 真实的取档案分支，看它是不是真的 rc=9。
#
# 两个用例：
#   T1 反例：stub 的 scp **不**保留 mtime（= 人忘了 -p） ⇒ 期望 ⑦ 报 FAIL 且整脚本 rc=9
#   T2 正例：stub 的 scp 保留 mtime（= 正常 -p）        ⇒ 期望 ⑦ 报"全部一致"（后面的判分不管，那是合成档案）
#   T3 反例：golden 的 so_attr 与容量轮不一致            ⇒ 期望"golden 替不了这枚库"
#   T4 反例（12-26 加）：只有**跨壳轮**忘带 -p，六轮都正常        ⇒ 期望 ⑦ 仍拦下（名单里没有 XSHELL 就漏）
#   T5 反例（12-26 加）：档案已在本地（--local）但跨壳轮 mtime 对不上 ⇒ 期望 ⑦ 拦下（旧版 --local 整维放弃）
#   T6 边界（12-26 加）：--local 且**连不上板子**                    ⇒ 期望不 rc=9，而是总判点名"⑦未审"
# 用法：bash opt/scripts/selftest_replay_pguard_1225.sh    退出码 0 = 两用例都如预期
set -uo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
TARGET=$REPO/opt/scripts/replay_k50_audit_1225.sh
TMP=$(mktemp -d)
trap 'trap - EXIT; chmod -R u+w "$TMP" 2>/dev/null; python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$TMP"' EXIT

# ---- 造"板上"档案：两轮 + golden + 时钟流水（内容无所谓，⑦ 只看 summary.txt 的 mtime）
BOARD_DIR=$TMP/board/runs31
for t in fake_r1 fake_r2 fake_g1; do
  mkdir -p "$BOARD_DIR/$t"
  printf 'summary for %s\n' "$t" > "$BOARD_DIR/$t/summary.txt"
  printf 'lib md5 placeholder\n'  > "$BOARD_DIR/$t/so_attr"
done
mkdir -p "$BOARD_DIR/clocks"
printf 'timestamp_ms,sm_clock,mem_clock\n1,2500,4000\n' > "$BOARD_DIR/clocks/gpu4.csv"
# 板上文件必须是**旧** mtime：⑦ 的容差是 ±2s，若两边都是"刚刚"，忘 -p 的差异会被容差吃掉、负例假通过。
# （真实场景里跑完到复算总隔几分钟以上，所以容差本身没问题——但自检必须把它模拟成真实形状。）
find "$BOARD_DIR" -type f -exec touch -d '2 hours ago' {} +

# ---- stub scp / ssh：只实现 replay 脚本用到的那几种调用形态
mkdir -p "$TMP/bin"
cat > "$TMP/bin/scp" <<'EOS'
#!/bin/bash
# 用法形态：scp -p -q -r <BOARD>:<PATH> <DEST>   /   scp -p -q <BOARD>:<PATH> <DEST>
# 环境变量 PG_PRESERVE=1 ⇒ 保留 mtime（模拟带了 -p）；否则**故意丢**（模拟忘了 -p）
args=(); for a in "$@"; do case "$a" in -*) ;; *) args+=("$a") ;; esac; done
src=${args[0]}; dst=${args[1]}
rel=${src#*:}
case "$rel" in *runs31/clocks/*) cp "$rel" "$dst" ;;
                # PG_BAD_X=1 ⇒ **只有跨壳那一轮**丢 mtime（六轮正常）：专门验名单里到底有没有 XSHELL
                *)  if [ "${PG_PRESERVE:-0}" = 1 ] && ! { [ "${PG_BAD_X:-0}" = 1 ] && case "$rel" in *"$PG_XTAG"*) true;; *) false;; esac; }; then
                      cp -a "$rel" "$dst"
                    else
                      cp -r "$rel" "$dst"
                    fi ;;
esac
EOS
cat > "$TMP/bin/ssh" <<'EOS'
#!/bin/bash
# 用法形态：ssh -o BatchMode=yes <BOARD> "stat -c %Y <PATH> 2>/dev/null"
last=${!#}
path=$(printf '%s\n' "$last" | sed -n 's/.*stat -c %Y \([^ ]*\).*/\1/p')
[ -n "$path" ] || exit 0
stat -c %Y "$path" 2>/dev/null || exit 1
EOS
chmod +x "$TMP/bin/scp" "$TMP/bin/ssh"

run_case() {   # $1=PRESERVE  $2=期望关键字  $3=期望 rc（-1=不校 rc）  $4=OPTWORK 后缀（默认 $1）
  local out rc
  out=$(cd "$TMP" && PATH="$TMP/bin:$PATH" PG_PRESERVE=$1 BOARD=fakeboard RUNS31=$BOARD_DIR \
        OPTWORK=$TMP/optwork-${4:-$1} \
        bash "$TARGET" --rounds fake_r1,fake_r2 --golden fake_g1 --need 2 --xshell none --build-check off 2>&1)
  rc=$?
  if printf '%s\n' "$out" | grep -q "$2"; then
    echo "   ✓ 命中判据「$2」（rc=$rc）"
  else
    echo "   ✗ 没出现判据「$2」；rc=$rc"; printf '%s\n' "$out" | sed -n '1,20p' | sed 's/^/     | /'; return 1
  fi
  if [ "$3" != "-1" ] && [ "$rc" != "$3" ]; then echo "   ✗ 期望 rc=$3 实得 rc=$rc"; return 1; fi
  return 0
}

echo "== T1 反例：忘了 -p 必须拦住（rc=9） =="
run_case 0 "这次拷贝没带 -p" 9 || exit 1
echo "== T2 正例：带了 -p 必须放行（⑦ 报一致） =="
run_case 1 "全部一致" -1 || exit 1
echo ""
echo "✓ 硬门⑦ 双向可用：忘 -p 会炸（不是静默降级成 NOTE），带 -p 不误伤"

# T3：硬门⑥——golden 的 so_attr 与容量轮不一致时必须拦住（"golden 替另一枚库背书"是叠臂最容易踩的坑）
printf 'ffffffff libcuphy.so\n11111111 libcuphy_ldpc.so\n' > "$BOARD_DIR/fake_g1/so_attr"
find "$BOARD_DIR/fake_g1" -name so_attr -exec touch -d '2 hours ago' {} +
echo "== T3 反例：golden 与容量轮不是同一枚 .so 必须拦住 =="
run_case 1 "golden 替不了这枚库" -1 sowap || exit 1
echo ""
echo "✓ ⑥同库 / ⑦mtime 都有负例覆盖：fired 得起来，不是摆设"

# ---- 12-26 加的三个用例都围绕同一个洞：⑦ 的名单里以前没有**跨壳轮**，而且 --local 整维放弃。
mkdir -p "$BOARD_DIR/fake_x1"
printf 'summary for fake_x1\n' > "$BOARD_DIR/fake_x1/summary.txt"
printf 'eeeeeeee libcuphy.so\n11111111 libcuphy_ldpc.so\n' > "$BOARD_DIR/fake_x1/so_attr"
find "$BOARD_DIR/fake_x1" -type f -exec touch -d '2 hours ago' {} +

run_x() {   # $1=额外 replay 参数  $2=期望关键字  $3=期望 rc(-1 不校)  $4=OPTWORK 后缀  其余为环境变量
  local out rc
  out=$(cd "$TMP" && env PATH="$TMP/bin:$PATH" BOARD=fakeboard RUNS31=$BOARD_DIR \
        OPTWORK=$TMP/optwork-$4 PG_PRESERVE=${PG_PRESERVE:-1} PG_BAD_X=${PG_BAD_X:-0} PG_XTAG=${PG_XTAG:-fake_x1} \
        bash "$TARGET" --rounds fake_r1,fake_r2 --golden fake_g1 --need 2 --build-check off $1 2>&1)
  rc=$?
  if printf '%s\n' "$out" | grep -q "$2"; then echo "   ✓ 命中判据「$2」（rc=$rc）"
  else echo "   ✗ 没出现判据「$2」；rc=$rc"; printf '%s\n' "$out" | sed -n '1,24p' | sed 's/^/     | /'; return 1; fi
  if [ "$3" != "-1" ] && [ "$rc" != "$3" ]; then echo "   ✗ 期望 rc=$3 实得 rc=$rc"; return 1; fi
  return 0
}

echo "== T4 反例：只有跨壳轮没带 -p，六轮与 golden 都正常 ⇒ ⑦ 必须仍然拦住 =="
PG_BAD_X=1 run_x "--xshell fake_x1" "没带 -p" 9 t4 || exit 1

echo "== T4b 正例：跨壳轮也带了 -p ⇒ ⑦ 不误伤（报全部一致） =="
run_x "--xshell fake_x1" "全部一致" -1 t4b || exit 1

echo "== T5 反例：--local（档案已在本机）但跨壳轮 mtime 对不上 ⇒ 必须拦住，不再整维放弃 =="
LOCALDIR=$TMP/local_t5; mkdir -p "$LOCALDIR"
cp -a "$BOARD_DIR/fake_r1" "$BOARD_DIR/fake_r2" "$BOARD_DIR/fake_g1" "$BOARD_DIR/fake_x1" "$LOCALDIR/"
cp "$BOARD_DIR/clocks/gpu4.csv" "$LOCALDIR/gpu4.csv"
touch -d 'now' "$LOCALDIR/fake_x1/summary.txt"          # 模拟那次 scp 忘了 -p
out=$(cd "$TMP" && env PATH="$TMP/bin:$PATH" BOARD=fakeboard RUNS31=$BOARD_DIR \
      bash "$TARGET" --local "$LOCALDIR" --rounds fake_r1,fake_r2 --golden fake_g1 --need 2 \
      --xshell fake_x1 --build-check off 2>&1); rc=$?
if printf '%s\n' "$out" | grep -q "fake_x1：本地 mtime" && [ "$rc" = 9 ]; then
  echo "   ✓ --local 也拦住了跨壳轮没带 -p（rc=9）"
else echo "   ✗ --local 没拦住；rc=$rc"; printf '%s\n' "$out" | sed -n '1,24p' | sed 's/^/     | /'; exit 1; fi
touch -d '2 hours ago' "$LOCALDIR/fake_x1/summary.txt"  # 修好 ⇒ 后面 T6 用同一个根

echo "== T6 边界：--local 但连不上板子 ⇒ 不许 rc=9，必须点名「⑦未审」 =="
mkdir -p "$TMP/bin_na"; printf '#!/bin/bash\nexit 255\n' > "$TMP/bin_na/ssh"; chmod +x "$TMP/bin_na/ssh"
out=$(cd "$TMP" && env PATH="$TMP/bin_na:$PATH" BOARD=fakeboard RUNS31=$BOARD_DIR \
      bash "$TARGET" --local "$LOCALDIR" --rounds fake_r1,fake_r2 --golden fake_g1 --need 2 \
      --xshell fake_x1 --build-check off 2>&1); rc=$?
if [ "$rc" != 9 ] && printf '%s\n' "$out" | grep -q "连不上" \
   && printf '%s\n' "$out" | grep -qE "未审：.*⑦mtime对账"; then
  echo "   ✓ 够不着板子时降级成「⑦未审」并写进总判（rc=$rc，不是坏档也不是 PASS）"
else echo "   ✗ 未审没被点名，或 rc 不该是 9；rc=$rc"; printf '%s\n' "$out" | tail -14 | sed 's/^/     | /'; exit 1; fi

echo "== T6b 正例：--local 且板上还在 ⇒ ⑦ 逐轮对上，不再写「--local 无法与板上比对」 =="
out=$(cd "$TMP" && env PATH="$TMP/bin:$PATH" BOARD=fakeboard RUNS31=$BOARD_DIR \
      bash "$TARGET" --local "$LOCALDIR" --rounds fake_r1,fake_r2 --golden fake_g1 --need 2 \
      --xshell fake_x1 --build-check off 2>&1)
if printf '%s\n' "$out" | grep -q "全部一致（±2s）" \
   && ! printf '%s\n' "$out" | grep -q -- "--local 无法与板上比对"; then
  echo "   ✓ --local 现在真审 ⑦"
else echo "   ✗ --local 仍没审 ⑦"; printf '%s\n' "$out" | tail -12 | sed 's/^/     | /'; exit 1; fi

echo ""
echo "✓ ⑦ 的三个新面（跨壳轮入名单 / --local 也审 / 够不着板子只点名不硬判）都有用例兜着"
