#!/bin/bash
# sync_tip_to_31.sh —— 在 **.30** 上跑：把 GitHub fork `opt/cmcc-l20` 的**当前 tip** 送到 .31，
#                     并在那边落成一颗 **dirty=0 的干净 worktree**，供 rebuild_E2_from_tip.sh 编译。
#
# 为什么绕这一道（12-22 15:4x 实测）：.31 现在**取不到 GitHub** ——
#   · 全局 git 配置把 https://github.com/ 重写成 https://ghfast.top/... ⇒ `Could not resolve host: ghfast.top`
#   · `ssh -T git@github.com` = Permission denied (publickey)（板上没配 GitHub key）
# 但"从 tip 编译"这件事的证据不依赖传输方式，只依赖 **hash 一致**：
#   tip hash 直接问 GitHub（`git ls-remote fork`）拿，对象用 git bundle 走内网送过去，
#   .31 用 `git worktree add --detach` 落成一个独立目录 —— acar 本体（measure 母本）一个字都不动。
#
# 链路：GitHub tip ──ls-remote──> TIP ──bundle──> .31:acar fetch ──worktree──> $E2/acar
#   验收三件事都写进 $E2/build_stamp.src：head==TIP(问 GitHub 要的) / dirty=0 / 工作树路径。
#
# 用法（.30 上）：bash sync_tip_to_31.sh            # 增量 bundle（只送 base 之后缺的提交）
#                FULL=1 bash sync_tip_to_31.sh     # 整支重送（首次或 acar 落后太多时）
set -uo pipefail
REPO=${REPO:-/home/ft/wzong/workspace/upstream/aerial-cuda-accelerated-ran}
B31=${B31:-ft@10.9.11.31}
ACAR=${ACAR:-/home/ft/wzong/workspace/airan/acar}          # .31 上的既有 clone（只 fetch，不改它的工作树）
E2=${E2:-/home/ft/wzong/workspace/airan/E2}                # .31 上的落地目录
BR=${BR:-opt/cmcc-l20}
SCRATCH=${SCRATCH:-/home/ft/wzong/scratch1222}
FULL=${FULL:-0}
log() { echo "$(date -u +%H:%M:%S) [SYNC] $*" >&2; }

TIP=$(cd "$REPO" && timeout 60 git ls-remote fork "$BR" 2>/dev/null | awk '{print $1}')
[ -n "${TIP:-}" ] || { log "拿不到 GitHub 上的 $BR tip（网络/权限？）"; exit 1; }
log "GitHub tip = $TIP"
cd "$REPO" || exit 1
# 先把 fork 的最新对象取到本地，才能保证 bundle 里的 tip 与 ls-remote 一致
git fetch -q fork "$BR" || { log "fetch fork 失败"; exit 1; }
LOCAL=$(git rev-parse fork/$BR)
[ "$LOCAL" = "$TIP" ] || { log "本地 fork/$BR=$LOCAL != GitHub tip=$TIP"; exit 1; }

mkdir -p "$SCRATCH"
# 远端目录先建好：scp 不会自己创建父目录（实测 "No such file or directory"）
ssh -o BatchMode=yes "$B31" "mkdir -p $SCRATCH" || { log "在 .31 建 $SCRATCH 失败"; exit 1; }
B="$SCRATCH/tip_${TIP:0:8}.bundle"
if [ "$FULL" = "1" ]; then
  git bundle create "$B" "fork/$BR" || { log "整支 bundle 失败"; exit 1; }
else
  # 增量：以 .31 acar 现有 tip 为底。先问它到底在哪，避免 bundle 里少对象。
  BASE=$(ssh -o BatchMode=yes "$B31" "git -C $ACAR rev-parse HEAD" 2>/dev/null | tr -dc 'a-f0-9')
  [ -n "${BASE:-}" ] || { log "取不到 .31 acar 的 HEAD，改 FULL=1 重跑"; exit 1; }
  git rev-parse -q --verify "$BASE^{commit}" >/dev/null || { log "本地没有 $BASE，改 FULL=1 重跑"; exit 1; }
  # ⚠ 必须给 **ref**（fork/$BR）而不是裸 $TIP：bundle 记录的是引用，
  #   `git bundle create f <SHA> --not <SHA>` 会判成 0 个引用 ⇒ "不能创建空的归档包"。
  git bundle create "$B" "fork/$BR" --not "$BASE" || { log "增量 bundle 失败"; exit 1; }
  log "增量 bundle 基于 acar@${BASE:0:8}（$(git rev-list --count $BASE..$TIP) 个提交）"
fi
ls -lh "$B" | awk '{print "[SYNC] bundle "$5" "$9}' >&2

scp -o BatchMode=yes -q "$B" "$B31:$SCRATCH/$(basename "$B")" || { log "scp 失败"; exit 1; }

# 远端那段用 **文件 + scp** 执行，不写在引号里：
#   多层 ssh + 双引号 + $( ) 的转义在跨机传参里极易错位（本脚本上一版就死在 \$(...) 上，
#   本地 bash 直接 "未预期的记号 ("），而且错了也看不出传过去长什么样。
RS="$SCRATCH/_e2_worktree_$(basename "$B")"
cat > "$RS" <<'REMOTE_EOF'
#!/bin/bash
# 在 .31 上执行：把 bundle 里的 tip 落成一颗 dirty=0 的干净 worktree（acar 本体不动）
set -uo pipefail
B=${B:?}; TIP=${TIP:?}; ACAR=${ACAR:?}; E2=${E2:?}; BR=${BR:?}
mkdir -p "$E2"
git -C "$ACAR" fetch -q "$B" "+refs/remotes/fork/$BR:refs/remotes/from30/$BR" \
  || { echo "[SYNC] .31 fetch bundle 失败"; exit 1; }
GOT=$(git -C "$ACAR" rev-parse "refs/remotes/from30/$BR" 2>/dev/null)
[ "$GOT" = "$TIP" ] || { echo "[SYNC] FAIL bundle 里的 tip=$GOT != GitHub tip=$TIP"; exit 1; }
# 板上 ~/.gitconfig 里挂着 filter.lfs.process=git-lfs，而 .31 取不到 GitHub ⇒
#   checkout 到含 LFS 文件的树会在 smudge 处炸（实测 aerial_mcore-*.whl: smudge filter lfs failed）。
#   与 verify_offline.sh 同口径：整条链把 lfs filter 关掉（这些二进制我们从不用）。
LFS=(-c filter.lfs.process= -c filter.lfs.clean= -c filter.lfs.smudge= -c filter.lfs.required=false)
# 上一半失败的 worktree 会留"已注册但没建好"的目录，先回收再重建，别让它卡在 invalid
if [ -d "$E2/acar" ] && ! git -C "$E2/acar" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  git -C "$ACAR" worktree remove --force "$E2/acar" 2>/dev/null
  git -C "$ACAR" worktree prune
fi
if [ -e "$E2/acar/.git" ]; then
  git -C "$E2/acar" status --porcelain | grep -q . && { echo "[SYNC] E2 worktree 不干净，拒绝自动 checkout"; exit 1; }
  git -C "$E2/acar" "${LFS[@]}" checkout -q --detach "$TIP" || { echo "[SYNC] checkout 失败"; exit 1; }
else
  git -C "$ACAR" "${LFS[@]}" worktree add --detach "$E2/acar" "$TIP" >/dev/null \
    || { echo "[SYNC] worktree add 失败"; exit 1; }
fi
{ echo "head=$(git -C "$E2/acar" rev-parse HEAD)"
  echo "head_short=$(git -C "$E2/acar" rev-parse --short HEAD)"
  echo "subject=$(git -C "$E2/acar" log -1 --format=%s)"
  echo "dirty=$(git -C "$E2/acar" status --porcelain | grep -c . || true)"
  echo "tip_wanted=$TIP"
  echo "tip_source=git ls-remote fork $BR（GitHub 侧直接问的）"
  echo "objects_via=git bundle from .30（.31 取不到 GitHub：ghfast.top 解析不了 + 无 GitHub key）"
} > "$E2/build_stamp.src"
sed "s/^/[SYNC] /" "$E2/build_stamp.src"
grep -q "head=$TIP" "$E2/build_stamp.src" || { echo "[SYNC] FAIL head != GitHub tip"; exit 1; }
[ "$(grep -o 'dirty=[0-9]*' "$E2/build_stamp.src" | cut -d= -f2)" = "0" ] \
  && echo "[SYNC] OK：.31 上已有 tip 的干净 worktree（dirty=0）" \
  || { echo "[SYNC] WARN dirty != 0"; exit 1; }
REMOTE_EOF
scp -o BatchMode=yes -q "$RS" "$B31:$SCRATCH/_e2_worktree.sh" || { log "scp 远端脚本失败"; exit 1; }
ssh -o BatchMode=yes "$B31" "B='$B' TIP='$TIP' ACAR='$ACAR' E2='$E2' BR='$BR' bash $SCRATCH/_e2_worktree.sh"
rc=$?
[ $rc = 0 ] && log "完成。下一步（队列退出后）：ssh $B31 'bash ~/wzong/workspace/airan/tools/rebuild_E2_from_tip.sh build'"
exit $rc
