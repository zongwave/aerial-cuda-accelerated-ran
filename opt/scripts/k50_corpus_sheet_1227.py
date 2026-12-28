#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""k50_corpus_sheet_1227.py —— 在册池的**逐轮原件对账**（离线，0 板窗，只读）。

要回答的问题只有一句：台账里写「某档 K=50 有 N 轮」，那么**这 N 轮每一轮的原件在不在 git 档案里**？
一个池的结论（中位数、尖刺率、越线率）是这 N 个 result.json 的函数；只要有一轮的 result.json
不在仓里，第三方拿到仓库就只能算出 N−1 轮的版本，"同指纹 N 轮"就从证据退化成口述。

两种模式：
  pool（缺省）  从取数根（--root，可重复）用**在册工具链**取池 ⇒ 与台账同尺，然后逐轮对账：
                 [1] 池的权威名单：tag / max / 余量 / 轮中位
                 [2] 原件对账：git 里有没有**逐字节相同**的 result.json（md5 一致才算）
                 [3] 身份位清单：六个槽位各有正本吗（缺任何一个，今天的评分器都判 NA）
  corpus        遍历档案根，把每个批次的每一轮都过一遍当前评分器，出逐轮判定表
                 （批次 / 轮 / 判定 / 臂 / 壳 / 轮max / 余量 / 硬门D）+ 按 臂/壳/硬门D 的分组统计
                 —— 用来回答"这些档案在今天的硬门下还算不算数"。
                 把 --evidence 指到一个不带未跟踪文件的干净工作区（git worktree），
                 同一把尺跑两遍就是**回归对照表**：判定该变的只有该变的那些。

  * 分组统计的分母只数「能越线的行」（见 denom_pair 的 docstring）；旧口径同时印出，只为对账。

口径纪律：
  * **不自己判分**：判分只有 score_run.py；本脚本 pool 模式连"池怎么取"都不复制，
    直接调 f13_k50_cell_ceiling_1227.load_vectors()（其内部就是 k50_tail_rate_1226.load_rounds）；
  * git 那一侧只认 `git ls-files` 里**已入库**的文件，不认工作树里的未跟踪副本；
  * md5 逐字节才算"在仓"；同名不同内容 ⇒ 报 CONFLICT 而不是挑一个。
"""
import argparse
import collections
import hashlib
import json
import os
import re
import subprocess
import sys

SCR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, SCR)

# 身份位：每个槽位给"可接受的档案名"候选集，任一命中即算有正本（与 score_run 的取值优先级同向）
SLOTS = collections.OrderedDict([
    ("读数", ("result.json",)),
    ("二进制", ("so_attr", "provenance.txt", "repo_provenance.txt")),
    ("判分", ("summary.txt",)),
    ("配置", ("cfg_provenance.txt",)),          # cmcc_k*.yaml 单独按前缀匹配
    ("壳", ("harness_provenance.txt", "provenance.txt", "repo_provenance.txt")),
    ("守卫", ("gpu_watch.txt",)),
])
YAMLISH = re.compile(r"^cmcc_k.*\.yaml$")


def md5(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        for blk in iter(lambda: f.read(1 << 20), b""):
            h.update(blk)
    return h.hexdigest()


def git_index(evidence):
    """已入库档案：{轮名: {文件名: [仓内相对路径…]}}（轮名 = result.json 的父目录名）。"""
    out = subprocess.run(["git", "-C", evidence, "ls-files", "--", "airan/evidence"],
                         capture_output=True, text=True)
    if out.returncode != 0:
        raise SystemExit("git ls-files 失败（%s 是 git 工作树吗？）：%s"
                         % (evidence, out.stderr.strip()[:200]))
    tree = {}
    for rel in out.stdout.split():
        d, f = os.path.basename(os.path.dirname(rel)), os.path.basename(rel)
        tree.setdefault(d, collections.defaultdict(list))[f].append(rel)
    return tree


def slots_of(names):
    """按槽位打 Y/.；配置槽额外认 cmcc_k*.yaml。"""
    got = {k: ("." if not any(f in names for f in v) else "Y") for k, v in SLOTS.items()}
    if got["配置"] == "." and any(YAMLISH.match(f) for f in names):
        got["配置"] = "Y"
    return got


def pool_mode(a):
    from f13_k50_cell_ceiling_1227 import load_vectors                     # noqa: E402
    ev = os.path.abspath(os.path.expanduser(a.evidence))
    tree = git_index(ev)
    specs = [x.split(":") for x in a.pool]
    L = []
    for spec in specs:
        arm, k = spec[0], spec[1]
        shell = spec[2] if len(spec) > 2 else "own"
        recs, dedup, seen = [], [], set()
        for root in a.root:
            rr = load_vectors(os.path.expanduser(root), k, a.budget, a.margin,
                              a.drop, arm, shell, "vectors")   # 内部已做 summary 对账，不过就自杀
            for r in rr:
                if r["tag"] not in seen:
                    seen.add(r["tag"])
                    dedup.append(r)
        dedup.sort(key=lambda x: x["tag"])
        L.append("=" * 78)
        L.append("池 %s:K=%s:%s —— n=%d 轮（取数根：%s）" % (arm, k, shell, len(dedup),
                                                            " ".join(os.path.basename(r.rstrip("/")) for r in a.root)))
        L.append("%-24s %7s %7s %7s  %-9s %-8s %s"
                 % ("tag", "轮max", "余量", "轮中位", "正本", "身份位", "说明"))
        bad = 0
        for r in dedup:
            g = tree.get(r["tag"], {})
            hits = g.get("result.json", [])
            # 取数根里那一轮的 md5 = 台账里那个数的出处；拿它跟仓内每一份同名档案比
            loc = None
            for root in a.root:
                p = os.path.join(os.path.expanduser(root), r["tag"], "result.json")
                if os.path.isfile(p):
                    loc = md5(p)
                    break
            names = set(g)
            sl = slots_of(names)
            if hits and loc and all(md5(os.path.join(ev, os.path.dirname(h), "result.json")) == loc
                                    for h in hits):
                v, note = "在仓", ""
            elif hits and loc:
                v, note = "CONFLICT", "仓内 md5 与取数根不一致"
            elif hits:
                v, note = "在仓?", "取数根里没有这一轮，无从逐字节比对"
            else:
                v, note = "缺", "git 里没有这一轮的 result.json"
            miss = [k2 for k2, s in sl.items() if s == "."]
            if miss and not note:
                note = "缺身份位:" + "/".join(miss) + " ⇒ 今天的评分器判 NA"
            if v != "在仓" or miss:
                bad += 1
            L.append("%-24s %7.1f %+7.1f %7.1f  %-9s %-8s %s"
                     % (r["tag"], r["max"], r["margin"], r["med"], v,
                        "".join(sl[k2] for k2 in SLOTS), note))
        mx = [r["max"] for r in dedup]
        import statistics as st
        L.append("小结：n=%d 轮 max 带 [%.1f, %.1f] 中位 %.1f｜对账有问题 %d 轮"
                 % (len(dedup), min(mx), max(mx), st.median(mx), bad))
    print("\n".join(L))
    print("\n槽位顺序：%s（Y=仓内有正本）" % "/".join(SLOTS))
    return 0


ARM_NAMES = {"fb83ddf9": "F13", "7206838a": "C69", "f6731185": "C16", "357f7bda": "C6"}


def arm_of(ev, reldir):
    """臂 = so_attr 里 libcuphy_ldpc.so 的 md5 前 8 位（与评分器同一把尺，认不出就原样印短 md5）。"""
    for fn in ("so_attr", "provenance.txt", "repo_provenance.txt"):
        p = os.path.join(ev, reldir, fn)
        if os.path.isfile(p):
            m = re.search(r"([0-9a-f]{8})[0-9a-f]*\s+\S*libcuphy_ldpc\.so",
                          open(p, errors="replace").read())
            if m:
                return ARM_NAMES.get(m.group(1), m.group(1))
    return "-"


def denom_pair(rowsx, margin_thr, cp):
    """一组档案轮 ⇒ 越线率的**两个分母**，两个都印，防止被人互换（12-28）。

    * `n_elig` = **合法分母**：只数「能越线的行」，即有轮 max 读数的容量轮。
      golden/ref_check 轮与身份不全的 NA 行没有"这一轮会不会越线"的语义，
      把它们算进试验次数只会让 CP 上界变小 ⇒ 是放宽，不是收紧。
    * `n_all` = 旧口径（组内全部唯一轮名行），只留作与 12-28 之前的台账对账。
    上下界一律具名字段，不按位置代端点（lessons ㊺）。
    """
    elig = [x for x in rowsx if x.get("margin") is not None]
    bad = sum(1 for x in elig if x["margin"] < margin_thr)
    n_e, n_a = len(elig), len(rowsx)
    hi_e = cp(bad, n_e, 0.05)[1] if n_e else None
    hi_a = cp(bad, n_a, 0.05)[1] if n_a else None
    return {"bad": bad, "n_elig": n_e, "n_all": n_a,
            "hi_elig": hi_e, "hi_all": hi_a,
            "p6_elig": None if hi_e is None else (1.0 - hi_e) ** 6,
            "p6_all": None if hi_a is None else (1.0 - hi_a) ** 6,
            "dropped": sorted(str(x.get("tag", "?")) for x in rowsx if x.get("margin") is None)}


def corpus_mode(a):
    import statistics as st
    ev = os.path.abspath(os.path.expanduser(a.evidence))
    score = os.path.abspath(os.path.expanduser(a.score))
    tree = git_index(ev)
    bybatch = collections.OrderedDict()
    for tag, files in tree.items():
        for rel in files.get("result.json", []):
            if "gateD_1227" in rel or tag.endswith("_probe1s") or tag == "synthetic_run_demo":
                continue
            try:
                j = json.load(open(os.path.join(ev, rel)))
            except Exception:                                             # noqa: BLE001
                continue
            keys = [x for x in j if "+" in x]
            if not keys or not keys[0].startswith(a.k) or len(j[keys[0]].get("PDSCH", [])) != 28:
                continue
            bybatch.setdefault(os.path.dirname(os.path.dirname(rel)), []).append(
                (tag, os.path.dirname(rel)))
    row = re.compile(r"^(\S+)\s+(PASS|FAIL|NA)\s+(.*)$")
    pd = re.compile(r"PDSCH n=\d+ med [\d.]+ max ([\d.]+) 余量([+-][\d.]+)")
    n_entry = 0
    uniq = collections.OrderedDict()
    print("%-46s %-24s %-4s %-4s %-4s %8s %7s %s"
          % ("批次", "轮", "判定", "臂", "壳", "轮max", "余量", "硬门D"))
    for batch, items in sorted(bybatch.items()):
        tags = sorted({t for t, _d in items})
        p = subprocess.run(["python3", score, "--need", str(a.need or len(tags))] + tags,
                           cwd=os.path.join(ev, batch), capture_output=True, text=True, timeout=900)
        txt = p.stdout + p.stderr
        gate = "on" if "硬门 D 已启用" in txt else ("off" if "硬门 D 关闭" in txt else "?")
        rows = {}
        for ln in txt.splitlines():
            m = row.match(ln)
            if m:
                d = pd.search(m.group(3))
                rows[m.group(1)] = (m.group(2), d and float(d.group(1)), d and float(d.group(2)))
        for tag, reldir in sorted(set(items)):
            v, mx, mg = rows.get(tag, ("无输出", None, None))
            arm = arm_of(ev, reldir)
            shell = "repo" if tag.startswith("cloneRepo") else "own"
            print("%-46s %-24s %-4s %-4s %-4s %8s %7s %s"
                  % (batch, tag, v, arm, shell, "%.1f" % mx if mx else "—",
                     "%+.1f" % mg if mg is not None else "—", gate))
            n_entry += 1
            uniq.setdefault(tag, {"tag": tag, "verdict": v, "max": mx, "margin": mg,
                                  "arm": arm, "shell": shell, "gate": gate})
    print("\n共 %d 条档案轮次（golden/探针/合成轮已按名字与样本数排除）；按轮名去重 %d 轮"
          % (n_entry, len(uniq)))

    from k50_tail_rate_1226 import clopper_pearson                         # noqa: E402
    groups = collections.OrderedDict()
    for tag, r in uniq.items():
        groups.setdefault((r["arm"], r["shell"], r["gate"]), []).append(r)
    print("\n按 臂/壳/硬门D 分组（唯一轮名口径；越线 = 余量 < %.0fµs，即轮 max > %.0fµs）"
          % (a.margin, a.budget - a.margin))
    print("分母口径（12-28 起）：n = **能越线的行** = 有轮 max 读数的容量轮。"
          "golden/ref_check 行与身份不全的 NA 行没有「这一轮会不会越线」的语义，")
    print("      把它们计入试验次数只会把 Clopper–Pearson 上界压低 ⇒ 那是放宽不是收紧，所以不进分母；"
          "括号里的旧口径把它们也算进去，**仅供与 12-28 之前的台账对账**。")
    print("%-8s %-4s %-3s %4s %4s %5s %5s %3s %-15s %7s %s"
          % ("臂", "壳", "D", "n", "旧n", "PASS", "FAIL", "NA", "轮max带", "中位",
             "越线与六连过下界（旧口径）"))
    for (arm, shell, gate), rowsx in sorted(groups.items()):
        mx = [x["max"] for x in rowsx if x["max"]]
        d = denom_pair(rowsx, a.margin, clopper_pearson)
        dropped = "、".join(d["dropped"][:4]) + ("…" if len(d["dropped"]) > 4 else "")
        if d["hi_elig"] is None:
            tail = "无可计时的容量轮 ⇒ 不出百分数（别当 0%）"
        else:
            tail = ("越线 %d/%d CP95%%上界 %.1f%% ⇒ P(连续6轮全过)下界 %.1f%%"
                    "（旧口径 %d/%d ⇒ %.1f%%/%.1f%%；剔除 %d 行：%s）"
                    % (d["bad"], d["n_elig"], 100 * d["hi_elig"], 100 * d["p6_elig"],
                       d["bad"], d["n_all"], 100 * d["hi_all"], 100 * d["p6_all"],
                       len(d["dropped"]), dropped))
        print("%-8s %-4s %-3s %4d %4d %5d %5d %3d %-15s %7s %s"
              % (arm, shell, gate, d["n_elig"], d["n_all"],
                 sum(1 for x in rowsx if x["verdict"] == "PASS"),
                 sum(1 for x in rowsx if x["verdict"] == "FAIL"),
                 sum(1 for x in rowsx if x["verdict"] == "NA"),
                 "%.1f~%.1f" % (min(mx), max(mx)) if mx else "—",
                 "%.1f" % st.median(mx) if mx else "—",
                 tail))
    print("\n注：本表的 n 是**全库该臂该壳能计时的唯一轮名**，与各批预登记的判读池分母不是同一个东西"
          "（例：C69/own n=31 = 30 轮判读池 + 同窗锚点 zE50c69w_a1；"
          "判读池那个数只认预登记，见 §5.5.90）。两边不许互换、不许取较优的那个。")
    return 0


def main():
    ap = argparse.ArgumentParser(description="K=50 在册池逐轮原件对账 / 全库档案逐轮判分表（离线）")
    ap.add_argument("--mode", choices=["pool", "corpus"], default="pool")
    ap.add_argument("--root", action="append", default=[],
                    help="取数根（跑分轮的父目录，下面是 <tag>/result.json；可重复）")
    ap.add_argument("--evidence", default="~/wzong/workspace/silicraft",
                    help="档案仓 checkout 根（含 airan/evidence 的那个目录）")
    ap.add_argument("--pool", action="append", default=["F13:50:own", "C69:50:own"],
                    help="池规格 ARM:K:SHELL（可重复）")
    ap.add_argument("--score", default=os.path.join(SCR, "score_run.py"))
    ap.add_argument("--k", default="50")
    ap.add_argument("--need", type=int, default=0)
    ap.add_argument("--budget", type=float, default=375.0)
    ap.add_argument("--margin", type=float, default=15.0)
    ap.add_argument("--drop", nargs="*", default=["zE50lk"])
    a = ap.parse_args()
    if a.mode == "pool":
        if not a.root:
            raise SystemExit("pool 模式要至少一个 --root（台账取数用的那两处）")
        return pool_mode(a)
    return corpus_mode(a)


if __name__ == "__main__":
    sys.exit(main())
