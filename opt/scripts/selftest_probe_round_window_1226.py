#!/usr/bin/env python3
"""selftest_probe_round_window_1226.py —— 给 probe_round_window_1226.py 做离线自检。
全部是**合成探针档案**，**不是 GPU 实测**。跑法： python3 opt/scripts/selftest_probe_round_window_1226.py
"""
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import probe_round_window_1226 as Q                                    # noqa: E402

CASES = []


def case(name, want, got):
    CASES.append((name, want == got, "want=%r got=%r" % (want, got)))


def beat(hms, ms, load="12.30", util=0, sm=2520, mem=17000, ns=2, nf=0, ok=1, fapps="", err=""):
    s = ("%s %d load5=%s util=%d sm=%d mem=%d self=%d foreign=%d apps_ok=%d" % (hms, ms, load, util, sm, mem, ns, nf, ok))
    if fapps:
        s += " fapps=[%s]" % fapps
    if err:
        s += " err=%s" % err
    return s


HDR = ("# inwindow_probe1226 gpu=4 uuid=GPU-98ff209b interval_s=1.0 self_mark='/home/ft/wzong/workspace/airan'"
       " start=2026-12-26T18:45:20Z host=aic31\n"
       "# self=… / foreign=…\n# ⚠ 只记录不判分…\n")


def run(tmp, body, name="window_probe1s.txt"):
    p = os.path.join(tmp, name)
    with open(p, "w", encoding="utf-8") as f:
        f.write(HDR + body)
    return p


with tempfile.TemporaryDirectory() as td:
    # ── 1) 干净窗 ────────────────────────────────────────────────────────────
    p = run(td, "".join(beat("18:45:%02d.000" % i, 1798310720000 + i * 1000) + "\n" for i in range(10))
            + "# end=2026-12-26T18:46:50Z n=10 每拍耗时 med=280ms p90=310ms\n", "clean.txt")
    b, bad, h = Q.parse(p)
    r = Q.summarize(b, bad, h)
    case("干净窗：拍数", 10, r["probe_beats"])
    case("干净窗：foreign 拍", 0, r["foreign_beats"])
    case("干净窗：外部进程清单为空", [], r["foreign_procs"])
    case("表头 start= 被抓到", "2026-12-26T18:45:20Z", r["probe_start"])
    case("实测节拍 med≈1s", 1.0, r["interval_med_s"])
    case("跨度", 9.0, r["span_s"])
    case("尾行的每拍耗时留在读数里（不解析、只留原文）", True, "每拍耗时" in r["probe_end_line"])
    txt = Q.render(r)
    case("读数文本里没有 PASS/FAIL（不判分自证）", True, ("PASS" not in txt and "FAIL" not in txt))
    case("读数文本带上时间分辨率声明", True, "指到越线那一帧" in txt)

    # ── 2) 有外部 CUDA 进程 ──────────────────────────────────────────────────
    body = (beat("18:45:00.000", 1798310700000) + "\n"
            + beat("18:45:01.000", 1798310701000, nf=1, fapps="9911:512:python3") + "\n"
            + beat("18:45:02.000", 1798310702000, nf=1, fapps="9911:512:python3") + "\n"
            + beat("18:45:03.000", 1798310703000, util=37, sm=2380, nf=2, fapps="9911:512:python3 9912:64:vllm") + "\n")
    p = run(td, body, "fg.txt")
    b, bad, h = Q.parse(p)
    r = Q.summarize(b, bad, h)
    case("有外部进程：foreign 拍", 3, r["foreign_beats"])
    case("有外部进程：折算秒数按实测节拍", 3.0, r["foreign_seconds"])
    case("外部进程按出现次数排序，第一是那个 python3", "9911:512:python3", r["foreign_procs"][0]["proc"])
    case("同一枚进程聚合成一行", 3, r["foreign_procs"][0]["beats"])
    case("首末时间", ("18:45:01.000", "18:45:03.000"),
         (r["foreign_procs"][0]["first"], r["foreign_procs"][0]["last"]))
    case("时钟下沉计数（<2400MHz）", 1, r["sm_mhz"]["beats_below_2400"])
    case("util>0 占比", 0.25, r["util_gt0_frac"])

    # ── 3) NVML 查询失败那一拍不能当"干净" ──────────────────────────────────
    p = run(td, beat("18:45:00.000", 1798310700000, ns=0, nf=0, ok=0, fapps="", err="procs:NVMLError()") + "\n"
            + beat("18:45:01.000", 1798310701000, load="?") + "\n", "nook.txt")
    b, bad, h = Q.parse(p)
    r = Q.summarize(b, bad, h)
    case("查询失败的拍单独计数", 1, r["apps_ok0_beats"])
    case("查询失败的拍不计入 foreign（没查到 ≠ 干净）", 0, r["foreign_beats"])
    case("err= 尾巴不影响解析", 0, r["unparsed_lines"])
    case("load5='?' 那拍被剔出负载统计", 1, r["load5"]["n"])

    # ── 4) 断档 / 脏行 ──────────────────────────────────────────────────────
    p = run(td, beat("18:45:00.000", 1798310700000) + "\n" + "totally not a beat\n"
            + beat("18:45:12.000", 1798310712000) + "\n", "gap.txt")
    b, bad, h = Q.parse(p)
    r = Q.summarize(b, bad, h)
    case("脏行只计数不掺进拍里", 2, r["probe_beats"])
    case("脏行进 unparsed 计数", 1, r["unparsed_lines"])
    case(">5s 的断档被抓出来", 1, r["beat_gap_gt_5s"])
    case("断档后实测节拍不再等于 1s", 12.0, r["interval_med_s"])

    # ── 5) CLI：找不到档案 ⇒ rc=2 且话术是"原因未定"，不是"干净" ────────────
    r2 = subprocess.run([sys.executable, os.path.join(HERE, "probe_round_window_1226.py"),
                         "--rundir", os.path.join(td, "nope")], capture_output=True, text=True)
    case("缺档案 rc=2", 2, r2.returncode)
    case("缺档案时改口成'原因未定'而不是给一段读数", True,
         "原因未定" in r2.stdout and "拍数=" not in r2.stdout and r2.stdout.count("干净") <= 1)

    # ── 6) CLI：旁挂位置与老写法都能自动找到 ────────────────────────────────
    rd = os.path.join(td, "zE50f13q_b9")
    os.makedirs(rd)
    side = os.path.join(td, "zE50f13q_b9_probe1s")
    os.makedirs(side)
    with open(os.path.join(side, "window_probe1s.txt"), "w", encoding="utf-8") as f:
        f.write(HDR + beat("18:45:00.000", 1798310700000) + "\n")
    jf = os.path.join(td, "out.json")
    r3 = subprocess.run([sys.executable, os.path.join(HERE, "probe_round_window_1226.py"),
                         "--rundir", rd, "--json", jf], capture_output=True, text=True)
    case("旁挂位置 <rundir>_probe1s/ 被自动找到 ⇒ rc=0", 0, r3.returncode)
    case("--json 写出来了", True, os.path.isfile(jf))
    if os.path.isfile(jf):
        with open(jf, encoding="utf-8") as f:
            case("JSON 里的拍数", 1, json.load(f)["probe_beats"])
    os.rename(os.path.join(side, "window_probe1s.txt"), os.path.join(rd, "window_probe1s.txt"))
    r4 = subprocess.run([sys.executable, os.path.join(HERE, "probe_round_window_1226.py"),
                         "--rundir", rd], capture_output=True, text=True)
    case("老写法（探针写在 rundir 里）也认", 0, r4.returncode)

ok = sum(1 for _, o, _ in CASES if o)
for n, o, why in CASES:
    print("  %s %s%s" % ("✓" if o else "✗", n, "" if o else "  " + why))
print("selftest_probe_round_window_1226: PASS=%d FAIL=%d" % (ok, len(CASES) - ok))
sys.exit(0 if ok == len(CASES) else 1)
