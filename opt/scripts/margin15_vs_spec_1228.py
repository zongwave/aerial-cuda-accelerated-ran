#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""margin15_vs_spec_1228.py —— 「15µs 余量门」的出处核对，以及它在既有读数上有没有改过任何一轮判定（离线，0 板窗）。

为什么要这么一道门：交付口径一直写「最差余量 ≥15µs」，但 CMCC 冻结件（yaml 的 `latency_budget`）
里**只有预算，没有任何余量/保护带键** ⇒ 15µs 是**我们自己加的** guardband。自加的门必须回答两个问题，
否则它就是个说不清的旋钮：

  [Q1] 它到底从哪来？本脚本不引用记忆，现场从三处原件取证：
        · 冻结 yaml：md5 核对 + 逐通道预算 + 「有没有余量类键」全文扫描（扫到 = 前提塌了 ⇒ rc=2）；
        · 评分器：`--min-margin` 的**当前缺省值**从 `score_run.py` 源码现场解析（改了缺省，这里立刻跟着变）；
        · 口径正文：`opt/OPTIMIZATIONS.md` §4 第 3 条「同一 build 的 `PUSCH1` max 自然摆动 ≈±13µs ⇒
          余量 <15µs 的档不得称稳定达标」——这句是本门的**唯一出处**，被删掉本脚本直接红。
  [Q2] 它在既有读数上改变过判定没有？同一批 `result.json` 过**两道口径各判一次**：
        A（CMCC 冻结预算）  轮 max < 预算；
        B（自加 guardband）  预算 − 轮 max ≥ 门槛（缺省 15µs）。
      B 严格严于 A ⇒「A 不过 ⇒ B 必不过」是恒等式，每次实跑都验这条；真正有信息量的是**差集**
      = A 过而 B 不过（灰色带）。按 臂×壳 分组，差集为空就明写「这道自加门在这 n 个读数上未改变任何一轮判定」。

口径纪律：
  * **不复制尺**：取池直接 `import k50_tail_rate_1226.load_rounds`（与台账同一把尺：28 样本硬门、剔 golden、
    剔锁频前缀、臂按 ldpc 短 md5 认、逐轮与 `summary.txt` 对账，对账不过 ⇒ 拒绝出表）；
  * 轮级判据用 **PDSCH max**（在册各档 binding 一直是下行）；四通道联合判定权仍在 `score_run.py`，本脚本不判 PASS；
  * 差集非空**不是失败**，它是读数。退出码只用于「前置塌了 / 口径漂移 / 不变式破了」⇒ rc=2。

自检：`opt/scripts/selftest_margin15_vs_spec_1228.py`（合成档案桩，不是 GPU 实测）。
"""
import argparse
import collections
import glob
import hashlib
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from k50_tail_rate_1226 import load_rounds                                   # noqa: E402

# 冻结件里**不该出现**的余量类键。出现任何一条 ⇒ "15µs 是自加的"这个前提塌了 ⇒ rc=2（判据要重写，不是放行）
MARGINISH = re.compile(r"\b(margin|guard|guardband|headroom|safety|slack|reserve)\w*", re.I)
YAML_BUDGET_BLOCK = re.compile(r"^latency_budget:\s*$", re.M)
YAML_LEAF = re.compile(r"^\s+([A-Za-z0-9_]+):\s*([-+0-9.]+)\s*$")
# 从评分器源码里读**当前缺省**，不在本脚本里抄一个 15
MINMARGIN_RE = re.compile(r"--min-margin[^\n]*?default=([0-9.]+)")
GIT_HEAD = re.compile(r"^([0-9a-f]{7,40})\s+(\d{4}-\d{2}-\d{2})\s+(.*)$")


def verdicts(mx, budget, margin):
    """两道口径各判一次。**A 不过 ⇒ B 必不过**（margin>0 时的恒等式，自检里逐点验）。
    A 用严格 `<`：CMCC 判定正文写的是「PDSCH < 375µs」（`opt/OPTIMIZATIONS.md` §4 第 2 条）。
    B 用 `>=`：评分器的判据是 `worst >= min_margin`（`score_run.py`）。"""
    return (mx < budget), ((budget - mx) >= margin)


def md5sum(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        for blk in iter(lambda: f.read(1 << 20), b""):
            h.update(blk)
    return h.hexdigest()


def read_frozen_yaml(path, expect_md5, want):
    """取冻结件的 latency_budget；顺带做 md5 核对与"有没有余量类键"的全文扫描。返回 {通道: 预算}。"""
    if not os.path.isfile(path):
        die("冻结 yaml 读不到：%s" % path)
    txt = open(path, errors="replace").read()
    got = md5sum(path)
    if expect_md5 and not got.startswith(expect_md5):
        die("冻结 yaml md5 不符：实得 %s，期望以 %s 开头 ⇒ 手里这份不是在册那份冻结件，比对无意义" % (got, expect_md5))
    hits = [i + 1 for i, ln in enumerate(txt.splitlines()) if MARGINISH.search(ln)]
    if hits:
        die("冻结 yaml 第 %s 行出现了余量类键 ⇒ 「15µs 是自加的」这个前提不成立，本工具的立论要重写（不是放行）"
            % ",".join(str(x) for x in hits[:6]))
    m = YAML_BUDGET_BLOCK.search(txt)
    if not m:
        die("冻结 yaml 里没有 latency_budget 块 ⇒ 无从核对预算")
    out = {}
    for ln in txt[m.end():].splitlines():
        if ln and not ln.startswith(" "):
            break
        lm = YAML_LEAF.match(ln)
        if lm:
            out[lm.group(1)] = float(lm.group(2))
    miss = [c for c in want if c not in out]
    if miss:
        die("冻结 yaml 的 latency_budget 缺通道 %s（评分器要判这四路）" % "/".join(miss))
    return out


def parse_min_margin(score_py):
    txt = open(score_py, errors="replace").read()
    m = MINMARGIN_RE.search(txt)
    if not m:
        die("评分器 %s 里解析不到 --min-margin 的缺省值 ⇒ 不能替它宣布门槛是多少" % os.path.basename(score_py))
    return float(m.group(1))


def find_rationale(doc, needle):
    if not os.path.isfile(doc):
        die("口径正文 %s 读不到" % doc)
    hits = [(i + 1, ln.strip()) for i, ln in enumerate(open(doc, errors="replace").read().splitlines())
            if needle in ln]
    if not hits:
        die("口径正文 %s 里找不到句子「%s」⇒ 15µs 的出处被删了，本脚本不再有权宣称这道门是自加的"
            % (os.path.basename(doc), needle))
    return hits


def git_provenance(repo, needle, path):
    """这道门的缺省值是哪一版进仓的。**浅克隆里 `git log -S` 只会给出 tip 那一版** ⇒
    拿它当出处会当场说谎（12-28 实测：浅克隆里它把 15µs 说成 `eeaa5f6`，也就是本棒自己）。
    所以取不到可信历史时返回 (None, 原因)，正文只印原因，不印假 hash。"""
    def g(*args):
        try:
            r = subprocess.run(["git", "-C", repo] + list(args), capture_output=True, text=True, timeout=60)
        except Exception:                                      # noqa: BLE001
            return ""
        return r.stdout.strip() if r.returncode == 0 else ""
    if g("rev-parse", "--is-shallow-repository") == "true":
        return None, "本机是浅克隆 ⇒ `log -S` 只到 tip 一版，印出来的 hash 会是**这一棒**而不是门进仓那一版，不作判据"
    lines = [x for x in g("log", "-S", needle, "--date=short", "--pretty=%h %ad %s", "--", path).splitlines()
             if GIT_HEAD.match(x)]
    if not lines:
        return None, "本机 clone 里取不出「%s」进仓的版本 ⇒ 不作判据" % needle
    root = g("rev-parse", "--max-parents=0", "HEAD")[:7]
    if root and lines[-1].split()[0] == root:
        return None, "本机历史止于仓库根提交 ⇒ 与浅克隆同样不可信，不作判据"
    return lines[-1], "本机可见 %d 版痕迹（%d 个提交动过该文件）" % (len(lines), len(lines))


def die(msg):
    print("前置塌了 ⇒ %s" % msg)
    sys.exit(2)


def stage_evidence(evidence, farm, drop_prefix):
    """把**已入库**档案轮经符号链接摊平成 `farm/<tag>/` 一层，好让**同一把尺**（load_rounds）能吃。
    不复制解析代码，也不搬档案：farm 里只有符号链接。同名不同内容 ⇒ 报冲突 rc=2（不挑一个）。
    只认 `git ls-files` 里已入库的文件 —— 与 k50_corpus_sheet_1227.py 同一纪律。"""
    if not os.path.isdir(os.path.join(evidence, ".git")):
        die("--evidence %s 不是 git 工作树 ⇒ 无法只认已入库档案" % evidence)
    out = subprocess.run(["git", "-C", evidence, "ls-files", "--", "airan/evidence"],
                         capture_output=True, text=True)
    if out.returncode != 0:
        die("git ls-files 失败：%s" % out.stderr.strip()[:200])
    bytag = {}
    for rel in out.stdout.split():
        if not rel.endswith("/result.json"):
            continue
        tag = os.path.basename(os.path.dirname(rel))
        if tag.endswith("_probe1s") or any(tag.startswith(x) for x in drop_prefix):
            continue
        bytag.setdefault(tag, []).append(os.path.join(evidence, rel))
    conflict = []
    os.makedirs(farm, exist_ok=True)
    n_link = 0
    for tag, paths in sorted(bytag.items()):
        digests = {md5sum(x) for x in paths}
        if len(digests) > 1:
            conflict.append("%s(%d 份互不相同)" % (tag, len(digests)))
            continue
        dst = os.path.join(farm, tag)
        if os.path.islink(dst) or os.path.exists(dst):
            os.remove(dst)
        os.symlink(os.path.dirname(paths[0]), dst)
        n_link += 1
    if conflict:
        die("档案里有同名不同内容的轮：%s ⇒ 先查档案，不挑一个" % " ".join(conflict[:6]))
    return n_link


def group_lines(recs, budget, margin, title):
    """按 臂×壳 分组出两口径对照表 + 差集。返回 (表格行, 差集全名)。"""
    L = ["", "── %s（n=%d 轮）" % (title, len(recs))]
    L.append("%-10s %-5s %4s %-18s %8s %8s %6s  %s"
             % ("臂", "壳", "n", "轮max带", "A越线", "B越线", "差集", "灰色带轮名（A过B不过）"))
    diff_all = []
    if not recs:
        L.append("  （空池 ⇒ 无可比读数）")
        return L, diff_all
    groups = collections.OrderedDict()
    for r in sorted(recs, key=lambda x: (str(x["arm"]), x["shell"], x["tag"])):
        groups.setdefault((str(r["arm"]), r["shell"]), []).append(r)
    for (arm, shell), rs in groups.items():
        fa = [r for r in rs if not verdicts(r["max"], budget, margin)[0]]
        fb = [r for r in rs if not verdicts(r["max"], budget, margin)[1]]
        diff = [r for r in rs if verdicts(r["max"], budget, margin)[0] and not verdicts(r["max"], budget, margin)[1]]
        mxs = [r["max"] for r in rs]
        L.append("%-10s %-5s %4d [%7.1f,%7.1f] %8d %8d %6d  %s"
                 % (arm, shell, len(rs), min(mxs), max(mxs), len(fa), len(fb), len(diff),
                    " ".join("%s(%.1f)" % (r["tag"], r["max"]) for r in diff) if diff else "—"))
        if diff:
            L.append("           └ 差集非空 ⇒ 这道自加门在这 %d 轮上**改过判定**（A 过 B 不过）" % len(diff))
        else:
            L.append("           └ 差集为空 ⇒ 这道自加门在这 %d 个读数上**未改变任何一轮判定**（A、B 判的是同一批轮）"
                     % len(rs))
        diff_all += [(arm, shell, r) for r in diff]
    return L, diff_all


def main():
    ap = argparse.ArgumentParser(description="15µs 余量门的出处核对 + 两口径逐轮对照（读数，不判分）")
    ap.add_argument("--root", action="append", default=[], help="取数根（可重复，台账用的那两处）")
    ap.add_argument("--k", default="50")
    ap.add_argument("--margin", type=float, default=None,
                    help="自加门槛；缺省 = 现场从 score_run.py 解析的 --min-margin 缺省")
    ap.add_argument("--yaml", default=os.path.expanduser(
        "~/wzong/workspace/silicraft/airan/evidence/patches1226/c69k49_1228/zF49c69_b1/cmcc_k49.yaml"))
    ap.add_argument("--expect-yaml-md5", default="109695bd")
    ap.add_argument("--rationale-doc", default=os.path.join(HERE, "..", "OPTIMIZATIONS.md"))
    ap.add_argument("--rationale-needle", default="自然摆动 ≈±13µs")
    ap.add_argument("--arms", default="F13,C69", help="在册臂（逗号分隔）；用于单独汇总，不改分母")
    ap.add_argument("--drop", nargs="*", default=["zE50lk"])
    ap.add_argument("--evidence", default="", help="档案仓工作树（如 ~/wzong/workspace/silicraft）；给了就把已入库档案轮一起算进来")
    ap.add_argument("--farm", default="", help="摊平档案用的符号链接目录；缺省建在临时目录（里面只有符号链接，没有档案）")
    a = ap.parse_args()
    if not a.root:
        die("--root 至少要一个（台账取数用的那两处）")

    score_py = os.path.join(HERE, "score_run.py")
    sys.path.insert(0, HERE)
    import importlib.util as ilu                                        # noqa: E402
    spec = ilu.spec_from_file_location("score_run_probe", score_py)
    sr = ilu.module_from_spec(spec)
    spec.loader.exec_module(sr)                                          # 只为拿 BUDGET，不跑它的 main
    want = list(sr.BUDGET)

    budget_map = read_frozen_yaml(a.yaml, a.expect_yaml_md5, want)
    drift = [c for c in want if abs(budget_map[c] - sr.BUDGET[c]) > 1e-9]
    if drift:
        die("冻结件预算与评分器内嵌 BUDGET 不一致：%s ⇒ 先修口径再谈门"
            % " ".join("%s 冻结%.1f/评分器%.1f" % (c, budget_map[c], sr.BUDGET[c]) for c in drift))
    budget = budget_map["PDSCH"]
    margin = a.margin if a.margin is not None else parse_min_margin(score_py)

    print("【Q1-A 冻结件写了什么】%s（md5 %s）" % (os.path.relpath(a.yaml, os.path.expanduser("~")), md5sum(a.yaml)[:12]))
    print("  latency_budget：%s" % "  ".join("%s=%.1f" % (c, budget_map[c]) for c in want))
    print("  与 score_run.BUDGET 逐通道相等 ✓；余量类键全文扫描 0 命中 ⇒ **冻结件里没有任何余量/保护带**")
    print("【Q1-B 15µs 从哪来】评分器现场解析：--min-margin 缺省 = %.1fµs（不是本脚本写死的）" % margin)
    for ln, txt in find_rationale(os.path.abspath(a.rationale_doc), a.rationale_needle):
        print("  唯一出处 %s:%d  %s" % (os.path.basename(os.path.abspath(a.rationale_doc)), ln, txt[:110]))
    prov, why = git_provenance(os.path.abspath(os.path.join(HERE, "..", "..")), "min-margin",
                               "opt/scripts/score_run.py")
    print("  git 溯源：%s" % (prov if prov else "取不出可信历史（%s）⇒ 这条不参与判定" % why))
    print("  ⇒ 结论：这道门是**自加 guardband**（预算来自 CMCC，余量不来自 CMCC）")

    roots = [os.path.expanduser(x) for x in a.root]
    src_note = " ".join(os.path.basename(r.rstrip("/")) for r in a.root)
    if a.evidence:
        ev = os.path.abspath(os.path.expanduser(a.evidence))
        farm = os.path.abspath(os.path.expanduser(a.farm)) if a.farm else tempfile.mkdtemp(prefix="margin15_farm_")
        n = stage_evidence(ev, farm, list(a.drop) + ["synthetic_run", "gateD_"])
        roots.append(farm)
        src_note += " + 档案仓摊平 %d 轮（%s，符号链接，不是档案副本）" % (n, os.path.basename(ev))

    recs, seen = [], set()
    for root in roots:
        rr, mismatch = load_rounds(root, a.k, budget, margin, a.drop)
        if mismatch:
            die("与 summary.txt 对账不过 ⇒ 口径已漂，拒绝出表：\n    " + "\n    ".join(mismatch))
        for r in [x for x in rr if not x["tag"].endswith("_probe1s")]:
            if r["tag"] not in seen:
                seen.add(r["tag"])
                recs.append(r)
    print("\n【Q2 两口径逐轮对照】K=%s 池 n=%d 轮（取数根：%s；已剔 golden / n≠28 / 锁频前缀 / 探针 / 合成轮）"
          % (a.k, len(recs), src_note))
    print("  口径 A（CMCC 冻结预算）：轮 max < %.1fµs" % budget)
    print("  口径 B（自加 guardband）：预算 − 轮 max ≥ %.1fµs ⇔ 轮 max ≤ %.1fµs" % (margin, budget - margin))

    bad = [r for r in recs if not verdicts(r["max"], budget, margin)[0] and verdicts(r["max"], budget, margin)[1]]
    if bad:
        die("恒等式破了：A 不过却 B 过（%s）⇒ 两口径不同尺，读数作废" % ",".join(r["tag"] for r in bad))
    print("  恒等式「A 不过 ⇒ B 必不过」实验通过（%d 轮里 %d 轮违例）" % (len(recs), len(bad)))

    L, diff_all = group_lines(recs, budget, margin, "全部臂")
    print("\n".join(L))
    want_arms = set(x for x in a.arms.split(",") if x)
    sub = [r for r in recs if str(r["arm"]) in want_arms]
    L2, diff_sub = group_lines(sub, budget, margin, "在册臂 %s" % "/".join(sorted(want_arms)))
    print("\n".join(L2))

    print("\n【小结】")
    for name, rs, dd in (("全部臂", recs, diff_all), ("在册臂", sub, diff_sub)):
        if not rs:
            print("  %s：空池 ⇒ 无读数" % name)
            continue
        fa = sum(1 for r in rs if not verdicts(r["max"], budget, margin)[0])
        fb = sum(1 for r in rs if not verdicts(r["max"], budget, margin)[1])
        print("  %s：n=%d｜A 越线 %d｜B 越线 %d｜灰色带（A过B不过）%d" % (name, len(rs), fa, fb, len(dd)))
        if dd:
            print("     ⇒ 这道自加门在 %d 轮上改过判定：%s"
                  % (len(dd), " ".join("%s[%s](%.1f)" % (r["tag"], arm, r["max"]) for arm, _sh, r in dd)))
        else:
            print("     ⇒ 这道自加门在这 %d 个读数上未改变任何一轮判定：两口径给出的是同一批轮" % len(rs))
    print("  ⚠ 本脚本是**读数**，判定权在 score_run.py；灰色带轮数 ≠ 失败轮数。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
