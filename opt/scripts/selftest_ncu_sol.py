#!/usr/bin/env python3
"""selftest_ncu_sol.py —— 判读器自己的反例自检（**合成 CSV，不是 GPU 实测**）。

为什么要给它写自检：这个脚本的输出就是"下一轮 kernel 优化往哪打"的唯一依据，
它把方向读反一次，板窗与人力就整体跟着反一次。四个方向各钉一例：
带宽受限 / 算力受限 / 两个 roof 都没碰到 / 计数器缺位（必须报错，不许含糊判）。
"""
import io, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "ncu_sol_1223.py")

HEAD = ["ID", "Kernel Name", "gpu__time_duration.sum",
        "sm__throughput.avg.pct_of_peak_sustained_elapsed",
        "gpu__compute_memory_throughput.avg.pct_of_peak_sustained_elapsed",
        "dram__throughput.avg.pct_of_peak_sustained_elapsed",
        "dram__bytes.sum", "dram__bytes_read.sum", "dram__bytes_write.sum",
        "lts__t_sector_hit_rate.pct", "sm__warps_active.avg.pct_of_peak_sustained_active",
        "launch__registers_per_thread",
        "smsp__average_warps_issue_stalled_long_scoreboard_per_issue_active.ratio"]
UNITS = ["", "", "us", "%", "%", "%", "byte", "byte", "byte", "%", "%", "register/thread", "cycle"]


def csv_of(rows):
    out = [",".join('"%s"' % c for c in HEAD), ",".join('"%s"' % c for c in UNITS)]
    for r in rows:
        out.append(",".join('"%s"' % c for c in r))
    return "\n".join(out) + "\n"


def row(dur, sm, mem, dram, dram_bytes, hit="63.0", occ="78.0", regs="52", stall="1.40"):
    return ["0", "void eqMmseSoftDemapKernel_v4<__half, __half, float, float, 4u, 16383, false>(...)",
            dur, sm, mem, dram, dram_bytes, "120000000", "55000000", hit, occ, regs, stall]


def run(path):
    p = subprocess.run([sys.executable, TOOL, path], capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


def main():
    tmp = tempfile.mkdtemp(prefix="ncu_sol_selftest_")
    cases = []
    try:
        # 1) 带宽受限：dram 78% 且 ≥ SM−10
        f = os.path.join(tmp, "bw.csv")
        io.open(f, "w", encoding="utf-8").write(csv_of([row("361.3", "70.0", "80.0", "78.0", "210000000")]))
        rc, out = run(f)
        cases.append(("dram 78% / sm 70% ⇒ 带宽受限", "带宽受限" in out and rc == 0, out))
        # 2) 算力受限：sm 82%，dram 30%
        f = os.path.join(tmp, "compute.csv")
        io.open(f, "w", encoding="utf-8").write(csv_of([row("361.3", "82.0", "35.0", "30.0", "90000000")]))
        rc, out = run(f)
        cases.append(("sm 82% / dram 30% ⇒ 算力受限", "算力受限" in out and rc == 0, out))
        # 3) 两个 roof 都没碰到 ⇒ 延迟主导，且**必须**指向停顿而不是随便挑方向
        f = os.path.join(tmp, "lat.csv")
        io.open(f, "w", encoding="utf-8").write(csv_of([row("361.3", "41.0", "52.0", "46.0", "175000000")]))
        rc, out = run(f)
        cases.append(("sm 41% / dram 46% ⇒ 延迟主导 + 列停顿",
                      "延迟" in out and "top stalls" in out and rc == 0, out))
        # 4) 关键计数器缺位 ⇒ 必须报错退出，不许含糊判一个方向
        f = os.path.join(tmp, "missing.csv")
        io.open(f, "w", encoding="utf-8").write(csv_of([
            ["0", "some_kernel", "10.0", "", "", "", "", "", "", "", "", "", ""]]))
        rc, out = run(f)
        cases.append(("计数器缺位 ⇒ 判'采不到'且退出码非 0", "采不到" in out and rc == 1, out))
        # 5) 空表 / 文件不存在 ⇒ 非 0 且不编造结论
        rc, out = run(os.path.join(tmp, "does_not_exist.csv"))
        cases.append(("文件不存在 ⇒ 非 0 且不编造结论", rc != 0 and "没有数据" in out, out))
        # 6) 单位行不能被当成数据（否则 launch 数会多出一行、数值全是单位）
        f = os.path.join(tmp, "units.csv")
        io.open(f, "w", encoding="utf-8").write(csv_of([row("361.3", "82.0", "35.0", "30.0", "90000000")]))
        rc, out = run(f)
        cases.append(("单位行不当数据 ⇒ 只有 1 次 launch", "1 行（每行一次 launch）" in out, out))
        # 7) GB/s 换算：175MB / 361.3µs ≈ 484GB/s = 56% of 864
        f = os.path.join(tmp, "gbs.csv")
        io.open(f, "w", encoding="utf-8").write(csv_of([row("361.3", "41.0", "52.0", "46.0", "175000000")]))
        rc, out = run(f)
        cases.append(("175MB/361.3us ⇒ 报 484GB/s（≈56%）", "484 GB/s" in out, out))
    finally:
        import shutil
        shutil.rmtree(tmp, ignore_errors=True)
    bad = 0
    for name, ok, out in cases:
        print("%-40s %s" % (name, "OK" if ok else "翻车"))
        if not ok:
            bad += 1
            print("---- 判读器原样输出 ----\n%s------------------------" % out)
    print("-- 自检：%d/%d 通过（合成 CSV，非 GPU 实测）" % (len(cases) - bad, len(cases)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
