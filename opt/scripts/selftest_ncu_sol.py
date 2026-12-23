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


def csv_of(rows, head=None, units=None):
    head = head or HEAD
    units = units or UNITS
    out = [",".join('"%s"' % c for c in head), ",".join('"%s"' % c for c in units)]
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
        # 8) 【12-23 回归】ncu 2025.3.0 的 `--page raw` 里 DRAM 那一路叫
        #    **`gpu__dram_throughput.*`**，不是 `dram__throughput.*`。只认老命名时，
        #    明明采到的一轮被读成"采不到"，白扔了一次 UL roofline 板窗（14 passes × 2 launch）。
        #    这一例就是钉住那个命名，别再让它把有数据的轮判成没数据。
        f = os.path.join(tmp, "renamed.csv")
        head8 = list(HEAD)
        head8[5] = "gpu__dram_throughput.avg.pct_of_peak_sustained_elapsed"
        io.open(f, "w", encoding="utf-8").write(
            csv_of([row("361.3", "70.0", "80.0", "78.0", "210000000")], head8))
        rc, out = run(f)
        cases.append(("gpu__dram_throughput 命名也认（12-23 修正）",
                      "带宽受限" in out and rc == 0, out))
        # 9) pct 那一路整个缺位、只剩 dram__bytes.sum.per_second ⇒ 走**下限**折算：
        #    600/864 = 69.4% ≥ 65% ⇒ 可判带宽受限，但必须自曝"是折算的下限"。
        head9 = HEAD[:6] + ["dram__bytes.sum.per_second"] + HEAD[6:]
        units9 = UNITS[:6] + ["byte/s"] + UNITS[6:]
        f = os.path.join(tmp, "fallback_hi.csv")
        r9 = row("361.3", "70.0", "80.0", "", "")
        r9 = r9[:6] + ["600000000000"] + r9[6:]
        io.open(f, "w", encoding="utf-8").write(csv_of([r9], head9, units9))
        rc, out = run(f)
        cases.append(("只有 per_second ⇒ 折算 69%（标下限）判带宽",
                      "带宽受限" in out and "下限" in out and rc == 0, out))
        # 10) 同一折算路径但只有 200GB/s(=23%) ⇒ **不许**因为"总算有个折算值"就往带宽上靠
        f = os.path.join(tmp, "fallback_lo.csv")
        r10 = row("361.3", "82.0", "35.0", "", "")
        r10 = r10[:6] + ["200000000000"] + r10[6:]
        io.open(f, "w", encoding="utf-8").write(csv_of([r10], head9, units9))
        rc, out = run(f)
        # 注意别拿 `"带宽受限" not in out` 断言——文件末尾那行判据说明里本来就有这三个字，
        # 要断的是**这一枚 launch 自己的标签**。
        cases.append(("折算只有 23% ⇒ 不判带宽（该走算力受限）",
                      "⇒ **算力受限**" in out and "⇒ **带宽受限**" not in out and rc == 0, out))
        # 11) 判下行五核时必须能关掉静态比值：默认那 184MB 是**上行核专属**的，
        #     套到下行核上就是假比值；`--static-mb 0` 要**不炸**且不出现比值。
        f = os.path.join(tmp, "nostatic.csv")
        io.open(f, "w", encoding="utf-8").write(
            csv_of([row("361.3", "41.0", "52.0", "46.0", "175000000")]))
        p2 = subprocess.run([sys.executable, TOOL, f, "--static-mb", "0"],
                            capture_output=True, text=True)
        o2 = p2.stdout + p2.stderr
        cases.append(("--static-mb 0 ⇒ 不炸且不报假比值",
                      p2.returncode == 0 and "实测/静态" not in o2 and "没给" in o2, o2))
        # 12) 目录输入：一种核一棒 ⇒ 产物是 `<根>/<核名>/sol_raw.csv` 一棵树，
        #     判读必须一次吞下整棵树（漏掉某一种 = 那枚核"没测过"，不是"没问题"）。
        root = os.path.join(tmp, "dl")
        for kn, dram in (("kA", "78.0"), ("kB", "12.0")):
            os.makedirs(os.path.join(root, kn))
            io.open(os.path.join(root, kn, "sol_raw.csv"), "w", encoding="utf-8").write(
                csv_of([row("100.0", "70.0", "80.0", dram, "210000000")]))
        rc, out = run(root)
        cases.append(("目录输入 ⇒ 两种核都判到",
                      rc == 0 and "2 行" in out and "带宽受限" in out
                      and out.count("⇒ **带宽受限**") == 1, out))
        # 13) 空目录 ⇒ 必须非 0 且说清"没采到 ≠ 没问题"
        os.makedirs(os.path.join(tmp, "empty_dir"))
        rc, out = run(os.path.join(tmp, "empty_dir"))
        cases.append(("空目录 ⇒ 非 0 且写明没采到",
                      rc == 2 and "没采到" in out, out))
        # 14) 管道级计数器在的时候，"算力受限"必须**指名哪条管道**——
        #     sm__throughput 只是各子管道的最大值，说 71.9% 却不说"是谁"；
        #     ALU 打满和 FMA/Tensor 打满是完全不同的改法。
        head14 = HEAD + ["sm__pipe_alu_cycles_active.avg.pct_of_peak_sustained_elapsed",
                         "sm__pipe_fmaheavy_cycles_active.avg.pct_of_peak_sustained_elapsed",
                         "sm__inst_executed_pipe_lsu.avg.pct_of_peak_sustained_elapsed",
                         "sass__inst_executed_register_spilling"]
        units14 = UNITS + ["%", "%", "%", "inst"]
        f = os.path.join(tmp, "pipes.csv")
        io.open(f, "w", encoding="utf-8").write(
            csv_of([row("202.3", "71.9", "33.1", "7.2", "30000000")
                    + ["71.8", "48.1", "54.4", "0"]], head14, units14))
        rc, out = run(f)
        cases.append(("算力受限 ⇒ 指名 ALU 管道 + 溢出计数=0",
                      "顶到屋顶的是 **alu**" in out and "管道：alu=71.8(cycles)" in out
                      and "寄存器溢出指令 0" in out and rc == 0, out))
        # 15) 溢出非 0 ⇒ 必须喊出来（§5 里 deRM 就是溢到 local 反增 DRAM 流量被判死的）
        f = os.path.join(tmp, "spill.csv")
        io.open(f, "w", encoding="utf-8").write(
            csv_of([row("202.3", "71.9", "33.1", "7.2", "30000000")
                    + ["71.8", "48.1", "54.4", "91000"]], head14, units14))
        rc, out = run(f)
        cases.append(("溢出非 0 ⇒ 明确警告溢到 local", "溢到 local" in out, out))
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
