#!/usr/bin/env python3
"""nvdisasm -c 的 SASS ⇒ 每函数总条数 + 每个"回边循环体"的条数（解析动态数用的原料）。

用法：
  nvdisasm -c kernel.cubin > k.nvd.txt
  python3 opt/tools/sass_loop_bodies.py k.nvd.txt                      # 总览
  python3 opt/tools/sass_loop_bodies.py k.nvd.txt --fn 'fused_dl_rm' \\
          --ops 'MUFU\\.RCP|I2F\\.RP|F2I\\.FTZ\\.U32\\.TRUNC|IABS'        # 这类指令落在环内还是环外
  python3 opt/tools/sass_loop_bodies.py --selftest                      # 合成输入自检（不是 GPU 实测）

⚠ 12-25 实测修掉的一枚**静默截断**（这工具原来就这么错着）：地址正则写的是 `[0-9a-f]{4}`，
   而 4096 条指令 × 16B 正好 = 0x10000 ⇒ **超过 4096 条的核，后面的指令一个都匹配不上**。
   在 C69 的 `fused_dl_rm_and_modulation<1>` 上：老写法数到 4096 条，真值是 47792 条——**静默丢掉 89%**，
   而"循环体条数"照样打印得像正常工作，于是"某类指令全在循环体外"这种结论会凭前 9% 的代码得出。
   现在地址宽度用 `{4,}`，并另加一条"恰好 4096 条 ⇒ 可疑"的自检门（㉑ 类错误的双保险）。
"""
import argparse, collections, re, sys

# 地址宽度必须是 {4,}：见文件头那枚 0x10000 边界
RE_SEC = re.compile(r"\.text\.(\w+)")
RE_INS = re.compile(r"\s+/\*([0-9a-f]{4,})\*/\s+(.*?);")
RE_LABEL = re.compile(r"^(\.L_x_\d+):")
SUSPECT = 4096          # 恰好等于地址进位边界的条数 ⇒ 十有八九是被截断了


def parse(lines):
    """⇒ ({函数名: [(地址, 指令文本), ...]}, {函数名: {指令下标: label}})

    ⚠ 第二个返回值不能省（12-25 实测）：老写法把 label **覆盖**在它前一条指令上，
      于是"作为跳转目标的指令"既不计进总数、也数不进 opcode——`fused_dl_rm_and_modulation<0>`
      有 5314 个 label / 47072 条指令（11%），其中就含 MUFU.RCP。现在指令一条都不丢，
      label 另存一张表，回边检测照用，opcode 归因才是全量的。
    """
    fns = {}
    label_at = {}
    cur = None
    for ln in lines:
        if ".text." in ln and "----" in ln:
            m = RE_SEC.search(ln)
            if m:
                cur = m.group(1)
                fns[cur] = []
                label_at[cur] = {}
            continue
        if cur is None:
            continue
        m = RE_INS.match(ln)
        if m:
            fns[cur].append((int(m.group(1), 16), m.group(2).strip()))
            continue
        m2 = RE_LABEL.match(ln.strip())
        if m2 and fns[cur]:
            label_at[cur][len(fns[cur]) - 1] = m2.group(1)
    return fns, label_at


def loops_of(ins, labels_here=None):
    """回边循环体 = BRA 跳回**更靠前**的 label ⇒ [(起点 idx, 终点 idx), ...]"""
    labels = {v: i for i, v in (labels_here or {}).items()}
    out = []
    for i, (a, x) in enumerate(ins):
        m = re.search(r"BRA `?\((\.L_x_\d+)\)", x)
        if m and m.group(1) in labels and labels[m.group(1)] < i:
            out.append((labels[m.group(1)], i))
    return out


def report(path, fn_rx, ops_rx):
    fns, label_at = parse(open(path))
    if not fns:
        sys.exit("%s：一枚函数都没解析出来 ⇒ nvdisasm 输出格式不对/版本不匹配（它可能对这枚 cubin"
                 "报了 'Old format' 警告），别把空表当'没有循环'" % path)
    for f, ins in fns.items():
        total = len(ins)
        if total == 0 or (fn_rx and not fn_rx.search(f)):
            continue
        loops = loops_of(ins, label_at.get(f))
        inside = set()
        for s, e in loops:
            inside.update(range(s, e + 1))
        n_in_loop = len(inside)
        top_addr = max((a for a, x in ins), default=0)
        print("%s 总=%d 回边循环体=%d 个（覆盖 %d 条）最高地址=0x%x" % (f, total, len(loops), n_in_loop, top_addr))
        if total == SUSPECT:
            print("   ⚠ 条数恰好 %d = 0x10000/16 ⇒ 高度怀疑被地址宽度截断（见文件头）。"
                  "现在这份解析不该再出现这种情况，出现就说明又有人收紧了正则" % SUSPECT)
        print("   循环体区间：%s" % (" ".join("[%d,%d]=%d" % (s, e, e - s + 1) for s, e in loops) if loops else "（无）")
              if len(loops) <= 12 else
              "   循环体区间：%d 个，最大 %d 条，合计覆盖 %d 条（区间太多不逐条列）"
              % (len(loops), max(e - s + 1 for s, e in loops), n_in_loop))
        if ops_rx:
            by = collections.Counter()
            where = collections.Counter()
            for i, (a, x) in enumerate(ins):
                m = re.match(r"(?:@!?U?P\d+\s+)?([A-Z][A-Z0-9_.]*)", x)
                if not m:
                    continue
                op = m.group(1)
                if not ops_rx.search(op):
                    continue
                by[op] += 1
                where[("%s|%s" % (op, "环内" if i in inside else "环外"))] += 1
            if not by:
                print("   （这颗核里没有 --ops 匹配的指令）")
            for op, n in by.most_common():
                print("   %-30s 共 %4d 条：环内 %-4d 环外 %-4d" % (op, n, where["%s|环内" % op], where["%s|环外" % op]))
            # 环外的聚集地址段：判断"是不是冷分支/初始化路径"用的下一步线索
            outs = collections.Counter()
            for i, (a, x) in enumerate(ins):
                if i in inside:
                    continue
                m = re.match(r"(?:@!?U?P\d+\s+)?([A-Z][A-Z0-9_.]*)", x)
                if m and ops_rx.search(m.group(1)):
                    outs[(a // 0x800) * 0x800] += 1
            if outs:
                print("   环外聚集地址段 top6：%s"
                      % ", ".join("0x%x×%d" % (k, v) for k, v in outs.most_common(6)))
    return 0


SAMPLE = "\n".join([
    "//--------------------- .text._Z3bigPv --------------------------",
    "        /*0000*/                   MOV R1, R0;",
    "       /*ff00*/                   MUFU.RCP R2, R3;",
    ".L_x_1:",
    "       /*10000*/                   I2F.RP R8, R9;",
    "       /*10010*/                   BRA `(.L_x_1);",
    "       /*10ff0*/                   IABS R10, R11;",
    "//--------------------- .text._Z4tinyPv --------------------------",
    "        /*0000*/                   EXIT;",
])


def selftest():
    ok = bad = 0

    def ck(cond, msg):
        nonlocal ok, bad
        if cond:
            ok += 1
            print("  ok   " + msg)
        else:
            bad += 1
            print("  FAIL " + msg)

    fns, label_at = parse(SAMPLE.splitlines())
    big = fns["_Z3bigPv"]
    ck(len(big) == 5, "5 条指令一条不丢（含 0x10000 以上的 5 位地址；老的 {4} 写法只会数到 2 条）实得 %d" % len(big))
    ck(label_at["_Z3bigPv"] == {1: ".L_x_1"},
       "label 另存一张表，不再覆盖前一条指令（实得 %s）" % (label_at["_Z3bigPv"],))
    loops = loops_of(big, label_at["_Z3bigPv"])
    ck(loops == [(1, 3)], "回边循环体切成 [1,3]：MUFU(压着 label，是跳转目标) 在环内、MOV/IABS 在环外（实得 %s）" % (loops,))
    inside = set(range(loops[0][0], loops[0][1] + 1)) if loops else set()
    ck(big[1][1].startswith("MUFU") and 1 in inside,
       "压在 label 下的那条指令仍被统计且判在环内（老写法会把它整条抹掉 ⇒ '全在环外'是这么来的）")
    ck(all(i not in inside for i, (a, x) in enumerate(big) if x.startswith("IABS")),
       "环外的 IABS 归到环外（'全在环外'这种结论必须能被合成样本证伪）")
    ck(len(fns) == 2 and len(fns["_Z4tinyPv"]) == 1, "按 .text. 段切函数，小函数不受大函数影响")
    print("自检 %d/%d%s" % (ok, ok + bad, "" if bad == 0 else "  ← 解析器有问题，别拿它的输出谈归因"))
    return 0 if bad == 0 else 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="*")
    ap.add_argument("--fn", default="", help="只看核名匹配这个正则的（默认全量）")
    ap.add_argument("--ops", default="", help="另外统计这些 opcode 落在环内/环外（正则，如 'MUFU\\.RCP|IABS'）")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if not a.paths:
        sys.exit("缺输入：先 nvdisasm -c <cubin> > x.nvd.txt，再把它传进来（或 --selftest）")
    rc = 0
    for p in a.paths:
        print("### %s" % p)
        rc |= report(p, re.compile(a.fn) if a.fn else None, re.compile(a.ops) if a.ops else None)
    return rc


if __name__ == "__main__":
    sys.exit(main())
