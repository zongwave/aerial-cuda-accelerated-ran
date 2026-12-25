# waitmark_1224.sh —— 待命者"心跳标记"：把**待命中**与**真在跑**区分开（被 source 用）
# -------------------------------------------------------------------------------------
# 12-24 真实事故：三条链互等成**环**，K=50 那一串原地睡了 14 分钟。
#   f13k50 的 PATT_BUSY 里有 `f1gate2_1224\.sh`（意思是"ncu 在跑就别起 bench"），
#   而我把 f1gate2 的 UPSTREAM 设成了含 f13k50 的 pid ⇒
#   f13k50 等 f1gate2 收摊，f1gate2 等 f13k50 收摊 ⇒ **谁都不肯先走**。
# 根因不是"多 pid 没支持"（那是 12-24 a6afcb9 修的另一个问题），而是：
#   **pgrep 只看得见"进程存在"，看不见"它在睡觉"**。待命的编排本身也是个活进程。
# 解法：待命循环里每圈盖一个时间戳标记；别的链看到新鲜标记就**当它不在**，
#   看到没有新鲜标记（说明它已经从待命转成实跑）就照常避让。
# 语义边界（诚实说明，别当成锁）：
#   * 这是**避让信号**，不是互斥锁。真互斥仍然只有 `flock /tmp/gpuN.flock` 那一层。
#   * TTL 要**大于**调用方等待循环的最大单圈间隔（现在最长 sleep 60s），否则会被误判成实跑；
#     又要**小于**"实跑一段"的时长（bench 一轮 30min、ncu 一支几分钟 ⇒ 180s 两边都安全）。
#   * 待命者被 kill -9 后标记 180s 内消失 ⇒ 自动退化为旧行为（宁肯多等，不会撞车）。
# 用法：
#   source "$(dirname "$0")/waitmark_1224.sh"
#   WAIT_ID=c4ncu; waitmark_touch "$PATT_BUSY"      # 待命循环**每圈开头**盖一次
#   if others_busy_marked "$PATT_BUSY"; then ...; fi # 代替原来的 others_busy
WAITMARK_DIR=${WAITMARK_DIR:-/tmp/waitmark1224}
WAITMARK_TTL=${WAITMARK_TTL:-180}
mkdir -p "$WAITMARK_DIR" 2>/dev/null || WAITMARK_DIR=${TMPDIR:-/tmp}

waitmark_touch() {
  local id="${WAIT_ID:-$$}"
  printf '%s %s\n' "$(date +%s)" "${1:-waiting}" > "$WAITMARK_DIR/$id.mark" 2>/dev/null || true
}

# 兄弟进程的标记是否"新鲜"（= 它此刻在待命，不是在跑）
waitmark_fresh() {
  local pid=$1 now m
  m="$WAITMARK_DIR/pid-$pid.mark"
  [ -f "$m" ] || return 1
  m=$(awk '{print $1; exit}' "$m" 2>/dev/null)
  case "$m" in ''|*[!0-9]*) return 1 ;; esac
  now=$(date +%s)
  [ $(( now - m )) -le "$WAITMARK_TTL" ]
}

# 待命时改用**自己的 pid** 当标记键（重启就换 pid，绝不会串到上一世）
waitmark_self() {
  local id="${WAIT_ID:-$$}"
  ln -sfn "$WAITMARK_DIR/$id.mark" "$WAITMARK_DIR/pid-$$.mark" 2>/dev/null || true
}

# —— 两类"看起来在跑、其实绝不碰 GPU"的进程必须排除（12-24 板上实测事故）——
# 事故机理：上一世的 ssh 启动器 `bash -c 'cd … && setsid nohup bash tools/f13k50_1224.sh …'`
#   在 sshd 断开后变成 PPID=1 的**孤儿**长期存活，而它的**命令行里就带着脚本名** ⇒
#   pgrep 把"我这条链的启动器"和"任何共用同一模式的兄弟棒次"全判成"有人在跑"。
#   后果：排队中的棒次一路睡到 MAXWAIT_H（本轮实测：16 分钟起不来，上限 14h，板窗白等）。
#   已核对 .31：2026-12-24 13:36 手工清掉三枚孤儿启动器（2676681 / 3237501 / 3308638），
#   但清一次只活一世 ⇒ 这里补成结构性排除。
#   ③（12-25 补）**队列入口壳 tools/enqueue_1224.sh**：它把下一棒的命令写在 `bash -c` 的 cmdline 里
#      （`ENQ_CMD="... bash tools/cap_repoN_1223.sh"`）⇒ **它一动不动就带着别人家的脚本名**，任何在等空窗的
#      棒次都会把它读成"有人在跑"；而它自己又在等那一棒的 pid 退出 ⇒ 双向死等。
#      实测：棒 9（k49repro）22:44 拿到空窗后白睡 26 分钟，直到手工 kill 掉那枚 bash -c 才起。
#      入口壳从头到尾不碰 GPU（真互斥在 flock 上），所以按启动器排除是安全的。
# 口径（诚实说明：下面这几条只是**避让信号**的降噪，不是锁；真互斥仍旧只有 flock /tmp/gpuN.flock。
LAUNCHER_PATT=${LAUNCHER_PATT:-'(setsid[[:space:]]+nohup|(^|[[:space:]]/)ssh([[:space:]]|$)|(^|[[:space:]])ssh[[:space:]]+-|enqueue_1224[.]sh)'}

# 我自己的祖先前缀：链是 bash -c -> setsid -> bash 套出来的，父进程命令行里必然带脚本名
_waitmark_ancestors() {
  local p=$$ pp guard=0
  while [ -n "$p" ] && [ "$p" != 0 ] && [ "$guard" -lt 40 ]; do
    printf '%s\n' "$p"
    pp=$(awk '{print $4}' "/proc/$p/stat" 2>/dev/null)
    [ -n "$pp" ] || break
    p=$pp
    guard=$((guard+1))
  done
}

# others_busy_marked <PATT>：等价于原来的 others_busy，但跳过三种假阳性
#   ①心跳新鲜的兄弟（它在待命不是在跑） ②我自己与我的祖先前缀 ③ssh/setsid 启动器壳
others_busy_marked() {
  local patt=$1 line pid anc
  anc=" $(_waitmark_ancestors | tr '\n' ' ') "
  while IFS= read -r line; do
    pid=${line%% *}
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    [ "$pid" = "$$" ] && continue
    case "$anc" in *" $pid "*) continue ;; esac        # 我的父/祖 ⇒ 就是我这条链
    [[ "$line" =~ $LAUNCHER_PATT ]] && continue        # 启动器壳不碰 GPU
    waitmark_fresh "$pid" && continue                  # 它在睡觉 ⇒ 不算占卡
    return 0
  done < <(pgrep -af "$patt" 2>/dev/null | grep -v "waitmark_1224")
  return 1
}
