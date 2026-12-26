#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""selftest_ab_shell_dtable_1226.py —— `ab_shell_dtable_1226.py` 的**合成档案**自检。

⚠ 这里全是**编出来的档案**，只证脚本本身判得对，**不是 GPU 实测**，不得当作任何容量/一致性证据。
四个场景（对应预登记 D1~D5 的四条分支）：
  S1 四条通道配对差都在自研壳六轮带宽内 ⇒ 必须判「同一把尺」，且 D4 通过（rc=0）；
  S2 三条以上超宽且四条同号、同壳漂移小于壳差 ⇒ 必须判「壳有效应」；
  S3 某通道同壳两发之差 >= 该通道跨壳配对差 ⇒ 该通道必须被 D3 剔除（不计入壳效应）；
  S4 四发跨了 4 小时 ⇒ D4 必须命中并 rc=2（写"目的未达成"）；
  S5 任一发守卫缺失 ⇒ 该发判废、四发不齐、rc=2。
用法：python3 opt/scripts/selftest_ab_shell_dtable_1226.py     # 全过打 SELFTEST_AB_DT=PASS
"""
from __future__ import annotations

import datetime as dt
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
DT = os.path.join(HERE, "ab_shell_dtable_1226.py")
CH = ("PDSCH", "PUSCH1", "PUSCH2", "PRACH")
BUD = {"PDSCH": 375.0, "PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0}
NEED_N = {"PDSCH": 28, "PUSCH1": 4, "PUSCH2": 4, "PRACH": 4}
GPU = "GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648"


def mkround(root, tag, mx, t0, dur_s=2100, guard=True, shell="own", loadprofile=False):
    d = os.path.join(root, tag)
    os.makedirs(d, exist_ok=True)
    json.dump({"constraints": BUD, "UC+YY": {"PDSCH": [1.0] * NEED_N["PDSCH"]}},
              io.open(os.path.join(d, "result.json"), "w", encoding="utf-8"))
    parts = []
    for c in CH:
        parts.append("%s n=%d med %.1f/max %.1f(+1.0)" % (c, NEED_N[c], mx[c] - 5.0, mx[c]))
    worst = min(BUD[c] - mx[c] for c in CH)
    io.open(os.path.join(d, "summary.txt"), "w", encoding="utf-8").write(
        "%s | bench=82f41c66 K=50 | %s || 最差余量 %+.1fus ||\n" % (tag, " | ".join(parts), worst) +
        ("gpu_guard uuid=%s on_target=35 other=[]\n" % GPU if guard else "no guard here\n") +
        ("harness_md5=%s /x/run31.sh 1700000000 selftest\n" % ("a" * 32) if shell == "own" else
         "e2_head=%s e2_tracked_dirty=0\n" % ("b" * 40)))
    io.open(os.path.join(d, "cmcc_k50.yaml"), "w", encoding="utf-8").write("k: 50  # %s\n" % tag)
    t1 = t0 + dt.timedelta(seconds=dur_s)
    io.open(os.path.join(d, "ab_env.txt"), "w", encoding="utf-8").write(
        "shell=%s tag=%s\nstart_utc=%s  end_utc=%s  板时%dd\n" % (
            shell, tag, t0.strftime("%Y-%m-%d %H:%M:%S"), t1.strftime("%Y-%m-%d %H:%M:%S"), dur_s // 60) +
        "clock_stream: n=140 sm_avg=2400 sm_min=2385 sm_max=2475 util_avg=88%% W_avg=180.0 temp_avg=55.0\n"
        "clock_stream_zero_util=3/140\nload5_at_end=24.50\n")
    if loadprofile:
        with io.open(os.path.join(d, "loadprofile.txt"), "w", encoding="utf-8") as f:
            for i in range(40):
                f.write("t load5=%.2f gpu4util=90\n" % (20.0 + (i % 7)))
    return t1


def clocks(root, t_start, t_end, sm=2400):
    os.makedirs(os.path.join(root, "clocks"), exist_ok=True)
    with io.open(os.path.join(root, "clocks", "gpu4.csv"), "w", encoding="utf-8") as f:
        f.write("ts_utc,gpu,sm_clock_MHz,mem_clock_MHz,util_pct,power_W,temp_C,persistence\n")
        t = t_start
        while t <= t_end:
            f.write("%s,4,%d,6001,90,180,55,On\n" % (t.strftime("%Y-%m-%dT%H:%M:%SZ"), sm))
            t += dt.timedelta(seconds=15)


def batchlog(root, seq):
    lines = []
    for tag in seq:
        lines.append("2026-12-26 10:00:00 [AB] gate 开：load5=20.63 显存=93MiB（等了 0 分钟）")
        lines.append("2026-12-26 10:00:01 [AB] START %s（自研壳 run31.sh）" % tag)
        lines.append("2026-12-26 11:00:00 [AB] END %s rc=0（自研壳）" % tag)
    io.open(os.path.join(root, "ab_shell_1226.log"), "w", encoding="utf-8").write("\n".join(lines) + "\n")


def run(root):
    p = subprocess.run([sys.executable, DT, "--root", root,
                        "--log", os.path.join(root, "ab_shell_1226.log")],
                       capture_output=True, text=True, timeout=300)
    return p.returncode, p.stdout + p.stderr


def case(name, want_rc, want_all):
    root = tempfile.mkdtemp(prefix="abdt_")
    try:
        yield root
    finally:
        pass


def build(kind, gap_s=0):
    """gap_s：第 4 发起跑相对第 1 发的额外间隔（>3h 用来命中 D4）。"""
    root = tempfile.mkdtemp(prefix="abdt_")
    base = dt.datetime(2026, 12, 26, 10, 25, tzinfo=dt.timezone.utc)
    step = 2100
    seq = ["zK50f13s_ab1", "cloneRepo_abB1_r1", "zK50f13s_ab2", "cloneRepo_abB2_r1"]
    # 基线：PDSCH 348 / PUSCH1 1160 / PUSCH2 1140 / PRACH 330
    M = {"own1": {"PDSCH": 348.0, "PUSCH1": 1160.0, "PUSCH2": 1140.0, "PRACH": 330.0},
         "own2": {"PDSCH": 348.4, "PUSCH1": 1161.0, "PUSCH2": 1140.6, "PRACH": 330.4},
         "repo1": {"PDSCH": 347.6, "PUSCH1": 1159.4, "PUSCH2": 1139.6, "PRACH": 329.6},
         "repo2": {"PDSCH": 348.0, "PUSCH1": 1160.4, "PUSCH2": 1140.0, "PRACH": 330.0}}
    guard = {"own1": True, "repo1": True, "own2": True, "repo2": True}
    if kind == "S2":        # 三条超宽（PUSCH1/2/PRACH 差 40/30/25 > 宽度）同号（正=仓库快）
        for k in ("repo1", "repo2"):
            M[k] = {"PDSCH": 344.0, "PUSCH1": 1120.0, "PUSCH2": 1110.0, "PRACH": 305.0}
    if kind == "S3":        # PUSCH1 同壳两发之差 25 >= 壳差 10 ⇒ 剔除；其余三条超宽同号
        M["own2"]["PUSCH1"] = 1185.0
        for k in ("repo1", "repo2"):
            M[k] = {"PDSCH": 344.0, "PUSCH1": 1150.0, "PUSCH2": 1110.0, "PRACH": 305.0}
    if kind == "S5":
        guard["repo2"] = False
    t0s = {}
    for i, tag in enumerate(seq):
        role = ("own1" if i == 0 else "repo1" if i == 1 else "own2" if i == 2 else "repo2")
        t0 = base + dt.timedelta(seconds=step * i + (gap_s if role == "repo2" else 0))
        t0s[role] = t0
        mkround(root, tag, M[role], t0, guard=guard[role],
                shell=("own" if role.startswith("own") else "repo"),
                loadprofile=role.startswith("repo"))
    end = max(t0s.values()) + dt.timedelta(seconds=step)
    clocks(root, base - dt.timedelta(minutes=5), end + dt.timedelta(minutes=5))
    batchlog(root, seq)
    return root


def main():
    fails = []
    def check(tag, cond, got):
        print(("  ok  " if cond else "  FAIL") + " %s ｜ %s" % (tag, got))
        if not cond:
            fails.append(tag)

    print("S1 四条都在带宽内 ⇒ 判同一把尺，rc=0")
    r = build("S1"); rc, out = run(r)
    check("S1 rc=0", rc == 0, "rc=%d" % rc)
    check("S1 判同一把尺", "同一把尺" in out, [l for l in out.splitlines() if "D2 判决" in l][:1])
    check("S1 同窗成立", "同窗成立" in out, "")
    check("S1 仓库轮 load5 三点", "loadprofile.txt n=" in out, "")
    check("S1 自研轮只有两点", "窗口内未逐点采（只有 开门 20.63 / 收尾 24.50）" in out, "")
    check("S1 SM 现算自流水", "2400/2400MHz n=" in out, "")

    print("S2 三条超宽且同号 ⇒ 判壳有效应")
    r = build("S2"); rc, out = run(r)
    check("S2 rc=0", rc == 0, "rc=%d" % rc)
    check("S2 判壳有效应", "判「壳有效应」" in out, [l for l in out.splitlines() if "D2 判决" in l][:1])
    check("S2 方向=仓库更快", "仓库壳读得更快" in out, "")

    print("S3 PUSCH1 同壳差 >= 壳差 ⇒ 该通道剔除")
    r = build("S3"); rc, out = run(r)
    line = [l for l in out.splitlines() if l.strip().startswith("PUSCH1")]
    check("S3 PUSCH1 被剔除", "不计入" in (line[0] if line else ""), line[:1])
    check("S3 D3 过滤后剩 3 条", "D3 过滤后 3" in out, [l for l in out.splitlines() if "超宽条数" in l][:1])

    print("S4 四发跨 4 小时 ⇒ D4 命中 rc=2")
    r = build("S1", gap_s=int(4.2 * 3600)); rc, out = run(r)
    check("S4 rc=2", rc == 2, "rc=%d" % rc)
    check("S4 写了目的未达成", "目的未达成" in out, [l for l in out.splitlines() if "D4" in l or "跨了" in l][-1:])

    print("S5 守卫缺失 ⇒ 该发判废 rc=2")
    r = build("S5"); rc, out = run(r)
    check("S5 rc=2", rc == 2, "rc=%d" % rc)
    check("S5 点名守卫不自证", "守卫不自证" in out, [l for l in out.splitlines() if "守卫不自证" in l][:1])
    check("S5 四发不齐", "四发不齐" in out, "")

    print("\nSELFTEST_AB_DT=%s（%d 项失败）—— 合成档案自检，不是 GPU 实测" % ("FAIL" if fails else "PASS", len(fails)))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
