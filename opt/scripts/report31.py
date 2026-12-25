#!/usr/bin/env python3
"""report31.py —— 汇总 .31 上 runs31/<tag>/result.json 的四通道逐 slot 时延与交付判定。

判据（CMCC，冻结，不许改）：PDSCH ≤375µs、PUSCH1/PUSCH2 ≤1250µs、PRACH ≤1196µs，
**四通道全过** 且 最差余量 ≥15µs 且 同臂 ≥6 轮 才准动交付档。

三条口径纪律（12-22 都实打实踩过）：
  1) result.json 可能有多个 `XX+YY` 顶层键，样本必须**合并所有键**（同 prio_report.py 的坑）；
  2) 空样本通道在 SDK 自己的 check_cell_capacity 里被 `v>=0` 丢掉 ⇒ 它那句
     "100% on time for all channels" 只覆盖真测到的通道。**少通道就没有判定资格**，
     旧版本在这里把只有 PUSCH1 的轮打成了 PASS；
  3) 预算以 result.json 里的 `constraints` 为准并**回验**是否等于 CMCC 冻结值
     （SDK 默认是 PUSCH 1500 / PRACH 1500，靠 yaml 的 latency_budget 才压到 1250/1196；
      万一漂移，宁可当场报出来也别拿着松口径宣布达标）。"""
import argparse, glob, json, os, re, statistics as st, subprocess, sys

# fork 官方硬门（判据的唯一权威实现）。与本文件同目录那份是 opt/scripts/score_run.py 的同步拷贝。
SCORER = os.environ.get("SCORE_RUN") or os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "score_run.py")

FORK_RE = re.compile(r"^\S+\s+(PASS|NA|FAIL)\b")

def fork_verdict(d, tag):
    """拿 **fork 官方硬门**复核这一轮，返回 (判定词, 原因)。

    为什么非要它复核（12-23 复审逼出来的根因修复）：本脚本与 score_run.py 是两支
    **各自独立实现**的判据，而本脚本缺 fork 的硬门 A/B/C —— 样本数 28/4/4/4、
    GPU 守卫自证、身份与同臂分组都没有 ⇒ 单看本脚本会把 golden 轮、n=27 的轮、
    没有守卫记录的轮打成 PASS。两支各说各话正是复审说的"只有开发者自己能解释结果"。
    规则：**余量数字照旧由本脚本算（这是它的长项），交付判定以 fork 为准**。
    找不到 scorer / 它超时 ⇒ 判"判不了"，一律按不计入处理（fail closed，不给自己放行）。
    """
    if not os.path.isfile(SCORER):
        return "无判据", "找不到 %s" % SCORER
    try:
        pr = subprocess.run([sys.executable, SCORER, "--need", "1", d],
                            capture_output=True, text=True, timeout=180)
    except Exception as e:
        return "判据异常", str(e)[:120]
    for ln in (pr.stdout + pr.stderr).splitlines():
        m = FORK_RE.match(ln.strip())
        if ln.strip().startswith(tag) and m:
            why = ""
            if "不计入交付" in ln:
                why = ln.split("不计入交付", 1)[1].strip(" （）()")[:200]
            return m.group(1), why
    return "判据无输出", (pr.stdout + pr.stderr).strip()[-160:]

BUD = {"PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0, "PDSCH": 375.0}

def rows(root, only=None):
    good = 0
    groups = {}      # (ldpc so, bench 目录名, yaml 名) -> {"ok": [tag], "bad": ["tag(原因)"]}
    for d in sorted(glob.glob(os.path.join(root, "*"))):
        tag = os.path.basename(d)
        if only and only != tag:
            continue
        rj = os.path.join(d, "result.json")
        if not os.path.isfile(rj):
            continue
        try:
            j = json.load(open(rj))
        except Exception as e:
            print("%-22s result.json 解析失败 %s" % (tag, e)); continue
        keys = [k for k in j if k not in ("testConfig", "constraints") and isinstance(j[k], dict)]
        if not keys:
            print("%-22s 无 sweep 结果" % tag); continue
        subs = [j[k] for k in keys]

        merged = {}
        otp = {}
        for s in subs:
            for ch, val in s.items():
                if isinstance(val, list):
                    merged.setdefault(ch, [])
                    merged[ch] = merged[ch] + [x for x in val if isinstance(x, (int, float))]
                elif ch == "ontimePercent" and isinstance(val, dict):
                    otp.update(val)
        merged["ontimePercent"] = otp

        so = ""
        sa = os.path.join(d, "so_attr")
        if os.path.isfile(sa):
            import re
            t = open(sa, errors="replace").read()
            m = re.search(r"([0-9a-f]{8}) \S*libcuphy_ldpc", t)
            so = m.group(1) if m else ""

        tc = j.get("testConfig") or {}
        # 交付判据是「**同一臂 + 同一 ldpc + 同一 yaml** 至少 6 轮达标」⇒ 必须按组数：
        # 只看全局数会把 A 臂（交付 ldpc）和 E 臂（GitHub clone 自产整栈）混在一起得出假结论。
        grp = (so or "?", os.path.basename(str(tc.get("cfld", "?")).rstrip("/")) or "?",
               os.path.basename(str(tc.get("yaml", "?"))))

        # 环境档案（capq1222f.sh 每 20s 一行）：load5 带宽 + 目标卡 util + **同机并发 bench 数**
        # "高 load 墙钟不采信"必须是每轮可查的证据，不是一句口径。
        env, busy_other, env_legacy = "", 0, 0
        gumax = 0
        lp = os.path.join(d, "loadprofile.txt")
        if os.path.isfile(lp):
            import re
            vals = []
            for ln in open(lp, errors="replace"):
                m = re.search(r"load5=([\d.]+).*?gpu4util=(\d+).*?gpu4mem=(\d+)"
                              r"(?:.*?bench_self=(\d+)\s+bench_other=(\d+)"
                              r"|.*?bench=(\d+))", ln)
                if not m:
                    continue
                vals.append(float(m.group(1)))
                gumax = max(gumax, int(m.group(2)))
                # ⚠ 新格式（capq1222f.sh 12-22 15:2x 起）直接给 **bench_other**：
                #   旧格式 `bench=N` 是 `pgrep -f` 的裸计数，**自家一个 bench 会被数成 2**
                #   （`sh -c` 包装 + 真身）⇒ 按 N-1 折算会把每一轮都误判成"同机并发"而全部作废。
                #   旧文件只能按 baseline=2 折算（保守取下界），并在新格式里彻底不用这条。
                if m.group(4) is not None:
                    busy_other = max(busy_other, int(m.group(5)))
                else:
                    env_legacy = 1        # 旧格式：裸计数既混进包装又混进 pgrep 子壳，无从折算
            if vals:
                env = " | load5 %.1f~%.1f(avg%.1f,n=%d) gpu4util<=%d" % (
                    min(vals), max(vals), sum(vals) / len(vals), len(vals), gumax)

        out = [tag, "ldpc=" + so, "keys=" + ",".join(keys)]
        notes = []
        worst = None
        missing = []

        # 口径回验：本轮 SDK 用的预算必须等于 CMCC 冻结值
        con = j.get("constraints") or {}
        drift = []
        for ch, bud in BUD.items():
            ck = ch
            if ck not in con and ch == "PDSCH" and "PDSCH+DLBFW" in con:
                ck = "PDSCH+DLBFW"
            if ck not in con:
                drift.append("%s 无 constraints" % ch)
            elif abs(float(con[ck]) - bud) > 1e-6:
                drift.append("%s=%s≠%.0f" % (ch, con[ck], bud))
        if drift:
            notes.append("⚠ 预算口径漂移 " + "; ".join(drift))

        for ch, bud in BUD.items():
            raw = [x for x in (merged.get(ch) or []) if isinstance(x, (int, float))]
            # 开 --enable_ref_check 时每 slot 夹带 ~3.6s 校验耗时，混进统计会把 med 顶到 3.5e6
            a = [x for x in raw if x <= 1e5]
            if len(a) != len(raw):
                notes.append("%s 丢弃 %d 个 >1e5us 样本(ref_check 轮?)" % (ch, len(raw) - len(a)))
            if not a:
                out.append("%s=-" % ch)
                missing.append(ch)
                continue
            mx = max(a); md = st.median(a); marg = bud - mx
            worst = marg if worst is None else min(worst, marg)
            out.append("%s n=%d med %.1f/max %.1f(%+0.1f)" % (ch, len(a), md, mx, marg))

        line = " | ".join(out) + env
        if notes:
            line += " || NOTE " + "; ".join(notes)
        # "不计入交付"的三种情形都要在**判定那一句**里说死，不能只写 NOTE：
        #   缺通道 / 预算口径漂移 / 轮中同机有并发 bench（墙钟已被别人污染）
        disq = []
        if missing:
            disq.append("缺通道 " + "/".join(missing))
        if drift:
            disq.append("预算口径漂移")
        if busy_other:
            disq.append("轮中同机并发 bench=%d" % busy_other)
        if env_legacy:
            # 旧格式 profile 判不出"同机有没有别人的 bench"⇒ 这种轮只作参照，不进交付判定
            disq.append("环境档案是旧格式(bench=裸计数)判不出同机并发")
        why = ""
        if worst is not None:
            if disq:
                why = disq[0]
                line += " || 最差余量 %+.1fµs ⇒ **不计入交付**（%s）" % (worst, "; ".join(disq))
            else:
                verdict = "PASS" if worst >= 15 else ("过线但余量不足" if worst >= 0 else "FAIL")
                why = "" if worst >= 15 else verdict
                line += " || 最差余量 %+.1fµs %s" % (worst, verdict)
                if worst >= 15:
                    good += 1
        elif disq:
            line += " || 四通道不齐且无任何有效样本 ⇒ 废轮"
            why = disq[0]
        else:
            why = "无有效样本"
        # ---- 交付判定以 fork 官方硬门为准（两支判据不许各说各话）----
        fst, fwhy = fork_verdict(d, tag)
        if fst == "PASS":
            line += " || fork硬门=PASS（与本报告口径一致）"
        else:
            line += " || fork硬门=%s ⇒ **以 fork 为准：本轮不计入交付**%s" % (
                fst, ("（" + fwhy + "）") if fwhy else "")
            if not why:
                # 上面按本脚本口径已经 good+=1 了（why 为空 ⇔ 那条 PASS 分支跑过），退回
                why = "fork 硬门判 %s" % fst
                good -= 1
        g = groups.setdefault(grp, {"ok": [], "bad": []})
        (g["ok"] if not why else g["bad"]).append(tag if not why else "%s(%s)" % (tag, why))
        print(line)

    return good, groups

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=os.path.expanduser("~/wzong/workspace/airan/runs31"))
    ap.add_argument("--only", default=None)
    a = ap.parse_args()
    good, groups = rows(a.root, a.only) or (0, {})
    if not a.only:
        print("-- 达标轮数(全局) = %d（交付要求同臂同 yaml >=6 轮，且每轮四通道齐 + 最差余量 >=15us）" % good)
        need = int(os.environ.get("NEED", "6"))
        print("-- 按「同臂 + 同 ldpc + 同 yaml」分组（这才是交付判据口径；NEED 可覆盖 6）：")
        if not groups:
            print("   （没有一份 result.json ⇒ 计时层还没出数，别拿任何 PASS 记账）")
        for k in sorted(groups):
            so_, bench_, yml = k
            g = groups[k]
            short = max(0, need - len(g["ok"]))
            print("   so=%s bench=%-11s yaml=%s ⇒ 达标 %d/%d%s" % (
                so_, bench_, yml, len(g["ok"]), need,
                "（还差 %d 轮）" % short if short else "  ✅ 该组够格"))
            if g["bad"]:
                print("        不计入：%s" % " ".join(g["bad"][:12]) + (" …" if len(g["bad"]) > 12 else ""))
