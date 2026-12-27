#!/bin/bash
# waittag_xshell_sameday_1225.sh —— 等"同日的仓库壳 K=50"那一轮收摊 ⇒ scp -p 取档 ⇒ 跑跨壳机械判据。
# 0 板窗：只取档案 + 本地判读。目的只有一个：把 §5.5.42 那句限制
#   「跨壳那轮比六轮早一天」换成「同日已确认」——判据本身沿用 cross_shell_check.py，不改字。
set -uo pipefail
BOARD=ft@10.9.11.31
BP=/home/ft/wzong/workspace/airan
R=/home/ft/wzong/workspace/upstream/aerial-cuda-accelerated-ran
TAG=${TAG:-cloneRepo_f13s_k50_r1}
ROOTBASE=${ROOTBASE:-$HOME/wzong/workspace/airan/optwork/audit_1225_1741_xshell}
MAXWAIT_H=${MAXWAIT_H:-14}
TS=$(date -u +%m%d_%H%M)
ROOT=$HOME/wzong/workspace/airan/optwork/xshell_sameday_$TS
log() { echo "$(date -u +%FT%TZ) [XSH8] $*"; }
END=$(( $(date +%s) + MAXWAIT_H*3600 ))
GOT=0
while [ "$(date +%s)" -lt "$END" ]; do
  # -n：这里的循环不是靠 stdin 喂名单（所以不会像 replay 的 ⑦ 那样被吞），但等待一等就是十几小时，
  # 不带 -n 时 ssh 会把脚本自己的 stdin 吃掉——同一族的形状，顺手堵掉。见 lessons_1225.md ㊴。
  if ssh -n -o BatchMode=yes "$BOARD" "test -s $BP/runs31/$TAG/summary.txt" 2>/dev/null; then
    log "$TAG 已收摊 ⇒ 等 180s 让壳把档案写完再取档"; sleep 180; GOT=1; break
  fi
  sleep 60
done
if [ "$GOT" != 1 ]; then log "等到上限仍没出数（死线 06:00Z 会放弃该轮）⇒ 退 3，不出结论"; exit 3; fi
cp -a "$ROOTBASE" "$ROOT" || { log "cp 基线档案根失败"; exit 2; }
scp -o BatchMode=yes -p -r "$BOARD:$BP/runs31/$TAG" "$ROOT/" >/dev/null 2>&1
RC=$?
[ "$RC" != 0 ] && { log "scp rc=$RC ⇒ 取档失败，不出结论"; exit 2; }
cd "$R" || exit 2
python3 opt/scripts/cross_shell_check.py --root "$ROOT" --target "$TAG" --strict-loo
RC=$?
echo "XSH_RC=$RC root=$ROOT target=$TAG"
