#!/usr/bin/env python3
"""f13k50quiet_report_1226.py —— 安静窗六轮的**批次报告拼装器**（判定权仍在 score_run.py，本脚本不自判）。

预登记 `opt/notes/f13_k50_quiet_prereg_1226.md` 要求一次批次同时给出三样东西，
以前得手动跑三条命令再手抄，抄错一位就是结论错一位。本脚本只做**拼装 + 落盘**：

  1. **判定**：转调 `score_run.py <六轮> --need 6`，原样收下 stdout/stderr 与 rc，
     并解析逐轮 verdict / 最差余量 / 指纹分组 —— 本脚本不重算余量、不碰门槛（§2）。
  2. **探针读数**：转调 `probe_round_window_1226.py` 的解析器，逐轮给
     `foreign>0` 拍数与外部进程清单（§5：**只记录不判分**，不许据此作废任何轮）。
  3. **尾率**：转调 `k50_tail_rate_1226.py` 的同一把尺，先算在册池，再把本批六轮并进去，
     输出 P(连续 need 轮全过) 的精确区间 —— **读数不是判分**。

最后按预登记 **§4 判读表**（出数前定死）落一句话结论：
  0 轮 FAIL ⇒ "越线是单点扰动"成立；恰 1 轮 FAIL ⇒ 必须给该轮探针 `foreign>0` 证据，
  给不出就写"原因未定"（两种写法都不作废该轮）；≥2 轮 FAIL ⇒ 单点扰动否证 ⇒ 回结构。

⚠ 边界（写死在代码里，不给运行时留口子）：
  * 六轮里有任何一轮缺 `result.json`/`summary.txt` ⇒ 报告写"批次未完成"，**不给判读表结论**；
  * 有 NA 轮 ⇒ 单列出来（NA 既不进分子也不进分母），不拿它当 PASS 也不当 FAIL；
  * 观察者效应自查（§5 最后一条）只加一行提示，**不改判读**；
  * 不宣布 K=50 已达成：升档 = 用户裁定，交付档仍是 K=49 boost + 臂 F13。

用法：
    python3 opt/scripts/f13k50quiet_report_1226.py \
        --root runs31 --prefix zE50f13q_b --n 6 --need 6 \
        --pool-root ~/wzong/workspace/airan/logs/spike1226 --out /tmp/f13q_report
    # 或显式给轮次目录：--runs runs31/zE50f13q_b1 runs31/zE50f13q_b2 ...
"""
import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCORE = os.path.join(HERE, "score_run.py")
VER = re.compile(r"^(\S+)\s+(PASS|FAIL|NA)\s+(.*)$")
TALLY = re.compile(r"判读：PASS=(\d+) FAIL=(\d+) 不计入\(NA\)=(\d+) / 共 (\d+) 份档案")
PDSCH = re.compile(r"PDSCH n=(\d+) med ([\d.]+) max ([\d.]+) 余量([+-][\d.]+)")
WORST = re.compile(r"最差余量 ([+-][\d.]+)µs")
GROUP = re.compile(r"⇒ PASS (\d+)/(\d+)：(.*)$")


def load_sibling(name):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, name + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def resolve_runs(a):
    """→ [(tag, rundir)]，顺序即轮序；目录不存在也照列（报告里写"缺档"）。"""
    out = []
    if a.runs:
        for r in a.runs:
            r = r.rstrip("/")
            out.append((os.path.basename(r), r))
    if a.root:
        for i in range(1, a.n + 1):
            tag = "%s%d" % (a.prefix, i)
            out.append((tag, os.path.join(a.root, tag)))
    return out


def run_score(dirs, need, clocks):
    cmd = [sys.executable, SCORE] + list(dirs) + ["--need", str(need)]
    if clocks:
        cmd += ["--clocks-csv", clocks]
    p = subprocess.run(cmd, capture_output=True, text=True)
    return p.returncode, p.stdout, p.stderr


def parse_score(out):
    """只读 score_run 的输出，不自己判：逐轮 verdict + 计数 + 最好那一组的指纹。"""
    rows, tally, groups = [], None, []
    for line in out.splitlines():
        g = GROUP.search(line.strip())
        if g:
            groups.append({"pass": int(g.group(1)), "need": int(g.group(2)),
                           "tags": g.group(3).strip(),
                           "fingerprint": line.strip().split("⇒ PASS")[0].strip()})
        m = TALLY.search(line)
        if m:
            tally = {"PASS": int(m.group(1)), "FAIL": int(m.group(2)),
                     "NA": int(m.group(3)), "total": int(m.group(4))}
            continue
        m = VER.match(line.strip())
        if m and m.group(2) in ("PASS", "FAIL", "NA"):
            d = PDSCH.search(m.group(3))
            w = WORST.search(m.group(3))
            rows.append({"tag": m.group(1), "verdict": m.group(2),
                         "pdsch_n": int(d.group(1)) if d else None,
                         "pdsch_med": float(d.group(2)) if d else None,
                         "pdsch_max": float(d.group(3)) if d else None,
                         "worst_margin": float(w.group(1)) if w else None,
                         "detail": m.group(3)})
    return rows, tally, groups


def tail_rates(a, new_dirs, arm_expected):
    """在册池 / 本批六轮 / 合并池 三份尾率读数（同一把尺，来自 k50_tail_rate 模块）。

    ⚠ 直接复用 `k50_tail_rate_1226.load_rounds`，**不自己解析 result.json** ——
    两边一旦各算各的，报告里的尾率与 `--cross-summary` 对账就会分叉（12-26 已踩过一次 15µs 的尺差）。
    """
    tr = load_sibling("k50_tail_rate_1226")
    res = {}
    pool_root = os.path.expanduser(a.pool_root)
    pool = tr.load_rounds(pool_root, a.k, a.budget, a.margin, a.drop)[0] \
        if os.path.isdir(pool_root) else []
    sel = [r for r in pool if r["arm"] == a.arm and r["shell"] == "own"]
    res["pool"] = tr.rate(sel, a.budget, a.margin, a.need)
    res["pool"]["fail_tags"] = [r["tag"] for r in sel if r["margin"] < a.margin]
    if new_dirs:
        root = os.path.dirname(os.path.abspath(new_dirs[0]).rstrip("/"))
        tags = {os.path.basename(d.rstrip("/")) for d in new_dirs}
        fresh = [r for r in tr.load_rounds(root, a.k, a.budget, a.margin, [])[0]
                 if r["tag"] in tags]
        unknown = sorted({r["tag"] for r in fresh if str(r["arm"]) != arm_expected})
        res["fresh"] = tr.rate(fresh, a.budget, a.margin, a.need)
        res["fresh_unknown_arm"] = unknown
        if fresh:
            res["merged"] = tr.rate(sel + fresh, a.budget, a.margin, a.need)
    return res


def probe_readings(runs):
    prw = load_sibling("probe_round_window_1226")
    out = []
    for tag, rd in runs:
        cand = [os.path.join(rd.rstrip("/") + "_probe1s", "window_probe1s.txt"),
                os.path.join(rd, "window_probe1s.txt")]
        path = next((c for c in cand if os.path.isfile(c)), None)
        if not path:
            out.append({"tag": tag, "found": False, "tried": cand})
            continue
        beats, bad, hdr = prw.parse(path)
        s = prw.summarize(beats, bad, hdr)
        s["tag"], s["found"] = tag, True
        s["probe_path"] = path
        out.append(s)
    return out


def tier(tally, rows, need):
    """预登记 §4 三档 —— 只有 score_run 的 PASS/FAIL/NA 计数能决定档位，本函数不重新判分。

    ⚠ 12‑26 自检抓到的坑：**FAIL=0 不等于六轮全过** —— 六轮全判 NA 时 FAIL 也是 0，
    照 nf==0 就落第一档等于把"档案不合格"读成"越线是单点扰动成立"。
    所以第一档必须是 `PASS == need 且 NA == 0`，第二档必须是"恰好一票 FAIL 且其余都真过了"。
    """
    if tally is None:
        return ("未完成", "判读行没抓到 ⇒ 判定脚本没跑成，**不给结论**", [])
    nf, na, npass = tally["FAIL"], tally["NA"], tally["PASS"]
    fail_tags = [r["tag"] for r in rows if r["verdict"] == "FAIL"]
    na_tags = [r["tag"] for r in rows if r["verdict"] == "NA"]
    lines = []
    if na:
        lines.append("有 %d 轮判 NA（既不进分子也不进分母）：%s ⇒ 坏的是**档案**不是性能，"
                     "先修档案再谈判读（§3：NA 累计 ≥2 轮 ⇒ 停跑）" % (na, " ".join(na_tags)))
    if nf >= 2:
        return ("%d 轮 FAIL" % nf,
                "预登记 §4 第三档：『单点扰动』**否证** ⇒ **停止窗口归因这条线**，"
                "回到结构（槽2/槽7 形状 + `fused_dl_rm_and_modulation` 的真实指令成本）。FAIL 轮：%s"
                % " ".join(fail_tags), lines)
    if na or npass + nf < need:
        return ("不给档",
                "**§4 判读表此刻不适用**：判成 PASS/FAIL 的只有 %d/%d 轮（PASS=%d FAIL=%d NA=%d）"
                "—— 第一档要求 %d 轮全 PASS 且无 NA，第二档要求恰好 1 票 FAIL 且其余真过。"
                "缺 NA 那几轮的档案（守卫/指纹/样本数）补回来之前，**不给任何档位的结论**。"
                % (npass + nf, need, npass, nf, na, need), lines)
    if nf == 0:
        return ("%d/%d PASS" % (npass, need),
                "预登记 §4 第一档：『越线是单点扰动』**成立**；自研壳累计口径按**本报告 §3 合并池实测**写，"
                "不抄预登记里那句预估数（两者不一致时在 README 说明差在哪）。证据交用户裁定是否升 K=50 "
                "—— **本脚本不宣布升档**。", lines)
    return ("恰 1 轮 FAIL",
            "预登记 §4 第二档：与在册合并后仍属单点级。**必须**去 `%s` 那一轮的探针档案找 `foreign>0`："
            "找到 ⇒ 记『外因（有观测）』；找不到 ⇒ 记『原因未定』。两种写法都**不作废**该轮。" % " ".join(fail_tags),
            lines + ["探针证据见 §2；那一轮若没有探针档案，就只能写『原因未定』，**不许写『干净』**。"])


def fmt_rate(name, s, need):
    if not s or not s.get("n"):
        return "%-6s 池为空（没有可算的轮）" % name
    ci = s["p_ci95"]
    ci_s = "n/a" if ci[0] is None else "%.1f%%~%.1f%%" % (100 * ci[0], 100 * ci[1])
    band = [x for x in s["all6"][1:] if x is not None]
    a6_s = "n/a" if len(band) < 2 else "%.0f%%~%.0f%%" % (100 * min(band), 100 * max(band))
    txt = ("%s n=%d 越线=%d p̂=%.1f%% [95%% %s] 最差余量=%+.1fµs 轮max中位=%.1f ⇒ P(%d 轮全过)=%.0f%% [%s]"
           % (name, s["n"], s["fails"], 100 * s["p_hat"], ci_s, s["worst_margin"],
              s["med_max"], need, 100 * s["all6"][0], a6_s))
    if s["fail_tags"]:
        txt += " 越线轮=" + " ".join(s["fail_tags"])
    return txt


def main():
    ap = argparse.ArgumentParser(description="安静窗六轮批次报告（判定转调 score_run.py）")
    ap.add_argument("--runs", nargs="*", default=[], help="轮次目录（显式清单）")
    ap.add_argument("--root", help="轮次所在目录（配 --prefix/--n 自动展开）")
    ap.add_argument("--prefix", default="zE50f13q_b")
    ap.add_argument("--n", type=int, default=6)
    ap.add_argument("--need", type=int, default=6)
    ap.add_argument("--arm", default="F13")
    ap.add_argument("--k", default="50")
    ap.add_argument("--budget", type=float, default=375.0)
    ap.add_argument("--margin", type=float, default=15.0)
    ap.add_argument("--drop", nargs="*", default=["zE50lk"])
    ap.add_argument("--pool-root", default=os.path.expanduser("~/wzong/workspace/airan/logs/spike1226"))
    ap.add_argument("--clocks-csv", default=None)
    ap.add_argument("--band-max", type=float, default=349.2,
                    help="在册 F13@K50 PDSCH max 带上沿（g5_baseline_f13_12r_1226.txt），仅用于观察者效应自查")
    ap.add_argument("--degrade", type=float, default=2.0, help="§5 观察者效应阈值 µs")
    ap.add_argument("--out", help="把 report.md / score_stdout.txt / readings.json 写到这里")
    a = ap.parse_args()

    runs = resolve_runs(a)
    if not runs:
        print("没给轮次（--runs 或 --root）"); return 2
    missing = [(t, d) for t, d in runs
               if not (os.path.isfile(os.path.join(d, "result.json"))
                       and os.path.isfile(os.path.join(d, "summary.txt")))]
    ready = [(t, d) for t, d in runs if (t, d) not in missing]

    L = ["# F13@K=%s 安静窗批次报告（预登记 `f13_k50_quiet_prereg_1226.md`）" % a.k, ""]
    L.append("- 轮次：共 %d 个（%s）；档案不全 %d 个%s"
             % (len(runs), " ".join(t for t, _ in runs), len(missing),
                ("：" + " ".join(t for t, _ in missing)) if missing else ""))
    L.append("- 判定权：**唯一**在 `score_run.py --need %d`（≥%.0fµs 余量 / 28·4·4·4 / 守卫 / 同指纹）；"
             "本脚本不重算余量、不改门槛、不作废任何轮。" % (a.need, a.margin))
    L.append("")

    rows, tally, groups, rc = [], None, [], None
    if ready:
        rc, sout, serr = run_score([d for _, d in ready], a.need, a.clocks_csv)
        rows, tally, groups = parse_score(sout)
        L.append("## 1 判定（score_run.py 原样输出）")
        L.append("```")
        L.append(sout.rstrip())
        if serr.strip():
            L.append("--- stderr ---")
            L.append(serr.rstrip())
        L.append("rc=%d（0 = 同一指纹凑够 %d 轮 PASS）" % (rc, a.need))
        L.append("```")
        if missing:
            L.append("⚠ 上面只判了 %d 个有档案的轮；**批次未完成 ⇒ §4 判读表此刻不适用**。" % len(ready))
    else:
        L.append("## 1 判定"); L.append("六轮档案都没出来 —— 未开判。")
    L.append("")

    probes = probe_readings(runs)
    L.append("## 2 窗内探针（**只记录不判分**，不得据此作废任何轮）")
    for p in probes:
        if not p.get("found"):
            L.append("- `%s`：找不到探针档案（试过 %s）⇒ 没有观测就只能写**原因未定**"
                     % (p["tag"], ", ".join(p["tried"])))
            continue
        L.append("- `%s`：拍数=%s 跨度=%ss foreign>0 的拍=%s（约 %ss；**其中量测中段 %s / 轮尾 %ss 内 %s**）；"
                 "NVML 查询失败=%s 拍；SM med=%s MHz；load5 med/max=%s/%s"
                 % (p["tag"], p.get("probe_beats"), p.get("span_s"), p.get("foreign_beats"),
                    p.get("foreign_seconds"), p.get("foreign_beats_body"),
                    p.get("tail_window_s"), p.get("foreign_beats_tail"), p.get("apps_ok0_beats"),
                    (p.get("sm_mhz") or {}).get("med"), (p.get("load5") or {}).get("med"),
                    (p.get("load5") or {}).get("max")))
        for q in (p.get("foreign_procs") or [])[:5]:
            L.append("    · 外部进程 `%s` 拍到 %d 次 %s→%s%s%s"
                     % (q["proc"], q["beats"], q["first"], q["last"],
                        "［只在轮尾］" if q.get("in_tail_only") else "",
                        "［/proc 已消失 ⇒ 归属未定，先排除自家退场残留］" if q.get("cmdline_gone") else ""))
        # 预登记 §4 第二档要的是"量测中段真出现过外部进程"。轮尾残留（自家退场）不算，
        # 见 fork opt/notes/probe_foreign_tail_artifact_1226.md（12-26 三轮实测对过现行）。
        if p.get("foreign_beats") and not p.get("foreign_beats_body"):
            L.append("    ⇒ **量测中段 foreign=0**：上面全部落在收摊前的轮尾、且进程名读成 `?`"
                     "（那一拍 `/proc/<pid>` 已消失）= 自家 bench/measure.py 退场残留；"
                     "**不能**据此写『外因（有观测）』。")
    L.append("- ⚠ `result.json` 没有逐样本绝对时间戳 ⇒ 只能说『这扇窗内出现过』，**不能**指到越线那一帧。")
    L.append("")

    L.append("## 3 尾率（读数不是判分）")
    tr = {}
    try:
        tr = tail_rates(a, [d for _, d in ready], a.arm)
        for key in ("pool", "fresh", "merged"):
            if key not in tr:
                continue
            L.append("- " + fmt_rate(key, tr.get(key), a.need))
        if tr.get("fresh_unknown_arm"):
            L.append("- ⚠ 本批里有轮次的臂认不出或不是 %s：%s ⇒ 先核对 `so_attr` 再引用尾率"
                     % (a.arm, " ".join(tr["fresh_unknown_arm"])))
        L.append("- ⚠ 轮间独立性未证 ⇒ `(1−p)^N` 只是近似；n 很小 ⇒ 区间比点估计有用。")
    except Exception as e:                                      # noqa: BLE001
        L.append("- 尾率算不动：%s（不影响 §1 判定）" % e)
    L.append("")

    obs = [r for r in rows if r.get("pdsch_max") and r["pdsch_max"] > a.band_max + a.degrade]
    L.append("## 4 观察者效应自查（§5 最后一条，只提示不作废）")
    if obs:
        L.append("⚠ 探针扰动可疑：%s 的 PDSCH max 高出在册带上沿 %.1fµs 两微米以上 ⇒ **结论里加这一行**，"
                 "但判读仍按 §4。" % (" ".join(r["tag"] for r in obs), a.band_max))
    else:
        L.append("没有轮次的 PDSCH max 超出在册带 [~%.1f] +%.1fµs ⇒ 没看到观察者效应。" % (a.band_max, a.degrade))
    L.append("")

    L.append("## 5 判读（预登记 §4 出数前定死，事后不得改）")
    final = None
    if ready and len(ready) == len(runs) and tally:
        v, c, extra = tier(tally, rows, a.need)
        final = v
        L.append("- 档位：**%s**（PASS=%s FAIL=%s NA=%s）"
                 % (v, tally["PASS"], tally["FAIL"], tally["NA"]))
        if v == "不给档":
            L.append("- 判读行照抄（判定权不在本脚本）：见 §1。")
        L.append("- 结论只能这么写：%s" % c)
        for x in extra:
            L.append("- " + x)
        if groups:
            g = groups[0]
            L.append("- 指纹分组：PASS %d/%d ⇒ %s" % (g["pass"], g["need"], g["tags"]))
            L.append("  `%s`" % g["fingerprint"])
    else:
        L.append("- **暂不适用**：六轮没齐或判读行没抓到。跑满再判（§3：跑满不收摊）。")
    L.append("")
    L.append("## 6 边界（每次都要带着）")
    L.append("- 不据此宣布 K=50 已达成：**升档 = 用户裁定**，交付档仍是 **K=49 boost + 臂 F13**。")
    L.append("- 不宣布 GitHub CI 通过（Actions 至今查不到 run/status 记录）。")
    L.append("- 探针与尾率都是**读数**；作废已归档轮 = 换判据 = 另写预登记。")

    report = "\n".join(L) + "\n"
    print(report)
    if a.out:
        os.makedirs(a.out, exist_ok=True)
        with open(os.path.join(a.out, "report.md"), "w", encoding="utf-8") as fp:
            fp.write(report)
        if ready:
            with open(os.path.join(a.out, "score_stdout.txt"), "w", encoding="utf-8") as fp:
                fp.write(sout + "\n--- stderr ---\n" + serr + "\nrc=%d\n" % rc)
        with open(os.path.join(a.out, "readings.json"), "w", encoding="utf-8") as fp:
            json.dump({"runs": [{"tag": t, "dir": d} for t, d in runs],
                       "rows": rows, "tally": tally, "groups": groups,
                       "probes": probes, "tail": {k: v for k, v in tr.items() if k != "fresh_recs"},
                       "observer_flag": [r["tag"] for r in obs]}, fp, ensure_ascii=False, indent=1)
        print("已写入 %s" % a.out)
    # 退出码 0 只留给"批次齐了且 §4 第一档"这一种情形：
    # 缺档 / 有 NA / 有 FAIL / 不给档 —— 一律非 0，免得脚本被串进流水线时把废批次读成绿灯。
    good = (final is not None and final.endswith("PASS") and not missing
            and tally and not tally["FAIL"] and not tally["NA"])
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
