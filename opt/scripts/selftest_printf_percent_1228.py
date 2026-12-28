#!/usr/bin/env python3
"""printf 口径门：扫 `opt/**/*.py`，抓"该被 % 格式化却没格式化"的字面量（12-28 新增，§5.5.94）。

缘起：`c69k49_judread_1228.py` 的话术行写成 `print("...CP 95%% 上界 **45.9%%**...")` 但**没带 % 实参**
⇒ `%%` 不会被替换，会原样印进 `readout_verdict.txt`（"45.9%%"）。同类还抓到两处
（`opt/tools/pdsch_pos_1225.py` 表头、`opt/tools/sass_dyn_hot_1224.py` 告警行）。
这种错**不影响数值**，只污染落到档案里的文字 —— 而档案里的文字就是交付物，所以它是硬伤不是化妆。

规则（刻意保守，宁可漏报不误伤）：
  · 只看 `print` / `*.write` 的参数；
  · **遇到嵌套函数调用就不再往里走** ⇒ `strftime("%Y-%m-%d")` 这类不算（那是别人的格式串）；
  · 参数被 `%`（BinOp Mod）格式化过的整支跳过 —— 那里的 `%%` 是合法的转义；
  · 命中条件：字面量里有 `%%`，或有 `%s/%d/%.1f` 这类占位符却没有 `%` 实参。

自检自带**负控**（lessons ㊸）：先证明探测器在一段已知有病的代码上必须报警，
再来主张"仓库 0 处"。探测器自己不会报警 = 这 0 是假的。
"""
import ast
import io
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
SINKS = ("print", "write", "writelines")
PAT = re.compile(r"%(?:%|[sdifeEgGxXoer]|[\-+ #0]*\d*(?:\.\d+)?[fF])")
CASES = []


def case(name, ok, why=""):
    CASES.append((name, bool(ok), why))


def scan_source(src, name="<mem>"):
    """⇒ [(行号, 片段)]：该格式化却没格式化的字面量。"""
    hits = []
    tree = ast.parse(src)
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        f = node.func
        fname = f.id if isinstance(f, ast.Name) else (f.attr if isinstance(f, ast.Attribute) else "")
        if fname not in SINKS:
            continue
        for arg in list(node.args) + [kw.value for kw in node.keywords]:
            if isinstance(arg, ast.Starred):
                continue
            # 被 % 格式化过的：里面的 %% 是合法转义，整支跳过
            if isinstance(arg, ast.BinOp) and isinstance(arg.op, ast.Mod):
                continue
            for c in _literals(arg):
                if isinstance(c.value, str) and PAT.search(c.value):
                    hits.append((getattr(c, "lineno", 0), c.value[:80].replace("\n", " ")))
    return [(name, ln, txt) for ln, txt in hits]


def _literals(node):
    """产出字面量常量。**两种子树整支不进**：
    ① 嵌套 Call（`strftime("%Y-%m-%d")` 里的串属于 strftime，不属于这个 print）；
    ② 正在被 `%` 格式化的 BinOp（那里的 `%%` 是合法转义、`%s` 是真占位符）。
    """
    out, stack = [], [node]
    while stack:
        cur = stack.pop()
        if isinstance(cur, ast.Constant):
            out.append(cur)
            continue
        if isinstance(cur, ast.Call):
            continue
        if isinstance(cur, ast.BinOp) and isinstance(cur.op, ast.Mod):
            continue
        stack.extend(ast.iter_child_nodes(cur))
    return out


# ── 1) 负控：探测器必须在三段已知有病的样本上全部报警 ───────────────────────────────
BAD = [
    ('pct_double', 'print("-- 偏差（%%，正=更贵）--")'),
    # 历史真件（12-28 抓到的那处原样，只是截短）：这句话**没有** % 实参 ⇒ 45.9%% 会原样进档案
    ('hist_prose', 'print("   ⇒ 落 §4 第 1 行：n=6 且 0 越线只能把越线率压到 CP 95%% 上界 **45.9%%**")'),
    ('placeholder', 'print("读到 %d 轮、中位 %.1fµs")'),
    ('nested_write', 'import sys\nsys.stdout.write("余量 15%% 以下判死\\n")'),
]
for tag, src in BAD:
    h = scan_source(src, tag)
    case("负控 %s：探测器必须报警（不报警的 0 不算数）" % tag, len(h) >= 1, "scan=%r" % (h,))

# ── 2) 正控：三种合法写法都不许报警（否则这门将来的正常改动也会被误杀）───────────────
GOOD = [
    ('fmt_ok', 'print("上界 **%.1f%%**" % (100 * hi))'),
    ('strftime_ok', 'import datetime\nprint(datetime.datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S"))'),
    ('plain_pct', 'print("门槛 15% 以下判死")'),
    ('var_arg', 'print(msg)'),
]
for tag, src in GOOD:
    h = scan_source(src, tag)
    case("正控 %s：合法写法不得报警" % tag, len(h) == 0, "scan=%r" % (h,))

# ── 3) 真身：仓库在册 py（只认 git ls-files，避免未跟踪的临时件把门弄响）──────────────
files = subprocess.run(["git", "-C", REPO, "ls-files", "opt"], capture_output=True, text=True).stdout.split()
py = [x for x in files if x.endswith(".py")]
if not py:
    case("3 仓库能列出 py 清单", False, "git ls-files opt 空 ⇒ 门无从判起")
else:
    hits = []
    unreadable = []
    for rel in py:
        p = os.path.join(REPO, rel)
        try:
            hits += scan_source(io.open(p, encoding="utf-8").read(), rel)
        except SyntaxError as e:
            unreadable.append("%s:%s" % (rel, e.lineno))
    case("3 仓库 %d 个 py 里没有裸 %% / 未格式化的 %%s（0 处才算过）" % len(py),
         not hits, " | ".join("%s:%d %s" % h for h in hits[:8]))
    case("3b 扫到的文件全部解析成功（解析失败=漏扫，要显式记账）", not unreadable, str(unreadable[:5]))

bad = [n for n, o, _ in CASES if not o]
for n, o, why in CASES:
    print("  %s %s%s" % ("✓" if o else "✗", n, "" if o else "\n     " + why.replace("\n", "\n     ")))
print("selftest_printf_percent_1228: %d/%d（**静态扫描自检，不是 GPU 实测**）" % (len(CASES) - len(bad), len(CASES)))
sys.exit(1 if bad else 0)
