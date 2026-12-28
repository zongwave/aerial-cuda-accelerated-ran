#!/usr/bin/env python3
"""printf 口径门：扫 `opt/**/*.py`，抓"该被 % 格式化却没格式化"的字面量（12-28 新增，§5.5.94；12-28 §5.5.96 补第 4 格）。

缘起：`c69k49_judread_1228.py` 的话术行写成 `print("...CP 95%% 上界 **45.9%%**...")` 但**没带 % 实参**
⇒ `%%` 不会被替换，会原样印进 `readout_verdict.txt`（"45.9%%"）。同类还抓到两处
（`opt/tools/pdsch_pos_1225.py` 表头、`opt/tools/sass_dyn_hot_1224.py` 告警行）。
这种错**不影响数值**，只污染落到档案里的文字 —— 而档案里的文字就是交付物，所以它是硬伤不是化妆。

两把尺，各抓一半：
  【尺一 · print/write 直参】只看 `print` / `*.write` 的参数；
    · **遇到嵌套函数调用就不再往里走** ⇒ `strftime("%Y-%m-%d")` 这类不算（那是别人的格式串）；
    · 参数被 `%`（BinOp Mod）格式化过的整支跳过 —— 那里的 `%%` 是合法转义；
    · 命中条件：字面量里有 `%%`，或有 `%s/%d/%.1f` 这类占位符却没有 `%` 实参。
  【尺二 · 全文件 %%】§5.5.96 补的格：`tail = "...别当 0%%"` + 后面 `print("...%s" % tail)` 这种
    "**话术先赋值给变量**"的形状，尺一整个看不见（字面量不是 print 直参），12-28 就在自己新写的
    台账器上又栽了一次。判据更简单也更严：**任何**字面量里的 `%%`，只要它不属于下面四类，就是 bug
    —— 因为没有 `%` 实参的字面量里 `%%` 永远原样落地。豁免四类（逐条都写清为什么）：
      ① `%` 的左操作数（含被赋给某个稍后拿去 `%` 格式化的名字）⇒ 合法转义；
      ② 模块/函数/类 docstring ⇒ 叙述文字，不进档案；
      ③ **关键字实参**（`argparse` 的 `help=` 等）⇒ argparse 自己对 help 做 `%` 插值，
         那里的 `%%` 是**必须**写两个的，改成单个反而变成 `%(default)s` 之类的错；
      ④ 含真占位符（`%s`/`%.1f`/…）的字面量 ⇒ 它本来就是格式串；
    确需原样印两个百分号的（目前没有），在同一行尾写 `%%OK` 显式记账。

自检自带**负控**（lessons ㊸）：先证明两把探测器各自在一段已知有病的代码上必须报警，
再来主张"仓库 0 处"。探测器自己不会报警 = 这 0 是假的。
"""
import ast
import io
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
SINKS = ("print", "write", "writelines")
PAT = re.compile(r"%(?:%|[sdifeEgGxXoer]|[\-+ #0]*\d*(?:\.\d+)?[fF])")
CONV = re.compile(r"%(?:[sdifeEgGxXoer]|[\-+ #0]*\d*(?:\.\d+)?[fF])")     # 只含真占位符，不含 %%
CASES = []


def case(name, ok, why=""):
    CASES.append((name, bool(ok), why))


def scan_source(src, name="<mem>"):
    """【尺一】⇒ [(文件, 行号, 片段)]：print/write 直参里该格式化却没格式化的字面量。"""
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
                    hits.append((name, getattr(c, "lineno", 0), c.value[:80].replace("\n", " ")))
    return hits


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


def scan_double_pct(src, name="<mem>"):
    """【尺二】⇒ [(文件, 行号, 片段)]：**任何**未参与 `%` 格式化的字面量里出现 `%%`。"""
    tree = ast.parse(src)
    src_lines = src.splitlines()
    fmt_left, kwarg, docs = set(), set(), set()
    fmt_names = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Mod):
            for c in ast.walk(node.left):
                if isinstance(c, ast.Constant) and isinstance(c.value, str):
                    fmt_left.add(id(c))
            if isinstance(node.left, ast.Name):
                fmt_names.add(node.left.id)
        if isinstance(node, ast.keyword) and node.value is not None:
            for c in ast.walk(node.value):
                if isinstance(c, ast.Constant) and isinstance(c.value, str):
                    kwarg.add(id(c))
        if isinstance(node, (ast.Module, ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            body = getattr(node, "body", None)
            if body and isinstance(body[0], ast.Expr) and isinstance(body[0].value, ast.Constant) \
               and isinstance(body[0].value.value, str):
                docs.add(id(body[0].value))
    # 豁免①的第二半：`FMT = "...%%"` 且 FMT 稍后被 `FMT % (...)` 用掉 ⇒ 它也是格式串
    for node in ast.walk(tree):
        if not isinstance(node, ast.Assign) or fmt_names.isdisjoint(
                t.id for t in node.targets if isinstance(t, ast.Name)):
            continue
        for c in ast.walk(node.value):
            if isinstance(c, ast.Constant) and isinstance(c.value, str):
                fmt_left.add(id(c))
    hits = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Constant) or not isinstance(node.value, str):
            continue
        if "%%" not in node.value:  # %%OK
            continue
        if id(node) in fmt_left or id(node) in docs or id(node) in kwarg:
            continue
        if CONV.search(node.value):
            continue
        ln = getattr(node, "lineno", 0)
        if "%%OK" in (src_lines[ln - 1] if 0 < ln <= len(src_lines) else ""):
            continue
        hits.append((name, ln, node.value[:80].replace("\n", " ")))
    return hits


# ── 1) 负控 · 尺一：探测器必须在这些已知有病的样本上全部报警（不报警的 0 不算数）────────
BAD_PRINT = [
    ('pct_double', 'print("-- 偏差（%%，正=更贵）--")'),  # %%OK
    # 历史真件（12-28 抓到的那处原样，只是截短）：这句话**没有** % 实参 ⇒ 45.9%% 会原样进档案
    ('hist_prose', 'print("   ⇒ 落 §4 第 1 行：n=6 且 0 越线只能把越线率压到 CP 95%% 上界 **45.9%%**")'),  # %%OK
    ('placeholder', 'print("读到 %d 轮、中位 %.1fµs")'),
    ('nested_write', 'import sys\nsys.stdout.write("余量 15%% 以下判死\\n")'),  # %%OK
]
for tag, src in BAD_PRINT:
    h = scan_source(src, tag)
    case("负控·尺一 %s：必须报警" % tag, len(h) >= 1, "scan=%r" % (h,))

# ── 2) 负控 · 尺二：尺一看不见的"话术进变量"形状，尺二必须抓到 ────────────────────────
BAD_VAR = [
    ('var_then_print', 'tail = "不出百分数（别当 0%%）"\nprint("组 %s %s" % ("A", tail))'),
    ('assign_then_write', 'msg = "上界已经压到 10%% 以下"\nf.write(msg)'),  # %%OK
]
for tag, src in BAD_VAR:
    h = scan_double_pct(src, tag)
    case("负控·尺二 %s：必须报警（尺一在这一格是瞎的）" % tag, len(h) >= 1, "scan=%r" % (h,))
for tag, src in BAD_PRINT:
    if tag == "placeholder":
        continue                                    # 这一格只有裸占位符、没有 %%，归尺一管
    h = scan_double_pct(src, tag)
    case("负控·尺二 %s：同一批病样本也必须报警" % tag, len(h) >= 1, "scan=%r" % (h,))

# ── 3) 正控：六种合法写法两把尺都不许报警（否则这门将来的正常改动也会被误杀）────────────
GOOD = [
    ('fmt_ok', 'print("上界 **%.1f%%**" % (100 * hi))'),
    ('strftime_ok', 'import datetime\nprint(datetime.datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S"))'),
    ('plain_pct', 'print("门槛 15% 以下判死")'),
    ('var_arg', 'print(msg)'),
    ('fmt_in_var', 'FMT = "%-8s 上界 %.1f%%"\nprint(FMT % (100 * hi))'),
    ('fmt_in_var_noconv', 'FMT = "偏差 %% 记号"\nprint(FMT % ())'),  # %%OK
    ('doc_ok', '"""说明：门槛 15%% 判死，这里只是叙述文字。"""\nprint("x")'),  # %%OK
    ('argparse_help', 'import argparse\nap = argparse.ArgumentParser()\n'  # %%OK
                      'ap.add_argument("--tol", help="均值偏离上限（%%）")'),
]
for tag, src in GOOD:
    h = scan_source(src, tag)
    case("正控 %s：尺一不得报警" % tag, len(h) == 0, "scan=%r" % (h,))
    h2 = scan_double_pct(src, tag)
    case("正控 %s：尺二不得报警" % tag, len(h2) == 0, "scan=%r" % (h2,))

# ── 4) 真身：仓库在册 py（只认 git ls-files，避免未跟踪的临时件把门弄响）────────────────
files = subprocess.run(["git", "-C", REPO, "ls-files", "opt"], capture_output=True, text=True).stdout.split()
py = [x for x in files if x.endswith(".py")]
if not py:
    case("4 仓库能列出 py 清单", False, "git ls-files opt 空 ⇒ 门无从判起")
else:
    hits, unreadable = [], []
    hits2, unreadable2 = [], []
    for rel in py:
        p = os.path.join(REPO, rel)
        try:
            txt = io.open(p, encoding="utf-8").read()
        except (OSError, UnicodeDecodeError) as e:
            unreadable.append("%s:%s" % (rel, e))
            continue
        try:
            hits += scan_source(txt, rel)
            hits2 += scan_double_pct(txt, rel)
        except SyntaxError as e:
            unreadable.append("%s:%s" % (rel, e.lineno))
    case("4 仓库 %d 个 py 的 print/write 直参里没有裸 %% / 未格式化的占位符（0 处才算过）" % len(py),
         not hits, " | ".join("%s:%d %s" % h for h in hits[:8]))
    case("4b 仓库 %d 个 py 里**任何**未格式化的字面量都不含 %%（0 处才算过；含赋值给变量的话术）" % len(py),
         not hits2, " | ".join("%s:%d %s" % h for h in hits2[:8]))
    case("4c 扫到的文件全部解析成功（解析失败=漏扫，要显式记账）",
         not unreadable, str(unreadable[:5]))
    case("4d 尺二扫到的文件全部解析成功", not unreadable2, str(unreadable2[:5]))

bad = [n for n, o, _ in CASES if not o]
for n, o, why in CASES:
    print("  %s %s%s" % ("✓" if o else "✗", n, "" if o else "\n     " + why.replace("\n", "\n     ")))
print("selftest_printf_percent_1228: %d/%d（**静态扫描自检，不是 GPU 实测**）" % (len(CASES) - len(bad), len(CASES)))
sys.exit(1 if bad else 0)
