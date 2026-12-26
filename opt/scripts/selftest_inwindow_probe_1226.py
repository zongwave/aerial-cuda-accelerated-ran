#!/usr/bin/env python3
"""selftest_inwindow_probe_1226.py —— 给 inwindow_probe_1226.py 的判"谁是自己人"那段做离线自检。
合成档案，**不是 GPU 实测**。跑法： python3 opt/scripts/selftest_inwindow_probe_1226.py
"""
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import inwindow_probe_1226 as P                                     # noqa: E402

CASES = []


def case(name, want, got):
    CASES.append((name, want == got, "want=%r got=%r" % (want, got)))


with tempfile.TemporaryDirectory() as td:
    def mkpid(pid, cmdline):
        d = os.path.join(td, str(pid))
        os.makedirs(d)
        with open(os.path.join(d, "cmdline"), "wb") as f:
            f.write(cmdline.replace(" ", "\0").encode() + b"\0")

    BENCH = "/home/ft/wzong/workspace/airan/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench -i /home/ft/wzong/workspace/airan/cmcc/vectors-50.yaml"
    MEAS = "/usr/bin/python3 /home/ft/wzong/workspace/airan/acar/testBenches/perf/measure.py --cuphy /home/ft/wzong/workspace/airan/bench_clone --gpu 4"
    OTHER = "/usr/bin/python3 /home/kt/infer/serve.py --gpu 4"
    NEIGH = "/usr/bin/python3 /home/other_user/airan/bench_clone/cubb_gpu_test_bench/cubb_gpu_test_bench -i /tmp/x.yaml"
    for pid, cl in ((101, BENCH), (102, MEAS), (103, OTHER), (104, NEIGH), (105, "")):
        mkpid(pid, cl)

    sp = P.self_pids_of("/home/ft/wzong/workspace/airan", proc=td)
    case("自家路径下的 bench 本体算 self", True, 101 in sp)
    case("自家 measure.py 算 self（曾经被数成 foreign 的那枚）", True, 102 in sp)
    case("别人在同机跑的推理脚本不算 self", False, 103 in sp)
    case("命令行不落在自家路径下的同名 bench 不算 self", False, 104 in sp)

    ns, nf, f, st = P.classify([(101, 17000), (102, 286), (103, 900)], sp, proc=td)
    case("self 计数", 2, ns)
    case("foreign 计数", 1, nf)
    case("foreign 带上进程名（供人事后认是谁）", [("103", 900, "python3")][0][0], str(f[0][0]))
    case("foreign 名字非空", True, bool(f and f[0][2] != "?"))
    case("全自家 ⇒ foreign=0", (2, 0), P.classify([(101, 17000), (102, 286)], sp, proc=td)[:2])
    case("空表（没人跑）⇒ (0,0)", (0, 0), P.classify([], sp, proc=td)[:2])
    # cmdline 读不到（进程刚走 / 无权限）⇒ 名字 '?'，但**仍算 foreign**（不能因为读不到就当干净）
    ns2, nf2, f2, st2 = P.classify([(999, 12)], sp, proc=td)
    case("查不到 cmdline 的进程仍记为 foreign", 1, nf2)
    case("查不到 cmdline ⇒ 名字记 '?'", "?", f2[0][2])
    case("cmdline() 对不存在的 pid 返回空串", "", P.cmdline(424242, proc=td))
    case("self_pids_of 不受 /proc 里非数字目录干扰", 0, len([x for x in P.self_pids_of("/nonexistent-zz", proc="/proc") if x <= 0]))

    # ── 二次确认（stale）这一档：把"退场竞态"从 foreign 里摘出去 ─────────────
    # 999 = 在 NVML 表里但 /proc 已消失；103 = 别人的常驻推理进程（/proc 读得到）
    def fs(apps, **kw):
        r = P.classify(apps, sp, proc=td, **kw)
        return (r[1], r[3])                              # (foreign_n, stale_n)

    case("不给 still（旧行为）⇒ /proc 读不到仍算 foreign", (1, 0), fs([(999, 12)]))
    case("二次确认：999 已从进程表消失 ⇒ 记 stale 不记 foreign", (0, 1), fs([(999, 12)], still={101, 102}))
    case("二次确认：999 仍在表里 ⇒ 照旧算 foreign（宁多报不漏报）", (1, 0), fs([(999, 12)], still={999}))
    case("混合：自家 2 + 真外部 1 + 已退场 1", (2, 1, 1),
         (lambda r: (r[0], r[1], r[3]))(P.classify([(101, 17000), (102, 286), (999, 12), (103, 900)],
                                                   sp, proc=td, still={101, 102, 103})))
    case("二次确认不吃掉读得到名字的 foreign（有名字的永远进 foreign）", "python3",
         P.classify([(103, 900)], sp, proc=td, still=set())[2][0][2])
    case("空表 + 给了 still ⇒ (0,0,[])", (0, 0, []), P.classify([], sp, proc=td, still=set())[:3])

    # ── fmeta 的两个来源：ppid 与进程年龄（出生时刻归属用）────────────────────
    with open(os.path.join(td, "uptime"), "w") as f:
        f.write("1000.00 8000.00\n")

    def mkstat(pid, ppid, start_ticks, comm="cubb_gpu_test_bench"):
        d = os.path.join(td, str(pid))
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "stat"), "w") as f:
            # ) 之后的 token 序：state(3) ppid(4) … starttime(22) ⇒ 下标 19
            f.write("%d (%s) S %d 1 1 0 0 0 0 0 0 0 0 0 0 0 20 0 1 0 %d 12345\n"
                    % (pid, comm, ppid, start_ticks))

    mkstat(101, 900, 40000)          # 1000 - 40000/100 = 600s ⇒ 窗开前就在
    mkstat(103, 1, 99500)            # 1000 - 995 = 5s ⇒ 刚出生
    os.makedirs(os.path.join(td, "weird (a b) pid"), exist_ok=True)
    age, ppid = P.proc_age_ppid(101, proc=td)
    case("proc_age_ppid 读到 ppid", 900, ppid)
    case("proc_age_ppid 按 HZ 折算出年龄（uptime - starttime/HZ）", 600.0, age)
    case("窗内出生的那枚年龄很小", 5.0, P.proc_age_ppid(103, proc=td)[0])
    case("comm 带空格/括号也不串位（从最后一个 ) 之后切）", (600.0, 900), P.proc_age_ppid(101, proc=td))
    case("没有 stat 的 pid ⇒ (None, None)（写 '-'，不编数）", (None, None), P.proc_age_ppid(424243, proc=td))

ok = sum(1 for _, o, _ in CASES if o)
for n, o, why in CASES:
    print("  %s %s%s" % ("✓" if o else "✗", n, "" if o else "  " + why))
print("selftest_inwindow_probe_1226: PASS=%d FAIL=%d" % (ok, len(CASES) - ok))
sys.exit(0 if ok == len(CASES) else 1)
