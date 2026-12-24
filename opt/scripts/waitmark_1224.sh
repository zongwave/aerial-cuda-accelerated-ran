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

# others_busy_marked <PATT>：等价于原来的 others_busy，但**跳过正在待命的兄弟**
others_busy_marked() {
  local patt=$1 line pid
  while read -r pid; do
    [ -n "$pid" ] || continue
    [ "$pid" = "$$" ] && continue
    waitmark_fresh "$pid" && continue      # 它在睡觉 ⇒ 不算占卡
    return 0
  done < <(pgrep -af "$patt" 2>/dev/null | grep -v "waitmark_1224" | awk '{print $1}')
  return 1
}
