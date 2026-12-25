#!/usr/bin/env python3
"""kprof_top_1223.py —— 把 nsys 导出的 sqlite 摊成**kernel 级**账：谁吃了多少、分位多长、哪条流在空转。

为什么需要：K=50 的容量档案只有 28 个 per-slot 数，判据却看 max ⇒ 想知道"那根 +12µs 的尖刺是谁"
必须有 per-kernel 分布（均值只能定结构性靶子，p99/max 才定尾部）。
⚠ 这是**描述性**工具，与 PASS/FAIL 无关；轨迹来自 nsys 诊断轮（带工装开销），**不许**拿它的墙钟
   去比容量轮，只用来排"先动哪个 kernel"。

用法：python3 kprof_top_1223.py <prof.sqlite> [--top 20] [--stream-hist] [--ch N]
兼容表名：CUPTI_ACTIVITY_KIND_KERNEL 与 CUPTI_ACTIVITY_KIND_CONCURRENT_KERNEL（不同 nsys 版本二选一）。
"""
import argparse
import sqlite3
import statistics as st
import sys


def table(c):
    have = {r[0] for r in c.execute(
        "SELECT name FROM sqlite_master WHERE type='table'")}
    for t in ("CUPTI_ACTIVITY_KIND_CONCURRENT_KERNEL", "CUPTI_ACTIVITY_KIND_KERNEL"):
        if t in have:
            return t, have
    sys.exit("sqlite 里没有 kernel 活动表（有的表：%s）⇒ nsys 版本/采集项不对" % sorted(have)[:12])


def q(pairs, key):
    """pairs=[(name, dur_us)...] 聚合成 {name: {...}}。"""
    g = {}
    for n, d in pairs:
        g.setdefault(n, []).append(d)
    out = []
    for n, v in g.items():
        v.sort()
        out.append({
            "name": n, "n": len(v), "tot": sum(v), "mean": st.mean(v),
            "p50": v[len(v) // 2], "p95": v[min(len(v) - 1, int(len(v) * 0.95))],
            "max": v[-1],
        })
    out.sort(key=lambda r: -r["tot"])
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("db")
    ap.add_argument("--top", type=int, default=20)
    ap.add_argument("--stream-hist", action="store_true", help="再按 stream 摊一份占用")
    ap.add_argument("--ch", type=int, default=0,
                    help="只看某个 stream（0=全部；stream 号见 --stream-hist）")
    a = ap.parse_args()

    c = sqlite3.connect(a.db)
    T, have = table(c)
    # 名字：短期表用 shortName，长期表用 demangledName，都在 StringIds 里
    col = "demangledName"
    try:
        c.execute("SELECT demangledName FROM %s LIMIT 1" % T)
    except sqlite3.OperationalError:
        col = "shortName"

    rows = c.execute(
        "SELECT COALESCE(s.value,'<未解析>') AS nm, (k.end-k.start)/1000.0 AS us, k.streamId "
        "FROM %s k LEFT JOIN StringIds s ON s.id = k.%s" % (T, col)).fetchall()
    if not rows:
        sys.exit("%s 是空的 ⇒ 采集没抓到 kernel（graphs 模式记得 --cuda-graph-trace=node）" % T)
    span = c.execute("SELECT MIN(start), MAX(end) FROM %s" % T).fetchone()
    total_us = (span[1] - span[0]) / 1000.0
    print("表=%s  kernel 记录=%d  轨迹跨度=%.3f s" % (T, len(rows), total_us / 1e6))

    if a.ch:
        rows = [r for r in rows if r[2] == a.ch]
        print("（只看 stream %d：记录 %d 条）" % (a.ch, len(rows)))

    print("\n%-58s %6s %10s %9s %9s %9s %9s" %
          ("kernel（按总耗时排序）", "n", "总(ms)", "均值µs", "p50", "p95", "max"))
    for r in q([(x[0][:58], x[1]) for x in rows], None)[:a.top]:
        print("%-58s %6d %10.2f %9.1f %9.1f %9.1f %9.1f"
              % (r["name"], r["n"], r["tot"] / 1000.0, r["mean"], r["p50"], r["p95"], r["max"]))
    busy = sum(x[1] for x in rows)
    print("\n所有 stream 合计 busy=%.1f ms（占轨迹跨度 %.1f%%）⇒ 这是**各流并发的并集上限**，"
          "不是单卡占用率" % (busy / 1000.0, 100.0 * busy / total_us))

    if a.stream_hist:
        print("\n--- 按 stream ---")
        per = {}
        for nm, d, s in rows:
            per.setdefault(s, []).append(d)
        for s in sorted(per):
            v = per[s]
            print("  stream %-4d n=%-7d busy=%8.2f ms  mean=%6.1fµs  p99=%7.1f  max=%8.1f"
                  % (s, len(v), sum(v) / 1000.0, st.mean(v),
                     v[min(len(v) - 1, int(len(v) * 0.99))], max(v)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
