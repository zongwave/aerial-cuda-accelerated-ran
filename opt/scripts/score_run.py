#!/usr/bin/env python3
"""score_run.py —— 把 opt/scripts/run_cmcc_bench.sh 的产物判成一句 CMCC 结论。

一条命令跑完只给你 result.json，"到没达标"这件事必须由**冻结判据**算出来，不能靠人眼扫数字：

    PDSCH <=375us / PUSCH1 <=1250us / PUSCH2 <=1250us / PRACH <=1196us
    四通道**必须齐全**（缺一条就没有判定资格），且逐通道**样本数必须等于 28/4/4/4**；
    逐 slot 取 max；最差余量 = min(预算 - 各通道 max)，>= 15us 才算过。

用法：
    python3 opt/scripts/score_run.py runs/<tag> [runs/<tag2> ...]      # 目录或直接给 result.json
    python3 opt/scripts/score_run.py --need 6 runs/cap_k49_*           # 同臂连跑 N 轮的口径

**"PASS" 必须是硬门的产物，不是"没抓到反例"的结果**（12-23 复审提的三处，全部改成硬门）：
  A. 样本数 28/4/4/4 从"NOTE"升级成硬门：n 不符 = 测的就不是那一档（帧数/pattern/UC 混了）
     ⇒ 判 NA。老版本只往 notes 里塞一句话，n=27 也照样能 PASS。
  B. GPU 守卫**必须存在且自证**：要能在 summary.txt / so_attr 里抓到
     `gpu_guard … on_target=N other=[…]`，且 N>=1、other 为空、没有 GPU_GUARD_FAIL、
     `summary.txt` 本身必须在（跑分壳没收摊 = 档案不完整）。老版本只查"有没有 GPU_GUARD_FAIL
     字样"⇒ **守卫记录整条缺失的轮也能 PASS**，而且自研壳把守卫写在 so_attr 里，它根本没读。
  C. `--need N` 不再只数 PASS 的个数：**按指纹分组**。同一批进分子的轮必须有同一组
     `.so` + 同一颗 bench + 同一个 K + 同一份配置指纹 + 同一张卡；缺任何一项 ⇒ 该轮
     进不了分子（判 NA）。混臂/混配置凑数从"靠人核对"变成脚本自己挡住。

`.so` 指纹从哪来（两种壳不同，都认）：自研壳写 `so_attr`，仓库自带壳写 `provenance.txt` /
`repo_provenance.txt`。**同名 `.so` 两处 md5 对不上 = 档案自相矛盾 ⇒ 判 NA 并把两边都打出来**，
不靠读取顺序"赢"，也没有放宽开关（要往下走只能回去把档案修对）。
卡 uuid 同理：仓库壳只认 `rc=…  gpu=N(GPU-…)` 那种行，日志里出现过的别的 GPU uuid 不算。

跑分壳身份（harness，硬门 C-3）从哪来，按优先级：
  1) `harness_md5=<32位md5> <壳脚本路径> <mtime> <依据>`（自研壳 tools/run31.sh；回溯归档同样要
     "壳脚本 mtime 早于本组全部轮次起跑"这种可核对关系）；
  2) 仓库自带壳那侧用 `provenance.txt` 里的 `e2_head=<git sha>`（配 e2_tracked_dirty=0，钉到 commit）；
  3) 都没有 ⇒ 判 NA。壳决定 env/开门/守卫/取数这些看不见的口径，壳换了五维指纹看不出来。

配置指纹（cfg）从哪来，按优先级：
  1) 轮目录里的 `cmcc_k<K>.yaml`（`run_cmcc_bench.sh` 归档的**渲染后**实物）⇒ 直接 md5；
  2) `cfg_provenance.txt` 里的 `cfg_md5=<32位md5> <路径> <mtime> <依据>`（**回溯归档**用的：
     跑分壳当时没把 yaml 拷进目录，但配置文件的 mtime 早于该轮起跑时刻 ⇒ 能证明同一份）；
  3) 都没有 ⇒ cfg=未归档，默认判 NA（`--allow-unrecorded-cfg` 可放宽，放宽了什么会打在输出里）。

三条容易把结论算反的坑（都是实测踩出来的，本脚本按此实现）：
  1) result.json 顶层可能有多个 `UC+YY` 键 ⇒ 样本要**合并所有键**，只看第一个会少一半样本；
  2) SDK 自己的 check_cell_capacity 把空样本通道用 `v>=0` 丢掉，于是它那句
     "100% on time for all channels" 只覆盖真测到的通道 ⇒ **少通道必须判废，不能判 PASS**；
  3) 预算要从 result.json 的 `constraints` 里**回验**：SDK 默认 PUSCH/PRACH 是 1500us，
     靠 yaml 的 latency_budget 才压到 1250/1196。万一某处漂移，宁可当场报"口径漂移"，
     也不要拿松口径宣布达标。

另：golden 模式（--enable_ref_check）的 buffer 里每个 slot 夹带秒级校验耗时 ⇒ 那种轮
     **只能证位级一致，不能证容量**，本脚本直接判 NA（以前靠"剔掉 >1e5us 样本后缺通道"间接兜）。
退出码：0 = 每个硬门都过且同一指纹凑够 --need 轮；1 = 有轮不达标/被判废/轮次不够；2 = 用法或档案错误。
"""
import argparse
import glob
import hashlib
import json
import os
import re
import statistics as st
import sys

# CMCC 冻结判据（与 opt/configs/cmcc_tdd_k*.yaml 的 latency_budget 一致，不许改）
BUDGET = {"PDSCH": 375.0, "PUSCH1": 1250.0, "PUSCH2": 1250.0, "PRACH": 1196.0}
# 4 帧 x pattern dddsuudddd（slots 40）的逐 slot 样本数：**硬门**，不是提示
EXPECT_N = {"PDSCH": 28, "PUSCH1": 4, "PUSCH2": 4, "PRACH": 4}

GUARD_RE = re.compile(r"gpu_guard\b[^\n]*?on_target=(\d+)\s+other=\[([^\]]*)\]")
BENCH_RE = re.compile(r"\bbench=([0-9a-f]{6,32})")
GPU_PAREN_RE = re.compile(r"^rc=\S*\s.*?\bgpu=\d+\((GPU-[0-9a-fA-F-]{8,})\)", re.M)
SO_LINE_RE = re.compile(r"^([0-9a-f]{8,32})\s+(\S+/lib[^/]*\.so)\s*$")
CFG_MD5_RE = re.compile(r"^cfg_md5=([0-9a-f]{32})\s+(\S+)")
REFCHECK_RE = re.compile(r"enable_ref_check is enabled|mode=golden|--enable_ref_check")
HARNESS_MD5_RE = re.compile(r"^harness_md5=([0-9a-f]{32})\s+(\S+)")
E2_HEAD_RE = re.compile(r"^e2_head=([0-9a-f]{7,40})")


def load_run(path):
    """把一条参数展开成 (标签, result.json, 同目录)；不命中或没产物返回 None（每种原因只说一次）。"""
    hits = [path] if os.path.exists(path) else glob.glob(path)
    if not hits:
        print("SKIP %s 不存在（也没有匹配的通配）" % path)
        return None
    for p in hits:
        if os.path.isdir(p):
            rj = os.path.join(p, "result.json")
            if os.path.isfile(rj):
                return (os.path.basename(p.rstrip("/")), rj, p)
            print("SKIP %s 目录里没有 result.json（跑分没出产物 ⇒ 不能记账）" % p)
        elif os.path.isfile(p):
            d = os.path.dirname(os.path.abspath(p))
            return (os.path.basename(d) or p, p, d)
    return None


def read_all(rundir, names):
    """把轮目录里存在的几份文本拼成一个字符串（缺的不报错——缺什么是各硬门自己判的）。"""
    out = []
    for n in names:
        p = os.path.join(rundir, n)
        if os.path.isfile(p):
            out.append(open(p, errors="replace").read())
    return "\n".join(out)


def cfg_identity(rundir, k):
    """配置指纹：优先轮目录里归档的渲染后 yaml，其次 cfg_provenance.txt 的回溯记录。"""
    for cand in sorted(glob.glob(os.path.join(rundir, "cmcc_k*.yaml"))) or \
            (sorted(glob.glob(os.path.join(rundir, "*.yaml"))) if k else []):
        try:
            return hashlib.md5(open(cand, "rb").read()).hexdigest(), os.path.basename(cand)
        except OSError:
            pass
    prov = os.path.join(rundir, "cfg_provenance.txt")
    if os.path.isfile(prov):
        for ln in open(prov, errors="replace"):
            m = CFG_MD5_RE.match(ln.strip())
            if m:
                return m.group(1), "回溯:" + os.path.basename(m.group(2))
    return None, None


def harness_identity(rundir):
    """跑分壳（harness）身份：**同一组二进制 + 同一份 yaml 还不够**，跑分壳自己换了也算换臂。

    壳决定的是 env/band/开门/守卫怎么落、buffer 怎么取、每轮跑多久这些"看不见的口径"，
    它变了而指纹五维看不出来 ⇒ 拿改动过壳的轮和原壳的轮凑"同臂 6 轮"是自欺。按优先级：
      1) `harness_provenance.txt` / `cfg_provenance.txt` 里的
         `harness_md5=<32位md5> <壳脚本路径> <mtime> <依据>`（自研壳 tools/run31.sh 这类；
         **回溯归档**同样要求可核对的时间关系：壳脚本 mtime 早于这一组**全部**轮次的起跑）；
      2) `provenance.txt` / `repo_provenance.txt` 里的 `e2_head=<git sha>`（仓库自带壳那侧的等价物，
         配 `e2_tracked_dirty=0` ⇒ 比 md5 更强：钉到 commit）；
      3) 都没有 ⇒ 记 None，默认判 NA（`--allow-unrecorded-harness` 可放宽，放宽要照实写）。
    """
    txt = read_all(rundir, ("harness_provenance.txt", "cfg_provenance.txt", "summary.txt",
                            "so_attr", "provenance.txt", "repo_provenance.txt", "run.log"))
    for ln in txt.splitlines():
        m = HARNESS_MD5_RE.match(ln.strip())
        if m:
            return "md5:" + m.group(1)[:8], "harness_md5@" + os.path.basename(m.group(2))
    for name in ("provenance.txt", "repo_provenance.txt"):
        path = os.path.join(rundir, name)
        if not os.path.isfile(path):
            continue
        for ln in open(path, errors="replace"):
            m = E2_HEAD_RE.match(ln.strip())
            if m:
                return "git:" + m.group(1)[:8], "e2_head@" + name
    return None, None


SO_SOURCES = ("so_attr", "summary.txt", "run.log", "queue_log.txt",
              "provenance.txt", "repo_provenance.txt")


def so_fingerprints(rundir):
    """逐份档案单独解析 `.so` 指纹，返回 `(sos, conflicts)`。

    两种壳落盘位置不一样，两处都要认，否则自家硬门会把仓库自带壳的轮误杀：
      * 自研壳 `tools/run31.sh` -> `so_attr`（md5 + 路径逐行）；
      * 仓库自带壳 `opt/scripts/run_cmcc_bench.sh` -> `provenance.txt` / `repo_provenance.txt`
        （实测 K=50 golden 那轮 `summary.txt` 里根本没有 `.so` 行）。

    **同名 `.so` 在不同档案里记的 md5 不一样 ⇒ 不静默挑一个，直接判冲突**。
    （12-23 复审提的边界：早先"以某一份为准"的写法有两个毛病 —— 一是靠读取顺序决定谁赢，
    顺序一改结论就变；二是把"档案自相矛盾"这种必须人去核对的事变成了脚本替你做主。）
    冲突不放假开关：想继续只能回去把档案修对，而不是让评分器装看不见。
    """
    per = {}                                            # basename -> {md5: [来源…]}
    for name in SO_SOURCES:
        path = os.path.join(rundir, name)
        if not os.path.isfile(path):
            continue
        for ln in open(path, errors="replace"):
            m = SO_LINE_RE.match(ln.strip())
            if m:
                per.setdefault(os.path.basename(m.group(2)), {}) \
                   .setdefault(m.group(1), []).append(name)
    sos, conflicts = {}, []
    for name in sorted(per):
        variants = per[name]
        if len(variants) > 1:
            conflicts.append("%s[%s]" % (name, " vs ".join(
                "%s@%s" % (md5[:8], "+".join(sorted(set(srcs))))
                for md5, srcs in sorted(variants.items()))))
            sos[name] = "冲突"
        else:
            sos[name] = next(iter(variants))
    return sos, conflicts


def identity(rundir, tag):
    """这一轮的指纹：`.so` 集合 / bench / K / 卡 uuid / 配置 / 跑分壳。

    每一项**只能从档案里真读到**；读不到的以 None 返回，由 `score()` 判 NA（缺哪一项写在哪一项的
    放宽开关上，不合并成一枚"宽松模式"）。`.so` 的读取与冲突判定在 `so_fingerprints()`，
    跑分壳在 `harness_identity()`，配置在 `cfg_identity()`，卡 uuid 在 `gpu_id()`。
    """
    txt = read_all(rundir, SO_SOURCES)
    sos, so_conf = so_fingerprints(rundir)
    mb = BENCH_RE.search(txt)
    mk = re.search(r"\bK=(\d+)", txt)
    mg = GUARD_RE.search(txt)
    cfg, cfgsrc = cfg_identity(rundir, mk.group(1) if mk else None)
    harness, hsrc = harness_identity(rundir)
    return {
        "so": "+".join("%s=%s" % (k, sos[k]) for k in sorted(sos)) or None,
        "so_conflicts": so_conf,
        "bench": mb.group(1) if mb else None,
        "K": mk.group(1) if mk else None,
        "gpu": gpu_id(txt, mg),
        "cfg": cfg, "cfgsrc": cfgsrc,
        "harness": harness, "harness_src": hsrc,
    }


def gpu_id(txt, mg):
    """卡的 uuid：自研壳的 `gpu_guard uuid=GPU-… on_target=…`，仓库壳的 uuid 在
    `rc=0 … gpu=4(GPU-…)` 那行里。两种都要认——硬门 C 靠它把"同一张卡"分进同一组，
    认不出来就会退化成常量 `未记uuid`，等于这条维度白设。
    仓库壳那一维**只认 `rc=…  gpu=N(GPU-…)` 这种行锚定形状**：日志里出现过的别的 GPU uuid
    （watcher 扫到的邻卡、错误信息里引用的卡）都不算"本轮跑在哪张卡上"。"""
    if mg and "uuid=" in mg.group(0):
        return mg.group(0).split("uuid=")[1].split()[0]
    m = GPU_PAREN_RE.search(txt)
    return m.group(1) if m else "未记uuid"


def guard_verdict(rundir):
    """硬门 B：守卫必须存在且自证。返回 (ok, 说明)。"""
    if not os.path.isfile(os.path.join(rundir, "summary.txt")):
        return False, "缺 summary.txt（跑分壳没收摊 ⇒ 档案不完整，不知道 rc/口径）"
    txt = read_all(rundir, ("summary.txt", "so_attr", "run.log"))
    if "GPU_GUARD_FAIL" in txt:
        return False, "GPU_GUARD_FAIL（有进程不在目标卡上）"
    m = GUARD_RE.search(txt)
    if not m:
        return False, "抓不到 gpu_guard 记录（on_target/other 无从核对）"
    on, other = int(m.group(1)), m.group(2).strip()
    if on < 1:
        return False, "on_target=%d（没抓到我们的 bench 挂在目标卡上）" % on
    if other:
        return False, "other=[%s]（同窗口有别的卡的进程 ⇒ 作废）" % other
    return True, "on_target=%d other=[]" % on


def score(tag, rj, rundir, min_margin, allow):
    try:
        j = json.load(open(rj))
    except Exception as e:                                     # noqa: BLE001
        return tag, "NA", "result.json 解析失败：%s" % e, {}
    keys = [k for k in j if k not in ("testConfig", "constraints") and isinstance(j[k], dict)]
    if not keys:
        return tag, "NA", "没有 sweep 结果键（bench 空跑也返回 rc=0 ⇒ 别按 PASS 记账）", {}

    merged, notes = {}, []
    for k in keys:
        for ch, val in j[k].items():
            if isinstance(val, list):
                merged.setdefault(ch, []).extend(x for x in val if isinstance(x, (int, float)))

    # ① 预算口径回验
    con = j.get("constraints") or {}
    drift = []
    for ch, bud in BUDGET.items():
        ck = ch if ch in con else ("PDSCH+DLBFW" if ch == "PDSCH" and "PDSCH+DLBFW" in con else None)
        if ck is None:
            drift.append("%s 无 constraints" % ch)
        elif abs(float(con[ck]) - bud) > 1e-6:
            drift.append("%s=%s≠%.0f" % (ch, con[ck], bud))
    if drift:
        notes.append("预算口径漂移 " + "; ".join(drift))

    # ② 四通道逐 slot（样本数 = 硬门 A）
    per, missing, badn, worst = [], [], [], None
    for ch, bud in BUDGET.items():
        raw = merged.get(ch) or []
        a = [x for x in raw if x <= 1e5]           # ref_check 轮的秒级样本不进统计
        if len(a) != len(raw):
            notes.append("%s 丢弃 %d 个 >1e5us 样本" % (ch, len(raw) - len(a)))
        if not a:
            per.append("%s=-" % ch)
            missing.append(ch)
            continue
        if len(a) != EXPECT_N[ch]:
            badn.append("%s n=%d≠%d" % (ch, len(a), EXPECT_N[ch]))
        mx, md = max(a), st.median(a)
        marg = bud - mx
        worst = marg if worst is None else min(worst, marg)
        per.append("%s n=%d med %.1f max %.1f 余量%+0.1f" % (ch, len(a), md, mx, marg))

    # ③ 位级轮不证容量（golden 轮带 --enable_ref_check，每个 slot 夹带校验耗时）
    rtxt = read_all(rundir, ("summary.txt", "run.log"))
    ref_run = bool(REFCHECK_RE.search(rtxt))

    # ④ 硬门 B：GPU 守卫
    gok, gwhy = guard_verdict(rundir)

    # ⑤ 硬门 C 的原料：本轮指纹
    ident = identity(rundir, tag)

    disq = []
    if missing:
        disq.append("缺通道 " + "/".join(missing))
    if drift:
        disq.append("预算口径漂移")
    if badn and "any_n" not in allow:
        disq.append("样本数不符 " + ",".join(badn))
    if ref_run:
        disq.append("golden/--enable_ref_check 轮（只证位级，不证容量）")
    if not gok and "missing_guard" not in allow:
        disq.append("GPU 守卫不合格：" + gwhy)
    incomplete = [n for n, v in (("so", ident["so"]), ("bench", ident["bench"]),
                                 ("K", ident["K"])) if not v]
    if incomplete and "incomplete_identity" not in allow:
        disq.append("指纹不全，无法证明同臂同配置（缺 " + "/".join(incomplete) + "）")
    if not ident["cfg"] and "unrecorded_cfg" not in allow:
        disq.append("配置指纹未归档（轮目录里没有 cmcc_k*.yaml，也没有 cfg_provenance.txt）")
    if ident["so_conflicts"]:
        disq.append("同一颗 .so 在不同档案里 md5 对不上（档案自相矛盾，先人工核对，"
                    "评分器不替你挑）：" + "; ".join(ident["so_conflicts"]))
    if not ident["harness"] and "unrecorded_harness" not in allow:
        disq.append("跑分壳(harness)身份未归档：既没有 harness_md5= 也没有 e2_head= ⇒ "
                    "不知道是哪一版壳跑的，混进同臂轮数里就是自欺")

    line = " | ".join(per)
    if notes:
        line += " | NOTE " + "; ".join(notes)
    if badn and "any_n" not in allow:
        line += " | 硬门：样本数 " + ",".join(badn)
    line += " | 守卫 " + gwhy
    if not gok and "missing_guard" in allow:
        line += "（已放宽）"
    idlabel = "id[so=%s bench=%s K=%s cfg=%s gpu=%s harness=%s]" % (
        ident["so"] or "-", ident["bench"] or "-", ident["K"] or "-",
        (ident["cfg"][:8] + ("@" + ident["cfgsrc"] if ident["cfgsrc"] else "")) if ident["cfg"] else "未归档",
        ident["gpu"][:20],
        (ident["harness"] or "未归档") + ("@" + ident["harness_src"] if ident["harness_src"] else ""))
    line += " | " + idlabel

    if disq:
        return tag, "NA", line + "  ⇒ 不计入交付（%s）" % "; ".join(disq), ident
    if worst is None:
        return tag, "NA", line + "  ⇒ 无有效样本，废轮", ident
    ok = worst >= min_margin
    verdict = "PASS" if ok else ("过线但余量不足" if worst >= 0 else "超预算")
    return tag, "PASS" if ok else "FAIL", line + "  ⇒ 最差余量 %+.1fµs %s" % (worst, verdict), ident
def main():
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("runs", nargs="+", help="run_cmcc_bench.sh 的 OUT 目录（默认 $PWD/runs/<tag>）或 result.json")
    ap.add_argument("--min-margin", type=float, default=15.0, help="最差余量门槛 us（交付判据 15）")
    ap.add_argument("--need", type=int, default=1, help="同一指纹要凑够几轮 PASS 才算达标（连跑口径常用 6）")
    # 下面四枚**放宽开关**每一枚对应一条硬门。用了哪枚，输出里会打"已放宽"，判读里也得照实写。
    ap.add_argument("--allow-any-n", action="store_true",
                    help="放宽硬门 A：样本数不等于 28/4/4/4 也只 NOTE（默认判 NA）")
    ap.add_argument("--allow-missing-guard", action="store_true",
                    help="放宽硬门 B：没有/不合格 GPU 守卫的轮也允许记账（默认判 NA）")
    ap.add_argument("--allow-incomplete-identity", action="store_true",
                    help="放宽硬门 C-1：so/bench/K 缺项的轮也允许进分子（默认判 NA）")
    ap.add_argument("--allow-unrecorded-cfg", action="store_true",
                    help="放宽硬门 C-2：配置指纹没归档的轮也允许进分子（默认判 NA）")
    ap.add_argument("--allow-unrecorded-harness", action="store_true",
                    help="放宽硬门 C-3：跑分壳身份没归档的轮也允许进分子（默认判 NA）")
    a = ap.parse_args()
    allow = set()
    if a.allow_any_n:
        allow.add("any_n")
    if a.allow_missing_guard:
        allow.add("missing_guard")
    if a.allow_incomplete_identity:
        allow.add("incomplete_identity")
    if a.allow_unrecorded_cfg:
        allow.add("unrecorded_cfg")
    if a.allow_unrecorded_harness:
        allow.add("unrecorded_harness")

    runs = [r for r in (load_run(pp) for pp in a.runs) if r]
    if not runs:
        print("没有可判定的档案", file=sys.stderr)
        return 2
    tally = {"PASS": 0, "FAIL": 0, "NA": 0}
    results = []
    for tag, rj, rundir in runs:
        out = score(tag, rj, rundir, a.min_margin, allow)
        results.append(out)
        tally[out[1]] += 1
        print("%-24s %-4s %s" % (out[0], out[1], out[2]))
    print("-- 判读：PASS=%d FAIL=%d 不计入(NA)=%d / 共 %d 份档案"
          % (tally["PASS"], tally["FAIL"], tally["NA"], len(runs)))
    print("   硬门：四通道齐 + 样本数=28/4/4/4 + 逐 slot max + 最差余量 >= %.0fus + "
          "GPU 守卫(on_target>=1 且 other=[]) + 指纹齐 + 同一指纹凑 %d 轮" % (a.min_margin, a.need))
    if allow:
        print("   ⚠ 用了放宽开关：%s ⇒ 这不是交付口径，结论里必须写明放宽了什么"
              % ",".join(sorted(allow)), file=sys.stderr)
    # 硬门 C：按指纹分组，只有**同一组**的轮数才算数（混臂/混配置凑数在这里被挡住）
    groups = {}
    for tag, status, _detail, ident in results:
        if status != "PASS":
            continue
        key = (ident.get("so"), ident.get("bench"), ident.get("K"), ident.get("cfg"),
               ident.get("gpu"), ident.get("harness"))
        groups.setdefault(key, []).append(tag)
    if not groups:
        print("   没有一轮过硬门 ⇒ 谈不上轮数", file=sys.stderr)
        return 1
    ranked = sorted(groups.items(), key=lambda kv: -len(kv[1]))
    best_key, best_tags = ranked[0]
    print("   按指纹分组（这才是 --need 的口径）：")
    for key, tags in ranked:
        so, bench, kk, cfg, gpu, harness = key
        print("     so=%s bench=%s K=%s cfg=%s gpu=%s harness=%s ⇒ PASS %d/%d：%s"
              % (so or "-", bench or "-", kk or "-", (cfg[:8] if cfg else "未归档"),
                 (gpu or "-")[:24], harness or "未归档", len(tags), a.need, " ".join(tags)))
    if len(ranked) > 1:
        print("   ⚠ 这批档案里存在**多个指纹**（上面 %d 组）⇒ 混臂/混配置的轮不许合并计数"
              % len(ranked), file=sys.stderr)
    rc = 0
    if tally["FAIL"]:
        print("   有轮真超预算/余量不足 ⇒ 非 0 退出（分组照打，便于看是哪一轮拖的）", file=sys.stderr)
        rc = 1
    if len(best_tags) < a.need:
        print("   最多那一组还差 %d 轮。NA 的轮（golden / 缺通道 / 守卫不合格 / 指纹不全 / "
              "配置未归档）既不进分子也不进分母。" % (a.need - len(best_tags)), file=sys.stderr)
        rc = 1
    return rc


if __name__ == "__main__":
    sys.exit(main())
