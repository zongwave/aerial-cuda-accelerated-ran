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


def beat(hms, ms, load="12.30", util=0, sm=2520, mem=17000, ns=2, nf=0, ok=1, fapps="", err="",
         fmeta="", stale=None, sapps=""):
    """拍行拼装器。字段顺序**必须**与探针写出的顺序一致：fapps → fmeta → stale → sapps → err。"""
    s = ("%s %d load5=%s util=%d sm=%d mem=%d self=%d foreign=%d apps_ok=%d" % (hms, ms, load, util, sm, mem, ns, nf, ok))
    if fapps:
        s += " fapps=[%s]" % fapps
    if fmeta:
        s += " fmeta=[%s]" % fmeta
    if stale is not None:
        s += " stale=%d" % stale
    if sapps:
        s += " sapps=[%s]" % sapps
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


# ── 8) 轮尾 vs 量测中段（12-26 安静窗实测形状：foreign 全在收摊前，且 /proc 已消失）──
with tempfile.TemporaryDirectory() as td2:
    def w(name, lines):
        pp = os.path.join(td2, name)
        with open(pp, "w", encoding="utf-8") as f:
            f.write(HDR + lines)
        return pp

    base = 1798310700000
    tail_only = "".join(
        beat("18:%02d:%02d.000" % (i // 60, i % 60), base + i * 1000,
             ns=(0 if i >= 27 else 1), nf=(1 if i >= 27 else 0), fapps=("10313:286:?" if i >= 27 else "")) + "\n"
        for i in range(30))
    r = Q.summarize(*Q.parse(w("tail_only.txt", tail_only))[:1],
                    *Q.parse(w("tail_only.txt", tail_only))[1:])
    case("轮尾 foreign：总拍", 3, r["foreign_beats"])
    case("轮尾 foreign：量测中段 = 0（引用只能引用这一栏）", 0, r["foreign_beats_body"])
    case("轮尾 foreign：轮尾 = 3", 3, r["foreign_beats_tail"])
    case("轮尾条目标成 in_tail_only", True, r["foreign_procs"][0]["in_tail_only"])
    case("名字读成 ? ⇒ 标 cmdline_gone（归属未定）", True, r["foreign_procs"][0]["cmdline_gone"])
    case("body=0 时读数必须拦住『外因（有观测）』这种写法", True, "量测中段没有 foreign" in Q.render(r))

    mid = "".join(
        beat("18:%02d:%02d.000" % (i // 60, i % 60), base + i * 1000,
             ns=(0 if i == 5 else 1), nf=(1 if i == 5 else 0), fapps=("4242:1024:other_app" if i == 5 else "")) + "\n"
        for i in range(30))
    bb, bd, hh = Q.parse(w("mid.txt", mid))
    r2 = Q.summarize(bb, bd, hh)
    case("中段 foreign：计入 body（这才叫观测到外部进程）", 1, r2["foreign_beats_body"])
    case("中段 foreign：不算轮尾", 0, r2["foreign_beats_tail"])
    case("中段条目 in_tail_only=False", False, r2["foreign_procs"][0]["in_tail_only"])
    case("名字读得到 ⇒ cmdline_gone=False", False, r2["foreign_procs"][0]["cmdline_gone"])
    case("body>0 时不许出现『中段没有 foreign』那句", False, "量测中段没有 foreign" in Q.render(r2))

    r5 = subprocess.run([sys.executable, os.path.join(HERE, "probe_round_window_1226.py"),
                         "--probe", os.path.join(td2, "tail_only.txt"), "--tail-s", "0",
                         "--json", os.path.join(td2, "t0.json")], capture_output=True, text=True)
    case("--tail-s 0 这条旋钮能用 ⇒ rc=0", 0, r5.returncode)
    with open(os.path.join(td2, "t0.json"), encoding="utf-8") as f:
        case("--tail-s 0 ⇒ 轮尾那三拍全落进 body（说明旋钮真的在动）", 3, json.load(f)["foreign_beats_body"])
    r6 = subprocess.run([sys.executable, os.path.join(HERE, "probe_round_window_1226.py"),
                         "--probe", os.path.join(td2, "mid.txt"), "--tail-s", "60",
                         "--json", os.path.join(td2, "t60.json")], capture_output=True, text=True)
    with open(os.path.join(td2, "t60.json"), encoding="utf-8") as f:
        case("--tail-s 60 ⇒ 整窗都算轮尾 ⇒ body 归 0（旋钮反向也灵）", 0, json.load(f)["foreign_beats_body"])
    case("读数里写了轮尾口径是多少秒", True, "轮尾 15s 内" in Q.render(Q.summarize(*Q.parse(os.path.join(td2, "tail_only.txt")))))


    # ── 4) 新探针口径：stale（退场竞态二次确认）+ fmeta（ppid/年龄归属）───────
    td3 = tempfile.mkdtemp()

    def w3(lines, tmp):
        pp = os.path.join(tmp, "window_probe1s.txt")
        with open(pp, "w", encoding="utf-8") as f:
            f.write(HDR + lines)
        return pp

    base3 = 1798310800000
    # 前 20 拍干净；第 28~30 拍（轮尾）出现 pid 9999 但 /proc 已消失，探针二次确认它已不在表里 ⇒ stale
    newfmt = "".join(
        beat("19:%02d:%02d.000" % (i // 60, i % 60), base3 + i * 1000,
             ns=(0 if i >= 27 else 1),
             nf=0, stale=(1 if i >= 27 else 0), sapps=("9999:286" if i >= 27 else "")) + "\n"
        for i in range(30))
    bb3, bd3, hh3 = Q.parse(w3(newfmt, td3))
    r3 = Q.summarize(bb3, bd3, hh3)
    case("新格式行能被解析（不落到不可解析行）", 0, r3["unparsed_lines"])
    case("新探针 ⇒ probe_stale_support=True", True, r3["probe_stale_support"])
    case("stale 拍计数", 3, r3["stale_beats"])
    case("stale 条目原样列出（供人事后核）", ["9999:286"], r3["stale_entries"])
    case("二次确认剔干净后 foreign=0（退场竞态不再是外部进程）", 0, r3["foreign_beats"])
    case("读数里写明这些已被剔出 foreign", True, "已把 foreign 剔干净" in Q.render(r3))
    # 旧格式（无 stale 栏）必须照旧能读，且不许冒充新口径
    oldfmt = "".join(beat("19:%02d:%02d.000" % (i // 60, i % 60), base3 + i * 1000) + "\n" for i in range(10))
    ro = Q.summarize(*Q.parse(w3(oldfmt, td3))[:1], *Q.parse(w3(oldfmt, td3))[1:])
    case("旧探针档案照旧可解析", 10, ro["probe_beats"])
    case("旧探针 ⇒ probe_stale_support=False", False, ro["probe_stale_support"])
    case("旧探针的读数要声明退场竞态没剔除", True, "旧探针" in Q.render(ro))
    # fmeta：窗内出生的外部进程（年龄 3s，出现在第 20 拍 ⇒ 出生晚于窗开）
    fm = "".join(
        beat("19:%02d:%02d.000" % (i // 60, i % 60), base3 + i * 1000,
             ns=(0 if i == 20 else 1), nf=(1 if i == 20 else 0),
             fapps=("4242:1024:other_app" if i == 20 else ""),
             fmeta=("4242:1:3.0" if i == 20 else ""), stale=0) + "\n"
        for i in range(30))
    rf = Q.summarize(*Q.parse(w3(fm, td3))[:1], *Q.parse(w3(fm, td3))[1:])
    case("fmeta 的 ppid 被抓到", 1, rf["foreign_procs"][0]["ppid"])
    case("fmeta 的年龄被抓到", 3.0, rf["foreign_procs"][0]["age_s"])
    case("年龄 < 该拍距窗开的秒数 ⇒ 判定窗内出生", True, rf["foreign_procs"][0]["born_after_probe_start"])
    case("读数里带上 ppid/年龄归属线索", True, "窗内出生" in Q.render(rf))
    # fmeta：窗开前就在的常驻进程（年龄 100000s，出现在第 5 拍）
    fm2 = "".join(
        beat("19:%02d:%02d.000" % (i // 60, i % 60), base3 + i * 1000,
             ns=(0 if i == 5 else 1), nf=(1 if i == 5 else 0),
             fapps=("777:512:otherd" if i == 5 else ""),
             fmeta=("777:1:100000.0" if i == 5 else ""), stale=0) + "\n"
        for i in range(30))
    rf2 = Q.summarize(*Q.parse(w3(fm2, td3))[:1], *Q.parse(w3(fm2, td3))[1:])
    case("年龄远大于窗龄 ⇒ 窗开前就在（常驻，不是本轮招来的）", False, rf2["foreign_procs"][0]["born_after_probe_start"])

    # 短窗 + 名字读得得到：body=0 只是口径后果，**不许**被写成"退场残留/窗内干净"
    short = "".join(beat("20:00:%02d.000" % i, base3 + i * 1000, ns=0, nf=1,
                         fapps="10296:39938:vllm_worker", fmeta="10296:9797:5155236.8", stale=0) + "\n"
                    for i in range(4))
    rs = Q.summarize(*Q.parse(w3(short, td3))[:1], *Q.parse(w3(short, td3))[1:])
    case("短窗全程落轮尾 ⇒ body=0", 0, rs["foreign_beats_body"])
    case("但名字读得到 ⇒ 不许标 cmdline_gone", False, rs["foreign_procs"][0]["cmdline_gone"])
    case("读数不许把它说成 /proc 消失的残留", False, "残留条目" in Q.render(rs))
    case("读数改为声明 body=0 只是短窗口径后果", True, "不能" in Q.render(rs) and "窗内干净" in Q.render(rs))
    case("常驻进程（年龄巨大）判为窗开前就在", False, rs["foreign_procs"][0]["born_after_probe_start"])
    case("stale=0 命中时读数不谎称剔除了什么", True, "0 命中" in Q.render(rs))

ok = sum(1 for _, o, _ in CASES if o)
for n, o, why in CASES:
    print("  %s %s%s" % ("✓" if o else "✗", n, "" if o else "  " + why))
print("selftest_probe_round_window_1226: PASS=%d FAIL=%d" % (ok, len(CASES) - ok))
sys.exit(0 if ok == len(CASES) else 1)
