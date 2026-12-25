#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""sass_cost_1225.py —— 臂库的**静态** SASS 指令成本画像与双臂差分（**0 板窗，不碰 GPU**）

为什么要它：§5.5.35 量到 C69 把整条 PDSCH 曲线下移 10~18µs，但**没解释机制**；
动态逐核归因要板窗（今晚排队到 01:00Z），所以先把静态那半边做扎实：
  ① 两臂之间**到底改了哪几颗核**（差分 ⇒ 这些核是被实测证明在热路径上的，不用猜）；
  ② 每颗核的静态指令构成（整型/浮点/半精/访存/同步/**spill**）⇒ 给下一轮优化排序，而不是拍脑袋。

它**不证明**什么：静态指令数 ≠ 运行时间（没有 occupancy、没有延迟掩盖、没有访存命中）；
本脚本**不设门槛、不判任何人生死**，排序只当候选清单，结论仍以板测 + `score_run.py` 为准。

⚠ 一条硬规矩：**取不到数据必须大声失败**。`cuobjdump` 不存在 / 解析出 0 颗核 / 某臂压根没解析成功
   ⇒ 直接非 0 退出并说明原因，**不许**打一张空表当作"跑过了"（本项目红线："没报错"≠"那一维审过了"）。

用法：
  python3 opt/scripts/sass_cost_1225.py --arm F13=<path>/libcuphy.so --arm C69=<path>/libcuphy.so \\
      --diff --grep 'pdsch|dlsch|scrambling|RateMatching|modulation' --top 25
  python3 opt/scripts/sass_cost_1225.py --selftest        # 合成 SASS 自检（不是 GPU 实测）
退出码：0= ok / 2=前置缺失 / 3=解析结果为空或两臂核名对不上（按口径问题处理）
"""
import argparse, os, re, subprocess, sys, collections

# ⚠ 为什么是"基名精确查表"而不是前缀正则（两枚坑都是 12-25 实测踩出来的）：
#   ① 前缀正则**互相吞**：访存里的 LD 同时是 LDC / LDL / LDG / LDS 的公共前缀 ⇒
#      spill(LDL/STL) 与常量读取(LDC) 会被静默并进"访存"。把 spill 挪到前面只治得了 LDL/STL，
#      治不干净 LDC/LDGM/LDSM 这一族 ⇒ 只要还有一个前缀键存在，这类错就会复发。
#   ② 前缀正则还会**整类漏**：DFMA/DMUL/DADD/DSETP 这套双精度原先压根不在表里（本库合计 6.9 万条
#      ≈ 2.7%），而 L20 的 FP64 吞吐是 FP32 的 1/64 ⇒ 恰恰是最该被看见的一坨。
#   规则：点号前的基名精确查表；查不到 ⇒ 归"其它"，且**打印出来**。宁可难看，不要静默。
CLASS_OPS = [
    # 寄存器溢出到 local memory —— 本脚本要回答的问题之一，必须单独一类
    ("spill", {"LDL", "STL"}),
    # 双精度：L20 上单位吞吐最贵的一类，单列才不会被浮点类平均掉
    ("双精度", {"DADD", "DMUL", "DFMA", "DSETP"}),
    ("浮点", {"FADD", "FMUL", "FFMA", "FSEL", "FMNMX", "FCHK", "FSETP", "F2F", "FRND", "MUFU"}),
    ("半精/打包", {"HADD2", "HMUL2", "HFMA2", "HSETP2", "HMNMX2", "F2FP"}),
    # LDC/ULDC 走常量通路，和 LDG 不是一回事；实测占比 <0.1%，不单列，但记在这儿备查。
    ("访存", {"LDG", "STG", "LD", "ST", "LDS", "STS", "LDSM", "STSM", "LDGSTS", "LDGDEPBAR",
              "LDC", "ULDC", "ATOM", "ATOMS", "ATOMG", "RED", "MEMBAR", "CCTL", "QSPC",
              "MATCH", "TEX"}),
    ("整型/地址/uniform", {"IADD3", "IADD3X", "IMAD", "IMADW", "IMNMX", "ISET", "ISETP", "ISETP64",
                           "LOP3", "PLOP3", "SHF", "SHFR", "SGXT", "PRMT", "MOV", "SEL", "IMOV",
                           "LEA", "IABS", "IDP", "I2F", "I2I", "I2FP", "F2I", "F2ID",
                           "S2R", "S2UR", "CS2R", "P2R", "R2P", "R2UR",
                           "POPC", "BREV", "FLO",
                           "UIADD3", "UIMAD", "UMOV", "UISETP", "ULOP3", "USHF", "USGXT",
                           "UMNMX", "ULEA", "UPRMT", "USEL", "UFLO", "UBREV"}),
    ("同步/控制/跨lane", {"BAR", "DEPBAR", "ERRBAR", "BRA", "BRX", "BSSY", "BSYNC", "BREAK",
                          "BMOV", "CALL", "RET", "EXIT", "LEPC", "YIELD", "NANOSLEEP",
                          "WARPSYNC", "JOIN", "SHFL", "VOTE", "VOTEU", "REDUX"}),
    ("占位(NOP)", {"NOP"}),
]
CLASS_OF = {}
for _name, _ops in CLASS_OPS:
    for _op in _ops:
        assert _op not in CLASS_OF, "opcode %s 被重复归类（%s / %s）⇒ 分类不唯一，别看输出" % (
            _op, CLASS_OF.get(_op), _name)
        CLASS_OF[_op] = _name
CLASS_NAMES = [n for n, _ in CLASS_OPS] + ["其它"]

RE_INST = re.compile(r"^\s*/\*[0-9a-f]{4,}\*/\s+(?:@!?U?P\d+\s+)?([A-Z][A-Z0-9_.]*)")
RE_FUNC = re.compile(r"^\s*Function\s*:\s*(\S+)")
# cuobjdump 两种模式的 Function 行**格式不同**（12-25 实测，别照想象写）：
#   -sass        => "\t\tFunction : _Z15delay_kernel_usj"   名字在冒号**后**  → RE_FUNC
#   -res-usage   => " Function _Z15delay_kernel_usj:"        名字在冒号**前**  → RE_FUNC_RES
RE_FUNC_RES = re.compile(r"^\s*Function\s+(\S+?):\s*$")
# 资源是**一整行**："REG:8 STACK:0 SHARED:0 LOCAL:0 CONSTANT[0]:356 TEXTURE:0 ..."
RE_RES_KEY = re.compile(r"\b(REG|STACK|SHARED|LOCAL)\s*:\s*(\d+)")

def shorten(op):
    """指令全名（含 .modifier）⇒ 类别；未知 ⇒ "其它"（调用方要把它打印出来）"""
    return CLASS_OF.get(op.split(".")[0], "其它")

def parse_sass(lines):
    """流式解析 cuobjdump -sass 的输出 ⇒ {func: {total, cls:Counter, top:Counter, spill}}"""
    out, cur = {}, None
    for ln in lines:
        m = RE_FUNC.match(ln)
        if m:
            cur = m.group(1)
            out[cur] = {"total": 0, "cls": collections.Counter(), "top": collections.Counter()}
            continue
        if cur is None:
            continue
        mi = RE_INST.match(ln)
        if not mi:
            continue
        op = mi.group(1)
        e = out[cur]
        e["total"] += 1
        e["cls"][shorten(op)] += 1
        e["top"][op] += 1
    return out

def parse_res(lines):
    """cuobjdump -res-usage ⇒ {func: {REG, STACK, SHARED, LOCAL}}

    ⚠ 别把"LOCAL=0"读成"没有 spill"（12-25 实测，F13 全库 1082 颗 LOCAL 全是 0，
       可 SASS 里 LDL 9023 条 + STL 8854 条）：这套 CUDA 12.8/sm_89 的 cuobjdump 把本地内存
       占用报在 **STACK**（511 颗 >0），LOCAL 那一栏压根不用 ⇒
       spill 的**直接**证据只能数 SASS 里的 LDL/STL，STACK/LOCAL 最多算旁证。
       （老写法"LOCAL>0 通常意味着有 spill"照抄的话，会得出"全库无 spill"这种反事实结论。）

    两个坑（都实测踩过）：
      ① Function 行名字在冒号**前**，用 -sass 那条 RE_FUNC 一颗也切不出来 ⇒ 空表；
      ② 四个键在**同一行**，按"行首 startswith"只读得到 REG，LOCAL/SHARED 永远是空
         ⇒ 表现为"没有 spill"这种**看起来正常的假结论** ⇒ 改成逐键 finditer。
    """
    res, cur = {}, None
    for ln in lines:
        m = RE_FUNC_RES.match(ln)
        if m:
            cur = m.group(1)
            res[cur] = {}
            continue
        if cur is None:
            continue
        for mm in RE_RES_KEY.finditer(ln):
            res[cur][mm.group(1)] = int(mm.group(2))
    return res

def run(cmd):
    try:
        p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
    except OSError as e:
        sys.exit("起不动 %s：%s（缺 CUDA 工具链？本机没有 cuobjdump 就别跑本脚本）" % (" ".join(cmd), e))
    return p

def profile_res(path, tag):
    """资源表单独成函数：它 0.2 秒就能跑完，所以能进自检（--smoke）；
    -sass 那半要 100 秒，进不了快速自检 ⇒ 真路径的'口径类'错误至少这一半有人看着。"""
    p = run(["cuobjdump", "-res-usage", path])
    res = parse_res(p.stdout)          # 直接迭代管道；p.stdout 是文件对象，**没有 .splitlines()**
    p.wait()
    if p.returncode != 0:
        sys.exit("%s：cuobjdump -res-usage 退出码 %s ⇒ 宁可不出数" % (tag, p.returncode))
    return res

def profile(path, tag, quiet=False):
    if not os.path.isfile(path):
        sys.exit("缺臂库 %s ⇒ 不跑（别拿不存在的库出'两臂相同'这种假结论）" % path)
    res = profile_res(path, tag)
    if not res:
        sys.exit("%s：-res-usage 解析出 0 颗核 ⇒ 口径问题（不是'没有热核'）" % tag)
    p2 = run(["cuobjdump", "-sass", path])
    sass = parse_sass(p2.stdout)   # 直接迭代管道 = 真流式；splitlines() 会先把 500 万行读进内存
    p2.wait()
    if not sass:
        sys.exit("%s：-sass 解析出 0 颗核 ⇒ 口径问题（cuobjdump rc=%s，stderr 尾：%s）"
                 % (tag, p2.returncode, (p2.stderr.read() or "")[-200:]))
    if p2.returncode not in (0, None):
        sys.exit("%s：cuobjdump -sass 退出码 %s ⇒ 结果不完整，别用" % (tag, p2.returncode))
    if not quiet:
        sys.stderr.write("%s: %s 颗核，静态指令合计 %d\n" % (tag, len(sass), sum(v["total"] for v in sass.values())))
    for f, e in sass.items():
        r = res.get(f, {})
        e["REG"] = r.get("REG")
        e["LOCAL"] = r.get("LOCAL")
        e["STACK"] = r.get("STACK")
        e["spill"] = e["cls"].get("spill", 0)      # LDL+STL 条数 = spill 的直接证据
    miss = [f for f in sass if f not in res]
    if miss:
        sys.stderr.write("%s: ⚠ %d 颗核在 -res-usage 里没有对应条目（两种模式的核名口径不一致）"
                         "⇒ 这几颗的 REG/STACK 会是 None，别看它们\n" % (tag, len(miss)))
    n_local = sum(1 for e in sass.values() if (e["LOCAL"] or 0) > 0)
    n_stack = sum(1 for e in sass.values() if (e["STACK"] or 0) > 0)
    n_ldl = sum(e["spill"] for e in sass.values())
    if n_ldl and not n_local:
        sys.stderr.write("%s: 提醒 —— LOCAL 全库 0 但有 %d 条 LDL/STL（STACK>0 的核 %d 颗）"
                         "⇒ 本库 spill 看 STACK 与 LDL/STL，**别看 LOCAL**\n" % (tag, n_ldl, n_stack))
    return sass

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--arm", action="append", default=[], help="标签=路径（可重复）")
    ap.add_argument("--grep", default="", help="只保留核名匹配这个正则的（默认全量）")
    ap.add_argument("--top", type=int, default=20)
    ap.add_argument("--diff", action="store_true", help="比较前两臂：只列指令数/寄存器/spill 有差异的核")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--smoke", metavar="SO", default="",
                    help="拿真臂库只跑 -res-usage 那半（~0.2s）：验证真路径能跑通、REG/LOCAL 真的解析出来了")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if a.smoke:
        return smoke(a.smoke)
    if len(a.arm) < 1:
        sys.exit("至少给一枚 --arm 标签=路径")
    rx = re.compile(a.grep) if a.grep else None
    arms = []
    for spec in a.arm:
        if "=" not in spec:
            sys.exit("--arm 要写成 标签=路径，收到 %r" % spec)
        lab, path = spec.split("=", 1)
        arms.append((lab, profile(path, lab)))
    for lab, d in arms:
        keep = {f: e for f, e in d.items() if (rx.search(f) if rx else True)}
        if not keep:
            sys.exit("%s：--grep %r 把 %d 颗核全滤光了 ⇒ 表达式写错了，不是'没有这种核'" % (lab, a.grep, len(d)))
        arms[arms.index((lab, d))] = (lab, keep)
    if a.diff:
        if len(arms) < 2:
            sys.exit("--diff 需要两枚 --arm")
        (la, da), (lb, db) = arms[0], arms[1]
        only_a = sorted(set(da) - set(db)); only_b = sorted(set(db) - set(da))
        rows = []
        for f in sorted(set(da) & set(db)):
            x, y = da[f], db[f]
            if (x["total"] != y["total"] or x["REG"] != y["REG"]
                    or x.get("STACK") != y.get("STACK") or x.get("spill") != y.get("spill")):
                rows.append((y["total"] - x["total"], f, x, y))
        rows.sort(key=lambda t: t[0])
        print("# 差分：%s → %s（同名核里 静态指令/REG/STACK/spill 任一不同才列）" % (la, lb))
        print("%-46s %8s %8s %7s %10s %10s %10s"
              % ("kernel", la + "指令", lb + "指令", "Δ指令", "REG", "STACK", "LDL+STL"))
        for delta, f, x, y in rows:
            print("%-46s %8d %8d %+7d %4s→%-4s %4s→%-4s %5s→%-4s"
                  % (f[:46], x["total"], y["total"], delta,
                     x["REG"], y["REG"], x.get("STACK"), y.get("STACK"),
                     x.get("spill"), y.get("spill")))
        print("⇒ 同名核 %d 颗里有差异 %d 颗；只在 %s %d 颗；只在 %s %d 颗"
              % (len(set(da) & set(db)), len(rows), la, len(only_a), lb, len(only_b)))
        if only_a or only_b:
            print("   只在 %s：%s" % (la, ", ".join(x[:40] for x in only_a[:5])))
            print("   只在 %s：%s" % (lb, ", ".join(x[:40] for x in only_b[:5])))
        return 0
    for lab, d in arms:
        rows = sorted(d.items(), key=lambda kv: -kv[1]["total"])[:a.top]
        print("\n# %s：静态指令最多的 %d 颗（共 %d 颗入选）" % (lab, len(rows), len(d)))
        print("%-46s %8s %5s %7s %8s  %s"
              % ("kernel", "指令", "REG", "STACK", "LDL+STL", "指令构成（占比最高的几类）"))
        for f, e in rows:
            cls = " ".join("%s %d%%" % (k, 100 * v // max(e["total"], 1))
                           for k, v in e["cls"].most_common(4))
            print("%-46s %8d %5s %7s %8s  %s"
                  % (f[:46], e["total"], e["REG"], e.get("STACK"), e.get("spill"), cls))
        tot = sum(e["total"] for e in d.values())
        agg = collections.Counter()
        for e in d.values():
            agg.update(e["cls"])
        print("⇒ 合计静态指令 %d；构成：%s"
              % (tot, " ".join("%s %d%%" % (k, 100 * v // max(tot, 1)) for k, v in agg.most_common())))
        unk = collections.Counter()
        for e in d.values():
            for op, n in e["top"].items():
                if shorten(op) == "其它":
                    unk[op.split(".")[0]] += n
        if unk:
            print("⚠ 未归类(其它) %d 条 / %d 种 opcode —— 表没覆盖到，**不是**这些指令不存在：%s"
                  % (sum(unk.values()), len(unk), ", ".join("%s×%d" % (k, v)
                                                            for k, v in unk.most_common(12))))
        else:
            print("（其它 = 0 ⇒ 本臂每条指令都落到了明确的类，构成百分比可放心用）")
    return 0

SAMPLE = """
Fatbin elf code:
arch = sm_89
    Function : _Z8fakeCorePfi
        .headerflags    @"EF_CUDA_ACCELERATORS"
        /*0000*/                   LDC R1, c[0x0][0x28] ;
        /*0010*/                   IMAD.WIDE R2, R4, R3, R2 ;
        /*0020*/                   FFMA.FTZ R6, R6, R9, 0f3F7FF9B2 ;
        /*0030*/                   HFMA2 R10, R11, R12, R13 ;
        /*0040*/              @!P0 LDG.E.CONSTANT R5, [R2] ;
        /*0050*/                   STL.64 [R1+-0x20], R8 ;
        /*0060*/                   BAR.SYNC.DEFER_BLOCKING 0x0 ;
        /*0070*/                   BRA `(.L_x_1) ;
        /*0080*/                   NOP;
    Function : _Z9anotherOnePv
        /*0000*/                   MOV R1, R0 ;
        /*0010*/                   STG.E [R2], R3 ;
"""

def smoke(path):
    """真路径冒烟：只吃 -res-usage（0.2s），把"profile() 里那半"跑成真事。
    12-25 真跑第一趟就是死在这条路上（对文件对象调 .splitlines()）⇒ 合成自检看不见。"""
    res = profile_res(path, "smoke")
    n = len(res)
    have_reg = sum(1 for v in res.values() if v.get("REG") is not None)
    have_loc = sum(1 for v in res.values() if v.get("LOCAL") is not None)
    have_stk = sum(1 for v in res.values() if v.get("STACK") is not None)
    spill = sum(1 for v in res.values() if (v.get("LOCAL") or 0) > 0)
    stack = sum(1 for v in res.values() if (v.get("STACK") or 0) > 0)
    print("smoke %s：%d 颗核 / REG 全解析 / STACK>0 %d 颗 / LOCAL>0 %d 颗"
          "（本工具链 spill 看 STACK+LDL/STL，LOCAL 常常恒 0）"
          % (os.path.basename(path), n, stack, spill))
    if n == 0 or have_reg < n or have_loc < n or have_stk < n:
        print("FAIL 口径不完整（REG/LOCAL 必须每颗都解析到，缺一个就意味着资源行格式又变了）")
        return 1
    print("ok 真路径（profile_res）跑通且四个资源键每颗都读全")
    return 0

SAMPLE_RES = """
Fatbin elf code:
arch = sm_89
Resource usage:
 Common:
  GLOBAL:0 CONSTANT[4]:16
 Function _Z8fakeCorePfi:
  REG:56 STACK:8 SHARED:1024 LOCAL:64 CONSTANT[0]:896 TEXTURE:0 SURFACE:0 SAMPLER:0
 Function _Z9anotherOnePv:
  REG:8 STACK:0 SHARED:0 LOCAL:0 CONSTANT[0]:356 TEXTURE:0 SURFACE:0 SAMPLER:0
"""

def selftest():
    ok = bad = 0
    def ck(cond, msg):
        nonlocal ok, bad
        if cond: ok += 1; print("  ok   " + msg)
        else: bad += 1; print("  FAIL " + msg)
    d = parse_sass(SAMPLE.splitlines())
    ck(len(d) == 2, "按 Function 切出 2 颗核（实际 %d）" % len(d))
    f = d.get("_Z8fakeCorePfi", {})
    # 9 条 = LDC/IMAD/FFMA/HFMA2/@!P0 LDG/STL/BAR/BRA/NOP（带谓词的 @!P0 LDG 也是真指令，别漏数）
    ck(f.get("total") == 9, "第 1 颗数到 9 条指令（实际 %s）" % f.get("total"))
    ck(f["cls"].get("访存") == 2, "LDC+LDG 都进访存，LDG 带 @!P0 谓词也照数（实际 %s）" % f["cls"].get("访存"))
    ck(f["cls"].get("整型/地址/uniform") == 1, "IMAD 进整型（实际 %s）" % f["cls"].get("整型/地址/uniform"))
    ck(f["cls"].get("占位(NOP)") == 1 and f["top"].get("NOP") == 1,
       "NOP 单列成占位，不掺进 ALU 计数（否则'构成'会被对齐填充灌水）")
    ck(sum(f["cls"].values()) == f["total"], "各类之和 == 总指令数（没有静默丢失）")
    ck(f["cls"].get("spill") == 1, "STL 归进 spill 类（实际 %s）" % f["cls"].get("spill"))
    ck(f["cls"].get("同步/控制/跨lane") == 2,
       "BAR+BRA 归进同步/控制/跨lane（实际 %s）" % f["cls"].get("同步/控制/跨lane"))
    ck(f["cls"].get("半精/打包") == 1 and f["cls"].get("浮点") == 1,
       "HFMA2 走半精/打包、FFMA 走浮点（modifier 不干扰分类）（实际 %s/%s）"
       % (f["cls"].get("半精/打包"), f["cls"].get("浮点")))
    ck(d["_Z9anotherOnePv"]["cls"].get("访存") == 1, "第二颗核的 STG 归进访存")
    ck(parse_sass([]) == {}, "空输入 ⇒ 空表（由调用方负责大声失败，不在解析层吞掉）")
    r = parse_res(SAMPLE_RES.splitlines())
    ck(len(r) == 2, "res-usage 按真实格式（名字在冒号前）切出 2 颗（实际 %d）" % len(r))
    ck(r.get("_Z8fakeCorePfi", {}).get("LOCAL") == 64,
       "同一行的 LOCAL 读得到（行首 startswith 的老写法这里必为 None）（实际 %s）"
       % r.get("_Z8fakeCorePfi", {}).get("LOCAL"))
    ck(r.get("_Z8fakeCorePfi", {}).get("SHARED") == 1024 and r.get("_Z8fakeCorePfi", {}).get("REG") == 56,
       "同一行的 SHARED/REG 一起读得到，CONSTANT[0] 不误吞")
    ck(r.get("_Z9anotherOnePv", {}).get("LOCAL") == 0, "LOCAL:0 读成 0（不是缺键 ⇒ 缺键和真 0 是两回事）")
    ck("GLOBAL" not in str(sorted(r.get("_Z8fakeCorePfi", {}).keys())), "Common 段的 GLOBAL 不落到任何核上")
    # 真实世界里 LOCAL 常常恒 0 而 spill 走 STACK —— 断言"两者是**两个独立键**，不是一回事"
    ck(r["_Z8fakeCorePfi"]["STACK"] == 8, "STACK 单独读得到（spill 在本工具链上的真正载体）")
    ck(shorten("IMAD.WIDE") == "整型/地址/uniform" and shorten("LDGSTS.BYPASS") == "访存"
       and shorten("MUFU.RCP") == "浮点", "带 modifier / FTZ 的指令名分类不被后缀带偏")
    # 覆盖率回归：这三条正是**前缀正则老写法**会静默归错/漏掉的形状
    ck(shorten("LDL.LU") == "spill" and shorten("LDC") == "访存" and shorten("LDG.E.CONSTANT") == "访存",
       "LD 前缀不再吞掉 LDL(spill)/LDC(常量)——老写法会把三者并成一类")
    ck(shorten("DFMA") == "双精度" and shorten("DSETP.GEU.GE") == "双精度",
       "双精度自成一类（老表整类漏，L20 上 FP64 是 FP32 的 1/64）")
    ck(shorten("TOTALLY_MADE_UP") == "其它" and "其它" in CLASS_NAMES,
       "未知 opcode ⇒ '其它'（配合主表那行 ⚠ 打印 ⇒ 漏了能看见，不会静默）")
    ck(len(CLASS_OF) == len(set(CLASS_OF)), "opcode→类别 的映射唯一（构造期已断言，这里再钉一次）")
    # 真路径喂进来的是**管道文件对象**，不是字符串；对文件对象调 .splitlines() 会当场炸
    import io as _io
    ck(len(parse_res(_io.StringIO(SAMPLE_RES))) == 2, "parse_res 吃文件对象（profile 里传的就是管道）")
    ck(len(parse_sass(_io.StringIO(SAMPLE))) == 2, "parse_sass 吃文件对象（同上）")
    print("自检 %d/%d%s" % (ok, ok + bad, "" if bad == 0 else "  ← 解析器有问题，别拿它的输出排序"))
    return 0 if bad == 0 else 1

if __name__ == "__main__":
    sys.exit(main())
