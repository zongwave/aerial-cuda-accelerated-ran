#!/usr/bin/env python3
"""probe_round_window_1226.py —— 把 §5.5.70 那件窗内 1s 探针档案**读成人能引用的一段话**。

为什么要有它（预登记 `f13_k50_quiet_prereg_1226.md` §4 那一档）：
  "恰 1 轮 FAIL ⇒ 必须去该轮探针档案里找外部 CUDA 进程的证据；找到记'外因（有观测）'，
   找不到记'原因未定'" —— 这句话要能被机器复算，否则又变回"开发者自己能解释结果"。

⚠ 三个必须写在结论里的限制（本工具刻意不越界）：
  1) `result.json` 里**没有逐样本绝对时间戳**（只有 28 个 PDSCH 时长）⇒ 只能说"这扇窗内出现过 X"，
     **不能**指到"越线那一帧就是那一拍"。时间分辨率到此为止。
  2) `apps_ok=0` 的拍 = NVML 那次查询失败 ⇒ **没查到 ≠ 干净**，那些拍要从 foreign=0 的证据里剔掉。
  3) **只读不判分**：本工具不产 PASS/FAIL，也不改任何在册判定（作废 = 换判据 = 另写预登记）。

用法：
    python3 opt/scripts/probe_round_window_1226.py --rundir runs31/zE50f13q_b1
    python3 opt/scripts/probe_round_window_1226.py --probe <文件或目录> [--json out.json]
探针档案缺省找 `<rundir>_probe1s/window_probe1s.txt`（编排脚本的旁挂位置），再退到 `<rundir>/window_probe1s.txt`。
"""
import argparse
import json
import os
import re
import sys

LINE = re.compile(
    r"^(?P<hms>\d{2}:\d{2}:\d{2}\.\d{3}) (?P<ms>\d+) load5=(?P<load>[\d.]+|-|\?)"
    r" util=(?P<util>-?\d+) sm=(?P<sm>-?\d+) mem=(?P<mem>-?\d+)"
    r" self=(?P<self>-?\d+) foreign=(?P<fg>-?\d+) apps_ok=(?P<ok>[01])"
    r"(?: fapps=\[(?P<fapps>[^\]]*)\])?(?: err=(?P<err>\S+))?\s*$")
HDR_START = re.compile(r"start=(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z)")


def pct(vals, p):
    if not vals:
        return None
    s = sorted(vals)
    return s[min(len(s) - 1, int(p * (len(s) - 1)))]


def parse(path):
    beats, bad, hdr = [], [], {}
    with open(path, encoding="utf-8", errors="replace") as fp:
        for raw in fp:
            line = raw.rstrip("\n")
            if line.startswith("#"):
                m = HDR_START.search(line)
                if m:
                    hdr["start"] = m.group(1)
                if line.startswith("# end="):
                    hdr["end_line"] = line[2:]
                continue
            if not line.strip():
                continue
            m = LINE.match(line)
            if not m:
                bad.append(line[:120])
                continue
            d = m.groupdict()
            d["ms"] = int(d["ms"])
            for k in ("util", "sm", "mem", "self", "fg", "ok"):
                d[k] = int(d[k])
            d["load"] = float(d["load"]) if re.match(r"^[\d.]+$", d["load"]) else None
            d["fapps"] = [t for t in (d["fapps"] or "").split(" ") if t]
            beats.append(d)
    return beats, bad, hdr


def summarize(beats, bad, hdr, tail_s=15.0):
    n = len(beats)
    out = {"probe_beats": n, "unparsed_lines": len(bad),
           "probe_start": hdr.get("start"), "probe_end_line": hdr.get("end_line", ""),
           "tail_window_s": tail_s}
    if not n:
        out["note"] = "档案里没有可解析的拍 ⇒ 探针没跑或格式变了，别引用"
        return out
    ms = [b["ms"] for b in beats]
    out["span_s"] = round((ms[-1] - ms[0]) / 1000.0, 1)
    gaps = [(ms[i + 1] - ms[i]) / 1000.0 for i in range(n - 1)]
    out["interval_med_s"] = round(pct(gaps, 0.5), 2) if gaps else None
    out["interval_p90_s"] = round(pct(gaps, 0.9), 2) if gaps else None
    out["beat_gap_gt_5s"] = sum(1 for g in gaps if g > 5)
    no_ok = [b for b in beats if b["ok"] == 0]
    out["apps_ok0_beats"] = len(no_ok)                       # 没查到 ≠ 干净
    usable = [b for b in beats if b["ok"] == 1]
    fg = [b for b in usable if b["fg"] > 0]
    out["foreign_beats"] = len(fg)
    # 折算成"秒"用**实测节拍**而不是标称 1s（档案尾部那行自己就承认可能比标称慢）
    out["foreign_seconds"] = round(len(fg) * (out["interval_med_s"] or 1.0), 1)
    # ── 轮尾那几拍单独算。12-26 安静窗三轮实测：foreign>0 **全部**落在收摊前 2~4 拍，
    #    条目形态 `pid:286:?` / `pid:484:?` —— /proc 已没了 ⇒ 是自家 bench 与 measure.py 退场时
    #    NVML 计算进程表里的残留，不是外部扰动。把它和"量测中段"混成一个 foreign_beats，
    #    就会把"我们自己在收摊"读成"卡上来过别人"，那正是预登记 §4 第二档最容易签错的一栏。
    tail_lo = ms[-1] - int(tail_s * 1000) + 1     # +1：让 --tail-s 0 真的等于\"没有轮尾\"（否则最后一拍永远算轮尾）
    fg_body = [b for b in fg if b["ms"] < tail_lo]
    out["foreign_beats_body"] = len(fg_body)          # 要论证"窗里没有别人"，只能引用这一栏
    out["foreign_beats_tail"] = len(fg) - len(fg_body)
    uniq = {}
    for b in fg:
        for t in b["fapps"]:
            uniq.setdefault(t, [b["hms"], b["hms"], 0, b["ms"] >= tail_lo])
            uniq[t][1] = b["hms"]
            uniq[t][2] += 1
            uniq[t][3] = uniq[t][3] and b["ms"] >= tail_lo
    out["foreign_procs"] = [{"proc": k, "first": v[0], "last": v[1], "beats": v[2],
                             "in_tail_only": v[3],
                             # 进程名读成 "?" = 那一拍 /proc/<pid> 已经没了（cmdline 读不到）
                             # ⇒ 归属未定，按"外部进程"引用之前必须先排除自家退场残留
                             "cmdline_gone": k.split(":")[-1] == "?"}
                            for k, v in sorted(uniq.items(), key=lambda kv: -kv[1][2])]
    out["self_beats"] = sum(1 for b in usable if b["self"] > 0)
    ld = [b["load"] for b in beats if b["load"] is not None]
    out["load5"] = {"n": len(ld), "min": min(ld) if ld else None,
                    "med": pct(ld, 0.5), "p90": pct(ld, 0.9), "max": max(ld) if ld else None}
    sm = [b["sm"] for b in beats if b["sm"] > 0]
    out["sm_mhz"] = {"n": len(sm), "min": min(sm) if sm else None, "p05": pct(sm, 0.05),
                     "med": pct(sm, 0.5), "p90": pct(sm, 0.9), "max": max(sm) if sm else None,
                     "beats_below_2400": sum(1 for v in sm if v < 2400)}
    ut = [b["util"] for b in beats if b["util"] >= 0]
    out["util_gt0_frac"] = round(sum(1 for v in ut if v > 0) / len(ut), 3) if ut else None
    return out


def render(r):
    L = ["# 窗内探针读数（**只读不判分**）"]
    if not r.get("probe_beats"):
        L.append("没有可解析的拍：%s" % r.get("note", ""))
        return "\n".join(L)
    L.append("拍数=%d 跨度=%.1fs 实际节拍 med=%ss p90=%ss（>5s 的断档 %d 处）"
             % (r["probe_beats"], r["span_s"], r["interval_med_s"], r["interval_p90_s"], r["beat_gap_gt_5s"]))
    L.append("NVML 查询失败的拍=%d（**这些拍不能当 foreign=0 用**）；不可解析行=%d"
             % (r["apps_ok0_beats"], r["unparsed_lines"]))
    L.append("foreign>0 的拍=%d（约 %.1fs）——**其中量测中段 %d 拍 / 轮尾 %.0fs 内 %d 拍**；self>0 的拍=%d"
             % (r["foreign_beats"], r["foreign_seconds"], r["foreign_beats_body"],
                r["tail_window_s"], r["foreign_beats_tail"], r["self_beats"]))
    for p in r["foreign_procs"][:8]:
        L.append("  · %-24s 拍到 %d 次  %s→%s%s%s"
                 % (p["proc"], p["beats"], p["first"], p["last"],
                    "  ［只在轮尾］" if p["in_tail_only"] else "",
                    "  ［/proc 已消失 ⇒ 归属未定，先排除自家退场残留］" if p["cmdline_gone"] else ""))
    if not r["foreign_procs"]:
        L.append("  · 本窗**没有**观测到挂在目标卡上的外部计算进程")
    elif not r["foreign_beats_body"]:
        L.append("  ⇒ **量测中段没有 foreign**：上面这些全落在收摊前的轮尾，形态是 /proc 已消失的残留条目"
                 "（12-26 实测：安静窗三轮里 foreign 全是这个形状 = 自家 bench/measure.py 退场）。"
                 "**不能**据此写『外因（有观测）』。")
    ld, sm = r["load5"], r["sm_mhz"]
    L.append("load5 min/med/p90/max = %s/%s/%s/%s（整机 128 核口径，不是目标卡口径）"
             % (ld["min"], ld["med"], ld["p90"], ld["max"]))
    L.append("SM 时钟 min/p05/med/p90/max = %s/%s/%s/%s/%s MHz；<2400MHz 的拍=%d（boost 口径的自证）"
             % (sm["min"], sm["p05"], sm["med"], sm["p90"], sm["max"], sm["beats_below_2400"]))
    L.append("util>0 占比=%s" % r["util_gt0_frac"])
    L.append("⚠ 时间分辨率到此为止：`result.json` 没有逐样本绝对时间戳 ⇒ 只能说"
             "『这扇窗内出现过上面这些』，**不能**指到越线那一帧。")
    return "\n".join(L)


def main():
    ap = argparse.ArgumentParser(description="读窗内探针档案（不判分）")
    ap.add_argument("--rundir", help="轮次目录；按 <rundir>_probe1s/ 再 <rundir>/ 找档案")
    ap.add_argument("--probe", help="直接给探针文件或目录")
    ap.add_argument("--json", dest="js", help="同时把读数写成 JSON")
    ap.add_argument("--tail-s", type=float, default=15.0,
                    help="窗尾多少秒算『收摊区』（该区条目不进 foreign_beats_body）；缺省 15s")
    a = ap.parse_args()
    cand = []
    if a.probe:
        cand += [a.probe if os.path.isfile(a.probe) else os.path.join(a.probe, "window_probe1s.txt")]
    if a.rundir:
        rd = a.rundir.rstrip("/")
        cand += [os.path.join(rd + "_probe1s", "window_probe1s.txt"),     # 编排脚本的旁挂位置（§5）
                 os.path.join(rd, "window_probe1s.txt")]                  # 手挂进 rundir 的老写法
    path = next((c for c in cand if os.path.isfile(c)), None)
    if not path:
        print("rc=2 找不到探针档案，找过的路径：\n  " + "\n  ".join(cand))
        print("⇒ 那一轮要么没挂探针，要么探针没起来。**没有观测就写'原因未定'，不许写'干净'。**")
        return 2
    beats, bad, hdr = parse(path)
    r = summarize(beats, bad, hdr, a.tail_s)
    r["probe_path"] = path
    print(render(r))
    print("档案：%s" % path)
    if a.js:
        with open(a.js, "w", encoding="utf-8") as fp:
            json.dump(r, fp, ensure_ascii=False, indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
