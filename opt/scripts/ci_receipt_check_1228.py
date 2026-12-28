#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ci_receipt_check_1228.py —— 用**落盘的回执**核 GitHub 离线门（本件自身 0 联网，fail-closed）。

为什么要有它：交付清单里 G10 那一格长期是 UNAUDITED，原因是"本工具不联网 ⇒ 读不到 GitHub"。
外部复审因此反复说一句对的话：提交里有自检证据，但不能据此认定 GitHub Actions 已通过。
联网查 API 的结果是易逝的（今天的 green run 明天没人能重取），所以把它**落盘成回执**，
再由本件离线核对：谁都能拿同一份回执重算，判读不依赖任何人的记性或账号。

回执怎么来（只有这一步联网，且回执是原始响应，本件不产生它）：
    SHA=$(git rev-parse HEAD)
    curl -s --netrc ".../repos/<repo>/actions/runs?head_sha=$SHA&per_page=10"  > runs.json
    curl -s --netrc ".../repos/<repo>/actions/runs/<run_id>/jobs"              > jobs.json

判据（全部 fail-closed，缺东西只会往"没通过"那边走，绝不往"通过"那边走）：
  C1 两份回执都能解析成 JSON，且里面所有条目的 repo 全名一致（给了 --repo 就必须等于它）。
  C2 runs 里必须存在 head_sha == --sha（全 40 位）的 run；一条都没有 ⇒ MISSING，不读成过。
  C3 匹配到的每一条 run 都必须 status=completed 且 conclusion=success；
     任何一条 in_progress/queued ⇒ FAIL（还没跑完 ≠ 通过）；
     任何一条 failure/timed_out/cancelled ⇒ FAIL —— 有绿有红时**不挑绿的那条**，直接判红。
  C4 匹配到的 run 必须 event=push（在册口径是"push 到 fork 那条 workflow"；手动重跑不算同一件事）。
  C5 jobs 回执必须属于 C2/C3 选中的那个 run（job.run_id 对不上 ⇒ FAIL）；
     每条 job 的 head_sha 也必须等于 --sha；作业名必须能查到，且 completed + success；
     同 run 内**其它**作业有红也算 FAIL（不数绿作业的数量来自我安慰）。
  C6 无论结论如何，都要把那句口径印出来：这条 workflow 只跑离线门 ⇒ 绿了也不能读成
     性能/容量/位级被云端验证过（那三样只在 evidence/ 档案 + 本地评分器那一侧）。

退出码：0 = OK；1 = FAIL/MISSING；2 = 前置塌了（文件读不到、JSON 解析不了、参数不像 sha）。
"""
import argparse
import json
import os
import re
import sys

DEFAULT_JOB = "离线门与自检全表（无 GPU）"
SHA_RE = re.compile(r"^[0-9a-f]{40}$")
CAVEAT = ("口径写死：这条 workflow 只跑离线门（文档引用门 + 臂血统 + 离线自检全表），"
          "不含 GPU / 编译 / 容量 / 位级 ⇒ 绿也不能读成性能或位级被云端验证过")


def load(path, what):
    if not os.path.isfile(path):
        return None, "%s回执文件不存在：%r" % (what, path)
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            return json.load(fh), None
    except ValueError as exc:
        return None, "%s回执不是合法 JSON（%s）：%s" % (what, os.path.basename(path), exc)


def repo_of(entry):
    r = entry.get("repository") or {}
    return r.get("full_name") or ""


def check(runs_doc, jobs_doc, sha, job_name, want_repo=""):
    """返回 (状态, 判定要点 list[str], 证据要点 list[str])；状态 ∈ OK/FAIL/MISSING。"""
    pts, ev = [], []
    if not isinstance(runs_doc, dict) or not isinstance(jobs_doc, dict):
        return "MISSING", ["回执顶层不是对象（runs=%s / jobs=%s）⇒ 不是可用的 API 响应"
                           % (type(runs_doc).__name__, type(jobs_doc).__name__)], ev
    runs = runs_doc.get("workflow_runs")
    if not isinstance(runs, list):
        return "FAIL", ["runs 回执里没有 workflow_runs 数组（响应形状不对或被截断）"], ev
    if any(not isinstance(x, dict) for x in runs):
        return "FAIL", ["runs 回执里有条目不是对象（%s）⇒ 形状不像 API 原始响应，不判过"
                        % sorted({type(x).__name__ for x in runs if not isinstance(x, dict)})], ev
    # C1 仓库全名一致
    repos = sorted({repo_of(r) for r in runs if repo_of(r)})
    if len(repos) > 1:
        return "FAIL", ["runs 回执混了多个仓库：%s ⇒ 回执不是一个来源" % "、".join(repos)], ev
    if want_repo and repos and repos[0] != want_repo:
        return "FAIL", ["回执仓库 = %s，与期望 %s 不一致 ⇒ 拿错了回执" % (repos[0], want_repo)], ev
    if repos:
        ev.append("repo=%s" % repos[0])
    # C2 这一 sha 的 run 必须存在
    hit = [r for r in runs if (r.get("head_sha") or "").lower() == sha]
    if not hit:
        seen = sorted({(r.get("head_sha") or "")[:8] for r in runs})[:8]
        return "MISSING", ["回执里没有 head_sha=%s 的 run ⇒ 这一版要么没触发 CI，要么回执是旧的/别的 sha"
                           % sha[:12]] + [("回执里能看到的 sha 前缀：%s" % " ".join(seen) if seen else "回执里一条 run 都没有")], ev
    # C3/C4 匹配项全绿且是 push
    bad, pend = [], []
    for r in hit:
        st, cc, ev_name = r.get("status"), r.get("conclusion"), r.get("event")
        tag = "run %s(%s)" % (r.get("id"), ev_name)
        if st != "completed":
            pend.append("%s status=%s" % (tag, st))
        elif cc != "success":
            bad.append("%s conclusion=%s" % (tag, cc))
        if ev_name != "push":
            bad.append("%s event=%s（在册口径要 push）" % (tag, ev_name))
    if pend:
        return "FAIL", ["这些 run 还没跑完，不能读成通过：%s" % "；".join(pend)], ev
    if bad:
        return "FAIL", ["有绿有红时不挑绿的读：这些匹配项不合格 ⇒ %s" % "；".join(bad)], ev
    if len(hit) > 1:
        pts.append("同一 sha 匹配到 %d 条 run，全部 completed+success（不挑，全都要绿）" % len(hit))
    run = sorted(hit, key=lambda r: r.get("created_at") or "", reverse=True)[0]
    rid = run.get("id")
    pts.append("run %s = completed/success（event=push，workflow=%s，起于 %s，止于 %s）"
               % (rid, run.get("name"), run.get("created_at"), run.get("updated_at")))
    ev.append("run_url=%s" % (run.get("html_url") or run.get("url")))
    # C5 jobs
    jobs = jobs_doc.get("jobs")
    if not isinstance(jobs, list):
        return "FAIL", pts + ["jobs 回执里没有 jobs 数组"], ev
    if any(not isinstance(x, dict) for x in jobs):
        return "FAIL", pts + ["jobs 回执里有条目不是对象（%s）⇒ 形状不像 API 原始响应，不判过"
                              % sorted({type(x).__name__ for x in jobs if not isinstance(x, dict)})], ev
    if not jobs:
        return "MISSING", pts + ["jobs 回执是空的 ⇒ 那个 run 的作业记录没取到，不能读成过"], ev
    wrong_run = [j for j in jobs if j.get("run_id") != rid]
    if wrong_run:
        return "FAIL", pts + ["jobs 回执里有不属于 run %s 的作业（run_id=%s）⇒ 两份回执不配对"
                              % (rid, sorted({j.get("run_id") for j in wrong_run}))], ev
    sha_off = [j.get("head_sha") for j in jobs if (j.get("head_sha") or "").lower() != sha]
    if sha_off:
        return "FAIL", pts + ["jobs 回执里有 job 的 head_sha 不是目标 sha：%s"
                              % sorted({(s or "")[:8] for s in sha_off})], ev
    named = [j for j in jobs if j.get("name") == job_name]
    if not named:
        return "FAIL", pts + ["回执里没有名为「%s」的作业（作业改名了？现存的：%s）"
                              % (job_name, "、".join(str(j.get("name")) for j in jobs) or "无")], ev
    if len(named) > 1:
        return "FAIL", pts + ["同名作业出现 %d 条（重跑没合并？）⇒ 口径不唯一，不判过" % len(named)], ev
    j = named[0]
    others_red = ["%s=%s/%s" % (x.get("name"), x.get("status"), x.get("conclusion"))
                  for x in jobs if x is not j and (x.get("status") != "completed" or x.get("conclusion") != "success")]
    if others_red:
        return "FAIL", pts + ["同一 run 里还有不合格的作业：%s" % "；".join(others_red)], ev
    if j.get("status") != "completed" or j.get("conclusion") != "success":
        return "FAIL", pts + ["离线门作业 = %s/%s ⇒ 没通过" % (j.get("status"), j.get("conclusion"))], ev
    steps = j.get("steps") or []
    red_steps = [s.get("name") for s in steps if s.get("conclusion") not in (None, "success", "skipped")]
    if red_steps:
        return "FAIL", pts + ["作业整体绿但步骤有红：%s ⇒ 回执内部自相矛盾，不判过" % "；".join(map(str, red_steps))], ev
    pts.append("作业「%s」completed/success（步骤 %d 条全绿，job %s）" % (job_name, len(steps), j.get("id")))
    ev.append("job_url=%s" % (j.get("html_url") or j.get("url")))
    ev.append("job 起于 %s，止于 %s" % (j.get("started_at"), j.get("completed_at")))
    return "OK", pts, ev


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", required=True, help="GET …/actions/runs?head_sha=<full sha> 的原始响应")
    ap.add_argument("--jobs", required=True, help="GET …/actions/runs/<run_id>/jobs 的原始响应")
    ap.add_argument("--sha", required=True, help="期望的 head 全 sha（40 位十六进制）")
    ap.add_argument("--job", default=DEFAULT_JOB, help="离线门作业名（缺省 = %s）" % DEFAULT_JOB)
    ap.add_argument("--repo", default="", help="期望仓库全名（给了就核对；不给只核对回执内部自洽）")
    ap.add_argument("--print-ids", action="store_true", help="把 run/job 全 id 也打出来（归档回执时用）")
    a = ap.parse_args()
    sha = a.sha.strip().lower()
    if not SHA_RE.match(sha):
        print("前置塌了：--sha 不是 40 位十六进制（给的是 %r）⇒ 短 sha 一律拒收，"
              "短 sha 会把两条不同提交混成一条" % a.sha, file=sys.stderr)
        return 2
    for tag, path in (("runs", a.runs), ("jobs", a.jobs)):
        if not os.path.isfile(path):
            print("前置塌了：%s 回执不存在：%r" % (tag, path), file=sys.stderr)
            return 2
    rdoc, err = load(a.runs, "runs")
    if err:
        print("前置塌了：" + err, file=sys.stderr)
        return 2
    jdoc, err = load(a.jobs, "jobs")
    if err:
        print("前置塌了：" + err, file=sys.stderr)
        return 2
    st, pts, ev = check(rdoc, jdoc, sha, a.job, a.repo)
    print("G10 GitHub 离线门（离线回执核对）：sha=%s" % sha)
    for x in pts:
        print("  · " + x)
    for x in ev:
        print("    正本 %s" % x)
    print("  ! " + CAVEAT)
    print("VERDICT=%s" % st)
    return 0 if st == "OK" else 1


if __name__ == "__main__":
    sys.exit(main())
