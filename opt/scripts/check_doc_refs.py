#!/usr/bin/env python3
"""check_doc_refs.py —— 文档里引用的**仓库内路径**必须真的存在（离线，1 秒，不占板卡）。

为什么需要这一门（12-22 一天之内抓到两次同一形状）：
  1) `BUILD_REPRO.md` 让 CRC 改动上板前先过 `crcseg_hostcheck.py`，可那支脚本从没进过版本库
     ⇒ 照文档走的人走到这里必然断（已补进 opt/tools/，见 7d7acb0）；
  2) `OPTIMIZATIONS.md` 第 0 行写 `cmake/toolchains/native`，真实路径其实是
     `cuPHY/cmake/toolchains/native` ⇒ 少了 `cuPHY/` 前缀，照着找不到文件。
这类错误的共同点是**文本自洽、读者无法分辨**，而且只会伤到"从本仓库复现"的下一个人。
所以把它做成机器门，而不是靠人眼。

口径（都是实测出来的假阳性来源，别一有 SKIP 就当 bug）：
  * 只认这些前缀：opt/ cuPHY/ cuPHY-CP/ testBenches/ cmake/ aerial_common/ pyaerial/
  * 含 `* { } < > $` 的（通配 / 占位 / 变量）一律 SKIP —— 它们本来就不是具体路径
  * `opt/cmcc-l20*` 这类是**分支名**，不是路径。豁免来源两把（12-27 起以第一把为准）：
    ① `opt/BRANCHES.txt`（**已 push 分支清单，写在仓库里**）—— 判定只依赖仓库内容；
    ② 本地可见 ref（`for-each-ref` / `rev-parse`）—— 只当兜底。
    为什么 12-27 把 ① 提成主判据：只用 ② 时，同一份 commit 同一份文档，
    `git clone --depth 1 -b opt/cmcc-l20`（= 本文档自己的复现配方）看不到别的分支，
    门当场报 9 处悬空引用 rc=1（12-27 pristine clone 实测）——**判定取决于读者怎么 clone**，
    而这道门存在的理由恰恰是"别为难过从仓库复现的下一个人"。
    手写表（旧的 NOT_A_PATH）仍留着，但它只是历史豁免，不再是主判据。
  * 构建期/运行期才存在的东西进 GEN（下面这张表，每条写清为什么不在版本库里）
退出码：0 = 全部命中；1 = 有引用找不到（会打印出处 文件:行号）。
"""
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PREFIX = ('opt/', 'cuPHY/', 'cuPHY-CP/', 'testBenches/', 'cmake/', 'aerial_common/', 'pyaerial/')
NOT_A_PATH = {                       # 分支名，长得像路径（git rev-parse --verify 可查到）
    'opt/cmcc-l20',                    # 交付档分支（K=49）
    'opt/cmcc-l20-rebase-26r3',        # 26-3 迁移基线分支（非交付档）
    'opt/cmcc-l20-cand1',              # 候选 1（扰码 nibble 表）候选支：未过板上三关，故不在交付支上
}
GEN = {
    # 构建期由 genLUT 生成到 CMake 的 LUTS_DIR（cuPHY/src/cuphy/CMakeLists.txt: CRCLUTGEN）
    'cuPHY/src/cuphy/LUTS': '构建期 genLUT 产物，不在版本库',
    # measure.py 跑分时现生成在 bench 的 cwd（文档里正是提醒"别拿它当基线"）
    'testBenches/perf/vectors-50.yaml': '运行期由 measure.py 生成，会被最后一次 run 覆盖',
}
_BRANCHES = None


def branch_names():
    """`opt/BRANCHES.txt` 里的分支名集合（已 push 的支；注释行 `#` 忽略）。

    为什么必须有这份文件（12-27，pristine clone 实测）：只问本地 ref 的豁免**依赖 clone 形状**——
    `--depth 1 -b opt/cmcc-l20` 这种复现配方的克隆里看不见别的臂支，门就会把文档里合法引用的
    臂支名（c69 / cand13 / f13merge / c4onf13 / c7onf13 / c9crcasm）报成悬空路径 rc=1。
    清单进了仓库 ⇒ 任何 clone 形状下同一份 commit 得到同一个判定。缺这份文件时退回旧行为（只问 ref），
    不报错——否则老 commit 的检出会被这份新文件本身卡住。
    """
    global _BRANCHES
    if _BRANCHES is None:
        out = set()
        p = os.path.join(REPO, 'opt', 'BRANCHES.txt')
        try:
            for ln in open(p, encoding='utf-8'):
                ln = ln.strip()
                if ln and not ln.startswith('#'):
                    out.add(ln)
        except OSError:
            pass
        _BRANCHES = out
    return _BRANCHES


_REF_OK = {}
_REF_TOK = None


def ref_tokens():
    """本仓库**全部** ref 的可匹配名集合（含远端跟踪分支）。离线、不联网、一次子进程。

    为什么不能只 `rev-parse --verify <tok>`（12-25 从全新 clone 里跑门时抓到的洞）：
    那只命中**读者本地已有**的分支。`opt/OPTIMIZATIONS.md` 引用的正是臂支名
    （cand13 / f13merge / c4onf13 / c7onf13）——交付工作树里这些分支都 checkout 过 ⇒ 门绿；
    第三方只 clone 交付支时它们只存在于 `refs/remotes/origin/…` ⇒ 同一份仓库同一份文档，
    在这台机器 PASS、在那台机器 rc=1。**"判定取决于读者本地有哪些分支"本身就是缺陷**，
    而且恰好伤的是"第三方拿到仓库能不能独立判断"这一条 ⇒ 远端跟踪分支一起算。
    （臂支必须 push 是纪律，所以这个豁免仍然可被第三方复现。）
    """
    global _REF_TOK
    if _REF_TOK is None:
        import subprocess
        toks = set()
        try:
            out = subprocess.check_output(
                ['git', '-C', REPO, 'for-each-ref', '--format=%(refname)'],
                stderr=subprocess.DEVNULL).decode('utf-8', 'replace')
        except (OSError, subprocess.CalledProcessError):
            out = ''
        for line in out.splitlines():
            line = line.strip()
            if not line:
                continue
            toks.add(line)
            for pre in ('refs/heads/', 'refs/tags/'):
                if line.startswith(pre):
                    toks.add(line[len(pre):])
            if line.startswith('refs/remotes/'):
                rest = line[len('refs/remotes/'):]
                if '/' in rest:
                    toks.add(rest)                        # origin/opt/cmcc-l20-cand13
                    toks.add(rest.split('/', 1)[1])       # opt/cmcc-l20-cand13
        _REF_TOK = toks
    return _REF_TOK


def is_git_ref(tok):
    """token 是否是一枚真实 git ref。离线、不联网；查不到就是不是。

    为什么不用手写表：12-24 一天之内手写表漏了两枚（cand13、f13merge 写进文档时表没跟着加），
    门把分支名报成"引用了不存在的路径"。分支名会一支一支长出来，表必然滞后 ⇒ 直接问 git。
    """
    if tok not in _REF_OK:
        import subprocess
        if tok in ref_tokens():
            ok = True
        else:
            try:
                rc = subprocess.call(['git', '-C', REPO, 'rev-parse', '--verify', '--quiet', tok],
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                ok = (rc == 0)
            except OSError:
                ok = False
        _REF_OK[tok] = ok
    return _REF_OK[tok]


PLACEHOLDER_RE = re.compile(r'[<>{}$*~]')
PATH_RE = re.compile(r'(?<![\w/.\-])([A-Za-z][A-Za-z0-9_.+-]*(?:/[A-Za-z0-9_.+*-]+)+)')
SPANS = [re.compile(r'`([^`\n]*)`'),
         re.compile(r'^```(?:bash|sh|text)?\n(.*?)^```', re.S)]


def refs_in(text):
    """返回 [(token, line_no)]：行内反引号 + 代码块里的路径状 token。"""
    out = []
    for rx in SPANS:
        for m in rx.finditer(text):
            span = m.group(1) if m.lastindex == 1 else m.group(0)
            line = text.count('\n', 0, m.start()) + 1
            for pm in PATH_RE.finditer(span):
                tok = pm.group(1)
                nxt = span[pm.end():pm.end() + 1]
                # token 后面紧跟占位符 ⇒ 整条是 `vectors-<K>.yaml` 这类模板写法，不是具体路径
                if nxt and nxt in '<{*[$':      # 注意要判空：'' in '<{*[$' 恒真，会把所有 token 放过
                    continue
                out.append((tok.rstrip('.,:;)\'"`'), line))
    return out


def main():
    # 怎么验这门有牙：往任一 opt/*.md 末尾临时加一行 `opt/scripts/__bogus_missing__.sh`，
    # 必须打印 MISS 并以 1 退出（12-22 实测如此），然后删掉再加回去应当回到 PASS。
    bad, checked, branch_hits = [], 0, 0
    targets = []
    for root, _dirs, files in os.walk(os.path.join(REPO, 'opt')):
        for fn in sorted(files):
            if fn.endswith('.md'):
                targets.append(os.path.join(root, fn))
    # 分支根的 README.md 顶部有"本分支复现路径"横幅（12-22 加的），同样引用 `opt/` 里的脚本。
    # GitHub 切到本分支时落地页显示的就是这一篇 —— 读它的人最多，所以它必须在门里，
    # 否则"文档指向不存在的文件"这个形状会在新人第一眼看到的地方复发。
    readme = os.path.join(REPO, 'README.md')
    if os.path.exists(readme):
        targets.append(readme)
    for p in targets:
        text = open(p, encoding='utf-8').read()
        for tok, line in refs_in(text):
            if not tok.startswith(PREFIX) or tok in NOT_A_PATH:
                continue
            if tok in branch_names():  # 已 push 分支清单（判定只依赖仓库内容）
                branch_hits += 1
                continue
            if is_git_ref(tok):        # 兜底：清单没写但本地/远端跟踪分支在
                branch_hits += 1
                continue
            if PLACEHOLDER_RE.search(tok) or tok in GEN:
                continue
            checked += 1
            if not os.path.exists(os.path.join(REPO, tok)):
                bad.append((os.path.relpath(p, REPO), line, tok))
    for f, line, tok in sorted(bad):
        print('MISS  %s:%d  引用了不存在的 %s' % (f, line, tok))
    if bad:
        print('check_doc_refs: %d 处引用悬空（共查 %d 处；分支名已豁免 %d 处）——'
              '要么把文件/分支补进仓库（分支要同时加进 opt/BRANCHES.txt），要么改掉引用；'
              '别留给下一个复现的人。' % (len(bad), checked, branch_hits))
        return 1
    print('check_doc_refs: PASS（%d 处文档内路径引用全部存在；'
          '分支名按 opt/BRANCHES.txt/本地 ref 豁免 %d 处；'
          'GEN 豁免 %d 条 = 构建期/运行期产物）'
          % (checked, branch_hits, len(GEN)))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
