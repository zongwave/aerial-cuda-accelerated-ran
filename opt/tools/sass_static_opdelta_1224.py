#!/usr/bin/env python3
"""sass_static_opdelta_1224.py —— 两颗 .so 里**同一颗核**的静态 SASS 按助记符求差（0 板窗）。

为什么需要它（§5.5.31 的教训，写死在这儿免得再犯）：
  归因门只报**比值**（inst_ratio / dur_ratio），它答不了"到底删掉了哪一类指令"。
  12-24 19:1x 我按"候选 6 削的是 I2F.RP/MUFU.RCP ⇒ 动的是 XU 那根只占 7.6% 的管"预测
  **时长比过不了 0.98**；实测 0.9581 **过了**。差在哪就是差在没数这张表：
  一次运行期整除展开成 ~25 条，里面 `IABS/ISETP/IMAD.HI/IMAD.IADD/LOP3/IADD3` 是**整数 ALU/FMA**，
  XU（I2F.RP/MUFU.RCP/F2I）只占删减量的一小半 ⇒ 它削的**正是**这颗核的承重管（§5.5.30）。

口径纪律：
  · **静态**条数 ≠ 归因门的**动态** inst_executed：静态是这份 cubin 里该核的指令行数，
    动态还要乘执行频次。两者**都报**、比值不同时（本例 0.9605 vs 0.9489）说明被删块**比平均更热**。
  · cuobjdump 版本与 ptxas 同代才可信；两臂必须**同一枚 cuobjdump**（缺省自动用同一枚）。
  · **反截断**：任何"只打前 N 行"的工具都害过我们（§5.5.28 的 sass_div_census）。本工具
    缺省打完全部差异行，且 `--expect-a/--expect-b` 能把"总数对不上"直接变成非零退出。

退出码：0=正常出表 / 2=用法或没找到该核 / 3=静态条数与 --expect-* 不符（多半是解析被格式变更打断）
"""
import argparse
import collections
import re
import subprocess
import sys

# 家族划分（与 §5.5.30 的 sass_opcode_hist_1224.py 同一套口径，别在这儿另立一套）
XU = ("I2F", "F2I", "MUFU", "FADD", "FMUL", "FFMA", "FMNMX", "DADD", "FSEL", "FSETP", "F2FP")
LSU = ("LD", "ST", "ATOM", "SHFL", "RED")
BR = ("BRA", "BSYNC", "BSSY", "EXIT", "RET", "WARPSYNC", "BAR", "YIELD", "DEPBAR", "QSPC")


def family(m):
    if m.startswith(XU):
        return "XU/浮点"
    if m.startswith(LSU):
        return "LSU/访存"
    if m.startswith("IMAD"):
        return "IMAD*(整数乘加)"
    if m.startswith(BR):
        return "分支/同步"
    return "整数ALU/其余"


def find_cuobjdump(explicit):
    if explicit:
        return explicit
    import os
    for p in ("/usr/local/cuda-13.0/bin/cuobjdump", "/usr/local/cuda/bin/cuobjdump"):
        if os.path.exists(p):
            return p
    return "cuobjdump"


def dump(path, cuobjdump):
    try:
        out = subprocess.run([cuobjdump, "-sass", path], capture_output=True, text=True,
                             check=True).stdout
    except subprocess.CalledProcessError as e:
        sys.exit("cuobjdump 失败 %s: %s" % (path, (e.stderr or "")[-400:]))
    except FileNotFoundError:
        sys.exit("找不到 cuobjdump（用 --cuobjdump 指定）")
    return out


FN_RE = re.compile(r"^\s*Function\s*:\s*(.+?)\s*$")
INSTR_RE = re.compile(r"^\s*/\*[0-9a-fA-F]{4,}\*/\s+")


def count_fn(sass_text, pattern):
    """→ {fn_name: Counter(助记符)}；pattern 命中函数名（demangled 或 mangled 都行）。"""
    hits = collections.OrderedDict()
    cur = None
    for ln in sass_text.splitlines():
        m = FN_RE.match(ln)
        if m:
            name = m.group(1)
            cur = collections.Counter() if re.search(pattern, name) else None
            if cur is not None:
                hits[name] = cur
            continue
        if cur is None:
            continue
        m2 = INSTR_RE.match(ln)
        if not m2:
            continue
        s = ln[m2.end():].strip()
        while s.startswith("@"):                      # 去谓词前缀 @P0 / @!P3
            parts = s.split(None, 1)
            s = parts[1] if len(parts) > 1 else ""
        op = s.split(None, 1)[0] if s else ""
        if op:
            cur[op] += 1
    return hits


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--a", required=True, help="基线臂 .so（比值分母）")
    ap.add_argument("--b", required=True, help="候选臂 .so（比值分子）")
    ap.add_argument("--fn", required=True, help="函数名正则，如 'fused_dl_rm_and_modulation<0>'")
    ap.add_argument("--cuobjdump", default=None)
    ap.add_argument("--sass-a", default=None, help="可选：A 臂预 dump 的 SASS 文本（省一次 cuobjdump，~1min）")
    ap.add_argument("--sass-b", default=None)
    ap.add_argument("--expect-a", type=int, default=None, help="基线静态条数断言（反解析截断）")
    ap.add_argument("--expect-b", type=int, default=None)
    ap.add_argument("--launched", type=float, default=None, help="可选：归因门的动态 inst（用于静态/动态对照）")
    ap.add_argument("--dyn-ratio", type=float, default=None, help="可选：归因门实测动态比")
    a = ap.parse_args()

    cu = find_cuobjdump(a.cuobjdump)
    ta = open(a.sass_a).read() if a.sass_a else dump(a.a, cu)
    tb = open(a.sass_b).read() if a.sass_b else dump(a.b, cu)
    ha = count_fn(ta, a.fn)
    hb = count_fn(tb, a.fn)
    if not ha or not hb:
        print("!! 某臂没匹配到该核：A=%s B=%s ⇒ 别猜，先确认函数名与 --fn 正则" % (list(ha), list(hb)))
        return 2
    if len(ha) > 1 or len(hb) > 1:
        print("!! --fn 命中多颗核（%d/%d）⇒ 收窄正则：%s | %s"
              % (len(ha), len(hb), list(ha), list(hb)))
        return 2
    na, nb = [sum(c.values()) for c in ha.values()][0], [sum(c.values()) for c in hb.values()][0]
    if a.expect_a and na != a.expect_a:
        print("!! A 静态条数 %d != 断言 %d（多半是 cuobjdump 输出格式变了 ⇒ 解析漏行）" % (na, a.expect_a))
        return 3
    if a.expect_b and nb != a.expect_b:
        print("!! B 静态条数 %d != 断言 %d" % (nb, a.expect_b))
        return 3

    ca, cb = list(ha.values())[0], list(hb.values())[0]
    keys = set(ca) | set(cb)
    rows = sorted(((cb[k] - ca[k], k, ca[k], cb[k]) for k in keys), key=lambda t: t[0])
    # 注意：这个 cuobjdump 打的是 **mangled** 名（`_Z24fused_dl_rm_and_modulationILb0E...`），
    # 所以 --fn 要写 mangled 片段（ILb0E = <false>）；写成 <0> 会命中 0 颗 ⇒ 直接 rc=2，不猜。
    print("cuobjdump=%s" % cu)
    print("A=%s  fn=%s  静态=%d" % (a.a, list(ha)[0], na))
    print("B=%s  fn=%s  静态=%d" % (a.b, list(hb)[0], nb))
    print("static_ratio=%.4f  Δ=%+d" % (float(nb) / na, nb - na))
    print("\n%-26s %6s %6s %8s" % ("助记符", "A", "B", "Δ"))
    for d, k, x, y in rows:
        if d:
            print("%-26s %6d %6d %+8d" % (k, x, y, d))

    fa, fb = collections.Counter(), collections.Counter()
    for c, f in ((ca, fa), (cb, fb)):
        for k, v in c.items():
            f[family(k)] += v
    deleted = sum(fa[k] - fb[k] for k in set(fa) | set(fb) if fb[k] < fa[k])
    print("\n%-18s %7s %7s %8s %9s" % ("家族", "A", "B", "Δ", "占删减%"))
    for k in sorted(set(fa) | set(fb), key=lambda k: fb[k] - fa[k]):
        d = fb[k] - fa[k]
        if d:
            print("%-18s %7d %7d %+8d %8.1f%%" % (k, fa[k], fb[k], d, 100.0 * d / deleted))
    print("（读法：删减量落在**哪根管道**决定它能不能兑成时长——§5.5.29 就是靠猜这一步猜反了）")
    if a.launched and a.dyn_ratio:
        print("动态对照：归因门 inst_ratio=%.4f（静态 %.4f）⇒ %s"
              % (a.dyn_ratio, float(nb) / na,
                 "被删块比全核平均**更热**" if a.dyn_ratio < float(nb) / na else "被删块比平均更冷"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
