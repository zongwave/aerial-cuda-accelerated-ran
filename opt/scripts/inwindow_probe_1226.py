#!/usr/bin/env python3
"""inwindow_probe_1226.py —— 跑分**窗内**的 1 秒级"目标卡上有谁的进程"档案（只记录，不判分）。

补的是一个**结构性盲区**，不是"多写一份日志"：
  1) 两壳的 gpu_guard（`opt/scripts/run31.sh` 与 `opt/scripts/run_cmcc_bench.sh`）是**只盯自己 pid** 的：
     `pgrep -f "$MINE"` → `--query-compute-apps` → `grep "^$p,"` ⇒ SEEN/OTHER 全从**我们自己的 pid** 里算。
     所以 `other=[]` 的真义只是"**我们的 bench 没挂到别的卡上**"，
     **不含**"目标卡上没有别人的进程"这层意思——那层从来没人记过。
  2) 轮内 `loadprofile.txt` 是 20~28s 采样，且 `bench_other` 只数**别人的 bench 进程名**
     ⇒ 别人的非 bench CUDA 作业（推理/训练脚本）在两次采样之间来去 ⇒ 档案里看不见。
     §5.5.69 那枚唯一越线（槽8 单点、残差 +46.6µs、n=1/616）正是卡在这一层查不到证据。

为什么不用 `nvidia-smi` CLI（实测，12-26 18:0x UTC，`.31` GPU#4 正被 bench 占着）：
     CLI 单发 `--query-compute-apps` **5.29s**、`--query-gpu` **1.91s** ⇒ 一拍 10s，等于没升级。
     常驻 NVML 进程稳态：**util+clock+mem 25~142ms、compute-procs 3~310ms** ⇒ 1s 一拍才成立。

⚠ 用途边界：**只记录不判分**。拿它回溯作废已入库的轮次 = 换判据，得另写预登记。

用法（本仓后台惯例）：
    setsid nohup python3 opt/scripts/inwindow_probe_1226.py --gpu 4 --out "$RUNDIR" \
        --dur 3600 --interval 1 </dev/null >/dev/null 2>&1 &
产物： $RUNDIR/window_probe1s.txt
    # 头三行是口径（uuid / self_mark / 实测每拍耗时），随后每行：
    HH:MM:SS.mmm epoch_ms load5=x util=% sm=MHz mem=MiB self=n foreign=n apps_ok=0|1 fapps=[pid:MiB 名字 ...]
      （apps_ok=0 ⇒ 这拍 NVML 查询失败，**没查到 ≠ 干净**，别当 foreign=0 用）
    self     = 命令行落在 --self-mark 路径根之下、且挂在目标卡的进程（bench 本体 + 自家 measure 层都算）
    foreign  = 挂在**目标卡**上但不属于 self 的 CUDA 进程 ← guard 的 other 看不见的那一层
"""
import argparse
import os
import re
import sys
import time

DEF_MARK = os.path.expanduser("~/wzong/workspace/airan")


def cmdline(pid, proc="/proc"):
    try:
        with open(os.path.join(proc, str(pid), "cmdline"), "rb") as f:
            return f.read().replace(b"\0", b" ").decode("utf-8", "replace").strip()
    except Exception:                                     # noqa: BLE001
        return ""                                         # 进程刚走/无权限 ⇒ 空串，交给调用方判 foreign


def classify(apps, self_pids, proc="/proc"):
    """apps: [(pid, mem_mib)] —— **已经是"挂在目标卡上的计算进程"**（NVML 的设备级 API 就是设备作用域，
    不需要再比 uuid；比 uuid 反而要逐进程反查句柄，12-26 那版就是这么把自己绕进一坨三元表达式的）。
    ⇒ (self_n, foreign_n, [(pid, mem, 进程名)])。纯函数，可离线自检。"""
    nself, f = 0, []
    for pid, mem in apps:
        if pid in self_pids:
            nself += 1
            continue
        cl = cmdline(pid, proc)
        name = os.path.basename(cl.split(" ")[0]) if cl else "?"
        f.append((pid, mem, name or "?"))
    return nself, len(f), f


def self_pids_of(self_mark, proc="/proc"):
    """自己人的 pid = **整条命令行落在自家路径根 self_mark 之下**。

    为什么用"路径锚"而不是进程名（12-26 自检抓出来的）：
      * 只认 `cubb_gpu_test_bench -i` 这种**进程名**会把**同机别人**在别的路径下跑的 bench 也算成 self
        ⇒ 那是最坏的错法：真正该暴露的 foreign 被自己人名单吃掉了；
      * 两壳自己的 MINE 也是锚在绝对路径上的（`run_cmcc_bench.sh` 用 `$BEXE -i`、
        `run31.sh` 用 `-i $PERM/vectors`），这里保持一致；
      * 自家 measure.py 也在目标卡上有上下文（12-26 冒烟实测 foreign=1 python3:286MiB 就是它），
        路径锚天然把它算成 self。
    ⚠ 两个方向的失效都写清楚：
      * 别人的命令行里恰好出现同一个路径（例如照我们的档案复现时 cd 进来了）⇒ 会被误算 self；
        这种机器把 self_mark 收窄到**本轮的 rundir**；
      * 我们的 bench 部署在 self_mark 之外 ⇒ 会被误算 foreign。**后者是安全方向**（宁可多报，不可漏报）。
    """
    out = set()
    for d in os.listdir(proc):
        if not d.isdigit():
            continue
        if self_mark in cmdline(d, proc):
            out.add(int(d))
    return out


def load5(proc="/proc"):
    try:
        with open(os.path.join(proc, "loadavg")) as f:
            return f.read().split()[0]
    except Exception:                                     # noqa: BLE001
        return "?"


def main():
    ap = argparse.ArgumentParser(description="窗内 1s 采样：目标卡上有谁的进程（只记录不判分）")
    ap.add_argument("--gpu", type=int, required=True)
    ap.add_argument("--out", required=True, help="rundir；写 window_probe1s.txt")
    ap.add_argument("--dur", type=int, default=3600, help="采样总时长（秒），到点自己收摊")
    ap.add_argument("--interval", type=float, default=1.0)
    ap.add_argument("--self-mark", default=DEF_MARK,
                    help="自家路径根：命令行落在其下算 self（默认 %(default)s）；共享机器上收窄到本轮 rundir 更稳")
    a = ap.parse_args()
    try:
        import pynvml as N
    except Exception as e:                                     # noqa: BLE001
        sys.exit("import pynvml 失败（%s）⇒ 不出档案，宁缺毋假" % e)
    N.nvmlInit()
    h = N.nvmlDeviceGetHandleByIndex(a.gpu)
    uuid = N.nvmlDeviceGetUUID(h).decode() if isinstance(N.nvmlDeviceGetUUID(h), bytes) else N.nvmlDeviceGetUUID(h)
    os.makedirs(a.out, exist_ok=True)
    path = os.path.join(a.out, "window_probe1s.txt")
    tick_cost = []
    with open(path, "a") as fp:
        fp.write("# inwindow_probe1226 gpu=%d uuid=%s interval_s=%s self_mark='%s' start=%s host=%s\n"
                 % (a.gpu, uuid, a.interval, a.self_mark, time.strftime("%FT%TZ", time.gmtime()),
                    os.uname().nodename))
        fp.write("# self=命令行落在 self_mark 下且挂在目标卡 / foreign=挂在目标卡但非 self（gpu_guard 的 other 不含这层）\n")
        fp.write("# ⚠ 只记录不判分：回溯作废已入库轮次 = 换判据，需另写预登记\n")
        fp.flush()
        end = time.time() + a.dur
        while time.time() < end:
            t0 = time.time()
            util = sm = mem = -1
            apps, apps_ok, err = [], 0, ""
            try:                                            # 这三个查不到也别把"有谁的进程"那半丢掉
                util = N.nvmlDeviceGetUtilizationRates(h).gpu
                sm = N.nvmlDeviceGetClockInfo(h, N.NVML_CLOCK_SM)
                mem = N.nvmlDeviceGetMemoryInfo(h).used // 1048576
            except Exception as exc:                        # noqa: BLE001
                err = "stat:" + repr(exc)[:60]
            try:
                apps = [(int(pp.pid), int(getattr(pp, "usedGpuMemory", None) or -1) // 1048576)
                        for pp in N.nvmlDeviceGetComputeRunningProcesses(h)]
                apps_ok = 1                                 # 字段名坑：本机的 pynvml 是 usedGpuMemory，不是 usedMemory
            except Exception as exc:                        # noqa: BLE001
                apps, err = [], (err + " procs:" + repr(exc)[:60]).strip()
            tick_cost.append(time.time() - t0)
            sp = self_pids_of(a.self_mark)
            ns, nf, f = classify(apps, sp)
            now = time.time()
            line = ("%s.%03d %d load5=%s util=%d sm=%d mem=%d self=%d foreign=%d apps_ok=%d fapps=[%s]"
                    % (time.strftime("%H:%M:%S", time.gmtime(now)), int(now * 1000) % 1000, int(now * 1000),
                       load5(), util, sm, mem, ns, nf, apps_ok, " ".join("%d:%d:%s" % t for t in f)))
            if err:
                line += " err=%s" % err
            fp.write(line + "\n")
            fp.flush()
            time.sleep(max(0.0, a.interval - (time.time() - t0)))
        med = sorted(tick_cost)[len(tick_cost) // 2] if tick_cost else -1
        p90 = sorted(tick_cost)[int(0.9 * (len(tick_cost) - 1))] if tick_cost else -1
        fp.write("# end=%s n=%d 每拍耗时 med=%.0fms p90=%.0fms（超过 interval ⇒ 实际节拍比标称慢，读数按本行折）\n"
                 % (time.strftime("%FT%TZ", time.gmtime()), len(tick_cost), med * 1000, p90 * 1000))
    return 0


if __name__ == "__main__":
    sys.exit(main())
