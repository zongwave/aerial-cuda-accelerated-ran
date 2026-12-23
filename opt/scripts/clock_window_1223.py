#!/usr/bin/env python3
"""clock_window_1223.py —— 把某一轮的**起跑~收摊时间窗**对到 GPU 时钟流水上，算出那一轮实测跑在什么频率。

为什么需要（12-23）：`-lgc` 在 .31/.12 都锁不上（无 sudo），且这是**既定交付口径**（boost 跑），
所以不能靠"锁了频"来主张同条件；而 `gpu_watch.txt` 只有 pid/uuid/mem、`loadprofile.txt` 只有
util/mem ⇒ 八轮 K=50 的 PDSCH 余量跨度 12.3µs 到底是 DVFS 还是代码抖动，从前**无从计算**。
本脚本配合 `tools/clocklog31.sh`（15s 一采，runs31/clocks/gpu4.csv）补上这一维。

    python3 tools/clock_window_1223.py runs31/zE_r10 [runs31/cloneRepo_k50_r1 ...]
窗口来源（按优先级，全都取不到就用 result.json 的 mtime）：
  1) --start/--end 显式给（ISO UTC）
  2) 自研壳：`.stamp`(起跑 touch) → `so_attr`/`summary.txt`(收摊写)
  3) 仓库壳：`repo_provenance.txt` 里 `started_utc=…` → `summary.txt`/`result.json`
只有窗口与采样区间**有重叠**时才出统计；没覆盖就照实说没覆盖（不拿别的轮的数据冒充）。
"""
import argparse, csv, datetime as dt, os, re, sys

def parse_iso(s):
    s = s.strip().replace(" ", "T")
    if s.endswith("Z"):
        s = s[:-1]
    t = dt.datetime.strptime(s[:19], "%Y-%m-%dT%H:%M:%S")
    return t.replace(tzinfo=dt.timezone.utc)

def mtime(p):
    try:
        return dt.datetime.fromtimestamp(os.path.getmtime(p), dt.timezone.utc)
    except OSError:
        return None

def first_kv(path, key):
    """档案里 `key=YYYY-mm-dd HH:MM:SS` 形状的第一个值；取不到返回 None。"""
    if not os.path.isfile(path):
        return None
    for ln in open(path, errors="replace"):
        if key + "=" in ln:
            try:
                return parse_iso(ln.split(key + "=", 1)[1].strip())
            except Exception:
                return None
    return None


def window(d, a_start, a_end):
    if a_start and a_end:
        return parse_iso(a_start), parse_iso(a_end), "显式参数"
    # 锁频臂的壳把起止时刻写进了 CLOCK_LOCK_NOTE.txt —— 那是这一枚档案**自己**的自证，
    # 优先级放在仓库壳的 repo_provenance.txt 之前（不认它就得让人手抄 --start/--end，
    # 手抄是取证环节最容易出错的一步：抄错窗口会把"另一段时间的时钟"安到这轮头上）。
    note = os.path.join(d, "CLOCK_LOCK_NOTE.txt")
    st = first_kv(note, "started_utc")
    how = "CLOCK_LOCK_NOTE"
    if st is None:
        st = first_kv(os.path.join(d, "repo_provenance.txt"), "started_utc")
        how = "repo_provenance"
    en = first_kv(note, "ended_utc") if how == "CLOCK_LOCK_NOTE" else None
    if st is None:
        st = mtime(os.path.join(d, ".stamp"))
        how = "stamp mtime"
    if st is None:
        # 兜底：目录里**最旧**那个文件的 mtime ≈ 开跑时刻（壳先 touch yaml/配置，再往里写 summary）。
        # 拷过的档案（scp/tar 不带 -p）所有 mtime 都变成拷贝时刻 ⇒ st==en ⇒ 落到"取不到窗口"，
        # 宁可报 NOCOVER 也不拿一个假窗口去量时钟。
        sts = [m for m in (mtime(os.path.join(dp, f))
                           for dp, _, fs in os.walk(d) for f in fs) if m]
        if sts:
            st = min(sts)
            how = "目录最旧 mtime"
    if en is None:
        for n in ("summary.txt", "so_attr", "result.json"):
            en = en or mtime(os.path.join(d, n))
    if st and en and en > st:
        return st, en, how
    return None, None, "取不到窗口"

def rows_from_csv(path, need_power=False):
    """读时钟流水成 `[(ts, sm_MHz[, power_W, temp_C]), …]`；坏行跳过。
    流水是 `>>` 追加写的，尾部正好截到半行是常态，所以逐行 try。"""
    out = []
    if not os.path.isfile(path):
        return out
    for r in csv.DictReader(open(path, errors="replace")):
        try:
            if need_power:
                out.append((parse_iso(r["ts_utc"]), int(r["sm_clock_MHz"]),
                            float(r["power_W"]), int(r["temp_C"])))
            else:
                out.append((parse_iso(r["ts_utc"]), int(r["sm_clock_MHz"])))
        except Exception:
            pass
    return out


def measure(rows, st, en, need=3):
    """窗口内的实测时钟。返回 `(avg, cmin, cmax, n)`；覆盖不足返回 **None**（= 不可主张）。"""
    if not rows or not st or not en:
        return None
    win = [c for t, c in ((x[0], x[1]) for x in rows) if st <= t <= en]
    if len(win) < need:
        return None
    return (sum(win) / len(win), min(win), max(win), len(win))


def verdict(claim, avg, peak, tol=1.0, floor=97.0, cmin=None, cmax=None):
    """自述口径 vs 实测时钟。返回 `(status, why)`，status ∈ OK / MISMATCH / UNKNOWN。

    **单一事实源**：`clock_audit_1223.py`（离线核账）和 `score_run.py`（验收硬门）都必须走这里。
    两处各写一份判据，迟早会互相矛盾，而"两个官方工具给出相反结论"比没有门更糟。

    锁频口径有**两条**判据，缺一条就会漏（12-23 一天之内两条都有实证）：
      ① **均值**必须贴在 N（容差 tol）——抓"整轮口径就不对"（`zE50lk_r8`：自述 lgc1980，均值 2385）。
      ② **每一个采样**都必须在 N±tol（给了 `cmin/cmax` 才生效）——抓**短暂逃逸**。
         只看均值会漏：真锁频轮实测是 `min=max=1980`（`zE50lk_r3/r5/r6` 三枚全平），
         而 `zE50lk_r7` 有 5 个采样窜到 2520（我 14:20:5x 误 `-rgc` 造成的），均值 2003.9 刚好越过 1%；
         同样形状只要 3 个采样（均值 1994.3，偏 0.72%）就会被均值判"对得上"，可那一枚里有一根
         slot 翘到 **3118.9µs**。**锁住的卡物理上不可能读出 >N 的采样**——出现即"锁没保持住"，
         跟偏移多少无关。所以边界是**定义**不是容差：给 cmin/cmax 就按定义查。
    """
    m = re.fullmatch(r"lgc(\d+)", claim or "")
    if m:
        tgt = int(m.group(1))
        off = abs(avg - tgt) / tgt * 100.0
        if off > tol:
            return ("MISMATCH", "自述锁 %dMHz，实测均值 %.1f（偏 %.1f%%）" % (tgt, avg, off))
        if cmax is not None and cmax > tgt * (1.0 + tol / 100.0):
            return ("MISMATCH", "自述锁 %dMHz 但窗口内实测出现过 %dMHz——**锁没保持住**"
                    "（均值 %.1f 在容差内，是短暂逃逸；锁住的卡不该有任何一个采样高于锁值）"
                    % (tgt, cmax, avg))
        if cmin is not None and cmin < tgt * (1.0 - tol / 100.0):
            return ("MISMATCH", "自述锁 %dMHz 但窗口内实测下探到 %dMHz（锁的下限没生效，"
                    "均值 %.1f 被抬平看不出来）" % (tgt, cmin, avg))
        return ("OK", "")
    if claim == "boost":
        pk = peak or 0
        if pk and avg >= pk * floor / 100.0:
            return ("OK", "")
        return ("MISMATCH", "自述 boost，实测均值 %.1f 只有峰值 %s 的 %.1f%%"
                % (avg, pk, (avg / pk * 100.0) if pk else 0.0))
    return ("UNKNOWN", "档案没自述口径 ⇒ 只能报实测值，不参与同臂主张")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("runs", nargs="+")
    ap.add_argument("--csv", default=os.path.expanduser(
        "~/wzong/workspace/airan/runs31/clocks/gpu4.csv"))
    ap.add_argument("--start", default=None, help="ISO UTC，覆盖档案时间戳推断")
    ap.add_argument("--end", default=None, help="ISO UTC")
    a = ap.parse_args()
    if not os.path.isfile(a.csv):
        print("没有时钟流水 %s ⇒ 先起 tools/clocklog31.sh" % a.csv); return 1
    rows = rows_from_csv(a.csv, need_power=True)
    if not rows:
        print("时钟流水是空的（只有表头）"); return 1
    span = "%s ~ %s" % (rows[0][0].strftime("%H:%M:%S"), rows[-1][0].strftime("%H:%M:%S"))
    rc = 0
    for d in a.runs:
        d = d.rstrip("/")
        tag = os.path.basename(d)
        st, en, how = window(d, a.start, a.end)
        if not st:
            print("%-20s 无窗口（%s）⇒ 时钟无从归属" % (tag, how)); rc = 1; continue
        win = [x for x in rows if st <= x[0] <= en]
        print("%-20s 窗口 %s~%s UTC(%s) 覆盖 %d/%d 采样%s"
              % (tag, st.strftime("%H:%M:%S"), en.strftime("%H:%M:%S"), how,
                 len(win), len(rows), "  流水区间 %s" % span if not win else ""))
        if len(win) < 3:
            print("     覆盖不足（<3 个采样）⇒ 本轮时钟**不可主张**"
                  "（也可能是档案被 scp/tar 拷过导致 mtime 变成拷贝时刻 ⇒ 用 --start/--end 显式给窗口）")
            rc = 1; continue
        clk = [x[1] for x in win]
        print("     SM 时钟 min=%d avg=%.0f max=%d MHz；功率峰 %.1fW；温度峰 %d℃"
              % (min(clk), sum(clk) / len(clk), max(clk),
                 max(x[2] for x in win), max(x[3] for x in win)))
        lo = sum(1 for c in clk if c < max(clk))
        print("     低于峰值采样的比例 %d/%d ⇒ %s"
              % (lo, len(clk), "有降频迹象（同臂两轮这个比例/均值差得多就不能算同时钟）"
                 if lo else "全程贴在峰值"))
    return rc

if __name__ == "__main__":
    sys.exit(main())
