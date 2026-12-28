#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""跑分轮次的**邻居取样器**（12-28 新增，来源 GitHub issue #1 环境注 + opt/notes/gpu_identity_1228.md）

要补的洞：`gpu_guard` 的 `other=[]` 与 1s 探针的 `foreign` **都只看我们那张卡**
（守卫只对自家 bench 做 `pgrep`，探针文件头写着"挂在目标卡上但不属于 self"）
⇒ 另外七张卡上有没有人跑过，二十多轮以来**没有任何档案**。
本工装只做一件事：**每 5s 把整机全部计算进程抄一遍**，连同"这张表到底查成没查成"一起落档。

设计约束（写死在这里，别在下一棒被"顺手"改掉）：
* **旁挂**，不进 `rundir`、不碰 `tools/run31.sh`（它的 md5 是身份门的一部分）；输出目录由调用方给；
* `apps_ok=0` 的拍 = `nvidia-smi` 那次查询失败 ⇒ **没查到 ≠ 干净**，那些拍要从"确认没有"的证据里剔掉
  （与 `inwindow_probe_1226.py` 同一约定）；
* 只记录不判分：判据在 `score_run.py` 与人工判读里，这里**不产生** PASS/FAIL；
* 进程名读不到就写 `?`（别人的进程 `/proc` 可能没权限）⇒ **名字缺失不等于进程不存在**，
  归属看 uuid+pid+显存，别拿"名字是 ?"当"大概是自己的"。

输出（`<out>/neighbor.txt`）：
  # 头若干行：卡表 `# card idx=4 uuid=GPU-98ff… bdf=00000004:0B:00.0 numa=4`、self、interval
  HH:MM:SS.mmm <epoch_ms> seq=<n> apps_ok=<0|1> load5=<x> ncards_seen=<k>
     mine=[<idx>:<pid>:<MiB>:<cmd>  …]      # 命令行落在 self_mark 下的进程（**任何卡**上都算）
     other=[<idx>:<pid>:<MiB>:<cmd> …]      # 其余全部（这才是新买到的那一层）
     offcard=[<idx>:<pid>:…  …]             # 自己的进程出现在**非目标卡**上（守卫那层的补集，双保险）

用法（跑分壳里，后台起 + 轮尾停；照抄探针那套 `setsid nohup … </dev/null &`）：
  setsid nohup python3 tools/neighbor_watch_1228.py --out runs31/<tag>_nbr \
      --duration <预算秒> </dev/null >>runs31/<tag>_nbr/watch.stderr 2>&1 &
"""
import argparse
import os
import subprocess
import sys
import time


def sh(args, timeout=8):
    try:
        p = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout
    except Exception as exc:                                  # 超时/权限/命令不在 ⇒ 一律算"这次没查到"
        return 9, "ERR %s" % exc


def card_map():
    rc, out = sh(["nvidia-smi", "--query-gpu=index,uuid,pci.bus_id", "--format=csv,noheader"])
    cards = {}
    if rc != 0:
        return cards
    for ln in out.splitlines():
        parts = [x.strip() for x in ln.split(",")]
        if len(parts) >= 3:
            cards[parts[1]] = (parts[0], parts[2])
    return cards


def numa_cands(bus):
    """sysfs 里那张卡的目录名有哪几种拼法（按可能性排序）。

    `nvidia-smi` 的 `pci.bus_id` 给的是 8 位域号 + 大写（`00000004:0B:00.0`），
    而 sysfs 目录名两边不一样：`.31`（aarch）是 `0004:0b:00.0`，x86 是 `0000:xx:00.0`。
    旧实现只拼"域号前面补三个 0"这一种 ⇒ 在 `.31` 上八张卡**全部**读不到，
    12-28 abort1228a 那 388 拍档案里 `numa=None` 就是这么来的（邻居在哪条 NUMA 上白丢了）。
    """
    dom, _, rest = bus.partition(":")
    out = []
    if dom and rest:
        try:
            n = int(dom, 16)
            out += ["%04x:%s" % (n, rest.lower()), "%08x:%s" % (n, rest.lower())]
        except ValueError:
            pass
    out += [bus, bus.lower()]
    if dom and rest:
        out.append("%s:%s" % (dom[-4:], rest.lower()))
    return list(dict.fromkeys(out))


def numa_of(bus):                                             # sysfs 读不到就回 None（照实写"未知"）
    for cand in numa_cands(bus):
        try:
            with open("/sys/bus/pci/devices/%s/numa_node" % cand) as fh:
                v = fh.read().strip()
                if v and v != "-1":
                    return v
        except Exception:
            pass
    return None


def cmd_of(pid):
    """整条 cmdline（**不截断**）；读不到 ⇒ "?"。认亲必须用整条：
    真 bench 的 vectors 路径常常排在 48 个字符之后，拿截断串认亲会把自家进程认成邻居。"""
    try:
        with open("/proc/%s/cmdline" % pid, "rb") as fh:
            c = fh.read().replace(b"\0", b" ").decode("utf-8", "replace").strip()
        return c or "?"
    except Exception:
        return "?"                                            # 无权限/刚退场 ⇒ 名字缺失，不代表进程不存在


def disp(c, cap=48):
    return (c[:cap] + "…") if len(c) > cap else c


def apps():
    """⇒ (ok, [(uuid, pid, mem_mb)])；ok=False 表示这拍**没查到**，不能当"干净"用。"""
    rc, out = sh(["nvidia-smi", "--query-compute-apps=gpu_uuid,pid,used_memory", "--format=csv,noheader"])
    if rc != 0 or not out.strip():
        if rc != 0:
            return False, []
        # 空表是合法结果（整机没进程），但只在 rc=0 时才算数
        return True, []
    rows = []
    for ln in out.splitlines():
        p = [x.strip() for x in ln.split(",")]
        if len(p) >= 3:
            try:
                rows.append((p[0], p[1], int(p[2].split()[0])))
            except Exception:
                rows.append((p[0], p[1], -1))
    return True, rows


def load5():
    try:
        with open("/proc/loadavg") as fh:
            return fh.read().split()[0]
    except Exception:
        return "?"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--duration", type=float, default=7200.0)
    ap.add_argument("--interval", type=float, default=5.0)
    ap.add_argument("--target-uuid", default="GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648")
    ap.add_argument("--self-mark", default="/home/ft/wzong/workspace/airan")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    path = os.path.join(a.out, "neighbor.txt")
    cards = card_map()
    tidx = cards.get(a.target_uuid, ("?", "?"))[0]
    with open(path, "w") as f:
        f.write("# 邻居取样器 12-28：每拍抄一次**整机**计算进程；apps_ok=0 的拍**不算**"
                "「确认没有」（详见 opt/scripts/neighbor_watch_1228.py 头注释）\n")
        for uuid, (idx, bus) in sorted(cards.items(), key=lambda kv: int(kv[1][0])):
            star = " target" if uuid == a.target_uuid else ""
            f.write("# card idx=%s uuid=%s bdf=%s numa=%s%s\n" % (idx, uuid, bus, numa_of(bus), star))
        f.write("# target_uuid=%s target_idx=%s self=%s interval_s=%s\n"
                % (a.target_uuid, tidx, a.self_mark, a.interval))
        f.flush()
        t0 = time.time()
        seq = 0
        while time.time() - t0 < a.duration:
            seq += 1
            ok, rows = apps()
            mine, other, offcard = [], [], []
            for uuid, pid, mem in rows:
                idx, _ = cards.get(uuid, ("?", "?"))
                c = cmd_of(pid)
                ent = "%s:%s:%d:%s" % (idx, pid, mem, disp(c))
                if a.self_mark and (a.self_mark in c or a.self_mark in disp(c)):
                    mine.append(ent)
                    if idx != tidx:
                        offcard.append(ent)
                else:
                    other.append(ent)
            now = time.time()
            stamp = time.strftime("%H:%M:%S", time.gmtime(now)) + ".%03d" % int(now % 1 * 1000)
            seen = len({r[0] for r in rows}) if ok else 0   # 这一拍"看见有进程"的卡数（不是被查询的卡数）
            f.write("%s %d seq=%d apps_ok=%d load5=%s ncards_seen=%d mine=[%s] other=[%s] offcard=[%s]\n"
                    % (stamp, int(now * 1000), seq, 1 if ok else 0, load5(), seen,
                       " ".join(mine), " ".join(other), " ".join(offcard)))
            f.flush()
            time.sleep(max(0.0, a.interval - (time.time() - now)))
        f.write("# end seq=%d elapsed_s=%.0f\n" % (seq, time.time() - t0))
    return 0


if __name__ == "__main__":
    sys.exit(main())
