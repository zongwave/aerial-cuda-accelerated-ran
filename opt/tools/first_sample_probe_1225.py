#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""first_sample_probe_1225.py —— 逐 slot 样本序列里"首采样台阶"的复算器（只读，0 板窗）

背景（为什么要专门算这个）：判定用的是**逐 slot max**，而 CMCC 这档 TV 只有 **4 帧 ×
pattern `dddsuudddd`（40 slot）** ⇒ PUSCH1/PUSCH2/PRACH 各只有 **4 个样本**，
PDSCH 28 个。也就是说 UL 三链的最大值**四分之一个样本就是帧 0 那个**：如果帧 0 的 UL slot
带了一次性开销，它直接决定 PASS/FAIL，而稳态性能完全看不出问题。
K=51 那枚 FAIL 轮（PUSCH1 −59.2µs）就是首采样单独顶出来的 ⇒ 必须先量清这个台阶有多大、
在哪些轮出现，才知道该不该为它花板窗。

样本序号 ↔ slot 的对应（不靠猜，按 pattern 推 + 用样本数 28/4/4/4 反验）：
  pattern 位置   0 1 2 3 4 5 6 7 8 9
  通道           D D D S P1 P2 D D D D      （D=PDSCH S=PRACH P1=PUSCH1 P2=PUSCH2）
  ⇒ 每帧 D 7 个 / S 1 个 / P1 1 个 / P2 1 个 ⇒ 4 帧 = 28/4/4/4，与 score_run.py 的 EXPECT_N 一致
  ⇒ **PUSCH1 样本 i = slot 4+10(i−1)**（PUSCH2 = 5+10(i−1)，PRACH = 3+10(i−1)，PDSCH = 每帧 7 个依序）
  ⇒ 关键：P1 的 pattern 位置 4 在**每一帧**前面都是「D D D S」，帧间上下文完全同构
     ⇒ 首采样若系统性偏高，那是**测量窗口的一次性开销**，不是该 slot 的结构属性。

区分"整个窗口开头冷"与"只有上行冷"（本脚本 --per-frame 就是为这一步）：
  若 DVFS 爬升 / 全局冷缓存是主因，帧 0 的**下行** PDSCH 样本也该一起抬高；
  若帧 0 的 PDSCH 与后续帧持平、只有 PUSCH/PRACH 抬高 ⇒ 是**上行专属**的一次性开销
  （UL 专属 kernel 首次执行 = CUDA 12 默认 CUDA_MODULE_LOADING=LAZY 的惰性加载、
    UL workspace 首触页、`resetSlotEvents()` 只给 PUSCH 做了预热而 PRACH 没有）。

判读口径（预登记，出数后不改字）：
  delta = 首采样 − 其余样本的最大值
  · delta 只在个别轮巨大、其余轮小 ⇒ 更像启动条件相关（惰性模块加载 / 首触页 / DVFS 爬升）
  · delta 逐轮同量级 ⇒ 结构性的，归到 slot 本身的依赖链，不该按"冷启动"处理
本脚本**只测量不判定**：PASS/FAIL 一律走 opt/scripts/score_run.py（本脚本 rc 只反映"有没有算成"）。
rc：0=至少算成一枚 / 1=一枚都没算成 / 9=用法或环境不对
"""
import argparse
import glob
import json
import os
import sys

CH = ("PDSCH", "PUSCH1", "PUSCH2", "PRACH")
EXPECT_N = {"PDSCH": 28, "PUSCH1": 4, "PUSCH2": 4, "PRACH": 4}
# 每通道首个样本落在哪个 slot（4 帧 × pattern dddsuudddd）
FIRST_SLOT = {"PDSCH": 0, "PRACH": 3, "PUSCH1": 4, "PUSCH2": 5}
# 每通道每帧样本数：PDSCH 每帧 7 个（pattern 位置 0,1,2,6,7,8,9），UL 三链各 1 个
PER_FRAME = {"PDSCH": 7, "PRACH": 1, "PUSCH1": 1, "PUSCH2": 1}
N_FRAMES = 4


def find_result_json(p):
    if p.endswith("result.json") and os.path.isfile(p):
        return p
    if os.path.isdir(p):
        c = os.path.join(p, "result.json")
        if os.path.isfile(c):
            return c
        g = sorted(glob.glob(os.path.join(p, "*", "result.json")))
        return g[0] if g else None
    return None


def load_series(rj):
    """返回 (uc_key, {通道: [样本...]})。多个 UC 键时**不合并**（合并会毁掉帧序号↔slot 的对应）。"""
    d = json.load(open(rj, encoding="utf-8", errors="ignore"))
    keys = [k for k in d if "+" in k and isinstance(d[k], dict)]
    if not keys:
        return None, None
    if len(keys) > 1:
        print("NOTE %s 有 %d 个 UC+YY 键 %s ⇒ 只取第一个（合并会毁掉 帧↔slot 对应，样本数也会翻倍）"
              % (os.path.dirname(rj).split("/")[-1], len(keys), keys), file=sys.stderr)
    v = d[keys[0]]
    return keys[0], {c: [x for x in v.get(c, []) if isinstance(x, (int, float))] for c in CH}


def probe(tag, series, strict_n=True):
    """逐通道报 首采样 / 其余最大值 / delta / 最大值是不是首采样。返回 rows。"""
    rows = []
    for c in CH:
        a = series.get(c) or []
        n = len(a)
        if strict_n and n != EXPECT_N[c]:
            rows.append((tag, c, n, None, None, None, None, "n=%d≠%d ⇒ 这不是 4 帧那档，样本序号↔slot 推不出" % (n, EXPECT_N[c])))
            continue
        if n < 2:
            rows.append((tag, c, n, None, None, None, None, "样本不足，不计算"))
            continue
        first = a[0]
        rest = a[1:]
        mx = max(rest)
        # first_sets_max：首采样**严格大于**其余样本最大值 ⇒ 这一链的 max 完全由帧 0 那个样本决定
        # （平坦序列记 0：最大值不是首采样"单独"顶出来的，去掉首采样 max 不变）
        rows.append((tag, c, n, first, mx, first - mx,
                     1 if (first - mx) > 0 else 0,
                     "首采样落在 slot %d" % FIRST_SLOT[c]))
    return rows


# PDSCH 样本序号 → pattern 位置（每帧 7 个 DL，依次落在位置 0,1,2,6,7,8,9）
PDSCH_POS = [0, 1, 2, 6, 7, 8, 9]
DL_BUDGET = 375.0


def pdsch_pos(series):
    """PDSCH 按 pattern 位置池化（mean/max/n）。用来回答"最贵的 DL slot 在帧里的哪个位置"。"""
    import collections
    per = collections.defaultdict(list)
    for i, x in enumerate(series.get("PDSCH") or []):
        per[PDSCH_POS[i % 7] + 10 * (i // 7)].append(x)
    by_pos = collections.defaultdict(list)
    for slot, xs in per.items():
        by_pos[slot % 10].extend(xs)
    return [(pos, sum(xs) / len(xs), max(xs), len(xs)) for pos, xs in sorted(by_pos.items())]


def per_frame(tag, series):
    """逐帧均值对照：帧 0 vs 帧 1..3。DL 持平而 UL 抬高 ⇒ 上行专属冷启动（不是 DVFS 全场爬升）。"""
    out = []
    for c in CH:
        a = series.get(c) or []
        pf = PER_FRAME[c]
        if len(a) != EXPECT_N[c]:
            continue
        frames = [a[i * pf:(i + 1) * pf] for i in range(N_FRAMES)]
        f0 = sum(frames[0]) / len(frames[0])
        rest = [x for fr in frames[1:] for x in fr]
        r = sum(rest) / len(rest)
        out.append((tag, c, f0, r, f0 - r))
    return out


def selftest():
    """三枚合成档案：抬头台阶 / 平坦 / 样本数不对。断言复算器自己没算错。"""
    import shutil
    work = os.environ.get("SELFTEST_WORK", "/home/ft/wzong/workspace/airan/optwork/probe_selftest_1225")
    cases = []
    os.makedirs(work, exist_ok=True)

    def mk(tag, series):
        d = os.path.join(work, tag)
        if os.path.isdir(d):
            shutil.rmtree(d)
        os.makedirs(d)
        json.dump({"testConfig": {}, "51+00": series, "constraints": {}},
                  open(os.path.join(d, "result.json"), "w"))
        return d

    spike = {"PDSCH": [320.0] * 28,
             "PUSCH1": [1300.0, 1150.0, 1160.0, 1155.0],
             "PUSCH2": [1155.0, 1150.0, 1140.0, 1145.0],
             "PRACH": [400.0, 320.0, 330.0, 325.0]}
    rows = {r[1]: r for r in probe("spike", load_series(find_result_json(mk("spike", spike)))[1])}
    cases.append(("抬头台阶：PUSCH1 delta=140", abs(rows["PUSCH1"][5] - 140.0) < 1e-6, rows["PUSCH1"][5]))
    cases.append(("抬头台阶：首采样就是最大值", rows["PUSCH1"][6] == 1, rows["PUSCH1"][6]))
    cases.append(("抬头台阶：PDSCH 不受影响 delta=0", abs(rows["PDSCH"][5]) < 1e-6, rows["PDSCH"][5]))
    cases.append(("抬头台阶：PRACH delta=70", abs(rows["PRACH"][5] - 70.0) < 1e-6, rows["PRACH"][5]))

    flat = {c: [EXPECT_N[c] and [1000.0] * EXPECT_N[c]][0] for c in CH}
    rows = {r[1]: r for r in probe("flat", load_series(find_result_json(mk("flat", flat)))[1])}
    cases.append(("平坦：四链 delta 全 0", all(abs(rows[c][5]) < 1e-6 for c in CH),
                  [rows[c][5] for c in CH]))
    cases.append(("平坦：首采样不是唯一最大值", rows["PUSCH1"][6] == 0, rows["PUSCH1"][6]))

    wrong = dict(flat)
    wrong["PUSCH1"] = [1000.0, 1000.0]
    rows = {r[1]: r for r in probe("wrongn", load_series(find_result_json(mk("wrongn", wrong)))[1])}
    cases.append(("样本数不对：拒绝计算并说明", rows["PUSCH1"][3] is None and "4 帧" in rows["PUSCH1"][7],
                  rows["PUSCH1"][7][:28]))

    ramp = {c: [1000.0] * EXPECT_N[c] for c in CH}
    ramp["PDSCH"] = []
    for f in range(N_FRAMES):
        for j, pos in enumerate([0, 1, 2, 6, 7, 8, 9]):
            ramp["PDSCH"].append(1500.0 if pos == 2 else 1000.0)
    prof = {pos: (mean, mx, n) for pos, mean, mx, n in pdsch_pos(load_series(find_result_json(mk("ramp", ramp)))[1])}
    cases.append(("位置映射：位置 2 收到 1500、n=4", abs(prof[2][1] - 1500.0) < 1e-6 and prof[2][2] == 4, prof[2]))
    cases.append(("位置映射：位置 9 全是 1000、n=4", abs(prof[9][1] - 1000.0) < 1e-6 and prof[9][2] == 4, prof[9]))
    cases.append(("位置映射：七个 DL 位置都覆盖", set(prof) == {0, 1, 2, 6, 7, 8, 9}, sorted(prof)))

    bad = 0
    for name, ok, detail in cases:
        print("%s  %s  (%s)" % ("OK  " if ok else "FAIL", name, detail))
        bad += 0 if ok else 1
    print("自检 %d/%d 合预期（**合成档案自检，不是 GPU 实测**）" % (len(cases) - bad, len(cases)))
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("runs", nargs="*", help="runs/<tag> 目录或 result.json")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--lenient-n", action="store_true", help="样本数不符时仍然算（只看台阶，不看档位）")
    ap.add_argument("--pdsch-pos", action="store_true",
                    help="改报 PDSCH 按 pattern 位置(0,1,2,6,7,8,9)池化的 mean/max/n")
    ap.add_argument("--per-frame", action="store_true",
                    help="改报逐帧均值对照（帧 0 vs 帧 1..3），用来分离全场冷 / 上行专属冷")
    ap.add_argument("--csv", action="store_true", help="只打印 csv 行，便于贴表")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if not a.runs:
        print("rc=9 没给档案。用法：first_sample_probe_1225.py runs/<tag> [...] 或 --selftest")
        return 9
    if a.pdsch_pos:
        print("tag,pattern_pos,mean_us,max_us,n,margin_at_max_vs_375")
    elif a.per_frame:
        print("tag,channel,frame0_mean,rest_mean,frame0_minus_rest")
    elif a.csv:
        print("tag,channel,n,first,max_rest,delta,first_sets_max")
    done = 0
    for p in a.runs:
        rj = find_result_json(p)
        if not rj:
            print("SKIP %s 没有 result.json（跑分没出产物 ⇒ 不能记账）" % p)
            continue
        tag = os.path.basename(os.path.dirname(rj)) if rj.endswith("result.json") else os.path.basename(p)
        uc, series = load_series(rj)
        if series is None:
            print("SKIP %s result.json 里没有 UC+YY 键" % tag)
            continue
        if a.pdsch_pos:
            for pos, mean, mx, n in pdsch_pos(series):
                print("%s,%d,%.1f,%.1f,%d,%+.1f" % (tag, pos, mean, mx, n, mx - DL_BUDGET))
            done += 1
            continue
        if a.per_frame:
            for t, c, f0, r, d in per_frame(tag, series):
                print("%s,%s,%.1f,%.1f,%+.1f" % (t, c, f0, r, d))
            done += 1
            continue
        rows = probe(tag, series, strict_n=not a.lenient_n)
        done += 1
        if a.csv:
            for r in rows:
                if r[3] is None:
                    print("%s,%s,%d,,,," % (r[0], r[1], r[2]))
                else:
                    print("%s,%s,%d,%.1f,%.1f,%+.1f,%d" % (r[0], r[1], r[2], r[3], r[4], r[5], r[6]))
            continue
        print("== %s（UC 键 %s）" % (tag, uc))
        print("   %-8s %4s %10s %10s %10s %10s  %s" % ("通道", "n", "首采样", "其余max", "delta", "首定max?", "备注"))
        for r in rows:
            if r[3] is None:
                print("   %-8s %4d %10s %10s %10s %10s  %s" % (r[1], r[2], "-", "-", "-", "-", r[7]))
            else:
                print("   %-8s %4d %10.1f %10.1f %+10.1f %10s  %s"
                      % (r[1], r[2], r[3], r[4], r[5], "是" if r[6] else "否", r[7]))
    if not done:
        print("rc=1 一枚都没算成")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
