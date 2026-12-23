#!/usr/bin/env python3
"""check_golden_run.py —— 位级（`--enable_ref_check`）轮的**唯一**判分器（12-23 加）。

为什么还要再来一个判分器（12-23 15:4x）：主口径当天从 boost 切到 CMCC yaml 自带的
`freq: 1980` 之后，"与 CMCC 配置位级一致"这句话在**主口径下还没有档案**（历史 golden 全部
`lock_clocks=0`）。而这条判定此前散落在两处、都不够硬：
  ① `score_run.py` 明确**不管** golden 轮 —— 它只负责把这种轮从容量口径里剔除
     （disq "golden/--enable_ref_check 轮（只证位级，不证容量）"），不判 PASS/FAIL；
  ② `tools/chain_golden50_1223.sh` 里那两行 `has_pat "ref_check $K cells] PASS"`，
     它连 `cat 缺失文件` 的退出码都会把判定读反（12-23 00:32 真的把自己骗过一次，
     更正记录就写在 runs31/cloneE2_golden_k50/GOLDEN_VERDICT.txt 里）。
⇒ 位级判定也得像容量判定一样**只有一处事实源**，第三方 clone 本仓库就能独立重放，
   不依赖"某只 shell 脚本里那条 grep 今天还对不对"。

判据 G1..G5 —— 每一条都要求**正面证据**，"没抓到反例"不算过：
  G1 开关证据：档案里必须有"校验真的开起来了"的证据（`--enable_ref_check is enabled`
     / `mode=golden`）。没开校验的轮即使目录里被人贴了一行 PASS 也不算位级证据。
  G2 结论行：必须有 `[ref_check <N> cells] PASS`；同一轮里出现任何 `] FAIL` ⇒ FAIL。
  G3 单元数：N 必须等于本轮档位 K（防"跑了 49 个小区、按 50 交"）；
     括号里子通道 `(PDSCH: …, PUSCH: …, PRACH: …)` 任一 FAIL ⇒ FAIL。
  G4 守卫：直接复用 `score_run.guard_verdict`（`summary.txt` 必须在 + `on_target>=1`
     + `other=[]` + 无 GPU_GUARD_FAIL）——位级轮同样不许同窗混卡。
  G5 口径：自述是 `lgc*` 时必须过硬门 D（实测均值**和采样边界**都对得上锁值）；
     给了 `--expect-clock lgc1980` 而本轮口径不是它 ⇒ 判 **NA 不是 FAIL**：
     那可能是**另一个口径**下合法的位级证据（数值上锁频不改结果，但口径不可互相冒充）。
退出码：0 = 全部 PASS；1 = 有 FAIL/NA；2 = 用法或档案错误。
"""
import argparse
import importlib.util
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCORE = os.path.join(HERE, "score_run.py")


def _score_mod():
    """按路径加载 score_run（它不是包内模块，只能 importlib），复用它的守卫/口径判据。"""
    spec = importlib.util.spec_from_file_location("score_run_for_golden", SCORE)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


# `[ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)`
CELLS_RE = re.compile(r"\[ref_check\s+(\d+)\s+cells\]\s*(PASS|FAIL)", re.I)
SUB_RE = re.compile(r"\b(PUSCH1|PUSCH2|PDSCH|PRACH|PUSCH)\s*:\s*(PASS|FAIL)", re.I)
# 档位兜底：档案里没有 K 时从 tag 里认（zG40lk_g1 / cloneE2_golden_k50 / cap_k49_r3）
TAG_K_RE = re.compile(r"(?:^|[^0-9])[zZ]?[A-Za-z]*?(\d{1,3})[a-z]*_(?:g|rc|golden|lk|p|r)", re.I)


def rundir_of(path, S):
    """轮目录解析：**不要求 result.json**（golden 轮 SDK 自己就 skip cell capacity check）。"""
    p = os.path.abspath(path)
    if os.path.isfile(p):
        p = os.path.dirname(p)
    if not os.path.isdir(p):
        return None
    if not any(os.path.isfile(os.path.join(p, f)) for f in ("summary.txt", "run.log")):
        return None
    return p


def k_expect(rundir, S):
    """本轮档位 K：优先档案里的指纹，其次 tag。取不到返回 None（G3 会据此判 NA）。"""
    tag = os.path.basename(rundir.rstrip("/"))
    try:
        ident = S.identity(rundir, tag)
        k = (ident.get("K") or "").strip()
        if k.isdigit():
            return int(k), "指纹 identity.K"
    except Exception:                                       # noqa: BLE001
        pass
    m = re.search(r"k(\d{1,3})", tag, re.I)
    if m:
        return int(m.group(1)), "tag 里的 k<N>"
    m = TAG_K_RE.search(tag)
    if m:
        return int(m.group(1)), "tag 兜底正则"
    return None, "取不到"


def check(rundir, S, expect_clock=""):
    """返回 (status, 说明)。status ∈ PASS / FAIL / NA。"""
    tag = os.path.basename(rundir.rstrip("/"))
    txt = S.read_all(rundir, ("summary.txt", "run.log", "so_attr", "provenance.txt",
                              "repo_provenance.txt"))
    # G1 单独取源：**只认被验程序自己的输出**。CLOCK_LOCK_NOTE.txt 里那行 mode=golden 是跑分壳
    # 对"我叫了什么模式"的自述，壳写对了而二进制没开校验的情形它盖不住（自检 case 2 就是这么
    # 把没开校验的轮放过去的）⇒ 壳的自述不进 G1 的证据集。
    g1txt = S.read_all(rundir, ("summary.txt", "run.log", "provenance.txt", "repo_provenance.txt"))
    hard, soft, na = [], [], []

    # G1 开关证据
    if not S.REFCHECK_RE.search(g1txt):
        return "NA", ("G1 档案里没有 `--enable_ref_check`/`mode=golden` 证据 ⇒ 这一轮**根本没做**"
                      "逐位校验，不能当位级证据")
    # G2 结论行
    lines = [ln for ln in txt.splitlines() if "ref_check" in ln and "cells" in ln]
    got = [(int(m.group(1)), m.group(2).upper()) for ln in lines for m in [CELLS_RE.search(ln)] if m]
    if not got:
        return "NA", ("G2 开了校验但**没有结论行** `[ref_check <N> cells] PASS|FAIL`"
                      "（跑挂/被截断/日志没落盘）⇒ 无从判定")
    bad = [g for g in got if g[1] != "PASS"]
    if bad:
        return "FAIL", "G2 校验结论里有 FAIL：%s" % "; ".join("%d cells %s" % b for b in bad)
    ncells = sorted({g[0] for g in got})
    subs = [(a.upper(), b.upper()) for ln in lines for (a, b) in SUB_RE.findall(ln)]
    subbad = [s for s in subs if s[1] != "PASS"]
    if subbad:
        return "FAIL", "G3 子通道 FAIL：%s" % ",".join("%s=%s" % s for s in subbad)
    # G3 单元数 == K
    kx, ksrc = k_expect(rundir, S)
    if kx is None:
        na.append("G3 档位 K 取不到，无法核对『校验的小区数 == 档位』")
    elif ncells != [kx]:
        return "FAIL", ("G3 校验单元数 %s ≠ 档位 K=%s（来自 %s）⇒ 对拍的规模不是这一档，"
                        "PASS 也不能算这一档的位级证据" % (ncells, kx, ksrc))
    # G4 守卫
    gok, gwhy = S.guard_verdict(rundir)
    if not gok:
        hard.append("G4 GPU 守卫不合格：" + gwhy)
    # G5 口径
    claim = (S.clock_identity(rundir)[0] or "未记")
    if expect_clock and claim != expect_clock:
        na.append("G5 本轮口径=%s，不是要求的 %s ⇒ 只能算另一个口径下的位级证据" % (claim, expect_clock))
    if claim.startswith("lgc"):
        cst, cctxt = S.clock_gate(rundir, claim)
        if cst == "MISMATCH":
            hard.append("G5 自述 %s 但实测对不上：%s" % (claim, cctxt))
        elif cst in ("NOCOVER", "UNKNOWN"):
            na.append("G5 口径不可核对：%s" % cctxt)
        elif cst == "OK":
            soft.append("时钟实测对得上自述（" + cctxt + "）")
        else:
            na.append("G5 自述 %s 但本次没挂时钟流水 ⇒ 口径只能算自述，未经实测核对" % claim)
    else:
        soft.append("本轮口径=%s（非锁频 ⇒ 只能作 %s 口径的旁证，不能冒充锁频口径）"
                    % (claim, expect_clock or "锁频"))

    if hard:
        return "FAIL", " | ".join(hard + soft)
    if na:
        return "NA", " | ".join(na + soft)
    return "PASS", ("%d cells PASS(子通道 %s) | 守卫 %s | %s%s"
                    % (ncells[0], ",".join(s for s, _ in subs) or "未单列", gwhy, claim,
                       ("；" + "；".join(soft)) if soft else ""))


def main():
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("runs", nargs="+", help="golden 轮目录（不要求 result.json）")
    ap.add_argument("--expect-clock", default="",
                    help="要求的频率口径（如 lgc1980）；不符的轮判 NA，不冒充主口径证据")
    ap.add_argument("--clocks-csv", default=None, help="时钟流水 CSV；缺省自动找档案旁边 clocks/gpu4.csv")
    ap.add_argument("--no-clock-audit", action="store_true", help="关掉硬门 D（只用于复算老档案）")
    ap.add_argument("--clock-tol", type=float, default=1.0)
    ap.add_argument("--clock-boost-floor", type=float, default=97.0)
    a = ap.parse_args()

    S = _score_mod()
    dirs = [d for d in (rundir_of(p, S) for p in a.runs) if d]
    if not dirs:
        print("没有可判定的轮目录（要含 summary.txt 或 run.log）", file=sys.stderr)
        return 2
    if not a.no_clock_audit:
        pairs = [(os.path.basename(d.rstrip("/")), None, d) for d in dirs]
        csvp = a.clocks_csv or S.find_clocks_csv(pairs)
        if csvp:
            try:
                rows = S._clockwin().rows_from_csv(csvp)
            except Exception as e:                               # noqa: BLE001
                rows = []
                print("时钟流水读不动（%s）⇒ 硬门 D 关闭" % e, file=sys.stderr)
            if rows:
                S.CLOCKS = {"rows": rows, "peak": max(c for _, c in rows), "tol": a.clock_tol,
                            "floor": a.clock_boost_floor, "csv": csvp, "require": False}
                print("   硬门 D 已启用：流水 %s（%d 采样，峰值 %dMHz，容差 %.1f%%）"
                      % (csvp, len(rows), S.CLOCKS["peak"], a.clock_tol))
        elif a.clocks_csv:
            print("--clocks-csv 指的 %s 不存在 ⇒ 硬门 D 关闭" % a.clocks_csv, file=sys.stderr)

    tally = {"PASS": 0, "FAIL": 0, "NA": 0}
    for d in dirs:
        stt, why = check(d, S, a.expect_clock)
        tally[stt] += 1
        print("%-26s %-4s %s" % (os.path.basename(d.rstrip("/")), stt, why))
    print("-- 位级判读：PASS=%d FAIL=%d 不计入(NA)=%d / 共 %d 份"
          % (tally["PASS"], tally["FAIL"], tally["NA"], len(dirs)))
    print("   硬门：G1 校验开关有证据 + G2 结论行 PASS + G3 cells==K 且子通道全 PASS + "
          "G4 守卫(on_target>=1 且 other=[]) + G5 时钟实测对得上自述%s"
          % ("（要求口径 %s）" % a.expect_clock if a.expect_clock else ""))
    return 0 if tally["FAIL"] == 0 and tally["NA"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
