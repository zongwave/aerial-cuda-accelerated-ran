#!/usr/bin/env python3
"""宿主 load5 "能连续安静多久"的实测分布（12-28 加）。

为什么要有这支：开门口件 opt/scripts/xpair_gate_1228.sh 的 QUIET_MIN 需要一个**可达**的缺省值。
拍一个 10 分钟看着更严，但板端 33 支轮次的实测里连续 <26 最长只有 8.6min ⇒ 那种门永远不开，
整晚白等（正文 §5.5.109）。所以把"量一次是多少"做成一条命令，谁改 QUIET_MIN 谁就得先跑它。

输入 = 板端 runs31/*/loadprofile.txt（约 30s 一格的 load5 流水，字段：
HH:MM:SS load5=.. gpu4util=.. gpu4mem=.. bench_self=0/1 bench_other=0/1）。
纯只读：不联网、不碰 GPU、不写文件，只往 stdout 印结论。
用法：hostload_profile_1228.py <装着 loadprofile.txt 的根目录> [阈值=26]
"""
import glob
import os
import sys
import statistics


def parse(path):
    """返回 [(当天秒数, load5, bench_self)]，已做跨午夜回绕修正。"""
    recs = []
    with open(path, encoding="utf-8", errors="ignore") as fh:
        for line in fh:
            p = line.split()
            if len(p) < 3 or "=" not in p[1]:
                continue
            try:
                hh, mm, ss = (int(x) for x in p[0].split(":"))
                load = float(p[1].split("=")[1])
            except (ValueError, IndexError):
                continue
            selfrun = 1 if len(p) > 4 and p[4].startswith("bench_self=1") else 0
            recs.append([hh * 3600 + mm * 60 + ss, load, selfrun])
    for i in range(1, len(recs)):
        if recs[i][0] < recs[i - 1][0] - 3600:          # 回绕：后面整段 +1 天
            for j in range(i, len(recs)):
                recs[j][0] += 86400
    return recs


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    root, th = sys.argv[1], float(sys.argv[2]) if len(sys.argv) > 2 else 26.0
    files = sorted(glob.glob(os.path.join(root, "**", "loadprofile.txt"), recursive=True))
    if not files:
        print(f"根目录 {root} 下没找到 loadprofile.txt ⇒ 无从统计（不要拿这个当“门可以严”的依据）")
        return 2
    runs, nsamp, n_below, pre = [], 0, 0, []
    for f in files:
        cur = start = None
        for t, load, selfrun in parse(f):
            nsamp += 1
            if not selfrun:
                pre.append(load)
            if load < th:
                n_below += 1
                if cur is not None and t - cur <= 120:
                    cur = t
                else:
                    if cur is not None:
                        runs.append((cur - start) / 60.0)
                    cur = start = t
            else:
                if cur is not None:
                    runs.append((cur - start) / 60.0)
                cur = None
        if cur is not None:
            runs.append((cur - start) / 60.0)
    lens = sorted(runs)
    print(f"文件 {len(files)} 支｜样本 {nsamp} 个｜低于阈值 {th} 的样本 {n_below} 个"
          f"（{n_below / max(nsamp, 1) * 100:.1f}%）")
    if pre:
        print(f"其中起跑前（bench_self=0）样本 {len(pre)} 个：中位 {statistics.median(pre):.2f}"
              f"，低于阈值的 {sum(1 for x in pre if x < th)} 个")
    else:
        print("其中起跑前（bench_self=0）样本 0 个 ⇒ 这批样本全在我方 bench 跑的时候采的，"
              "对“能安静多久”是偏悲观的读数")
    if not lens:
        print(f"一次都没有连续低于 {th} 的段 ⇒ 任何 QUIET_MIN 都开不了门")
        return 1
    print(f"连续低于 {th} 的段：{len(lens)} 段｜中位 {statistics.median(lens):.1f}min"
          f"｜**最长 {lens[-1]:.1f}min**")
    for k in (1, 2, 3, 5, 10, 20):
        print(f"  长度 ≥{k:>2}min 的段数：{sum(1 for x in lens if x >= k)}")
    print("⇒ QUIET_MIN 只能取“这些段真达得到”的值；取达不到的值 = 门永远不开（正文 §5.5.109）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
