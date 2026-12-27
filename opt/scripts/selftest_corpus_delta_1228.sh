#!/bin/bash
# selftest_corpus_delta_1228.sh —— 让 corpus 差异门进 CI 的 glob（`for f in opt/scripts/selftest*`）
# 为什么需要这一支壳：`corpus_delta_check_1228.py --selftest` 的自检写在脚本自己身上，
# 而 CI 与本地收账都按 `selftest*` 文件名发现 ⇒ 不起个匹配名字，那 6/6 就只是本地口头数字。
# 临时目录交给 mktemp（CI runner 上没有 ~/wzong/workspace）；脚本本身不删任何目录。
set -uo pipefail
F=$(cd "$(dirname "$0")/../.." && pwd)
exec python3 "$F/opt/scripts/corpus_delta_check_1228.py" --selftest --scratch "${SCRATCH:-$(mktemp -d)}"
