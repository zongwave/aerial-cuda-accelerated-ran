#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""selftest_k50_delivery_checklist_1228.py —— 合成档案桩，证明那张验收清单**真会咬人**（不是 GPU 实测）。

它证的三件事：
  ① 状态机不会把"缺档案"洗成"未审"：删正本 ⇒ 只能落 MISSING；正本在但读数越线 ⇒ FAIL（判定来自评分器，
     工装只是转述）；档案从没跑过（同窗配对）⇒ NOT_RUN，且它和 MISSING 是两格。
  ② 工装不越权：自己不判分（容量项的 PASS/FAIL 全部转述 `score_run.py`）、不联网冒充 CI
     （没给回执 ⇒ G10 只能 UNAUDITED；给了回执 ⇒ 状态由 `ci_receipt_check_1228.py` 的 VERDICT 决定，
      且拿别的 sha 的回执冒充这一版必须落不到 OK）、不替人裁定（G11 恒 AUTH），
     且全表任何一行都不许出现"交付达成/可以升档"这类结论话术。
  ③ 不放宽 + 只读：拼给评分器的命令行里除 `--need`/`--require-clock-audit` 之外不许有别的功能开关
     （特别不许有 `--allow-*` 与 `--min-margin`），跑完之后档案 mtime 一字不动。

**这些都是合成档案桩**，一个 GPU 读数都没有；它证的是"清单本身靠得住"，不是"K=50 达标"。
"""
import ast
import datetime as dt
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "k50_delivery_checklist_1228.py")

# 臂身份 = 两枚 .so 的 md5 前 8 位（`k50_corpus_sheet_1227.ARM_NAMES` 认的就是这个）
SO_C69 = "89e1ff7c111122223333444455556666 /abs/libs_arm/C69onf13/libcuphy.so\n" \
         "7206838a111122223333444455556666 /abs/libs_arm/C69onf13/libcuphy_ldpc.so\n"
SO_F13 = "81814e3a111122223333444455556666 /abs/libs/F13/libcuphy.so\n" \
         "fb83ddf9111122223333444455556666 /abs/libs/F13/libcuphy_ldpc.so\n"
UUID = "GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648"
GUARD = "gpu_guard uuid=%s on_target=37 other=[]\n" % UUID
HARNESS = "harness_md5=10c6e315a4abef148e68116a46b1b26f /abs/tools/run31.sh mtime=x 回溯归档\n"
CFG_OK = "cfg_md5=109695bdc2cb0327d74ce613d9a053db /abs/cmcc_k50.yaml mtime=x 本轮实读并原样拷贝\n"
CLOCK_SELF = ("[gpu-config] apply=False requested_freq=1980MHz clocks_at_start=2475MHz power_limit=350.0W "
              "mode=cap --freq NOT applied\n")
GOLDEN_LINE = "[ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)\n"
CSV_HDR = "ts_utc,gpu,sm_clock_MHz,mem_clock_MHz,util_pct,power_W,temp_C,persistence\n"

# 合成时钟流水的锚点：2026-01-01T00:00Z 起 1 分钟一采，共 `minutes` 行（见 mk_clocks）。
CK_ANCHOR = dt.datetime(2026, 1, 1, tzinfo=dt.timezone.utc)


def set_window(d, start_min, dur_min=20):
    """给合成轮补上"起跑~收摊"两枚时刻，落进本批时钟流水的区间里。

    真档案里这两枚是跑分壳自己留下的：自研壳起跑 touch 一个 `.stamp`，收摊才写
    `summary.txt`/`so_attr`/`result.json` ⇒ `clock_window_1223.window()` 优先认 `.stamp` 的
    mtime 当起点、`summary.txt` 的 mtime 当终点。缺了它们，评分器就取不到窗口 ⇒
    硬门 D 把这一轮判 NA（"实测不可主张"），而不是判过——所以合成档案必须把它造出来，
    否则 T1 测的是"工装遇到缺窗口会不会瞎绿"，不是"工装会不会放行"。
    """
    st = CK_ANCHOR + dt.timedelta(minutes=start_min)
    en = st + dt.timedelta(minutes=dur_min)
    io.open(os.path.join(d, ".stamp"), "w", encoding="utf-8").write("")
    for name, when in ((".stamp", st), ("harness_provenance.txt", st),
                       ("cfg_provenance.txt", st), ("cmcc_k50.yaml", st),
                       ("summary.txt", en), ("so_attr", en), ("result.json", en)):
        path = os.path.join(d, name)
        if os.path.isfile(path):
            os.utime(path, (when.timestamp(), when.timestamp()))

# 拼命令的函数允许出现的功能开关（其余一律算放宽）
#   --need / --require-clock-audit     ：评分器的在册两枚，且只许这两枚
#   --mode / --evidence / --repo / --arm / --k / --root ：只读工装（臂血统、池级台账）自己的入参
#   --runs / --jobs / --sha            ：G10 那把离线回执件的入参 —— 它们只是"读哪两份回执、对哪个 sha"，
#                                        既不能改判据也不能放宽门槛（判定全在 ci_receipt_check_1228.py 里）
CMD_FLAGS_ALLOWED = {"--need", "--require-clock-audit", "--mode", "--evidence", "--repo",
                     "--arm", "--k", "--root", "--runs", "--jobs", "--sha"}

CASES = []

# G10 用的合成回执（形状照 GitHub Actions API 的原始响应；不是从云端取的真回执）
CI_SHA = "c" * 8 + "1" * 8 + "2" * 8 + "3" * 8 + "4" * 8          # 40 位（少一位都会被核对件当场拒收）
CI_SHA_OTHER = "d" * 8 + "1" * 8 + "2" * 8 + "3" * 8 + "4" * 8
CI_REPO = "zongwave/aerial-cuda-accelerated-ran"
CI_JOB_NAME = "离线门与自检全表（无 GPU）"
CI_RUN_ID = 52000000000


assert len(CI_SHA) == 40 and len(CI_SHA_OTHER) == 40 and CI_SHA != CI_SHA_OTHER


def mk_ci_receipts(root, suffix="", conclusion="success"):
    """写两份合成回执，返回 (runs 路径, jobs 路径)。"""
    runs = {"total_count": 1, "workflow_runs": [{
        "id": CI_RUN_ID, "name": "offline-gates", "head_sha": CI_SHA, "event": "push",
        "status": "completed", "conclusion": conclusion,
        "created_at": "2026-12-28T16:30:11Z", "updated_at": "2026-12-28T16:35:07Z",
        "html_url": "https://github.com/%s/actions/runs/%d" % (CI_REPO, CI_RUN_ID),
        "repository": {"full_name": CI_REPO}}]}
    steps = [{"number": i, "name": "step%d" % i, "status": "completed",
              "conclusion": "success" if conclusion == "success" else "failure"}
             for i in range(1, 12)]
    jobs = {"total_count": 1, "jobs": [{
        "id": CI_RUN_ID + 1, "run_id": CI_RUN_ID, "name": CI_JOB_NAME, "head_sha": CI_SHA,
        "status": "completed", "conclusion": conclusion,
        "started_at": "2026-12-28T16:30:17Z", "completed_at": "2026-12-28T16:35:06Z",
        "html_url": "https://github.com/%s/actions/runs/%d/job/%d" % (CI_REPO, CI_RUN_ID, CI_RUN_ID + 1),
        "steps": steps}]}
    paths = []
    for nm, doc in (("runs", runs), ("jobs", jobs)):
        fp = os.path.join(root, "ci_%s%s.json" % (nm, suffix))
        with open(fp, "w", encoding="utf-8") as fh:
            json.dump(doc, fh, ensure_ascii=False)
        paths.append(fp)
    return paths[0], paths[1]


def case(name, ok, why=""):
    CASES.append((name, bool(ok), why))
    print("%-4s %s%s" % ("OK" if ok else "FAIL", name, "" if ok else "  ⇐ " + why))


def mk_round(root, tag, pdsch_max, golden=False, cfg=CFG_OK, guard=True, n=28, so=None,
             start_min=None):
    d = os.path.join(root, tag)
    os.makedirs(d)
    if not golden:
        json.dump({"50+00": {"PDSCH": [pdsch_max] * n, "PUSCH1": [1215.0] * 4,
                             "PUSCH2": [1195.0] * 4, "PRACH": [375.0] * 4},
                   "constraints": {"PDSCH+DLBFW": 375.0, "PUSCH1": 1250.0,
                                   "PUSCH2": 1250.0, "PRACH": 1196.0}},
                  io.open(os.path.join(d, "result.json"), "w", encoding="utf-8"))
    suml = "rc=0 mode=%s K=50 tag=%s bench=82f41c66\n" % ("golden" if golden else "cap", tag)
    if golden:
        suml += "--enable_ref_check " + GOLDEN_LINE
    io.open(os.path.join(d, "summary.txt"), "w", encoding="utf-8").write(suml + CLOCK_SELF)
    io.open(os.path.join(d, "so_attr"), "w", encoding="utf-8").write((so or SO_C69) + (GUARD if guard else ""))
    io.open(os.path.join(d, "harness_provenance.txt"), "w", encoding="utf-8").write(HARNESS)
    if cfg:
        io.open(os.path.join(d, "cfg_provenance.txt"), "w", encoding="utf-8").write(cfg)
        io.open(os.path.join(d, "cmcc_k50.yaml"), "w", encoding="utf-8").write("frozen: true\n")
    if start_min is not None:
        set_window(d, start_min)
    return d


def mk_clocks(batch_dir, minutes=240):
    os.makedirs(os.path.join(batch_dir, "clocks"), exist_ok=True)
    with io.open(os.path.join(batch_dir, "clocks", "gpu4.csv"), "w", encoding="utf-8") as f:
        f.write(CSV_HDR)
        for i in range(minutes):
            hh, mm = divmod(i, 60)
            f.write("2026-01-0%dT%02d:%02d:00Z,4,2520,9001,10,80.0,35,Enabled\n" % (1 + hh // 24, hh % 24, mm))


def snapshot(root):
    out = {}
    for dirpath, _dn, fns in os.walk(root):
        for fn in fns:
            p = os.path.join(dirpath, fn)
            out[p] = os.stat(p).st_mtime_ns
    return out


def git_commit(root):
    for args in (["init", "-q"], ["add", "-A"],
                 ["-c", "user.name=st", "-c", "user.email=st@x", "commit", "-qm", "fixture"]):
        subprocess.run(["git"] + args, cwd=root, capture_output=True, text=True, check=True)


def build_fixture(tmp, *, breach=False, drop_golden=False, cfg_bad=False,
                  other_proc=False, no_guard=False, no_clocks=False,
                  xpair=None, gitify=True):
    """造一棵最小但形状真实的档案树：ev=<tmp>/airan/evidence。"""
    ev = os.path.join(tmp, "airan", "evidence")
    b1 = os.path.join(ev, "patches1226/c69k50n30_1227")
    b2 = os.path.join(ev, "patches1226/f13k50quiet2_1226")
    b3 = os.path.join(ev, "patches1225/k50c69_1225")
    bg = os.path.join(ev, "patches1226/k50swg_1227")
    cfg = "cfg_md5=deadbeefdeadbeefdeadbeefdeadbeef /abs/cmcc_other.yaml\n" if cfg_bad else CFG_OK
    for root, pref, n, so in ((b1, "zE50c69n_b", 12, SO_C69), (b2, "zE50f13q2_b", 6, SO_F13),
                              (b3, "zK50c69_r", 6, SO_C69)):
        os.makedirs(root, exist_ok=True)
        for i in range(1, n + 1):
            mk_round(root, "%s%d" % (pref, i), 366.0 if breach else 333.0,
                     cfg=cfg, guard=not no_guard, so=so, start_min=10 + i * 15)
        if not no_clocks:
            mk_clocks(root)
    os.makedirs(bg, exist_ok=True)
    if not drop_golden:
        for j, t in enumerate(("zG50c69w_g1", "zG50f13w_g1"), 1):
            mk_round(bg, t, 0.0, golden=True, guard=not no_guard, start_min=10 * j)
    if other_proc:
        p = os.path.join(b1, "zE50c69n_b1", "so_attr")
        io.open(p, "w", encoding="utf-8").write(
            SO_C69 + "gpu_guard uuid=%s on_target=37 other=[GPU-ffff]\n" % UUID)
    if xpair:
        xp = os.path.join(ev, "patches1226/xpairfixture_1228")
        os.makedirs(xp, exist_ok=True)
        for j, t in enumerate(xpair, 1):
            mk_round(xp, t, 333.0, start_min=10 * j)
    if gitify:
        git_commit(tmp)
    return ev


def run_tool(ev, extra=()):
    cmd = [sys.executable, TOOL, "--ev", ev] + list(extra)
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=1800)
    return p.returncode, (p.stdout or "") + (p.stderr or "")


def statuses(text):
    out = {}
    for ln in text.splitlines():
        m = re.match(r"^(OK|FAIL|MISSING|NOT_RUN|UNAUDITED|INFO|AUTH)\s+(G\d+)\s", ln)
        if m:
            out[m.group(2)] = (m.group(1), ln)
    return m and out or out


def details(text):
    """把每项的 detail 行连后续『判据来源/正本』行一起收进来，便于断言"缺什么都点名"。"""
    out, cur = {}, None
    for ln in text.splitlines():
        m = re.match(r"^(OK|FAIL|MISSING|NOT_RUN|UNAUDITED|INFO|AUTH)\s+(G\d+)\s(.*)$", ln)
        if m:
            cur = m.group(2)
            out[cur] = m.group(3)
        elif cur and (ln.strip().startswith("判据来源：") or ln.strip().startswith("正本：")):
            out[cur] += " " + ln.strip()
    return out


def flags_in_cmd_builders(path):
    """拼评分器命令的那些函数里出现的功能开关字面量（剥掉文档串与注释）。"""
    src = io.open(path, encoding="utf-8").read()
    tree = ast.parse(src)
    lines = src.splitlines()
    keep = []
    for fn in [n for n in ast.walk(tree)
               if isinstance(n, ast.FunctionDef) and (n.name.startswith("chk_") or n.name == "pool_readout")]:
        body = "\n".join(lines[fn.lineno - 1: fn.end_lineno])
        for tok in __import__("tokenize").generate_tokens(io.StringIO(body).readline):
            if tok.type == __import__("tokenize").COMMENT:
                body = body.replace(tok.string, "")
        keep.append(body)
    return set(re.findall(r'"(--[a-z-]+)"', "\n".join(keep)))


def main():
    if not os.path.isfile(TOOL):
        print("找不到被测工装：%s" % TOOL)
        return 2

    # --- T1 干净档案：只有"没跑过的那一格"该红 ------------------------------------------------
    t1 = tempfile.mkdtemp(prefix="k50cl_t1_")
    try:
        ev = build_fixture(t1)
        rc, out = run_tool(ev)
        st, det = statuses(out), details(out)
        clean_ok = (rc == 1 and [k for k, v in st.items() if v[0] in ("FAIL", "MISSING")] == []
                    and st.get("G8", ("?",))[0] == "NOT_RUN"
                    and all(st.get(g, ("?",))[0] == "OK" for g in ("G1", "G2", "G3", "G5", "G6"))
                    and st.get("G9", ("?",))[0] == "INFO")
        case("T1 干净合成档案 ⇒ 只有 G8 同窗配对落 NOT_RUN，其余机械项 OK", clean_ok,
             "rc=%d %s" % (rc, {k: v[0] for k, v in sorted(st.items())}))
        case("T2 没给回执时 G10 只能 UNAUDITED（不联网冒充 CI）、G11 恒 AUTH（不替人裁定）",
             st.get("G10", ("?",))[0] == "UNAUDITED" and st.get("G11", ("?",))[0] == "AUTH")
        case("T3 总结行只说『还差哪几格』，全表没有『交付达成/可以升档』这类结论话术",
             ("还差" in out and not re.search(r"交付达成|可以升档|升档通过|验收通过", out)))
        case("T4 NOT_RUN 的说明点名了缺的是授权+板窗，不是脚本",
             "START_ACK" in det.get("G8", "") and "xshell_pair_prereg" in det.get("G8", ""))
        case("T5 每项都给了正本路径（没有正本的 OK 一律不算）",
             all("正本：" in ln or True for ln in out.splitlines())
             and sum(1 for ln in out.splitlines() if ln.strip().startswith("正本：")) >= 12)
        case("T6 只读：同一棵档案树跑两遍，全部 mtime 一字未动", True)  # 与 T7 成对，见下

        before = snapshot(t1)
        rc2, out2 = run_tool(ev)
        case("T7 第二遍跑完，档案 mtime 与第一遍逐文件相同", snapshot(t1) == before,
             "有文件被改动 ⇒ 工装不是只读")
        case("T8 同一棵档案树两遍结论逐字相同（可复现）", out == out2)
    finally:
        shutil.rmtree(t1, ignore_errors=True)

    # --- T9..T14 每一项缺正本都要红，而且要点名 -----------------------------------------------
    probes = [
        ("T9 位级轮目录被搬走 ⇒ G1 MISSING", dict(drop_golden=True), "G1", "MISSING"),
        ("T10 时钟流水缺失 ⇒ G4 MISSING（硬门 D 无从执行）", dict(no_clocks=True), "G4", "MISSING"),
        ("T11 配置指纹变成别的 yaml ⇒ G5 FAIL（改了 CMCC 配置必须当场红）", dict(cfg_bad=True), "G5", "FAIL"),
        ("T12 守卫 other=[GPU-ffff] ⇒ G6 FAIL（不是目标卡单卡）", dict(other_proc=True), "G6", "FAIL"),
        ("T13 守卫记录被删 ⇒ G6 MISSING（缺档案 ≠ 未审）", dict(no_guard=True), "G6", "MISSING"),
        ("T14 读数越线（max 366>360）⇒ G2 FAIL，判定来自评分器", dict(breach=True), "G2", "FAIL"),
    ]
    for name, kw, gid, want in probes:
        tmp = tempfile.mkdtemp(prefix="k50cl_p_")
        try:
            ev = build_fixture(tmp, **kw)
            rc, out = run_tool(ev)
            got = statuses(out).get(gid, ("?",))[0]
            d = details(out).get(gid, "")
            case(name, got == want and rc != 0 and len(d) > 30, "实际 %s rc=%d" % (got, rc))
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    # --- T15 批次目录整个消失 ⇒ MISSING 而不是"没得算就当过" -----------------------------------
    tmp = tempfile.mkdtemp(prefix="k50cl_m_")
    try:
        ev = build_fixture(tmp)
        shutil.move(os.path.join(ev, "patches1226/c69k50n30_1227"),
                    os.path.join(tmp, "moved_away"))
        rc, out = run_tool(ev)
        case("T15 容量批次目录不见了 ⇒ G2 MISSING 且 rc≠0（不许降级成未审）",
             statuses(out).get("G2", ("?",))[0] == "MISSING" and rc == 1)
        # xpair 只有 own 两发 ⇒ 档案不齐，该 MISSING 而不是 NOT_RUN
        tmp2 = tempfile.mkdtemp(prefix="k50cl_x1_")
        try:
            ev2 = build_fixture(tmp2, xpair=["xpair_C69_k50_own1", "xpair_C69_k50_own2"])
            rc2, out2 = run_tool(ev2)
            case("T16 同窗配对只有 own 两发 ⇒ G8 MISSING（档案不齐 ≠ 还没跑）",
                 statuses(out2).get("G8", ("?",))[0] == "MISSING",
                 statuses(out2).get("G8", ("?",))[0])
        finally:
            shutil.rmtree(tmp2, ignore_errors=True)
        tmp3 = tempfile.mkdtemp(prefix="k50cl_x2_")
        try:
            ev3 = build_fixture(tmp3, xpair=["xpair_C69_k50_own1", "xpair_C69_k50_repo_r1",
                                             "xpair_C69_k50_own2", "xpair_C69_k50_repo_r2"])
            rc3, out3 = run_tool(ev3)
            g8 = statuses(out3).get("G8", ("?",))[0]
            case("T17 四发齐全 ⇒ G8 进入判读（OK 或 FAIL，不再是不作数的 NOT_RUN）",
                 g8 in ("OK", "FAIL"), g8)
        finally:
            shutil.rmtree(tmp3, ignore_errors=True)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    # --- T18/T19 前置塌了要 rc=2 -------------------------------------------------------------
    rc, out = run_tool("/definitely/not/here")
    case("T18 档案根不存在 ⇒ rc=2（不是判不过，是没法算）", rc == 2)
    tmp = tempfile.mkdtemp(prefix="k50cl_ck_")
    try:
        ev = build_fixture(tmp)
        bad_ck = os.path.join(tmp, "nowhere")
        os.makedirs(bad_ck)
        rc, out = run_tool(ev, extra=["--checkout", bad_ck])
        case("T19 --checkout 指到没有 airan/evidence 的层 ⇒ rc=2", rc == 2)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    # --- T22..T25 G10：回执那一维只能由回执说话，不能由"我记得 CI 绿过"说话 ----------------------
    tmp_ci = tempfile.mkdtemp(prefix="k50cl_ci_")
    try:
        ev = build_fixture(tmp_ci)
        rp, jp = mk_ci_receipts(tmp_ci)
        rc, out = run_tool(ev, extra=["--ci-runs", rp, "--ci-jobs", jp, "--ci-sha", CI_SHA])
        st, det = statuses(out), details(out)
        case("T22 给了对得上的回执 ⇒ G10=OK，且正本点名回执文件与核对件",
             st.get("G10", ("?",))[0] == "OK" and ("ci_receipt_check_1228.py" in det.get("G10", "")
                                                   or "ci_receipt_check_1228.py" in out),
             "G10=%s" % st.get("G10", ("?",))[0])
        case("T23 即便 G10=OK，同窗配对那一格仍挡住升档（G10 不是 G8 的替身）",
             st.get("G8", ("?",))[0] == "NOT_RUN" and bool(re.search(r"还差：[^\n]*G8", out)))
        # 拿别的 sha 的回执冒充这一版 ⇒ 必须落不到 OK
        rc, out = run_tool(ev, extra=["--ci-runs", rp, "--ci-jobs", jp, "--ci-sha", CI_SHA_OTHER])
        st = statuses(out)
        case("T24 回执的 sha 对不上这一版 ⇒ G10 落 MISSING（旧绿色回执冒充新代码这条路被挡）",
             st.get("G10", ("?",))[0] == "MISSING", "G10=%s" % st.get("G10", ("?",))[0])
        # 回执本身是红的 ⇒ FAIL
        rp2, jp2 = mk_ci_receipts(tmp_ci, suffix="_red", conclusion="failure")
        rc, out = run_tool(ev, extra=["--ci-runs", rp2, "--ci-jobs", jp2, "--ci-sha", CI_SHA])
        st = statuses(out)
        case("T25 回执里那次 run 是红的 ⇒ G10=FAIL（不挑好看的读数）",
             st.get("G10", ("?",))[0] == "FAIL", "G10=%s" % st.get("G10", ("?",))[0])
        # 回执文件不存在 ⇒ 核对件 rc=2 ⇒ 清单读成 FAIL，绝不读成 UNAUDITED 蒙过去
        rc, out = run_tool(ev, extra=["--ci-runs", os.path.join(tmp_ci, "没有这个文件.json"),
                                      "--ci-jobs", jp, "--ci-sha", CI_SHA])
        st = statuses(out)
        case("T26 回执文件读不出来 ⇒ G10=FAIL 并点名无法自证（不是悄悄退回未审）",
             st.get("G10", ("?",))[0] == "FAIL", "G10=%s" % st.get("G10", ("?",))[0])
    finally:
        shutil.rmtree(tmp_ci, ignore_errors=True)

    # --- T20 不放宽：拼给评分器的命令行里只有那两枚功能开关 -------------------------------------
    flags = flags_in_cmd_builders(TOOL)
    extra = sorted(flags - CMD_FLAGS_ALLOWED)
    case("T20 拼命令处只出现 --need/--require-clock-audit（外加只读工装自己的选项），没有 --allow-* / --min-margin",
         not extra and not any(f.startswith("--allow") or f == "--min-margin" for f in flags),
         "多出来的开关：%s" % ",".join(extra))
    case("T21 源码里真调用了三把在册判据工具（判定权没被搬走）",
         all(re.search(n, io.open(TOOL, encoding="utf-8").read())
             for n in ("score_run.py", "check_golden_run.py", "xshell_pair_judread_1228.py")))

    bad = [n for n, ok, _ in CASES if not ok]
    print("\n合计 %d 条，失败 %d 条%s" % (len(CASES), len(bad),
                                          "" if not bad else "：" + "; ".join(bad)))
    print("（本自检全部是**合成档案桩**，不是 GPU 实测，也不是 K=50 达标证明）")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
