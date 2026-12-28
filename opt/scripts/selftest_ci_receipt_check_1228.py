#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""selftest_ci_receipt_check_1228.py —— G10 回执核对件 ci_receipt_check_1228.py 的自检。

全部用**合成回执**（现场拼 JSON dict 直接喂 check()，或用临时文件喂 CLI）：
不联网、不读真回执、不碰 GPU ⇒ **合成自检，不是 GitHub 云端实测**。
判读逻辑只有一处（真件里的 check()），这里一条都不复制。

要覆盖的正是"回执长得不完整/长得不巧"那几种形状：回执本身是别人能伪造或取错的東西，
所以每一条负面用例都必须落在"没通过"，而不是被挑出一条好看的读数。
"""
import copy
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import ci_receipt_check_1228 as C  # noqa: E402

SHA = "d006b6b70ab78b002807b6097a1acf26ab0bcaf5"
OTHER_SHA = "1111111111111111111111111111111111111111"
REPO = "zongwave/aerial-cuda-accelerated-ran"
JOB = C.DEFAULT_JOB
RID = 52337276796


def good_runs():
    return {"total_count": 1, "workflow_runs": [{
        "id": RID, "name": "offline-gates", "head_sha": SHA, "event": "push",
        "status": "completed", "conclusion": "success",
        "created_at": "2026-12-28T16:30:11Z", "updated_at": "2026-12-28T16:35:07Z",
        "html_url": "https://github.com/%s/actions/runs/%d" % (REPO, RID),
        "repository": {"full_name": REPO}}]}


def good_jobs():
    return {"total_count": 1, "jobs": [{
        "id": 161871253360, "run_id": RID, "name": JOB, "head_sha": SHA,
        "status": "completed", "conclusion": "success",
        "started_at": "2026-12-28T16:30:17Z", "completed_at": "2026-12-28T16:35:06Z",
        "html_url": "https://github.com/%s/actions/runs/%d/job/161871253360" % (REPO, RID),
        "steps": [{"number": i, "name": "step%d" % i, "status": "completed", "conclusion": "success"}
                  for i in range(1, 12)]}]}


def run(runs_doc, jobs_doc, sha=SHA, job=JOB, repo=REPO):
    return C.check(runs_doc, jobs_doc, sha, job, repo)[0]


def cli(argv):
    p = subprocess.run([sys.executable, os.path.join(HERE, "ci_receipt_check_1228.py")] + argv,
                       capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


bad = 0
cases = []


def expect(name, got, want):
    global bad
    ok = got == want
    if not ok:
        bad += 1
    cases.append((name, ok, got, want))
    print("  %-4s %s" % ("OK" if ok else "BAD", name) + ("" if ok else "（实得 %r，应为 %r）" % (got, want)))


# ── T1 什么都对得上 ⇒ OK ────────────────────────────────────────────────────
expect("T1 回执与 sha 全对得上 ⇒ OK", run(good_runs(), good_jobs()), "OK")

# ── T2 回执里没有目标 sha 的 run ⇒ MISSING（不读成过，也不读成红）────────────
r = good_runs()
r["workflow_runs"][0]["head_sha"] = OTHER_SHA
expect("T2 回执里没有这一 sha 的 run ⇒ MISSING", run(r, good_jobs()), "MISSING")

# ── T3 run 结论是红 ⇒ FAIL ───────────────────────────────────────────────────
r = good_runs(); r["workflow_runs"][0]["conclusion"] = "failure"
expect("T3 run conclusion=failure ⇒ FAIL", run(r, good_jobs()), "FAIL")

# ── T4 run 还在跑 ⇒ FAIL（没跑完 ≠ 通过）─────────────────────────────────────
r = good_runs(); r["workflow_runs"][0].update(status="in_progress", conclusion=None)
expect("T4 run 还在跑 ⇒ FAIL", run(r, good_jobs()), "FAIL")

# ── T5 两份回执不配对（jobs 属于别的 run）⇒ FAIL ─────────────────────────────
j = good_jobs(); j["jobs"][0]["run_id"] = RID + 1
expect("T5 jobs 回执属于别的 run ⇒ FAIL", run(good_runs(), j), "FAIL")

# ── T6 作业改名了 ⇒ FAIL（口径不唯一时不判过）────────────────────────────────
j = good_jobs(); j["jobs"][0]["name"] = "离线门（改名了）"
expect("T6 找不到在册作业名 ⇒ FAIL", run(good_runs(), j), "FAIL")

# ── T7 同 run 另一条作业红 ⇒ FAIL（不数绿作业来自我安慰）─────────────────────
j = good_jobs()
extra = copy.deepcopy(j["jobs"][0])
extra.update(id=999, name="第二条作业", conclusion="failure")
j["jobs"].append(extra); j["total_count"] = 2
expect("T7 同 run 另一条作业红 ⇒ FAIL", run(good_runs(), j), "FAIL")

# ── T8 event 不是 push ⇒ FAIL（手动重跑不是在册那件事）───────────────────────
r = good_runs(); r["workflow_runs"][0]["event"] = "workflow_dispatch"
expect("T8 event=workflow_dispatch ⇒ FAIL", run(r, good_jobs()), "FAIL")

# ── T9 同 sha 两条 run，一绿一红 ⇒ FAIL（有绿有红时不许挑绿的读）──────────────
r = good_runs()
red = copy.deepcopy(r["workflow_runs"][0])
red.update(id=RID + 7, conclusion="cancelled",
           created_at="2026-12-28T17:30:11Z", updated_at="2026-12-28T17:31:00Z")
r["workflow_runs"].append(red); r["total_count"] = 2
expect("T9 同 sha 一绿一红 ⇒ FAIL（不挑绿）", run(r, good_jobs()), "FAIL")

# ── T10 作业整体绿但步骤有红 ⇒ FAIL（回执自相矛盾）───────────────────────────
j = good_jobs(); j["jobs"][0]["steps"][6].update(conclusion="failure")
expect("T10 作业绿但步骤红 ⇒ FAIL", run(good_runs(), j), "FAIL")

# ── T11 job 的 head_sha 与目标不一致 ⇒ FAIL ──────────────────────────────────
j = good_jobs(); j["jobs"][0]["head_sha"] = OTHER_SHA
expect("T11 job.head_sha 不是目标 sha ⇒ FAIL", run(good_runs(), j), "FAIL")

# ── T12 回执混了两个仓库 ⇒ FAIL ─────────────────────────────────────────────
r = good_runs(); r["workflow_runs"][0]["repository"]["full_name"] = "someone-else/other"
expect("T12 回执仓库与期望不一致 ⇒ FAIL", run(r, good_jobs()), "FAIL")

# ── T13 jobs 空数组 ⇒ MISSING ───────────────────────────────────────────────
expect("T13 jobs 回执空 ⇒ MISSING", run(good_runs(), {"total_count": 0, "jobs": []}), "MISSING")

# ── T14 仓库全名内部自洽但没有 --repo：仍按自洽判（这条防止我把手动核对做过头）──
expect("T14 不给 --repo 时按回执内部自洽判 ⇒ OK", run(good_runs(), good_jobs(), repo=""), "OK")

# ── T15 缺省作业名钉死（改名 = 改口径，必须连着这条一起改）────────────────────
expect("T15 缺省作业名钉死", JOB, "离线门与自检全表（无 GPU）")

# ── CLI 前置层：短 sha / 文件不存在 / JSON 坏 ⇒ rc=2（不是"没通过"，是"验不了"）─
rc, out = cli(["--runs", "/nonexistent/runs.json", "--jobs", "/nonexistent/jobs.json", "--sha", SHA])
expect("T16 回执文件不存在 ⇒ rc=2", rc, 2)
rc, out = cli(["--runs", "/nonexistent/runs.json", "--jobs", "/nonexistent/jobs.json", "--sha", "d006b6b"])
expect("T17 短 sha ⇒ rc=2 并说明为什么拒收", rc, 2)
if "短 sha" not in out:
    expect("T17b 短 sha 的拒收理由要印出来", out.count("短 sha"), 1)
else:
    expect("T17b 短 sha 的拒收理由要印出来", 1, 1)

tmp = tempfile.mkdtemp(prefix="cireceipt-")
broken = os.path.join(tmp, "runs.json")
with open(broken, "w", encoding="utf-8") as fh:
    fh.write('{"workflow_runs": [')          # 截断响应（API 分页/网络中断的真实形状）
rc, out = cli(["--runs", broken, "--jobs", broken, "--sha", SHA])
expect("T18 回执是截断的 JSON ⇒ rc=2（不静默当空回执）", rc, 2)

# ── CLI 正路：真跑一遍 CLI，必须打出 VERDICT=OK 和那句口径 ────────────────────
fp = {}
for key, doc in (("runs", good_runs()), ("jobs", good_jobs())):
    fp[key] = os.path.join(tmp, key + ".json")
    with open(fp[key], "w", encoding="utf-8") as fh:
        json.dump(doc, fh, ensure_ascii=False)
rc, out = cli(["--runs", fp["runs"], "--jobs", fp["jobs"], "--sha", SHA, "--repo", REPO])
expect("T19 CLI 正路 rc=0", rc, 0)
expect("T20 CLI 正路印 VERDICT=OK", "VERDICT=OK" in out, True)
expect("T21 口径那句永远跟着（绿也不许读成云端验过性能）", "绿也不能读成性能或位级被云端验证过" in out, True)

# ── T22/T23 回执条目不是对象（残缺/手改过的回执）⇒ 判"没通过"，不许抛异常 ──────
r = good_runs(); r["workflow_runs"] = None
expect("T22 runs 数组换成 null ⇒ FAIL", run(r, good_jobs()), "FAIL")
j = good_jobs(); j["jobs"] = [None]
expect("T23 jobs 里有条目是 null ⇒ FAIL（不 traceback）", run(good_runs(), j), "FAIL")
r = good_runs(); r["workflow_runs"] = ["oops"]
expect("T24 runs 里有条目是字符串 ⇒ FAIL（不 traceback）", run(r, good_jobs()), "FAIL")

n = len(cases)
print("\n自检 %d 格：%d 过 / %d 败（**合成回执自检，不是 GitHub 云端实测**）" % (n, n - bad, bad))
sys.exit(0 if bad == 0 else 1)
