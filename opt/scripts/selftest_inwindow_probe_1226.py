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

    ns, nf, f = P.classify([(101, 17000), (102, 286), (103, 900)], sp, proc=td)
    case("self 计数", 2, ns)
    case("foreign 计数", 1, nf)
    case("foreign 带上进程名（供人事后认是谁）", [("103", 900, "python3")][0][0], str(f[0][0]))
    case("foreign 名字非空", True, bool(f and f[0][2] != "?"))
    case("全自家 ⇒ foreign=0", (2, 0), P.classify([(101, 17000), (102, 286)], sp, proc=td)[:2])
    case("空表（没人跑）⇒ (0,0)", (0, 0), P.classify([], sp, proc=td)[:2])
    # cmdline 读不到（进程刚走 / 无权限）⇒ 名字 '?'，但**仍算 foreign**（不能因为读不到就当干净）
    ns2, nf2, f2 = P.classify([(999, 12)], sp, proc=td)
    case("查不到 cmdline 的进程仍记为 foreign", 1, nf2)
    case("查不到 cmdline ⇒ 名字记 '?'", "?", f2[0][2])
    case("cmdline() 对不存在的 pid 返回空串", "", P.cmdline(424242, proc=td))
    case("self_pids_of 不受 /proc 里非数字目录干扰", 0, len([x for x in P.self_pids_of("/nonexistent-zz", proc="/proc") if x <= 0]))

ok = sum(1 for _, o, _ in CASES if o)
for n, o, why in CASES:
    print("  %s %s%s" % ("✓" if o else "✗", n, "" if o else "  " + why))
print("selftest_inwindow_probe_1226: PASS=%d FAIL=%d" % (ok, len(CASES) - ok))
sys.exit(0 if ok == len(CASES) else 1)
