#!/usr/bin/env python3
"""ncu_sol_1223.py —— 把 `ncu_ul_1223.sh` 落的 `sol_raw.csv` 读成一句能用的话。

**为什么要有这个脚本**（12-23）：占上行 SM·µs **62.9%** 的 `eqMmseSoftDemapKernel` 从来没做过
roofline，而"该往哪打"完全取决于它是**带宽受限**还是**算力/延迟受限**——两种情况的正确手段是相反的：
带宽受限 ⇒ 减 DRAM 往返（L2 驱逐提示、融合 `EqCoef` 往返）；算力/延迟受限 ⇒ 指令级与占用率。
从 `--page details` 的散文里扒数字容易看串行，raw 页一 kernel 一行，直接对齐计数器。

**口径**：ncu 那轮是 `--clock-control none` + 自己按 CMCC yaml `freq` 锁 **1980** ⇒ 与主口径一致。
这点要紧：同一个 kernel 在 2520 下 DRAM 需求 ≈59% of 864GB/s，在 1980 下同样的字节摊到 1.27 倍
时间上 ⇒ ≈**46%**。用错时钟会把"延迟受限"读成"带宽受限"。

判据（写死在这里，别在别的文件里再写一份）：
  - `dram__throughput` ≥ `BW_HEAVY`(默认 65%) 且不小于 SM 那一路 −10pp ⇒ **带宽受限**
  - 否则 `sm__throughput` ≥ `SOL_HEAVY`(默认 65%) ⇒ **算力受限**
  - 两个 roof 都没碰到 ⇒ **延迟/受限类型未定**：这时必须看占用率与停顿原因，**不许**因为
    "数字都不高"就随手挑一个方向（那等于回到拍脑袋）。
静态预算（`OPTIMIZATIONS.md` §5.5.4）：每次 launch 逻辑字节 ≈ **184MB**（EqCoef 读 73 + LLR 写 68
+ DataRx 读 34 + ReeDiagInv 8.5），`dram__bytes` 比它小是**正常的**（L2 命中），大则有额外往返。

⚠ 那个 **184MB 是上行 `eqMmseSoftDemap` 专属**的。判下行五核（`ncu_dl_1223.sh` 那一棒）时**必须**
`--static-mb 0`，否则输出里会拿上行的预算去除下行的字节数，造出一个看着像结论的假比值。
"""
import argparse, csv, io, os, re, sys

BW_HEAVY = 65.0      # dram__throughput 到这就算"带宽受限"
SOL_HEAVY = 65.0     # sm__throughput 到这就算"算力受限"
PEAK_BW_GBS = 864.0  # L20 显存带宽（口径来源：§5.5.4 用的同一个数）
STATIC_BYTES_MB = 184.0

WANT = [
    ("dur_us",     r"^gpu__time_duration\.sum$"),
    ("sm_pct",     r"^sm__throughput\.avg\.pct_of_peak_sustained_elapsed$"),
    ("mem_pct",    r"^gpu__compute_memory_throughput\.avg\.pct_of_peak_sustained_elapsed$"),
    # 12-23 实测更正：ncu 2025.3.0 的 `--page raw` 里 DRAM 那一路叫 **gpu__dram_throughput.***
    # （列 238），`dram__throughput.*` 是老命名/别的 section 才有。之前只认后者，
    # 于是把**明明采到了**的一轮判成"采不到"，白扔了一次 UL roofline 板窗（14 passes × 2 launch）。
    # 两种命名都认，取先命中的；都没有才算真缺。
    ("dram_pct",   r"^(gpu__dram_throughput|dram__throughput)\.avg\.pct_of_peak_sustained_elapsed$"),
    ("dram_Bps",   r"^dram__bytes\.sum\.per_second$"),   # 绝对带宽兜底（见下面的折算）
    ("dram_bytes", r"^dram__bytes\.sum$"),
    ("dram_rd",    r"^dram__bytes_read\.sum$"),
    ("dram_wr",    r"^dram__bytes_write\.sum$"),
    ("l2_hit",     r"^lts__t_sector_hit_rate\.pct$"),
    ("l1_hit",     r"^l1tex__t_sector_hit_rate\.pct$"),
    ("occ_pct",    r"^sm__warps_active\.avg\.pct_of_peak_sustained_active$"),
    ("theo_occ",   r"^sm__maximum_warps_per_active_cycle_pct$"),
    ("regs",       r"^launch__registers_per_thread$"),
    ("waves",      r"^launch__waves_per_multiprocessor$"),
]


def load_raw(path):
    """ncu `--csv --page raw` → `[{col: value}]`。raw 页第二行是单位，得跳掉。"""
    if not os.path.isfile(path):
        return [], []          # 缺文件不是异常：调用方要把它报成"没有数据"，而不是抛栈
    rows = list(csv.reader(io.open(path, encoding="utf-8", errors="replace")))
    rows = [r for r in rows if r and any(x.strip() for x in r)]
    if not rows:
        return [], []
    head = [h.strip().strip('"') for h in rows[0]]
    body = rows[1:]
    if len(body) >= 1 and _looks_like_units(body[0]):
        body = body[1:]
    return head, [dict(zip(head, [c.strip().strip('"') for c in r])) for r in body]


def _looks_like_units(row):
    """单位行：绝大多数单元格不是数字（`%` / `us` / `byte` / 空）。"""
    cells = [c.strip().strip('"') for c in row]
    nums = sum(1 for c in cells if re.fullmatch(r"-?[\d,]+(\.\d+)?([eE][-+]?\d+)?", c or "x"))
    return len(cells) > 3 and nums < len(cells) / 2.0


def num(rec, pat):
    for k, v in rec.items():
        if re.search(pat, k, re.I):
            m = re.search(r"-?[\d,]+(?:\.\d+)?(?:[eE][-+]?\d+)?", v or "")
            if m:
                return float(m.group(0).replace(",", ""))
    return None


def stalls(rec):
    """所有含 stall 的计数器按值降序（WarpStateStats 的列名各版本不一样，所以按形状抓）。"""
    out = []
    for k, v in rec.items():
        if "stall" not in k.lower():
            continue
        m = re.search(r"-?[\d,]+(?:\.\d+)?(?:[eE][-+]?\d+)?", v or "")
        if m:
            try:
                out.append((float(m.group(0).replace(",", "")), k))
            except ValueError:
                pass
    out.sort(reverse=True)
    return out[:5]


PIPE_RE_CYC = re.compile(r"^sm__pipe_(\w+)_cycles_active\.avg\.pct_of_peak_sustained_elapsed$", re.I)
PIPE_RE_INST = re.compile(r"^sm__inst_executed_pipe_(\w+)\.avg\.pct_of_peak_sustained_elapsed$", re.I)


def pipes(rec):
    """把管道级计数器抓出来：`[(名字, 值, 口径)]`，按值降序。

    为什么要单独抓：`sm__throughput` 只是**各子管道里的最大值**，它说"71.9%"却不说**是谁**。
    同样是"算力受限"，ALU 打满（整数/位运算/索引算术）和 FMA/Tensor 打满是完全不同的改法，
    而这两种在 L20 的 RAN 核里都常见。这些列本来就在 `--page raw` 里，不额外花板窗。
    """
    out = []
    for k, v in rec.items():
        m = PIPE_RE_CYC.match(k.strip())
        if m:
            out.append((m.group(1), num(rec, "^" + re.escape(k.strip()) + "$"), "cycles"))
            continue
        m = PIPE_RE_INST.match(k.strip())
        if m:
            out.append((m.group(1), num(rec, "^" + re.escape(k.strip()) + "$"), "inst"))
    return sorted([x for x in out if x[1] is not None], key=lambda x: -x[1])


def classify(d):
    """返回 `(标签, 依据, 建议)`。口径见文件头。"""
    dram, sm, mem = d.get("dram_pct"), d.get("sm_pct"), d.get("mem_pct")
    if dram is None or sm is None:
        return ("采不到", "关键计数器缺位（sm__%s / dram 那一路%s）"
                % ("缺" if sm is None else "在", "缺" if dram is None else "在"),
                "先分清是**没采到**还是**计数器改名了**：`head -1 sol_raw.csv | tr , \\n | grep dram`；"
                "真缺再查 ncu_run.log 的 ERR_NVGPUCTRPERM。**不许**拿缺计数的轮下结论")
    if dram >= BW_HEAVY and dram >= sm - 10.0:
        return ("带宽受限", "dram %.1f%% ≥ %.0f%% 且不小 SM 10pp 以上" % (dram, BW_HEAVY),
                "减 DRAM 往返：L2 驱逐提示（bit-exact 由构造保证）→ 再谈 EqCoef 往返融合")
    if sm >= SOL_HEAVY:
        p = d.get("pipes") or []
        who = ("顶到屋顶的是 **%s** 管道（%.1f%%%s）"
               % (p[0][0], p[0][1], "，" + p[1][0] + " %.1f%%" % p[1][1] if len(p) > 1 else "")
               ) if p else "（本轮 CSV 里没有管道级计数器 ⇒ 只能说'SM 忙'，说不出**哪条**管道）"
        return ("算力受限", "sm__throughput %.1f%% ≥ %.0f%%；%s" % (sm, SOL_HEAVY, who),
                "指令级：**少发指令**才有效（把 warp 内同值的标量提到 uniform 通路、合并碎访问、"
                "削减非常量除模）；位级一致性靠 golden 兜")
    return ("两个 roof 都没碰到（延迟/依赖主导）",
            "dram %.1f%% / sm %.1f%% 都 < %.0f%%" % (dram, sm if sm is not None else -1, SOL_HEAVY),
            "先看占用率与停顿原因（下面 top stalls），**不要**因为'数字都不高'就挑一个方向")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv", nargs="?", default="runs31/ncu_ul_1223/sol_raw.csv")
    ap.add_argument("--peak-bw", type=float, default=PEAK_BW_GBS, help="显存峰值带宽 GB/s")
    ap.add_argument("--static-mb", type=float, default=STATIC_BYTES_MB, help="§5.5.4 的静态字节预算")
    a = ap.parse_args()
    src = a.csv
    if os.path.isdir(a.csv):
        # "一种核一棒"是 12-23 18:10 实测逼出来的（`--launch-count` 是**全局**上限，
        # 五种核的正则 + `--launch-count 2` 只采到最先命中的那枚核两次，其余四种零枚）
        # ⇒ 产物按核分子目录。判读要能一次吞下一棵目录树，否则五枚核要手敲五条命令、
        # 还容易漏掉某一种（漏掉 = 那枚核的结论是"没测过"，不是"没问题"）。
        import glob
        # 只认**一层子目录**里的那份：`<根>/<核名>/sol_raw.csv`。
        # 不用 `**` 递归——根目录上还躺着 12-23 那次 launch-count 事故的
        # `sol_raw.csv`（同一枚核重复两行），递归会把它和后面的按核分档混在一起，
        # 等于拿一次坏数据给好数据投票。
        subs = sorted(glob.glob(os.path.join(a.csv, "*", "sol_raw.csv")))
        direct = os.path.join(a.csv, "sol_raw.csv")
        files = [f for f in (subs or ([direct] if os.path.isfile(direct) else []))
                 if os.path.getsize(f) > 0]
        head, recs = [], []
        for f in files:
            h, r = load_raw(f)
            head = head or h
            recs += r
        src = "%s（目录里 %d 份非空 sol_raw.csv：%s）" % (
            a.csv, len(files), ", ".join(os.path.relpath(f, a.csv).replace("/sol_raw.csv", "")
                                         for f in files) or "无")
    else:
        head, recs = load_raw(a.csv)
    if not recs:
        why = ("目录里没有非空 sol_raw.csv（**没采到 ≠ 没问题**）" if os.path.isdir(a.csv)
               else "文件不存在" if not os.path.isfile(a.csv) else "只有表头/没有 kernel 行")
        print("%s：%s ⇒ **没有数据就是没有数据**，别拿空表下结论" % (src, why))
        return 2
    print("来源 %s：%d 行（每行一次 launch）" % (src, len(recs)))
    bad = 0
    for i, r in enumerate(recs):
        d = {k: num(r, p) for k, p in WANT}
        # 兜底折算：pct 那一路没采到时用 dram__bytes.sum.per_second / 峰值带宽。
        # 这是**下限**（gpu__dram_throughput 取的是各子单元的最大值，折算值是平均带宽），
        # 所以只允许把"够不够 65%"往保守方向判：折算值 >=65% 才算带宽受限。
        if d.get("dram_pct") is None and d.get("dram_Bps"):
            d["dram_pct"] = d["dram_Bps"] / (a.peak_bw * 1e9) * 100.0
            d["dram_src"] = "（由 dram__bytes.sum.per_second 折算，是**下限**）"
        name = r.get("Kernel Name") or r.get("Kernel_Name") or "?"
        # ⚠ 必须在 classify() **之前**塞进 d：否则"算力受限"那支永远读不到管道名，
        #      只会重复一遍"SM 忙"——那正是这个函数要解决的问题。
        d["pipes"] = pipes(r)
        tag, why, todo = classify(d)
        print("\n== launch %d  %s" % (i, name[:110]))
        if d.get("dur_us"):
            print("   时长 %.1fµs" % d["dur_us"])
        print("   SOL：SM %s%%  计算内存 %s%%  DRAM %s%%%s"
              % (_f(d.get("sm_pct")), _f(d.get("mem_pct")), _f(d.get("dram_pct")),
                 d.get("dram_src", "")))
        if d.get("dram_bytes") and d.get("dur_us"):
            gbs = d["dram_bytes"] / (d["dur_us"] * 1e-6) / 1e9
            print("   DRAM 实走 %.1fMB（读 %.1f / 写 %.1f）⇒ **%.0f GB/s = %.1f%% of %.0f**"
                  % (d["dram_bytes"] / 1e6, (d.get("dram_rd") or 0) / 1e6,
                     (d.get("dram_wr") or 0) / 1e6, gbs, gbs / a.peak_bw * 100.0, a.peak_bw))
            if a.static_mb > 0:
                print("   对照静态预算 %.0fMB/launch ⇒ 实测/静态 = %.0f%%"
                      "（<100%% 正常：L2 命中；>100%% 说明有额外往返）"
                      % (a.static_mb, d["dram_bytes"] / 1e6 / a.static_mb * 100.0))
            else:
                print("   静态预算：本轮**没给**（--static-mb 0）——默认那 184MB 只属于上行"
                      " `eqMmseSoftDemap`（§5.5.4），下行核各有各的逻辑字节，**不许套用**；"
                      "要这个比值就先把该核的读/写清单算出来再传进来")
        print("   L2 命中 %s%%  L1 命中 %s%%  达成占用 %s%%（理论 %s%%）  regs %s  waves %s"
              % (_f(d.get("l2_hit")), _f(d.get("l1_hit")), _f(d.get("occ_pct")),
                 _f(d.get("theo_occ")), _f(d.get("regs"), 0), _f(d.get("waves"))))
        if d["pipes"]:
            print("   管道：" + "  ".join("%s=%s(%s)" % (n, _f(v), k) for n, v, k in d["pipes"][:5]))
        sp = num(r, r"^sass__inst_executed_register_spilling$")
        if sp is not None:
            print("   寄存器溢出指令 %d%s" % (sp, "" if sp == 0 else
                  "  ⇒ **非 0 = 溢到 local，DRAM 流量会反增**（§5 里 deRM 那条就是这么判死的）"))
        st = stalls(r)
        if st:
            print("   top stalls：" + "  ".join("%s=%s" % (k.split(".")[0].split("__")[-1], _f(v, 2))
                                                for v, k in st))
        print("   ⇒ **%s**（%s）" % (tag, why))
        print("   ⇒ 下一步：%s" % todo)
        if tag == "采不到":
            bad += 1
    print("\n判据：dram ≥ %.0f%% 且不小 SM 10pp ⇒ 带宽受限；否则 sm ≥ %.0f%% ⇒ 算力受限；"
          "都不到 ⇒ 延迟主导（看停顿，别猜方向）" % (BW_HEAVY, SOL_HEAVY))
    return 1 if bad else 0


def _f(v, nd=1):
    return "—" if v is None else ("%.*f" % (nd, v))


if __name__ == "__main__":
    sys.exit(main())
