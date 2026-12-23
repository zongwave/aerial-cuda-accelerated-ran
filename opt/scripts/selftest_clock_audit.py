#!/usr/bin/env python3
"""selftest_clock_audit.py —— clock_audit_1223.py 的合成档案自检（**不是 GPU 实测**）。

为什么要有：核账工具本身判错方向比没有更糟——如果它把"自述锁 1980、实测 2520"这种
最典型的错账放过去，交付附录里那列"实测时钟"就纯属装饰。这里用**编造的时钟流水 + 编造的档案**
把每一条判定支路各钉一枚，全部离线，不碰板卡、不参与任何记账。

    python3 opt/scripts/selftest_clock_audit.py
"""
import datetime as dt, os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "clock_audit_1223.py")


def csv_text(base):
    """15s 一采：06:00~06:59 全程 2520，07:00~07:59 全程 1980。"""
    out = ["ts_utc,gpu,sm_clock_MHz,mem_clock_MHz,util_pct,power_W,temp_C,persistence"]
    t = dt.datetime(2026, 12, 23, 6, 0, 0, tzinfo=dt.timezone.utc)
    for i in range(480):
        clk = 2520 if t.hour == 6 else 1980
        out.append("%s,4,%d,9001,50,80.0,32,Enabled" % (t.strftime("%Y-%m-%dT%H:%M:%SZ"), clk))
        t += dt.timedelta(seconds=15)
    return "\n".join(out) + "\n"


def mk(root, tag, note=None, runlog=None):
    d = os.path.join(root, tag)
    os.makedirs(d)
    if note is not None:
        open(os.path.join(d, "CLOCK_LOCK_NOTE.txt"), "w").write(note)
    if runlog is not None:
        open(os.path.join(d, "run.log"), "w").write(runlog)
    return d


def run(root, csv, tags, extra=()):
    p = subprocess.run([sys.executable, TOOL, "--csv", csv, *extra, *tags],
                       cwd=root, capture_output=True, text=True)
    return p.returncode, p.stdout


def main():
    root = tempfile.mkdtemp(prefix="selftest_clock_audit_")
    fails = []
    try:
        csv = os.path.join(root, "gpu4.csv")
        open(csv, "w").write(csv_text(root))
        # 期望：(档案, 期望判定, 期望退出码是否非零)
        cases = []
        mk(root, "t_ok_lock", note="started_utc=2026-12-23 07:00:00 ended_utc=2026-12-23 07:40:00\n"
                                  "freq_source=x.yaml 的 freq 字段 = 1980 MHz\n")
        cases.append(("t_ok_lock", "OK", False))
        mk(root, "t_mismatch", note="started_utc=2026-12-23 06:00:00 ended_utc=2026-12-23 06:40:00\n"
                                    "freq_source=x.yaml 的 freq 字段 = 1980 MHz\n")
        cases.append(("t_mismatch", "MISMATCH", True))
        mk(root, "t_ok_boost", note="started_utc=2026-12-23 06:00:00 ended_utc=2026-12-23 06:40:00\n"
                                    "freq_source=x.yaml 的 freq 字段 = 2520 MHz\n")
        cases.append(("t_ok_boost", "OK", False))
        # 自述 boost 但窗口落在 1980 段 ⇒ 被降频/被别人的 -lgc 抢走
        mk(root, "t_boost_dropped", runlog="[gpu-config] apply=False requested_freq=1980MHz\n"
                                          "started_utc=2026-12-23 07:00:00\n")
        open(os.path.join(root, "t_boost_dropped", "summary.txt"), "w").write("x\n")
        os.utime(os.path.join(root, "t_boost_dropped", "summary.txt"),
                 (dt.datetime(2026, 12, 23, 7, 40).timestamp(),) * 2)
        os.utime(os.path.join(root, "t_boost_dropped", "run.log"),
                 (dt.datetime(2026, 12, 23, 7, 5).timestamp(),) * 2)
        cases.append(("t_boost_dropped", "MISMATCH", True))
        mk(root, "t_unknown", note="started_utc=2026-12-23 07:00:00 ended_utc=2026-12-23 07:40:00\n")
        cases.append(("t_unknown", "UNKNOWN", False))
        mk(root, "t_nocover", note="started_utc=2026-12-23 09:00:00 ended_utc=2026-12-23 09:40:00\n"
                                   "freq_source=x.yaml 的 freq 字段 = 1980 MHz\n")
        cases.append(("t_nocover", "NOCOVER", False))

        rc, out = run(root, csv, [c[0] for c in cases])
        for tag, want, want_fail in cases:
            line = next((l for l in out.splitlines() if l.startswith(tag)), None)
            got = "有这行" if line and want in line else ("缺失" if not line else line.strip()[:120])
            ok = bool(line) and want in line
            if want_fail and rc == 0:
                ok = False; got = "该判失败但退出码 0"
            print("%-18s 期望 %-9s %s" % (tag, want, "OK" if ok else "FAIL — " + got))
            if not ok:
                fails.append(tag)
        # 同一批档案：加 --require-cover 之后退出码必须非零（NOCOVER 变硬门）
        rc2, _ = run(root, csv, [c[0] for c in cases], extra=("--require-cover",))
        ok = rc2 != 0
        print("%-18s 期望 %s %s" % ("--require-cover", "退出码非零", "OK" if ok else "FAIL — rc=%d" % rc2))
        if not ok:
            fails.append("--require-cover")
        # 流水缺失必须退出码 2（不能静默"全对"）
        rc3, _ = run(root, os.path.join(root, "nope.csv"), ["t_ok_lock"])
        ok = rc3 == 2
        print("%-18s 期望 %s %s" % ("缺流水", "退出码 2", "OK" if ok else "FAIL — rc=%d" % rc3))
        if not ok:
            fails.append("缺流水")
        print("-- 自检：%d/%d 通过（合成档案，非 GPU 实测）" % (len(cases) + 2 - len(fails), len(cases) + 2))
        return 1 if fails else 0
    finally:
        shutil.rmtree(root, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
