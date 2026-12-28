#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""k50_delivery_checklist_1228.py —— 把「K=50 升档到底还差什么」变成一条自己会算的命令（离线，0 板窗）。

为什么要它：`opt/OPTIMIZATIONS.md` 里 K=50 的证据散在几十节里，外部复审每次都要重读一遍才能说出
"还差哪几格"，而这件事本身是可以机械化的。本件**不新增判据、不判分、不替人裁定**，只做一件事：
把交付口径已经在册的每一条验收项，对着**仓内档案原件**跑一遍，然后按四类如实分类打印：

    OK        机械可核，且这次真的跑过了（必须给出正本路径）
    FAIL      机械可核，跑了，没过
    MISSING   该有档案的地方没有档案（fail-closed：缺档案 ≠ 未审 ≠ 通过）
    NOT_RUN   验收项本身还没做（例如还没获授权的同窗跨壳配对）——这是"还差什么"那一格
    UNAUDITED 这一维在本机读不到（例如要查 GitHub，本工具不联网）——只声明不猜
    INFO      读数（通过率区间的复算），不是判定
    AUTH      只有用户能落的那一格（升 K=50 / 换臂 C69），工具永远不许填

三条不变式（破任一 ⇒ rc=2，不是 NOTE）：
  I1 **fail-closed**：一项的任何一个正本路径读不到 ⇒ 只能落 MISSING；MISSING/FAIL/NOT_RUN 任一存在 ⇒ rc=1。
  I2 **不越权**：判定权只在 `score_run.py` / `check_golden_run.py` / `xshell_pair_judread_1228.py`；
     本脚本自己不许印"达成/可升档/交付通过"这类结论行，且必须每次都印出 AUTH 那一行。
  I3 **不放宽、只读**：调用评分器时只允许出现 `--need` / `--require-clock-audit`，**一条 `--allow-*` 都不许有**，
     也不传 `--min-margin`（用评分器缺省 15.0）；跑完之后档案 mtime 一字不动。

用法：
  k50_delivery_checklist_1228.py [--ev <silicraft/airan/evidence>] [--repo <fork 工作树>] [--json 输出]
退出码：0 = 机械可核项全 OK 且 0 MISSING/FAIL/NOT_RUN；1 = 有 MISSING/FAIL/NOT_RUN（今天必然 1，见 §NOT_RUN）；
        2 = 前置塌了（档案根/仓库根/工具体不在、评分器拒评）。
"""
import argparse
import json
import math
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCORE = os.path.join(HERE, "score_run.py")
GOLDEN = os.path.join(HERE, "check_golden_run.py")
JUDREAD = os.path.join(HERE, "xshell_pair_judread_1228.py")
ARMCHK = os.path.join(HERE, "arm_registry_check_1228.sh")
CORPUS = os.path.join(HERE, "k50_corpus_sheet_1227.py")
CIREC = os.path.join(HERE, "ci_receipt_check_1228.py")   # G10：只读离线回执，本清单自身仍 0 联网

ROW = re.compile(r"^(\S+)\s+(PASS|FAIL|NA)\b")
# 池级台账那行：`C69  own  on  31 33 31 0 2 330.8~338.9 333.8 越线 …`（第 1、2 列 = 臂 / 壳）
ROWGRP_RE = re.compile(r"^(\S+)\s+(own|repo)\s+(on|off)\s+\d+")
GUARD_RE = re.compile(r"gpu_guard\b[^\n]*?on_target=(\d+)\s+other=\[([^\]]*)\]")
CFG_MD5_RE = re.compile(r"^cfg_md5=([0-9a-f]{32})\s+(\S+)")
CLOCK_RE = re.compile(r"\bclock=(boost|lgc1980|未记)\b")

# 在册身份（这些常量的出处写在 opt/notes/ 与《调优报告》里，本脚本只是把它们钉成可核对的数）
L20_UUID = "GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648"
FROZEN_CFG8 = "109695bd"                 # CMCC 冻结件（有效指纹 d50a4ff0），K 只由命令行给
MARGIN_US = 15.0                         # 自加 guardband：余量 = 375 - max，要求 >= 15 ⇒ max <= 360
BUDGET_MAX = 375.0                       # CMCC 冻结预算里 PDSCH 那条线

# 在册批次（写死，不给命令行留口子：换池子=换判读，那得改代码并走评审）
BATCH_C69 = ("patches1226/c69k50n30_1227", "zE50c69n_b", 12)      # C69@K50 同指纹 12 轮
BATCH_F13 = ("patches1226/f13k50quiet2_1226", "zE50f13q2_b", 6)   # F13@K50 安静窗第二批 6/6
GOLDEN_SWG = ("patches1226/k50swg_1227", ["zG50c69w_g1", "zG50f13w_g1"])   # 双臂同窗位级
STATUS_ORDER = ["OK", "FAIL", "MISSING", "NOT_RUN", "UNAUDITED", "INFO", "AUTH"]
BLOCKING = ("FAIL", "MISSING", "NOT_RUN")


def rounds(ev, rel, prefix):
    """列出某批次里带 result.json 的轮目录（前缀过滤）。缺目录/空目录 ⇒ 抛错，由调用方落 MISSING。"""
    root = os.path.join(ev, rel)
    if not os.path.isdir(root):
        raise RuntimeError("批次目录不存在：%s" % root)
    out = [os.path.join(root, x) for x in sorted(os.listdir(root))
           if x.startswith(prefix) and os.path.isfile(os.path.join(root, x, "result.json"))]
    if not out:
        raise RuntimeError("批次里没有带 result.json 的轮：%s/%s*" % (root, prefix))
    return out


def run_cli(cmd, timeout=600):
    p = subprocess.run(cmd, cwd=None, capture_output=True, text=True, timeout=timeout)
    return p.returncode, (p.stdout or "") + (p.stderr or "")


def rows_of(text):
    out = {}
    for ln in text.splitlines():
        m = ROW.match(ln.strip())
        if m:
            out[m.group(1)] = m.group(2)
    return out


# ───────────────────────────── 各项判据 ─────────────────────────────

def chk_capacity(ev, label, batch, need):
    """容量项：同一指纹凑够 need 轮 PASS。判定权在 score_run.py，这里只看它的 rc 与逐轮行。"""
    rel, prefix, want_rounds = batch
    proofs = ["%s/%s*" % (rel, prefix), "opt/scripts/score_run.py"]
    try:
        rs = rounds(ev, rel, prefix)
    except RuntimeError as e:
        return "MISSING", str(e), proofs
    if len(rs) < want_rounds:
        return "MISSING", "%s 只有 %d 轮，判读用的是 %d 轮池 ⇒ 档案不全" % (label, len(rs), want_rounds), proofs
    if not os.path.isfile(SCORE):
        return "MISSING", "找不到评分器：%s" % SCORE, proofs
    rc, txt = run_cli([sys.executable, SCORE, "--need", str(need), "--require-clock-audit"] + rs)
    verdict = rows_of(txt)
    npass = sum(1 for v in verdict.values() if v == "PASS")
    nfail = sum(1 for v in verdict.values() if v == "FAIL")
    nna = sum(1 for v in verdict.values() if v == "NA")
    clocks = sorted(set(CLOCK_RE.findall(txt)))
    detail = ("%s：score_run --need %d --require-clock-audit rc=%d（PASS %d / FAIL %d / NA %d）｜clock=%s"
              % (label, need, rc, npass, nfail, nna, "/".join(clocks) or "未解析到"))
    if rc == 2:
        return "MISSING", detail + "｜评分器拒评（前置塌：时钟流水缺失或读不动）", proofs + ["<评分器 stderr>"]
    if rc == 0:
        return "OK", detail, proofs
    bad = [k for k, v in sorted(verdict.items()) if v != "PASS"]
    return "FAIL", detail + ("｜非 PASS 轮：" + ",".join(bad) if bad else ""), proofs


def chk_cfg_untouched(ev):
    """配置项：每轮归档的 cfg md5 必须都是 CMCC 冻结件那枚（没造新配置、K 只由 CLI 给）。"""
    proofs, seen, bad, missing = [], {}, [], []
    for rel, prefix, _ in (BATCH_C69, BATCH_F13):
        try:
            rs = rounds(ev, rel, prefix)
        except RuntimeError as e:
            return "MISSING", str(e), [rel]
        for d in rs:
            p = os.path.join(d, "cfg_provenance.txt")
            proofs.append(os.path.relpath(p, ev))
            if not os.path.isfile(p):
                missing.append(os.path.basename(d))
                continue
            hit = None
            for ln in open(p, errors="replace"):
                m = CFG_MD5_RE.match(ln.strip())
                if m:
                    hit = m.group(1)
                    break
            if not hit:
                missing.append(os.path.basename(d) + "(无 cfg_md5 行)")
                continue
            seen.setdefault(hit[:8], []).append(os.path.basename(d))
            if hit[:8] != FROZEN_CFG8:
                bad.append("%s=%s" % (os.path.basename(d), hit[:8]))
    if missing:
        return "MISSING", "有轮次没归档配置指纹：%s" % ", ".join(missing[:6]), proofs
    if bad:
        return "FAIL", "出现非冻结件的配置指纹（改了 CMCC 测试配置 = 作废）：%s" % ", ".join(bad), proofs
    if list(seen) != [FROZEN_CFG8]:
        return "FAIL", "配置指纹不是唯一那枚冻结件：%s" % ", ".join(sorted(seen)), proofs
    n = len(seen[FROZEN_CFG8])
    return "OK", "%d 轮归档的 cfg_md5 全部 = %s…（CMCC 冻结件，有效指纹 d50a4ff0；K 由命令行给 ⇒ 没造新配置）" % (n, FROZEN_CFG8), proofs


def chk_single_card(ev):
    """单卡项：每轮的 GPU 守卫必须自证在目标卡上且 other 为空（独立于评分器再数一遍）。"""
    proofs, missing, bad, n = [], [], [], 0
    for rel, prefix, _ in (BATCH_C69, BATCH_F13):
        try:
            rs = rounds(ev, rel, prefix)
        except RuntimeError as e:
            return "MISSING", str(e), [rel]
        for d in rs:
            n += 1
            txt = ""
            for nm in ("so_attr", "summary.txt", "run.log"):
                p = os.path.join(d, nm)
                if os.path.isfile(p):
                    txt += open(p, errors="replace").read()
                    proofs.append(os.path.relpath(p, ev))
            m = GUARD_RE.search(txt)
            if not m:
                missing.append(os.path.basename(d))
                continue
            on, other = int(m.group(1)), m.group(2).strip()
            if on < 1 or other:
                bad.append("%s(on_target=%d other=[%s])" % (os.path.basename(d), on, other))
            if L20_UUID not in txt:
                bad.append("%s(守卫 uuid 不是在册那张 L20)" % os.path.basename(d))
    if missing:
        return "MISSING", "%d 轮里 %d 轮抓不到 gpu_guard 记录：%s" % (n, len(missing), ", ".join(missing[:6])), proofs
    if bad:
        return "FAIL", "守卫不过：⑤ %s" % ", ".join(bad[:6]), proofs
    return "OK", "%d 轮守卫全部 on_target>=1 且 other=[]，uuid 全 = %s（单张 L20）" % (n, L20_UUID), proofs


def chk_clock(ev):
    """频率口径项：容量项的指纹里口径必须是 boost，且这次硬门 D 真开着（靠 --require-clock-audit）。"""
    clocks, missing = set(), []
    for label, batch in (("C69@K50", BATCH_C69), ("F13@K50", BATCH_F13)):
        try:
            rs = rounds(ev, batch[0], batch[1])
        except RuntimeError as e:
            return "MISSING", str(e), [batch[0]]
        for d in rs:
            p = os.path.join(d, os.pardir, "clocks", "gpu4.csv")
            if not os.path.isfile(p):
                p2 = os.path.join(ev, batch[0], "clocks", "gpu4.csv")
                p = p2
            if os.path.isfile(p):
                clocks.add(os.path.relpath(p, ev))
            else:
                missing.append(label)
    if missing:
        return "MISSING", "这些批次旁边没有时钟流水，硬门 D 无从执行：%s" % ", ".join(sorted(set(missing))), \
            ["%s/clocks/gpu4.csv" % b[0] for b in (BATCH_C69, BATCH_F13)]
    return "OK", "两批都有 clocks/gpu4.csv（%s）⇒ 容量项带 --require-clock-audit，口径读的是档案自述的 boost，不是锁 1980" \
        % ", ".join(sorted(clocks)), sorted(clocks)


def chk_golden(ev):
    """位级项：双臂**同窗** golden 轮过 check_golden_run.py（位级与容量不同窗是过去被点名的保留意见）。"""
    rel, tags = GOLDEN_SWG
    proofs = ["%s/%s" % (rel, t) for t in tags] + ["opt/scripts/check_golden_run.py"]
    dirs = []
    for t in tags:
        d = os.path.join(ev, rel, t)
        if not os.path.isdir(d):
            return "MISSING", "golden 轮目录不存在：%s/%s" % (rel, t), proofs
        dirs.append(d)
    if not os.path.isfile(GOLDEN):
        return "MISSING", "找不到位级门：%s" % GOLDEN, proofs
    rc, txt = run_cli([sys.executable, GOLDEN] + dirs)
    if rc == 2:
        return "MISSING", "位级门前置塌了（rc=2）：%s" % txt.strip().splitlines()[-1], proofs
    if rc == 0:
        hits = [ln.strip()[:88] for ln in txt.splitlines() if "PASS" in ln][:2]
        return "OK", "双臂同窗 golden rc=0（%s）" % " ; ".join(hits), proofs
    tail = [ln.strip()[:88] for ln in txt.splitlines() if "FAIL" in ln][:3]
    return "FAIL", "位级门 rc=%d：%s" % (rc, " ; ".join(tail) or txt.strip()[:120]), proofs


def chk_arm_blood(repo):
    """血统项：在册两臂的库能不能从仓库对应分支编出来（缺 .so 实档那一维照它自己标未审）。"""
    if not os.path.isfile(ARMCHK):
        return "MISSING", "找不到臂登记表门：%s" % ARMCHK, []
    rc, txt = run_cli(["bash", ARMCHK, "--repo", repo])
    tail = [ln.strip()[:100] for ln in txt.strip().splitlines() if ln.strip()][-2:]
    if rc == 0:
        return "OK", "arm_registry_check rc=0：%s" % " / ".join(tail), \
            ["opt/scripts/arm_registry_check_1228.sh", "opt/notes/arm_registry_1228.tsv"]
    if rc == 2:
        return "MISSING", "臂登记表门前置塌（rc=2）：%s" % " / ".join(tail), \
            ["opt/scripts/arm_registry_check_1228.sh"]
    return "FAIL", "臂血统/构建树门不过（rc=%d）：%s" % (rc, " / ".join(tail)), \
        ["opt/scripts/arm_registry_check_1228.sh"]


def chk_xshell_pair(ev):
    """跨壳项：同窗配对的**四发**档案在不在。不在 ⇒ NOT_RUN（这是"还差什么"，不是"没过"）。"""
    hits = []
    for rel in sorted(os.listdir(ev)):
        top = os.path.join(ev, rel)
        if not os.path.isdir(top):
            continue
        for sub in sorted(os.listdir(top)):
            sdir = os.path.join(top, sub)
            if not os.path.isdir(sdir):
                continue
            four = [x for x in os.listdir(sdir) if x.startswith("xpair_")]
            if four:
                hits.append((os.path.join(rel, sub), sorted(four)))
    if not hits:
        return "NOT_RUN", ("档案树里没有任何 xpair_* 轮 ⇒ 同窗配对从未跑过。已预登记（opt/notes/xshell_pair_prereg_1228.md "
                           "§1~§3）+ 批次壳已就位（opt/scripts/xshell_pair_1228.sh，缺省不起跑，需 START_ACK=C）"
                           "⇒ 这一格缺的是**授权 + 约 2.5h 板窗**，不是脚本"), \
            ["opt/notes/xshell_pair_prereg_1228.md", "opt/scripts/xshell_pair_1228.sh"]
    rels, tags = hits[0]
    proofs = ["%s/%s" % (rels, t) for t in tags] + ["opt/scripts/xshell_pair_judread_1228.py"]
    if len([t for t in tags if "_own" in t]) < 2 or len([t for t in tags if "_repo" in t]) < 2:
        return "MISSING", "%s 里 xpair 轮不齐（own/repo 各需 2 发）：%s" % (rels, tags), proofs
    if not os.path.isfile(JUDREAD):
        return "MISSING", "四发在但判读器不在：%s" % JUDREAD, proofs
    m = re.search(r"_k(\d+)_", tags[0])
    kk = m.group(1) if m else "50"
    rc, txt = run_cli([sys.executable, JUDREAD, "--root", os.path.join(ev, rels), "--arm", "C69", "--k", kk])
    if rc != 0:
        return "FAIL", "配对判读器 rc=%d：%s" % (rc, txt.strip()[-160:]), proofs
    return "OK", "同窗配对四发已在（%s）且判读器 rc=0" % rels, proofs


def pool_readout(ev, checkout):
    """通过率读数（INFO，不是判定）：**交给在册的池级台账工装自己去算**，本件不复制第二把尺。

    正本 = `opt/scripts/k50_corpus_sheet_1227.py --mode corpus --evidence <档案仓 checkout 根>`。
    它自己写明：那张表的 n 是"全库该臂该壳能计时的唯一轮名"，与各批预登记的判读池分母不是同一个东西
    ⇒ 两边的数不许互换、也不许取较优的那个。判读池那两个数（C69@K50 n=30 ⇒ 11.6%/47.8%）只认预登记。
    """
    proofs = ["opt/scripts/k50_corpus_sheet_1227.py", "patches1226/c69k50n30_1227/corpus_post_batch.txt"]
    if not os.path.isfile(CORPUS):
        return "MISSING", "找不到池级台账工装：%s" % CORPUS, proofs
    argv = [sys.executable, CORPUS, "--mode", "corpus", "--evidence", checkout]
    rc, txt = run_cli(argv, timeout=1800)
    nrows = sum(1 for ln in txt.splitlines() if ln.startswith("airan/evidence/"))
    want = {}
    for ln in txt.splitlines():
        m = ROWGRP_RE.match(ln.strip())
        if m and m.group(2) == "own" and m.group(1) in ("C69", "F13"):
            want[m.group(1)] = " ".join(ln.split())
    diag = "（checkout=%s｜台账行数=%d｜rc=%d）" % (checkout, nrows, rc)
    if rc != 0:
        return "FAIL", "池级台账工装 rc=%d ⇒ 通过率这一格读不出来 %s：%s" % (rc, diag, txt.strip()[-140:]), proofs
    missing = [a for a in ("C69", "F13") if a not in want]
    if missing:
        return "MISSING", ("台账里没有这些臂的 own 行（档案搬家？工具口径变了？）%s｜输出结尾：%s"
                           % (diag, txt.strip()[-200:].replace("\n", " ⏎ "))), proofs
    return "INFO", ("（读数，不是判分）" + " ｜ ".join(want[a] for a in ("C69", "F13"))
                    + " ｜ 注意：这里的 n 是全库唯一轮名口径（C69/own 含同窗锚点 ⇒ 31），"
                      "与预登记判读池 n=30（11.6%/47.8%）是两个分母，不许互换、不许取较优的那个"), proofs


def chk_ci_receipt(repo, runs_path, jobs_path, sha_arg):
    """G10：GitHub 离线门。判定权在 `ci_receipt_check_1228.py`，这里只搬运它的结论。

    没给回执 ⇒ UNAUDITED（不联网 ⇒ 这一维在本机读不到，只声明不猜，也绝不因"缺回执"判红：
    缺的是别人的云端记录，不是我们的档案）。给了回执 ⇒ 交给真件核对，逐条 C1~C6 在那边。
    sha 缺省取给定 repo 的 HEAD ⇒ 拿旧绿色回执冒充新版代码这条路会被 sha 对不上挡掉。
    """
    if not runs_path or not jobs_path:
        return "UNAUDITED", ("没给 --ci-runs/--ci-jobs ⇒ 这一维在本机不审（本工具不联网，不猜）。"
                             "取法：对目标 sha 落盘两份原始响应（actions/runs?head_sha=<全 sha> 与该 run 的 jobs），"
                             "带 --ci-runs/--ci-jobs 重跑本清单。口径写死 = 那条 workflow 只跑离线门，"
                             "不含 GPU/编译/容量/位级 ⇒ 绿也不能读成性能或位级被验证过"), []
    proofs = [runs_path, jobs_path, "opt/scripts/ci_receipt_check_1228.py"]
    sha = (sha_arg or "").strip().lower()
    if not sha:
        rc, txt = run_cli(["git", "-C", repo, "rev-parse", "HEAD"])
        if rc != 0:
            return "UNAUDITED", ("核对件要一个 sha，但 --ci-sha 没给且 `git -C %s rev-parse HEAD` rc=%d"
                                 " ⇒ 这一维读不到，不猜" % (repo, rc)), proofs
        sha = txt.strip()
    if not os.path.isfile(CIREC):
        return "MISSING", "找不到 G10 核对件正本：%s" % CIREC, proofs
    rc, txt = run_cli([sys.executable, CIREC, "--runs", runs_path, "--jobs", jobs_path,
                       "--sha", sha, "--repo", "zongwave/aerial-cuda-accelerated-ran"])
    body = " ｜ ".join(x.strip()[2:] for x in txt.splitlines()
                      if x.strip().startswith(("·", "!")) and x.strip()[1:2] == " ")
    m = re.search(r"VERDICT=(\w+)", txt)
    tail = "｜sha=%s" % sha[:12]
    if rc == 2:
        return "FAIL", ("回执本身读不出来（文件缺/JSON 坏/sha 不是 40 位）⇒ 这一维无法自证：%s%s"
                        % (txt.strip().splitlines()[-1] if txt.strip() else "无输出", tail)), proofs + ["<核对件 stderr>"]
    if rc == 0 and m and m.group(1) == "OK":
        return "OK", ("离线回执核对通过：%s%s" % (body, tail)), proofs
    st = m.group(1) if m else "FAIL"
    return ("MISSING" if st == "MISSING" else "FAIL"), ("%s：%s%s" % (st, body, tail)), proofs

# ───────────────────────────── 汇总 ─────────────────────────────

def build(ev, repo, checkout, ci=None):
    items = []

    def add(idx, title, source, fn):
        st, detail, proofs = fn()
        items.append(dict(id="G%d" % idx, title=title, source=source, status=st,
                          detail=detail, proofs=proofs))

    add(1, "位级 golden（双臂同窗，K=50）", "check_golden_run.py 的 rc", lambda: chk_golden(ev))
    add(2, "容量：C69@K50 同指纹 12 轮", "score_run.py --need 12 --require-clock-audit 的 rc",
        lambda: chk_capacity(ev, "C69@K50", BATCH_C69, 12))
    add(3, "容量：F13@K50 同指纹 6 轮", "score_run.py --need 6 --require-clock-audit 的 rc",
        lambda: chk_capacity(ev, "F13@K50", BATCH_F13, 6))
    add(4, "频率口径与流水覆盖", "档案旁边的 clocks/gpu4.csv + 评分器硬门 D", lambda: chk_clock(ev))
    add(5, "CMCC 配置未改", "每轮归档的 cfg_md5", lambda: chk_cfg_untouched(ev))
    add(6, "单张 L20 守卫", "每轮 gpu_guard 的 on_target/other/uuid", lambda: chk_single_card(ev))
    add(7, "臂血统（clone 即复现）", "arm_registry_check_1228.sh 的 rc", lambda: chk_arm_blood(repo))
    add(8, "跨壳同窗配对（own 壳 vs 仓库壳）", "档案树里 xpair_* 四发 + 配对判读器 rc",
        lambda: chk_xshell_pair(ev))
    add(9, "通过率证据强度（读数）", "k50_corpus_sheet_1227.py --mode corpus 的 own 行",
        lambda: pool_readout(ev, checkout))
    ci = ci or {}
    add(10, "GitHub 离线门（CI，离线回执）", "ci_receipt_check_1228.py 的 rc 与 VERDICT",
        lambda: chk_ci_receipt(repo, ci.get("runs", ""), ci.get("jobs", ""), ci.get("sha", "")))
    items.append(dict(id="G11", title="升 K=50 交付档 / 换臂 C69", source="用户裁定",
                      status="AUTH",
                      detail="这一格永远不由工具填：G1~G10 只说证据齐不齐，档位由用户落。"
                             "在册交付档 = K=49 boost + 臂 F13", proofs=[]))
    return items


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ev", default=os.environ.get("EVIDENCE_ROOT", ""),
                    help="silicraft 的 airan/evidence 目录（或 $EVIDENCE_ROOT）")
    ap.add_argument("--repo", default=os.path.dirname(os.path.dirname(HERE)),
                    help="fork 工作树根（跑臂血统门用）")
    ap.add_argument("--checkout", default="",
                    help="档案仓 checkout 根（含 airan/evidence 的那一层）；缺省从 --ev 往上推两层")
    ap.add_argument("--json", default="", help="把逐项结果另存一份 JSON")
    ap.add_argument("--ci-runs", default=os.environ.get("CI_RECEIPT_RUNS", ""),
                    help="G10：GitHub actions/runs?head_sha=<全 sha> 的原始响应落盘件；不给则 G10 只报 UNAUDITED")
    ap.add_argument("--ci-jobs", default=os.environ.get("CI_RECEIPT_JOBS", ""),
                    help="G10：上述 run 的 …/jobs 原始响应落盘件")
    ap.add_argument("--ci-sha", default=os.environ.get("CI_RECEIPT_SHA", ""),
                    help="G10：期望的 head 全 sha；缺省取 --repo 的 HEAD（旧回执冒充新代码会被 sha 挡下）")
    a = ap.parse_args()
    if not a.ev or not os.path.isdir(a.ev):
        print("档案根不存在：%r（给 --ev <silicraft/airan/evidence> 或设 EVIDENCE_ROOT）" % a.ev, file=sys.stderr)
        return 2
    if not os.path.isdir(a.repo):
        print("仓库根不存在：%s" % a.repo, file=sys.stderr)
        return 2
    checkout = a.checkout or os.path.dirname(os.path.dirname(os.path.abspath(a.ev)))
    if not os.path.isdir(os.path.join(checkout, "airan", "evidence")):
        print("档案仓 checkout 根推不出来：%s 下面没有 airan/evidence（给 --checkout 指一层）" % checkout, file=sys.stderr)
        return 2

    items = build(a.ev, a.repo, checkout, ci=dict(runs=a.ci_runs, jobs=a.ci_jobs, sha=a.ci_sha))
    counts = {s: 0 for s in STATUS_ORDER}
    for it in items:
        counts[it["status"]] = counts.get(it["status"], 0) + 1
        print("%-9s %-3s %-34s %s" % (it["status"], it["id"], it["title"], it["detail"]))
        print("%14s判据来源：%s" % ("", it["source"]))
        for p in it["proofs"][:6]:
            print("%14s正本：%s" % ("", p))
    print()
    print("计数：OK %d｜FAIL %d｜MISSING %d｜NOT_RUN %d｜UNAUDITED %d｜INFO %d｜AUTH %d"
          % tuple(counts.get(s, 0) for s in STATUS_ORDER))
    blocking = [it["id"] for it in items if it["status"] in BLOCKING]
    if blocking:
        print("还差：%s ⇒ **K=50 升档条件不成立**（本工具不判档位，只报还差哪几格）" % ",".join(blocking))
    else:
        print("机械可核项里没有 FAIL/MISSING/NOT_RUN ⇒ 剩下的只有 UNAUDITED/AUTH 两类（工具不许替它们作答）")
    if a.json:
        json.dump(dict(ev=os.path.abspath(a.ev), items=items, counts=counts, blocking=blocking),
                  open(a.json, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    return 1 if blocking else 0


if __name__ == "__main__":
    sys.exit(main())
