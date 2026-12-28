#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""`margin15_vs_spec_1228.py` 的自检（**合成档案桩自检**，不是 GPU 实测，也不是离线复算在册档案）。

要钉住的是判据本身与"前置塌了必须红"这两件事：
  * 灰色带（A 过 B 不过）只在该出现的地方出现；边界 360 / 375 的归属不许漂；
  * golden 轮、样本数不全的轮不进任何一个分母；
  * own 壳与 repo 壳不许被合并成一个组（否则"某壳改过判定"会被另一壳的读数洗掉）；
  * 恒等式「A 不过 ⇒ B 必不过」在边界两侧逐点成立；
  * 冻结件里出现余量类键 / md5 不符 / 预算与评分器不一致 / 出处句子被删 / 与 summary 对账不过 /
    档案根不是 git 工作树 ⇒ **一律 rc=2**，不许降级成 NOTE 继续出表。
"""
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "margin15_vs_spec_1228.py")
CASES = []


def case(name, ok, why=""):
    CASES.append((name, bool(ok), why))


def run(args):
    p = subprocess.run(["python3", TOOL] + args, capture_output=True, text=True, timeout=300)
    return p.returncode, p.stdout + p.stderr


def mkround(root, tag, k, vals, arm_line=None, summary=None):
    d = os.path.join(root, tag)
    os.makedirs(d)
    with io.open(os.path.join(d, "result.json"), "w", encoding="utf-8") as f:
        json.dump({"testConfig": {}, "%s+00" % k: {"PDSCH": list(vals)}}, f)
    if arm_line:
        with io.open(os.path.join(d, "so_attr"), "w", encoding="utf-8") as f:
            f.write(arm_line + "\n")
    if summary:
        with io.open(os.path.join(d, "summary.txt"), "w", encoding="utf-8") as f:
            f.write(summary + "\n")
    return d


def mkyaml(path, pdsch=375.0, extra=""):
    with io.open(path, "w", encoding="utf-8") as f:
        f.write("freq: 1980\nlatency_budget:\n  PDCCH: 375\n  PDSCH: %g\n  PDSCH_DLBFW: 375\n"
                "  PRACH: 1196\n  PUSCH1: 1250\n  PUSCH2: 1250\n  SSB: 375\n%s"
                "override_test_vectors:\n  PUSCH:\n    enable_dft_sofdm: -1\n" % (pdsch, extra))
    import hashlib
    return hashlib.md5(open(path, "rb").read()).hexdigest()


def mkdoc(path, needle="自然摆动 ≈±13µs", keep=True):
    txt = "3. **≥10 轮**；同一 build 的 `PUSCH1` max 自然摆动 ≈%s ⇒ 余量 <15µs 的档不得称稳定达标\n" % needle
    with io.open(path, "w", encoding="utf-8") as f:
        f.write(txt if keep else "3. （这句被删了）\n")
    return path


def base_args(td, yml, ymd5, doc):
    return ["--root", os.path.join(td, "root"), "--k", "50", "--margin", "15",
            "--yaml", yml, "--expect-yaml-md5", ymd5, "--rationale-doc", doc,
            "--rationale-needle", "自然摆动 ≈±13µs"]


F13 = "fb83ddf9 /home/x/libs/F13/libcuphy_ldpc.so"
C69 = "7206838a /home/x/libs/C69/libcuphy_ldpc.so"


def main():
    sys.path.insert(0, HERE)
    import margin15_vs_spec_1228 as tool

    # —— T1 恒等式（直接测判据函数本身，含 360/375 两侧）——
    bad = []
    for mx in [300.0, 359.9, 360.0, 360.0001, 361.5, 368.6, 374.99, 375.0, 375.01, 388.1]:
        a_ok, b_ok = tool.verdicts(mx, 375.0, 15.0)
        if (not a_ok) and b_ok:
            bad.append(mx)
    case("T1 恒等式：A 不过 ⇒ B 必不过（10 个点，含 360/375 边界两侧）", not bad, str(bad))
    case("T2 边界归属：max=360.0 算过 guardband（评分器是 worst >= min_margin）",
         tool.verdicts(360.0, 375.0, 15.0) == (True, True), str(tool.verdicts(360.0, 375.0, 15.0)))
    case("T3 边界归属：max=375.0 算越 CMCC 预算（判定正文是严格 <）",
         tool.verdicts(375.0, 375.0, 15.0) == (False, False), str(tool.verdicts(375.0, 375.0, 15.0)))

    td = tempfile.mkdtemp(prefix="m15self_")
    try:
        root = os.path.join(td, "root")
        os.makedirs(root)
        yml = os.path.join(td, "cmcc.yaml")
        ymd5 = mkyaml(yml)
        doc = mkdoc(os.path.join(td, "OPT.md"))

        # —— T4 三档轮：都过 / 灰色带 / 两口径都不过 ——
        mkround(root, "zT_ok", "50", [330.0] * 28, F13)
        mkround(root, "zT_gray", "50", [330.0] * 27 + [368.6], F13)
        mkround(root, "zT_over", "50", [330.0] * 27 + [388.1], F13)
        rc, out = run(base_args(td, yml, ymd5, doc))
        grp = [x for x in out.splitlines() if x.startswith("F13")]
        case("T4 灰色带只数 A过B不过那一轮：F13 行 n=3 A越线1 B越线2 差集1",
             rc == 0 and any(" 3 " in g and g.rstrip().endswith("1  zT_gray(368.6)") for g in grp),
             "rc=%s %s" % (rc, grp))
        case("T5 差集非空时必须点名并印「改过判定」，且不把 zT_over 混进来",
             "zT_gray(368.6)" in out and "改过判定" in out and "zT_over(388.1)" not in out, out[-400:])

        # —— T6 两个边界值当档案轮跑一遍 ——
        os.makedirs(root + "2")
        mkround(os.path.join(td, "root2"), "zB_360", "50", [360.0] * 28, F13)
        mkround(os.path.join(td, "root2"), "zB_375", "50", [375.0] * 28, F13)
        a6 = ["--root", os.path.join(td, "root2"), "--k", "50", "--margin", "15",
              "--yaml", yml, "--expect-yaml-md5", ymd5, "--rationale-doc", doc]
        rc, out = run(a6)
        case("T6 边界：360 两口径都过（差集 0），375 两口径都不过（也不算灰色带）⇒ 差集必须为空",
             rc == 0 and "未改变任何一轮判定" in out and "A 越线 1" in out and "B 越线 1" in out,
             "rc=%s %s" % (rc, out[out.find("【小结】"):][:260]))

        # —— T7 golden 轮 / 样本数不全的轮不进分母 ——
        os.makedirs(root + "3")
        mkround(os.path.join(td, "root3"), "zG_golden", "50", [2.0e6] * 28, F13)
        mkround(os.path.join(td, "root3"), "zG_short", "50", [368.0] * 4, F13)
        a7 = ["--root", os.path.join(td, "root3"), "--k", "50", "--margin", "15",
              "--yaml", yml, "--expect-yaml-md5", ymd5, "--rationale-doc", doc]
        rc, out = run(a7)
        case("T7 golden 轮与样本不全的轮都不进分母（空池 ⇒ 明写无可比读数）",
             rc == 0 and "n=0 轮" in out and "空池" in out, "rc=%s %s" % (rc, out[out.find("Q2"):][:260]))

        # —— T8 own 与 repo 不许并成一个组 ——
        os.makedirs(root + "4")
        mkround(os.path.join(td, "root4"), "zO_gray", "50", [330.0] * 27 + [366.0], F13)
        mkround(os.path.join(td, "root4"), "cloneRepo_abB1_r1", "50", [330.0] * 28, None)   # 仓库壳：无 so_attr，走台账
        rc, out = run(["--root", os.path.join(td, "root4"), "--k", "50", "--margin", "15",
                       "--yaml", yml, "--expect-yaml-md5", ymd5, "--rationale-doc", doc])
        grp = [x for x in out.splitlines() if x.startswith("F13")]
        case("T8 同一支臂的 own 壳与 repo 壳分成两行，各自判（灰色带只落在 own 那行）",
             rc == 0 and len(grp) >= 2 and any(" own " in g and "zO_gray" in g for g in grp)
             and any(" repo " in g and "—" in g for g in grp), "rc=%s %s" % (rc, grp))

        # —— T9 不给 --margin 时，门槛取自评分器源码而不是本脚本 ——
        p = re.search(r"--min-margin[^\n]*?default=([0-9.]+)",
                      open(os.path.join(HERE, "score_run.py"), encoding="utf-8").read())
        a9 = [x for x in base_args(td, yml, ymd5, doc) if x not in ("--margin", "15")]
        rc, out = run(a9)
        case("T9 缺省门槛 = 现场从 score_run.py 解析的 --min-margin（印出来的数与独立解析一致）",
             rc == 0 and p and ("--min-margin 缺省 = %sµs" % p.group(1)) in out,
             "rc=%s 独立解析=%s" % (rc, p.group(1) if p else None))

        # —— T10~T14 负控：前置塌了必须 rc=2 ——
        y2 = os.path.join(td, "with_margin.yaml")
        m2 = mkyaml(y2, extra="  margin: 15\n")
        rc, out = run(base_args(td, y2, m2, doc))
        case("T10 负控：冻结件里出现余量类键 ⇒ rc=2 并说「前提不成立」（不许降级成 NOTE）",
             rc == 2 and "前提不成立" in out, "rc=%s %s" % (rc, out[-200:]))

        rc, out = run(base_args(td, yml, "deadbeef", doc))
        case("T11 负控：yaml md5 与在册冻结件不符 ⇒ rc=2（手里这份不是那一份）",
             rc == 2 and "md5 不符" in out, "rc=%s %s" % (rc, out[-200:]))

        y3 = os.path.join(td, "drift.yaml")
        m3 = mkyaml(y3, pdsch=400.0)
        rc, out = run(base_args(td, y3, m3, doc))
        case("T12 负控：yaml 预算与评分器内嵌 BUDGET 不一致 ⇒ rc=2（先修口径再谈门）",
             rc == 2 and "不一致" in out, "rc=%s %s" % (rc, out[-200:]))

        rc, out = run(base_args(td, yml, ymd5, mkdoc(os.path.join(td, "gone.md"), keep=False)))
        case("T13 负控：口径正文里那句 ±13µs 出处的句子被删 ⇒ rc=2（不再有权宣称门是自加的）",
             rc == 2 and "出处被删" in out, "rc=%s %s" % (rc, out[-200:]))

        os.makedirs(root + "5")
        mkround(os.path.join(td, "root5"), "zS_lie", "50", [330.0] * 27 + [368.6], F13,
                summary="zS_lie | ldpc=fb83ddf9 | keys=50+00 | PDSCH n=28 med 330.0/max 330.0(+45.0)")
        rc, out = run(["--root", os.path.join(td, "root5"), "--k", "50", "--margin", "15",
                       "--yaml", yml, "--expect-yaml-md5", ymd5, "--rationale-doc", doc])
        case("T14 负控：读数与当轮 summary.txt 对不上 ⇒ 拒绝出表（口径漂移不当档案用）",
             rc == 2 and "口径已漂" in out, "rc=%s %s" % (rc, out[-260:]))

        rc, out = run(base_args(td, yml, ymd5, doc) + ["--evidence", td])
        case("T15 负控：--evidence 指到的不是 git 工作树 ⇒ rc=2（不静默跳过档案）",
             rc == 2 and "不是 git 工作树" in out, "rc=%s %s" % (rc, out[-200:]))

        # —— T16 档案摊平只认已入库文件：未跟踪的档案轮不该被算进来 ——
        ev = os.path.join(td, "ev")
        batch = os.path.join(ev, "airan/evidence/m15ctl_1228")
        os.makedirs(os.path.join(batch, "zC_tracked"))
        with io.open(os.path.join(batch, "zC_tracked", "result.json"), "w", encoding="utf-8") as f:
            json.dump({"50+00": {"PDSCH": [331.0] * 28}}, f)
        for cmd in (["git", "init", "-q"], ["git", "add", "-A"],
                    ["git", "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "t"]):
            subprocess.run(cmd, cwd=ev, check=True, capture_output=True)
        os.makedirs(os.path.join(batch, "zC_untracked"))          # 再放一轮**未跟踪**的、且会越线的
        with io.open(os.path.join(batch, "zC_untracked", "result.json"), "w", encoding="utf-8") as f:
            json.dump({"50+00": {"PDSCH": [388.0] * 28}}, f)
        os.makedirs(os.path.join(td, "root6"))     # 空取数根 ⇒ 池里只可能来自档案
        a16 = base_args(td, yml, ymd5, doc)
        a16[a16.index(os.path.join(td, "root"))] = os.path.join(td, "root6")   # 只换取数根，别动别的参数
        rc, out = run(a16 + ["--evidence", ev, "--farm", os.path.join(td, "farm")])
        case("T16 档案根只认已入库文件：未跟踪那轮不进池（进池只有 1 轮、越线 0，未跟踪的 388 不出现）",
             rc == 0 and "档案仓摊平 1 轮" in out and "全部臂（n=1 轮）" in out
             and "A 越线 0" in out and "zC_untracked" not in out,
             "rc=%s %s" % (rc, (out[out.find("Q2"):] if out.find("Q2")>=0 else out)[-300:]))
        # —— T17/T18 git 溯源：浅克隆里 log -S 只给 tip 那一版 ⇒ 必须拒印，不许说谎 ——
        gr = os.path.join(td, "gitrepo")
        os.makedirs(os.path.join(gr, "opt/scripts"))
        with io.open(os.path.join(gr, "opt/scripts/score_run.py"), "w", encoding="utf-8") as f:
            f.write('ap.add_argument("--min-margin", type=float, default=15.0)\n')
        for cmd in (["git", "init", "-q"], ["git", "add", "-A"],
                    ["git", "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "add gate"]):
            subprocess.run(cmd, cwd=gr, check=True, capture_output=True)
        c1 = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=gr,
                            capture_output=True, text=True).stdout.strip()
        os.makedirs(os.path.join(gr, "opt/notes"))
        with io.open(os.path.join(gr, "opt/notes/x.md"), "w", encoding="utf-8") as f:
            f.write("later\n")
        for cmd in (["git", "add", "-A"],
                    ["git", "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "later"]):
            subprocess.run(cmd, cwd=gr, check=True, capture_output=True)
        pr, why17 = tool.git_provenance(gr, "min-margin", "opt/scripts/score_run.py")
        case("T17 完整历史：溯源给出门进仓那一版（不是 tip），且不带拒绝话术",
             pr is not None and pr.startswith(c1) and "不作判据" not in why17,
             "%r / %s" % (pr, why17))
        shallow = os.path.join(td, "shallow")
        subprocess.run(["git", "clone", "-q", "--depth", "1", "--single-branch",
                        "file://" + gr, shallow], check=True, capture_output=True)
        pr2, why18 = tool.git_provenance(shallow, "min-margin", "opt/scripts/score_run.py")
        case("T18 浅克隆：拒印 hash（浅克隆里 log -S 只会给 tip 那一版，印出来就是说谎）",
             pr2 is None and "浅克隆" in why18, "%r / %s" % (pr2, why18))
    finally:
        shutil.move(td, td + ".used")

    badn = [c for c in CASES if not c[1]]
    for name, ok, why in CASES:
        print("%-6s %s%s" % ("PASS" if ok else "FAIL", name, "" if ok else "  ← " + why))
    print("\n合计 %d 条，失败 %d 条（合成档案桩自检，不是 GPU 实测，也不是在册档案复算）"
          % (len(CASES), len(badn)))
    return 1 if badn else 0


if __name__ == "__main__":
    sys.exit(main())
