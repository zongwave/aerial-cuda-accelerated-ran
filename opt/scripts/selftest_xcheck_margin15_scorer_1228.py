#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""selftest_xcheck_margin15_scorer_1228.py —— 合成档案桩，证明那件对照工装**真会咬人**（不是 GPU 实测）。

覆盖三件事：
  ① `classify()` 的三张清单（翻转 / 单调性回退 / 两口径同 NA）逐点对；I1 那条只能在这里造，
     因为真的 `score_run.py` 在结构上就是单调的，集成路径永远触发不了它；
  ② 集成：在册批次里混进一轮灰色带 ⇒ 必须 rc=2 并点名（I2）；灰色带批次里被别的硬门挡成 NA
     ⇒ 必须记成"这道门碰不到它"而不是"被放过了"；干净档案 ⇒ rc=0；
  ③ 前置塌了必须 rc=2（批次目录不存在／批次为空／旁边没有评分器），以及两件"不许偷偷放宽"：
     工装源码里**一条 `--allow-*` 都不许出现**、跑完之后档案 mtime 一字未动。
"""
import ast
import io
import json
import os
import re
import tokenize
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "xcheck_margin15_scorer_1228.py")
sys.path.insert(0, HERE)
import xcheck_margin15_scorer_1228 as X            # noqa: E402

SO = "639ca66a /abs/libs/A/libcuphy.so\ne5db91ea /abs/libs/A/libcuphy_ldpc.so\n"
GUARD = "gpu_guard uuid=GPU-aaaa on_target=37 other=[]\nrc=0 mode=cap K=50 tag=t bench=82f41c66\n"
HARNESS = "harness_md5=10c6e315a4abef148e68116a46b1b26f /abs/tools/run31.sh mtime=x 回溯归档\n"



def flags_passed_to_scorer(path):
    """把工装源码里**真会拼进评分器命令行**的长选项抠出来。

    只认 `score()` 这个函数体：它是唯一拼 `cmd` 的地方。这样两类噪声自动排除 ——
    工装自己的 argparse 选项（`--ev`/`--local`）和文档串/注释里那句"不加任何 `--allow-*`"的禁令原文
    （禁令写在文档里是要求，不是放宽；只有出现在拼命令的地方才算）。"""
    src = io.open(path, encoding="utf-8").read()
    tree = ast.parse(src)
    fn = [n for n in ast.walk(tree) if isinstance(n, ast.FunctionDef) and n.name == "score"]
    if len(fn) != 1:
        raise AssertionError("拼命令的那个函数找不到了（应有且仅有一个 def score）：%d 个" % len(fn))
    lines = src.splitlines()
    body = "\n".join(lines[fn[0].lineno - 1: fn[0].end_lineno])
    for tok in tokenize.generate_tokens(io.StringIO(body).readline):
        if tok.type == tokenize.COMMENT:
            body = body.replace(tok.string, "")
    return sorted(set(re.findall(r'"(--[a-z-]+)"', body)))


X_FLAGS = flags_passed_to_scorer(os.path.join(HERE, "xcheck_margin15_scorer_1228.py"))

CASES = []


def case(name, ok, why=""):
    CASES.append((name, bool(ok), why))
    print("%-4s %s%s" % ("OK" if ok else "FAIL", name, "" if ok else "  ⇐ " + why))


def mk_round(root, tag, pdsch_max, cfg=True, harness=True, n=28):
    d = os.path.join(root, tag)
    os.makedirs(d)
    json.dump({"008_042_042": {"PDSCH": [pdsch_max] * n, "PUSCH1": [1215.0] * 4,
                               "PUSCH2": [1195.0] * 4, "PRACH": [375.0] * 4},
               "constraints": {"PDSCH+DLBFW": 375.0, "PUSCH1": 1250.0,
                               "PUSCH2": 1250.0, "PRACH": 1196.0}},
              io.open(os.path.join(d, "result.json"), "w", encoding="utf-8"))
    io.open(os.path.join(d, "summary.txt"), "w", encoding="utf-8").write(
        "rc=0 mode=cap K=50 tag=%s bench=82f41c66\n" % tag)
    io.open(os.path.join(d, "so_attr"), "w", encoding="utf-8").write(SO + GUARD)
    if cfg:
        io.open(os.path.join(d, "cmcc_k50.yaml"), "w", encoding="utf-8").write("frozen: true\n")
    if harness:
        io.open(os.path.join(d, "harness_provenance.txt"), "w", encoding="utf-8").write(HARNESS)
    return d


def run_tool(ev, local):
    p = subprocess.run([sys.executable, TOOL, "--ev", ev, "--local", local],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return p.returncode, p.stdout


def layout(tmp, gray_in_book=False, gray_na=False, extra_batch=True):
    """按工装在册/灰色带清单的**原样路径**搭一棵合成档案树。"""
    ev = os.path.join(tmp, "evidence")
    book = os.path.join(ev, "patches1226", "c69k50n30_1227")
    os.makedirs(book)
    mk_round(book, "zE50c69n_b1", 333.0)                     # 干净在册轮
    if gray_in_book:
        mk_round(book, "zE50c69n_b2", 372.0)                 # 灰色带混进在册 ⇒ 必须被 I2 抓住
    for rel, tag, pre in [("patches1225/k50c69_1225", "zK50c69_r1", "zK50c69_r"),
                          ("patches1226/f13k50quiet_1226", "zE50f13q_b1", "zE50f13q_b"),
                          ("patches1226/f13k50quiet2_1226", "zE50f13q2_b1", "zE50f13q2_b"),
                          ("patches1226/c69k49_1228", "zF49c69_b1", "zF49")]:
        root = os.path.join(ev, rel)
        os.makedirs(root)
        mk_round(root, tag, 333.0)
    g1 = os.path.join(ev, "patches_mig31", "k50E_1223")
    os.makedirs(g1)
    mk_round(g1, "zE_r6", 369.7)                             # 灰色带：15µs FAIL / 0 PASS
    g2 = os.path.join(ev, "patches_local1225", "dry1223")
    os.makedirs(g2)
    mk_round(g2, "zE_r8", 364.5, cfg=False, harness=False)   # 别的硬门先挡成 NA
    if extra_batch:
        g3 = os.path.join(ev, "patches1226", "c16k50_1226")
        os.makedirs(g3)
        mk_round(g3, "zE50c16_b1", 361.5)
        local = os.path.join(tmp, "spike")
        os.makedirs(local)
        mk_round(local, "zA_r1", 368.6, cfg=False, harness=False)
        return ev, local
    return ev, os.path.join(tmp, "spike_empty")


def main():
    print("# selftest_xcheck_margin15_scorer_1228 —— 合成档案桩（不是 GPU 实测）")
    # ① classify 逐点
    f, r, n = X.classify({"a": "FAIL", "b": "PASS"}, {"a": "PASS", "b": "PASS"})
    case("T1 classify：灰色带轮的翻转只算在 a 上", f == ["a"] and not r and not n, str((f, r, n)))
    f, r, n = X.classify({"a": "PASS"}, {"a": "NA"})
    case("T2 classify：关掉门反而变差 ⇒ 落进单调性回退（I1）", r == ["a"] and f == ["a"] and not n, str((f, r, n)))
    f, r, n = X.classify({"a": "NA"}, {"a": "NA"})
    case("T3 classify：两口径同 NA 不算翻转，单列成「碰不到」", f == [] and not r and n == ["a"], str((f, r, n)))

    # ② 集成
    tmp = tempfile.mkdtemp(prefix="xchk-")
    try:
        ev, local = layout(os.path.join(tmp, "clean"))
        rc, out = run_tool(ev, local)
        case("T4 干净档案 ⇒ rc=0，且在册池印「翻转=无」", rc == 0 and "在册池翻转轮数 = 0" in out, "rc=%d" % rc)
        case("T5 集成：灰色带里真进了分母的那几轮被记成「改判」并点名（本桩 = zE_r6 + zE50c16_b1）",
             "真被这道门改判 = 2 轮（zE_r6 zE50c16_b1）" in out, out[-500:])
        case("T6 集成：被别的硬门挡成 NA 的轮记成「碰不到」而不是「放过」",
             "两口径同为 NA = 2 轮（zE_r8 zA_r1）" in out and "碰不到" in out, out[-500:])

        ev2, local2 = layout(os.path.join(tmp, "dirty"), gray_in_book=True)
        rc2, out2 = run_tool(ev2, local2)
        case("T7 负控：灰色带轮混进在册批次 ⇒ I2 必须红并点名", rc2 == 2 and "I2 在册零翻转被破" in out2
             and "zE50c69n_b2" in out2, "rc=%d" % rc2)

        ev3, local3 = layout(os.path.join(tmp, "empty"))
        os.makedirs(os.path.join(ev3, "patches1226", "f13k50quiet2_1226"), exist_ok=True)
        shutil.rmtree(os.path.join(ev3, "patches1226", "f13k50quiet2_1226"))
        rc3, out3 = run_tool(ev3, local3)
        case("T8 负控：在册批次目录不见了 ⇒ rc=2 而不是「没得算就当过」", rc3 == 2 and "批次目录不存在" in out3,
             "rc=%d %s" % (rc3, out3[-200:]))

        ev4 = os.path.join(tmp, "e4")
        os.makedirs(os.path.join(ev4, "patches1226", "c69k50n30_1227"))
        rc4, out4 = run_tool(ev4, os.path.join(tmp, "none"))
        case("T9 负控：批次目录在但里面没有档案 ⇒ rc=2（批次为空）", rc4 == 2 and "批次为空" in out4,
             "rc=%d %s" % (rc4, out4[-200:]))

        solo = os.path.join(tmp, "solo")
        os.makedirs(solo)
        shutil.copy(TOOL, os.path.join(solo, "x.py"))
        p = subprocess.run([sys.executable, os.path.join(solo, "x.py"),
                            "--ev", ev, "--local", local], stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, text=True)
        case("T10 负控：把工装搬到没有评分器的目录 ⇒ rc=2 并说清缺什么",
             p.returncode == 2 and "读不到评分器" in p.stdout, p.stdout[-200:])

        # ③ 两件"不许偷偷放宽"
        # 只看**代码**：文档串/注释里出现 "--allow-*" 是禁令原文，不算放宽；真传进命令行才算。
        src = io.open(TOOL, encoding="utf-8").read()
        case("T11 工装传给评分器的命令行里只有 --min-margin 这一维（没有任何 --allow-*）",
             X_FLAGS == ["--min-margin"], str(X_FLAGS))
        before = os.stat(os.path.join(ev, "patches1226", "c69k50n30_1227", "zE50c69n_b1",
                                      "result.json")).st_mtime_ns
        run_tool(ev, local)
        after = os.stat(os.path.join(ev, "patches1226", "c69k50n30_1227", "zE50c69n_b1",
                                     "result.json")).st_mtime_ns
        case("T12 只读：跑完之后档案 mtime 一字未动", before == after, "%s != %s" % (before, after))

        case("T13 判定权没被搬走：工装自己不印 PASS 结论行（只并排评分器输出）",
             "⇒ 最差余量" not in out and "⇒ PASS" not in out, "工装自己印了判定行")
        case("T14 在册清单不为空（防止清单被清空后工装空转还报绿）", len(X.INBOOK) >= 5, str(len(X.INBOOK)))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    bad = [n for n, ok, _ in CASES if not ok]
    print("合计 %d 条，失败 %d 条" % (len(CASES), len(bad)))
    for n in bad:
        print("  FAIL", n)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
