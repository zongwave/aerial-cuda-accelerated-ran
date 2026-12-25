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
import argparse, collections, glob, os, re, subprocess, sys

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
    ("半精/打包", {"HADD2", "HMUL2", "HFMA2", "HSETP2", "HMNMX2", "HSET2", "F2FP"}),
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
                          "WARPSYNC", "JOIN", "SHFL", "VOTE", "VOTEU", "REDUX",
                          "B2R", "BPT"}),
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

# nvcc 给匿名 namespace 内部符号加的哈希取自**源文件路径**：换一棵构建树重编，
# 只有 _GLOBAL__N__<这 8 位> 变，后面的 _cu_<8 位> 不变（口径抄自 opt/tools/sassmulti.py，
# 那支工具 12-22 就为这事踩过一次：不归一会假报 differing=140，全是换了哈希的内部名）。
# 本脚本 12-25 第一趟就吃了这个亏：F13/C69 报"同名核 0 颗有差异"，
# 实际是 70 颗 rng/tensor_* 内部名换了哈希被当成"只在一边存在"，配上对之后 0 差异才是真的。
RE_TU_HASH = re.compile(r"_GLOBAL__N__[0-9a-f]{8}_")

def name_normalizer():
    """每个产物一个闭包：归一路径哈希；归一后撞名按出现次序加 #2/#3（两份产物顺序不同会露成一对 '-'）"""
    seen = {}
    def norm(raw):
        key = RE_TU_HASH.sub("_GLOBAL__N__PATHHASH_", raw)
        c = seen.get(key, 0)
        seen[key] = c + 1
        return key if c == 0 else "%s#%d" % (key, c + 1)
    return norm

def shorten(op):
    """指令全名（含 .modifier）⇒ 类别；未知 ⇒ "其它"（调用方要把它打印出来）"""
    return CLASS_OF.get(op.split(".")[0], "其它")

def parse_sass(lines, norm=None):
    """流式解析 cuobjdump -sass 的输出 ⇒ {func: {total, cls:Counter, top:Counter, spill}}

    norm=None ⇒ **不归一**（同目录/同路径对拍时别归一，归一就把"构建目录变了"这格证据抹平了）
    """
    out, cur = {}, None
    for ln in lines:
        m = RE_FUNC.match(ln)
        if m:
            cur = norm(m.group(1)) if norm else m.group(1)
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

def parse_res(lines, norm=None):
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
            cur = norm(m.group(1)) if norm else m.group(1)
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

LIB_TAG = {"libcuphy.so": "core", "libcuphy_ldpc.so": "ldpc"}

def libs_of(path, tag):
    """--arm 给目录 ⇒ 把目录里**所有** .so 都算进来。

    12-25 第一趟的假结论就出在这儿：交付臂是 **libcuphy.so + libcuphy_ldpc.so 一对**
    （指纹也是两枚 md5），C69 真正改的 5 颗核（fused_post_rm_scrambling×2 /
    fused_dl_rm_and_modulation×2 / crcDownlinkPdschCodeBlocksKernel，见
    opt/notes/c69_sass_census_1225.txt @89bb2cd）**全在 ldpc 那枚里**。
    只喂 libcuphy.so ⇒ "同名核 0 颗有差异"——文本自洽、看着像结论，实际比错了产物。
    """
    if os.path.isdir(path):
        found = sorted(glob.glob(os.path.join(path, "*.so")))
        if not found:
            sys.exit("%s：%s 目录里没有 .so ⇒ 比的是空气（臂产物目录该有 libcuphy.so + libcuphy_ldpc.so）"
                     % (tag, path))
        return found
    if not os.path.isfile(path):
        sys.exit("缺臂库 %s ⇒ 不跑（别拿不存在的库出'两臂相同'这种假结论）" % path)
    return [path]

def lib_tag(basename):
    return LIB_TAG.get(basename, re.sub(r"\.so$", "", re.sub(r"^lib", "", basename)))

def profile_res(path, tag, norm=None):
    """资源表单独成函数：它 0.2 秒就能跑完，所以能进自检（--smoke）；
    -sass 那半要 100 秒，进不了快速自检 ⇒ 真路径的'口径类'错误至少这一半有人看着。"""
    p = run(["cuobjdump", "-res-usage", path])
    res = parse_res(p.stdout, norm)          # 直接迭代管道；p.stdout 是文件对象，**没有 .splitlines()**
    p.wait()
    if p.returncode != 0:
        sys.exit("%s：cuobjdump -res-usage 退出码 %s ⇒ 宁可不出数" % (tag, p.returncode))
    return res

def _dehash(name):
    """只去匿名名的路径哈希 + 去掉 #N 撞名后缀（用于两模式核对齐）"""
    return re.sub(r"#\d+$", "", RE_TU_HASH.sub("_GLOBAL__N__PATHHASH_", name))

def profile(path, tag, quiet=False, norm=True):
    """⇒ { "<lib标签>:<核名>": 统计 }；lib 标签进 key ⇒ 两枚 .so 里的同名核不会互相覆盖。

    norm 默认 True：两臂多半来自**不同构建树**（不然不需要比），不归一就是上一段那枚假结论。
    """
    merged = {}
    for lib in libs_of(path, tag):
        lt = lib_tag(os.path.basename(lib))
        sub = "%s/%s" % (tag, lt)
        res = profile_res(lib, sub, name_normalizer() if norm else None)
        if not res:
            sys.exit("%s：-res-usage 解析出 0 颗核 ⇒ 口径问题（不是'没有热核'）" % sub)
        p2 = run(["cuobjdump", "-sass", lib])
        sass = parse_sass(p2.stdout, name_normalizer() if norm else None)   # 迭代管道=真流式
        p2.wait()
        if not sass:
            sys.exit("%s：-sass 解析出 0 颗核 ⇒ 口径问题（cuobjdump rc=%s，stderr 尾：%s）"
                     % (sub, p2.returncode, (p2.stderr.read() or "")[-200:]))
        if p2.returncode not in (0, None):
            sys.exit("%s：cuobjdump -sass 退出码 %s ⇒ 结果不完整，别用" % (sub, p2.returncode))
        # -sass 与 -res-usage 是**两次独立解析**，#N 撞名后缀依赖两边 Function 顺序一致。
        # 顺序不一致时先退回"只去哈希"再配一次；真配不上才报警——否则会把"顺序错位"念成
        # "这些核没有 REG"（12-25 实测：忘了给 res 传归一化器，core 那枚就假报了 70 颗没资源）。
        res_plain, dup_plain = {}, set()
        for k, v in res.items():
            p = _dehash(k)
            if p in res_plain:
                dup_plain.add(p)
            res_plain[p] = v
        def res_for(f):
            if f in res:
                return res[f]
            p = _dehash(f)
            if norm and p in res_plain and p not in dup_plain:
                return res_plain[p]
            return {}
        for f, e in sass.items():
            r = res_for(f)
            e["REG"] = r.get("REG")
            e["LOCAL"] = r.get("LOCAL")
            e["STACK"] = r.get("STACK")
            e["spill"] = e["cls"].get("spill", 0)      # LDL+STL 条数 = spill 的直接证据
        miss = [f for f in sass if not res_for(f)]
        n_local = sum(1 for e in sass.values() if (e["LOCAL"] or 0) > 0)
        n_stack = sum(1 for e in sass.values() if (e["STACK"] or 0) > 0)
        n_ldl = sum(e["spill"] for e in sass.values())
        if not quiet:
            sys.stderr.write("%s: %d 颗核 / 静态指令合计 %d / LDL+STL %d 条 / STACK>0 %d 颗 / LOCAL>0 %d 颗\n"
                             % (sub, len(sass), sum(v["total"] for v in sass.values()), n_ldl, n_stack, n_local))
        if miss:
            sys.stderr.write("%s: ⚠ %d 颗核配不到 -res-usage 条目（例：%s）⇒ 这几颗的 REG/STACK 是 None，"
                             "别看它们\n" % (sub, len(miss), miss[0][:60]))
        if n_ldl and not n_local:
            sys.stderr.write("%s: 提醒 —— LOCAL 全库 0 但有 %d 条 LDL/STL ⇒ 本库 spill 看 STACK 与 LDL/STL，"
                             "**别看 LOCAL**\n" % (sub, n_ldl))
        for f, e in sass.items():
            merged["%s:%s" % (lt, f)] = e
    if not merged:
        sys.exit("%s：一枚核都没解析出来 ⇒ 不是'没有热核'，是根本没读到东西" % tag)
    return merged

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--arm", action="append", default=[], help="标签=路径（可重复）")
    ap.add_argument("--grep", default="", help="只保留核名匹配这个正则的（默认全量）")
    ap.add_argument("--top", type=int, default=20)
    ap.add_argument("--diff", action="store_true", help="比较前两臂：只列指令数/寄存器/spill 有差异的核")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--allow-empty", action="store_true",
                    help="承认差分 0 颗是正常结果（默认这种情况退出码 4，逼你先排除“比错产物”）")
    ap.add_argument("--class-delta", action="store_true",
                    help="差分再往下钻一层：每颗变过的核打印类别与 opcode 的逐项增减")
    ap.add_argument("--max-other", type=float, default=0.5,
                    help="未归类 opcode 占比超过这个分数 ⇒ 退 4（默认 0.005=0.5%%）；"
                         "理由：分类表漏一类，「构成」百分比就在有黑洞的分母上算，读起来一切正常")
    ap.add_argument("--no-norm", action="store_true",
                    help="不归一匿名 namespace 的路径哈希（同构建树对拍时才用；跨目录用了会把“构建目录变了”这格证据抹平）")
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
        arms.append((lab, profile(path, lab, norm=not a.no_norm)))
    for lab, d in arms:
        keep = {f: e for f, e in d.items() if (rx.search(f) if rx else True)}
        if not keep:
            sys.exit("%s：--grep %r 把 %d 颗核全滤光了 ⇒ 表达式写错了，不是'没有这种核'" % (lab, a.grep, len(d)))
        arms[arms.index((lab, d))] = (lab, keep)
    # 两臂的 .so 集合必须同构：一枚有 ldpc、另一枚没有 ⇒ 比的压根不是同一对产物
    if a.diff:
        if len(arms) < 2:
            sys.exit("--diff 需要两枚 --arm")
        tagsets = [sorted({k.split(":", 1)[0] for k in d}) for _, d in arms]
        if any(t != tagsets[0] for t in tagsets):
            sys.exit("--diff 两臂的 .so 集合不一致：%s ⇒ 比错了产物（臂产物=libcuphy.so + libcuphy_ldpc.so 一对，"
                     "--arm 直接给目录最稳）" % (" vs ".join("%s=%s" % (arms[i][0], ",".join(tagsets[i]))
                                                            for i in range(len(arms)))))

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
        if not rows:
            print("⚠ 差分 0 颗 ≠“两臂设备码一致”。先逐条排除下面三种比错：\n"
                  "   ① 只喂了一枚 .so —— 真正变过的核常在 libcuphy_ldpc.so 里"
                  "（--arm 给**目录**会自动收齐两枚）\n"
                  "   ② 两臂来自不同构建树却没归一匿名名 ⇒ 变过的核全被算进“只在一边”"
                  "（本次归一默认开，除非 --no-norm）\n"
                  "   ③ --grep 太窄，恰好把变过的核滤掉了（本次入选 %d 颗）" % len(da))
            if not a.allow_empty:
                return 4
        if a.class_delta and rows:
            print("\n# 变过的核：类别与 opcode 的逐项增减 —— 回答“少了的那 ~1900 条到底是哪一类”")
            for delta, f, x, y in rows:
                print("\n## %s  Δ=%+d（%d→%d）REG %s→%s STACK %s→%s LDL+STL %s→%s"
                      % (f, delta, x["total"], y["total"], x["REG"], y["REG"],
                         x.get("STACK"), y.get("STACK"), x.get("spill"), y.get("spill")))
                cls = sorted(set(x["cls"]) | set(y["cls"]),
                             key=lambda c: -abs(y["cls"].get(c, 0) - x["cls"].get(c, 0)))
                print("   类别：" + "  ".join(
                    "%s %+d(%d→%d)" % (c, y["cls"].get(c, 0) - x["cls"].get(c, 0),
                                       x["cls"].get(c, 0), y["cls"].get(c, 0)) for c in cls))
                ops = sorted(set(x["top"]) | set(y["top"]),
                             key=lambda o: -abs(y["top"].get(o, 0) - x["top"].get(o, 0)))[:12]
                print("   opcode 变动 top12：" + "  ".join(
                    "%s %+d(%d→%d)" % (o, y["top"].get(o, 0) - x["top"].get(o, 0),
                                       x["top"].get(o, 0), y["top"].get(o, 0)) for o in ops))
        if only_a or only_b:
            print("   只在 %s：%s" % (la, ", ".join(x[:40] for x in only_a[:5])))
            print("   只在 %s：%s" % (lb, ", ".join(x[:40] for x in only_b[:5])))
        return 0
    rc_cov = 0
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
        n_unk, share, unk = other_share(d)
        if n_unk:
            print("⚠ 未归类(其它) %d 条 = 入选指令的 %.2f%% / %d 种 opcode —— 表没覆盖到，"
                  "**不是**这些指令不存在：%s"
                  % (n_unk, 100 * share, len(unk),
                     ", ".join("%s×%d" % (k, v) for k, v in unk.most_common(12))))
            if share > a.max_other:
                print("   ⇒ 超过 --max-other=%.2f%% ⇒ 退 4：这张「构成」表不能用于下结论"
                      "（百分比是在有黑洞的分母上算的）。把上面这些 opcode 归进 CLASS_OPS 再重跑，"
                      "确知无关才用 --max-other 放宽（放宽要在结论里写清）。" % (100 * a.max_other,))
                rc_cov = 4
        else:
            print("（其它 = 0 ⇒ 本臂每条指令都落到了明确的类，构成百分比可放心用）")
    return rc_cov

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

def other_share(d):
    """一个臂的 profile 表里「未归类(其它)」占多少：⇒ (条数, 占比, Counter[基名])。

    抽成函数的原因：覆盖率不够会**静默**改变「构成」那一列的百分比，而主表读起来一切正常
    （§5 ㉖ 的原话：凡是「某类指令全在 X 里/外」这种全称结论，先问解析器覆盖了多少代码）。
    所以占比不只打印，还要能被主流程拿去当退出码（见 --max-other）。
    """
    unk = collections.Counter()
    for e in d.values():
        for op, n in e["top"].items():
            if shorten(op) == "其它":
                unk[op.split(".")[0]] += n
    tot = sum(e["total"] for e in d.values())
    return sum(unk.values()), (sum(unk.values()) / tot if tot else 0.0), unk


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
    # 匿名 namespace 的路径哈希：跨构建树不归一 ⇒ 真变过的核全被算进“只在一边”，差分假报 0 颗
    # 用 -res-usage 的格式（名字在冒号**前**、行尾带冒号）——上一版这里误用 -sass 格式，
    # 两次都解析成空表，"两个空集合相等"就把断言混过去了 ⇒ 断言必须先自证非空。
    _A = " Function _ZN38_GLOBAL__N__ae15ddac_6_rng_cu_4722df60fooEv:"
    _B = " Function _ZN38_GLOBAL__N__a0939da1_6_rng_cu_4722df60fooEv:"
    _na = set(parse_res(_A.splitlines(), name_normalizer()))
    _nb = set(parse_res(_B.splitlines(), name_normalizer()))
    ck(len(_na) == 1 and len(_nb) == 1, "res-usage 那两行 fixture 自己要先解析得出 1 颗（防空表假通过）")
    ck(_na == _nb, "只差 8 位路径哈希的两个名字归一后是**同一颗**核（否则差分假报 0 颗）")
    _raw = set(parse_res(_A.splitlines())) | set(parse_res(_B.splitlines()))
    ck(len(_raw) == 2, "norm=None 时两者仍是两个 key（同构建树对拍不归一，保留“构建目录变了”这格证据）")
    twice = parse_res(((_A + chr(10)) * 2).splitlines(), name_normalizer())
    ck(len(twice) == 2 and any(k.endswith("#2") for k in twice),
       "归一后撞名按出现次序加 #2（两份产物顺序不同会露成一对差值，不会被静默合并）")
    # 覆盖率门：分类表漏一类 ⇒「构成」百分比是在**有黑洞的分母**上算的，而主表一行错都不报。
    # 12-25 真跑就栽过一次：HSET2 73714 条（≈2%）落在"其它"里，差点被念成无关项。
    _U = """
Fatbin elf code:
arch = sm_89
    Function : _Z4unkKv
        /*0000*/                   IMAD R2, R4, R3, R2 ;
        /*0010*/                   ZZOP.EXOTIC R5, R6 ;
"""
    _dd = parse_sass(_U.splitlines())
    ck(len(_dd) == 1 and _dd["_Z4unkKv"]["total"] == 2,
       "未知 opcode 的 fixture 自己先数得出 2 颗（1 颗？）—— 防空表把断言混过去")
    _nu, _sh, _ctr = other_share(_dd)
    ck(_nu == 1 and abs(_sh - 0.5) < 1e-9 and "ZZOP" in _ctr,
       "other_share 数出未归类的条数/占比/基名（实际 %d / %.3f / %s）" % (_nu, _sh, sorted(_ctr)))
    _n0, _sh0, _ = other_share(parse_sass(SAMPLE.splitlines()))
    ck(_n0 == 0 and _sh0 == 0.0, "SAMPLE 归类齐 ⇒ 占比 0（默认阈值 0.5% 不该拦住既有样本）")
    ck(_sh > 0.005, "上面那 50% 未归类确实越过默认阈值 ⇒ 主流程退 4，不是只打一行 ⚠")
    ck(shorten("HSET2") == "半精/打包" and shorten("B2R") == "同步/控制/跨lane"
       and shorten("BPT") == "同步/控制/跨lane",
       "HSET2/B2R/BPT 已归进明确的类（真跑时它们合计占了 2%）")
    print("自检 %d/%d%s" % (ok, ok + bad, "" if bad == 0 else "  ← 解析器有问题，别拿它的输出排序"))
    return 0 if bad == 0 else 1

if __name__ == "__main__":
    sys.exit(main())
