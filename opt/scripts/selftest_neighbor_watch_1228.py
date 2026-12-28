#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""`neighbor_watch_1228.py` + `neighbor_report_1228.py` 的自检
（**合成档案 + 合成 nvidia-smi，不是 GPU 实测**；12-28，来源 GitHub issue #1 环境注）

七格覆盖，每条独立 tempdir（lessons ㊸：桩要是假的"正品"，比没有桩更坏）：
1 取样器：别人在 1/6 号卡 ⇒ `other` 必须写出那两枚，且不误报 `offcard`；
2 取样器：自家进程落在**非目标卡** ⇒ `offcard` 必须亮（这是 `gpu_guard` 那层的补集）；
3 取样器：桩 rc≠0 ⇒ 那一拍 `apps_ok=0`，不许写成"这拍干净"；
4 读数器：邻居只出现在 `apps_ok=0` 的拍 ⇒ **不能**进明细（没查到 ≠ 没有），coverage 要把它算进分母；
5 读数器：轮尾 3 拍单算（`body` = `beats` − 3），别把我们自己收摊的竞态读成邻居；
6 读数器：全程无进程的卡，措辞必须带限定语，**不许**出现"干净/无邻居/整机安静"；
7 **负控**：同一幕场景喂给旧档案（只记自家 pid 的 `gpu_watch.txt`）必然得出"无邻居"，
  而新读数器必须点出邻居卡 ⇒ 洞是真的、这次真补上了。

12-28 17:5xZ 追加（原 1~7 一字未动）：
8  取样器：BDF→NUMA 的 sysfs 拼法必须同时盖住 aarch（`0004:0b:00.0`）与 x86
  （`0000:01:00.0`）——旧拼法在 `.31` 上八张卡**全**读不到 ⇒ 388 拍档案里 numa=None；
9~11 读数器：入参可以是档案／取样器输出目录／12-28 前那层 `neighbor.txt/neighbor.txt` 嵌套目录，
  三种形状都要读到同一份；**拿不到档案必须 rc=2**，不许退化成"没有邻居"。
"""
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
import importlib.util as _ilu
_spec = _ilu.spec_from_file_location("nw_under_test", os.path.join(HERE, "neighbor_watch_1228.py"))
NW = _ilu.module_from_spec(_spec)
_spec.loader.exec_module(NW)          # 有 __main__ 护栏，import 不会真的开始取样
WATCH = os.path.join(HERE, "neighbor_watch_1228.py")
REPORT = os.path.join(HERE, "neighbor_report_1228.py")
SELF_MARK = "/home/ft/wzong/workspace/airan"
TGT = "GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648"
CARDS = [("0", "GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec", "00000001:0F:00.0"),
         ("1", "GPU-55521753-b2de-a975-ef2d-9111e78c8c3e", "00000001:10:00.0"),
         ("4", TGT, "00000004:0B:00.0"),
         ("6", "GPU-4b170e06-e366-f4c3-a465-4f013841e355", "00000004:13:00.0")]
CASES, NP, NF = [], 0, 0


def check(cond, msg, detail=""):
    global NP, NF
    if cond:
        CASES.append("OK   " + msg); NP += 1
    else:
        CASES.append("FAIL %s｜%s" % (msg, str(detail)[-320:])); NF += 1


def stub(path, mode, pid):
    """假 nvidia-smi：只认本项目用到的两组参数。⚠ 卡表要当 printf 的**多个参数**写，
    换行拼进 shell 会把第二行起当成新命令（第一版就是这么只写出 idx=0 一行）。"""
    cards = " ".join("'%s, %s, %s'" % c for c in CARDS)
    body = ("#!/bin/bash\ncase \"$*\" in\n"
            "  *query-gpu=index,uuid,pci.bus_id*) printf '%s\\n' " + cards + "; exit 0 ;;\n"
            "  *query-compute-apps*)\n"
            "    case \"" + mode + "\" in\n"
            "      fail) echo 'NVIDIA-SMI failed to communicate' >&2; exit 9 ;;\n"
            "      offcard) echo \"__C1__, " + str(pid) + ", 1000 MiB\" ;;\n"
            "      *) echo \"__C4__, " + str(pid) + ", 1000 MiB\";"
            " echo \"__C1__, 777, 42000 MiB\"; echo \"__C6__, 888, 33000 MiB\" ;;\n"
            "    esac; exit 0 ;;\n esac; exit 0\n")
    for k, v in (("__C4__", CARDS[2][1]), ("__C1__", CARDS[1][1]), ("__C6__", CARDS[3][1])):
        body = body.replace(k, v)
    with open(path, "w") as fh:
        fh.write(body)
    os.chmod(path, 0o755)


def run_watch(td, mode, duration=1.6, interval=0.4):
    # "自家进程"必须是真的存在的 pid，否则 /proc 读不到 cmdline ⇒ 会被归成邻居（那不是要验的事）
    mine = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)", SELF_MARK])
    try:
        bindir = os.path.join(td, "bin")
        os.makedirs(bindir, exist_ok=True)
        stub(os.path.join(bindir, "nvidia-smi"), mode, mine.pid)
        env = dict(os.environ, PATH=bindir + os.pathsep + os.environ["PATH"])
        out = os.path.join(td, "nbr")
        p = subprocess.run([sys.executable, WATCH, "--out", out, "--duration", str(duration),
                            "--interval", str(interval), "--target-uuid", TGT,
                            "--self-mark", SELF_MARK], env=env, capture_output=True, text=True, timeout=120)
        fp = os.path.join(out, "neighbor.txt")
        txt = open(fp, encoding="utf-8").read() if os.path.isfile(fp) else ""
        return p.returncode, txt
    finally:
        mine.kill()


def fixture_at(fp, lines):
    with open(fp, "w", encoding="utf-8") as fh:
        for idx, uu, bdf in CARDS:
            fh.write("# card idx=%s uuid=%s bdf=%s numa=%s%s\n"
                     % (idx, uu, bdf, "4" if idx in ("4", "6") else "1",
                        " target" if uu == TGT else ""))
        fh.writelines(l + "\n" for l in lines)
    return fp


def fixture(td, lines):
    return fixture_at(os.path.join(td, "neighbor.txt"), lines)


def beat(seq, okv=1, mine="", other="", off=""):
    return ("02:30:%02d 17984250%03d seq=%d apps_ok=%d load5=23.1 ncards_seen=%d "
            "mine=[%s] other=[%s] offcard=[%s]"
            % (seq % 60, seq, seq, okv, 1 + (1 if other else 0), mine, other, off))


def rep(fp):
    p = subprocess.run([sys.executable, REPORT, fp], capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout


# ── 1/2/3 取样器（桩驱动）
for mode, why in (("normal", "邻居在 1/6 号卡 ⇒ other 必须写出那两枚、offcard 必须空"),
                  ("offcard", "自家进程落在非目标卡 ⇒ offcard 必须亮"),
                  ("fail", "桩 rc≠0 ⇒ 那一拍记 apps_ok=0，不许写成干净")):
    with tempfile.TemporaryDirectory() as td:
        rc, txt = run_watch(td, mode)
        data = [l for l in txt.splitlines() if l and not l.startswith("#")]
        check(rc == 0 and len(data) >= 2, "%s（取样器写出 ≥2 拍；rc=%d 拍=%d）" % (why, rc, len(data)), txt)
        has_other = any(re.search(r"other=\[[^\]]", l) for l in data)
        has_off = any(re.search(r"offcard=\[[^\]]", l) for l in data)
        if mode == "normal":
            check(has_other, why, "\n".join(data[-2:]))
            check(not has_off, why + "（且不误报 offcard）", "\n".join(data[-2:]))
            check(len(re.findall(r"^# card idx=", txt, re.M)) == len(CARDS)
                  and "target" in txt, "头部把每台卡的 idx/uuid/bdf 写全并标出目标卡", txt[:400])
        elif mode == "offcard":
            check(has_off, why, "\n".join(data[-2:]))
            check(not has_other, "自家进程不许被算成邻居（self_mark 认亲要成立）", "\n".join(data[-2:]))
        else:
            check(data and all("apps_ok=0" in l for l in data), why, "\n".join(data[-2:]))

# ── 4 apps_ok=0 的拍不算"没有"，也不算"有"
with tempfile.TemporaryDirectory() as td:
    fp = fixture(td, [beat(1, okv=0, other="1:777:42000:llama-server"), beat(2), beat(3)])
    rc, out = rep(fp)
    check(rc == 0 and "邻居进程明细：无" in out,
          "邻居只出现在 apps_ok=0 那一拍 ⇒ 不能进明细（没查到 ≠ 没有）", out)
    check("0.6" in out and "coverage" in out, "coverage 要把查询失败那拍算进分母（2/3）", out[:300])

# ── 5 轮尾单算
with tempfile.TemporaryDirectory() as td:
    fp = fixture(td, [beat(i, other="6:888:33000:sglang") for i in range(1, 9)])
    rc, out = rep(fp)
    m = re.search(r"beats=(\d+) body=(\d+)", out)
    check(bool(m) and int(m.group(1)) == 8 and int(m.group(2)) == 5,
          "轮尾 3 拍单算：8 拍 ⇒ body=5", out if not m else m.group(0))

# ── 6 措辞不许外推
with tempfile.TemporaryDirectory() as td:
    fp = fixture(td, [beat(1, mine="4:900:1000:cubb_gpu_test_bench"), beat(2, mine="4:900:1000:cubb_gpu_test_bench")])
    rc, out = rep(fp)
    idx_lines = "\n".join(l for l in out.splitlines() if l.strip().startswith("idx="))
    check("≠ 确认无人" in idx_lines, "无进程的卡必须带限定语（只在卡那一行上判）", idx_lines)
    for w in ("干净", "无邻居", "整机安静"):
        check(w not in idx_lines, "卡那一行不许出现『%s』这种外推词" % w, idx_lines)

# ── 7 负控：旧档案在同一幕上必然看不见邻居
with tempfile.TemporaryDirectory() as td:
    fp = fixture(td, [beat(i, mine="4:900:1000:cubb_gpu_test_bench", other="1:777:42000:llama-server")
                      for i in range(1, 7)])
    rc, out = rep(fp)
    check("有邻居进程" in out and "idx=1" in out, "新读数器在同一幕上必须点出 idx=1 有邻居", out)
    # 旧口径 = gpu_watch.txt 的形状：每行只有"自家 pid, 自家 uuid, 显存"（run31.sh 就是这么写的）
    old_watch = "\n".join("900, %s, 1000 MiB" % TGT for _ in range(6)) + "\n"
    foreign_lines = [l for l in old_watch.splitlines() if TGT not in l]
    check(foreign_lines == [],
          "负控：同一幕喂给旧档案（只记自家 pid 的 gpu_watch.txt）确实得出『看不到任何邻居』⇒ 洞是真的",
          len(foreign_lines))
    shell = os.path.join(HERE, "run31.sh")
    if os.path.isfile(shell):
        src = open(shell, encoding="utf-8").read()
        check("gpu_watch" in src and 'pgrep -f "$MINE"' in src,
              "负控前提还在：仓库里的 `run31.sh` 确实只把自家 pid 写进 gpu_watch.txt", "")
    else:
        CASES.append("SKIP 负控前提（这台机器上没有 %s 可读）" % shell)

# ── 8 BDF→NUMA 拼法：aarch 与 x86 两边都要能落到真实 sysfs 目录名
_c = NW.numa_cands("00000004:0B:00.0")                     # .31 上 nvidia-smi 给的形状
check("0004:0b:00.0" in _c, "aarch（.31）：00000004:0B:00.0 必须能拼出 sysfs 目录名 0004:0b:00.0", _c)
_c2 = NW.numa_cands("00000001:0F:00.0")
check("0001:0f:00.0" in _c2, "aarch：idx=0 那张卡同样要拼得出（八张卡全 None 就是旧实现的症状）", _c2)
_c3 = NW.numa_cands("0000:01:00.0")                        # x86（.30）上本来就是小写 4 位域号
check("0000:01:00.0" in _c3, "x86（.30）：原样形状仍要在候选里（别修好一边坏另一边）", _c3)
check(NW.numa_of("00000099:AA:00.0") is None, "读不到就照实回 None（宁可写未知，不许编 node 号）")
check(NW.numa_cands("") == [""] and NW.numa_cands("garbage") == ["garbage"],
      "畸形输入不许抛异常（取样器在跑分中间，崩一次整批取证就没了）", NW.numa_cands(""))

# ── 9/10 读数器：目录形状与 12-28 前那层嵌套（真档案上复现过的形状）
_L = [beat(i, other="1:777:42000:llama-server") for i in range(1, 5)]
with tempfile.TemporaryDirectory() as td:
    nested = os.path.join(td, "nbr", "neighbor.txt")       # 批次壳把 --out 当**文件**用 ⇒ 多出一层
    os.makedirs(nested)
    fixture_at(os.path.join(nested, "neighbor.txt"), _L)
    rc, out = rep(nested)
    check(rc == 0 and "拍数 4" in out and "又套了一层" in out,
          "入参=嵌套目录 ⇒ 仍要读到里面那份 neighbor.txt 并**说明**是按嵌套解析的", out[:300])
    rc2, out2 = rep(os.path.join(td, "nbr"))
    check(rc2 == 0 and "拍数 4" in out2, "入参=外层目录 ⇒ 先找 <目录>/neighbor.txt，再找嵌套那层", out2[:200])
    fp_plain = fixture_at(os.path.join(td, "flat", "neighbor.txt"), _L) if os.makedirs(
        os.path.join(td, "flat")) is None else ""
    rc3, out3 = rep(fp_plain)
    check(rc3 == 0 and "原样读" in out3, "入参本身就是档案 ⇒ 原样读并印出实际读的是哪个文件", out3[:200])

# ── 11 负控：拿不到档案 ⇒ rc=2，绝不退化成"没有邻居"
with tempfile.TemporaryDirectory() as td:
    empty = os.path.join(td, "empty"); os.makedirs(empty)
    rc, out = rep(empty)
    check(rc == 2 and "不能读成「没有邻居」" in out, "空目录 ⇒ rc=2 并写明这只说明档案不在", "rc=%d %s" % (rc, out[:200]))
    rc2, out2 = rep(os.path.join(td, "nope.txt"))
    check(rc2 == 2, "路径根本不存在 ⇒ 同样 rc=2（不是 0 也不是 1）", "rc=%d %s" % (rc2, out2[:120]))
    for w in ("明细：无", "邻居进程明细：无"):
        check(w not in out, "拒收输出里不许出现『%s』这种会被读成整机安静的字样" % w, out[:200])

print("\n".join(CASES))
print("── selftest_neighbor_watch_1228: PASS=%d FAIL=%d ──" % (NP, NF))
sys.exit(0 if NF == 0 else 1)
