#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""`k50_corpus_sheet_1227.py` 分组统计**分母**的自检（**合成档案自检，不是 GPU 实测**）。

钉死一件事：越线率的 Clopper–Pearson 上界只许数**能越线的行**（有轮 max 读数的容量轮）。
golden/ref_check 轮的 PDSCH 全被 >1e5µs 过滤掉 ⇒ 没有余量语义；身份不全的 NA 行同理。
把它们计入试验次数只会把上界压低（= 放宽），所以：
  1 同一批「31 枚计时 + 2 枚 golden」：新口径必须给 11.2%，**旧写法必须给 10.6%**（负控，证明差别真实存在）；
  2 P(连续 6 轮全过)下界 49.0% vs 旧口径 51.1% ⇒ 新口径更小（更保守），不许反过来；
  3 固定 bad，往组里加"不可越线行"，上界必须**单调不升** ⇒ 旧口径正是靠这个把数字做小的；
  4 组里没有一枚计时轮 ⇒ 不许印百分数（更不许当 0%）；
  5 组里没有 NA 行 ⇒ n == 旧n 且两个百分数相同（干净组不许被改动）；
  6 端到端：临时 git 档案仓里造 33 轮跑 corpus 模式，印出的行必须同时含 11.2% 与旧口径 10.6%。
"""
import importlib.util
import io
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SHEET = os.path.join(HERE, "k50_corpus_sheet_1227.py")
CASES = []


def case(name, ok, why=""):
    CASES.append((name, bool(ok), why))


def load_sheet():
    spec = importlib.util.spec_from_file_location("sheet_under_test", SHEET)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def timed_rows(n, margin=40.0, start=1):
    return [{"tag": "zD49t_%02d" % (start + i), "margin": margin, "max": 375.0 - margin}
            for i in range(n)]


def na_rows(n, start=90):
    return [{"tag": "zD49g_%02d" % (start + i), "margin": None, "max": None} for i in range(n)]


def main():
    sheet = load_sheet()
    from k50_tail_rate_1226 import clopper_pearson
    cp = clopper_pearson

    # —— 1/2：台账那一格的真实形状（C69/own = 31 计时 + 2 位级）——
    rows = timed_rows(31) + na_rows(2)
    d = sheet.denom_pair(rows, 15.0, cp)
    case("1 新分母只数能越线的行 = 31（不是 33）", d["n_elig"] == 31 and d["n_all"] == 33,
         "n_elig=%s n_all=%s" % (d["n_elig"], d["n_all"]))
    case("1 新口径 CP 上界 = 11.2%", abs(100 * d["hi_elig"] - 11.2) < 0.05,
         "%.3f" % (100 * d["hi_elig"]))
    case("1 新口径 P(6 连过) 下界 = 49.0%", abs(100 * d["p6_elig"] - 49.0) < 0.05,
         "%.3f" % (100 * d["p6_elig"]))
    case("1 剔除的行按轮名列出（2 枚 golden）", d["dropped"] == ["zD49g_90", "zD49g_91"],
         str(d["dropped"]))

    # —— 1b 负控：把旧写法原样复算一遍，必须正好是台账上那个偏乐观的数 ——
    bad_old = sum(1 for x in rows if x["margin"] is not None and x["margin"] < 15.0)
    hi_old = cp(bad_old, len(rows), 0.05)[1]
    case("1b 负控：旧写法（分母=全部行）给 10.6%", abs(100 * hi_old - 10.6) < 0.05,
         "%.3f" % (100 * hi_old))
    case("1b 负控：旧写法 P(6 连过) 下界给 51.1%", abs(100 * (1 - hi_old) ** 6 - 51.1) < 0.05,
         "%.3f" % (100 * (1 - hi_old) ** 6))
    case("2 新口径必须比旧口径保守（上界更大、通过率下界更小）",
         d["hi_elig"] > hi_old and d["p6_elig"] < (1 - hi_old) ** 6,
         "新 %.2f%%/%.2f%% vs 旧 %.2f%%/%.2f%%"
         % (100 * d["hi_elig"], 100 * d["p6_elig"], 100 * hi_old, 100 * (1 - hi_old) ** 6))
    case("2 旧口径两个数照旧随表印出（不许悄悄改掉历史对账）",
         d["hi_all"] is not None and abs(100 * d["hi_all"] - 10.6) < 0.05
         and abs(100 * d["p6_all"] - 51.1) < 0.05,
         "%.3f/%.3f" % (100 * d["hi_all"], 100 * d["p6_all"]))

    # —— 3：单调性。固定 bad，往组里塞不可越线行 ⇒ 上界只许不升（旧口径的病根）——
    mono = True
    prev = None
    for extra in range(0, 9):
        dd = sheet.denom_pair(timed_rows(20, start=1) + na_rows(extra, start=200), 15.0, cp)
        cur = 100 * dd["hi_elig"]
        if prev is not None and abs(cur - prev) > 1e-9:
            mono = False
        prev = cur
    old_seq = [100 * cp(0, 20 + e, 0.05)[1] for e in range(0, 9)]
    case("3 新口径对剔除行不敏感（加 8 枚 golden，上界一动不动）", mono, "%.4f" % prev)
    case("3 旧口径同批数字一路下滑（20→28 枚：%.2f%% → %.2f%%）"
         % (old_seq[0], old_seq[-1]), old_seq[-1] < old_seq[0] - 1.0, str(old_seq[:3]))

    # —— 4：整组都是 golden ⇒ 不出百分数 ——
    d4 = sheet.denom_pair(na_rows(4), 15.0, cp)
    case("4 没有计时轮 ⇒ 分母 0、百分数为 None（不许当 0%）",
         d4["n_elig"] == 0 and d4["hi_elig"] is None and d4["p6_elig"] is None,
         str(d4))

    # —— 5：干净组不许被改动 ——
    d5 = sheet.denom_pair(timed_rows(30, start=1), 15.0, cp)
    case("5 无 NA 行时 n == 旧n 且两个百分数相同",
         d5["n_elig"] == d5["n_all"] == 30 and abs(d5["hi_elig"] - d5["hi_all"]) < 1e-12,
         "%s/%s" % (d5["n_elig"], d5["n_all"]))

    # —— 6：端到端（临时 git 档案仓 + 真 score_run.py）——
    with tempfile.TemporaryDirectory() as td:
        ev = os.path.join(td, "ev")
        batch = os.path.join(ev, "airan/evidence/denomctl_1228")
        os.makedirs(batch)
        import json
        for i in range(1, 32):
            d1 = os.path.join(batch, "zD49t_%02d" % i)
            os.makedirs(d1)
            with io.open(os.path.join(d1, "result.json"), "w", encoding="utf-8") as f:
                json.dump({"49+00": {"PDSCH": [330.0 + (i % 5) for _ in range(28)]}}, f)
        for i in range(1, 3):
            d1 = os.path.join(batch, "zD49g_%02d" % i)
            os.makedirs(d1)
            # 位级轮：每个 slot 夹带校验耗时（>1e5µs）⇒ 评分器 PDSCH=- ⇒ 没有余量语义
            with io.open(os.path.join(d1, "result.json"), "w", encoding="utf-8") as f:
                json.dump({"49+00": {"PDSCH": [2.0e6 for _ in range(28)]}}, f)
        for cmd in (["git", "init", "-q"], ["git", "add", "-A"],
                    ["git", "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "t"]):
            subprocess.run(cmd, cwd=ev, check=True, capture_output=True)
        p = subprocess.run(["python3", SHEET, "--mode", "corpus", "--evidence", ev,
                            "--k", "49", "--margin", "15", "--budget", "375"],
                           capture_output=True, text=True, timeout=900)
        out = p.stdout + p.stderr
        line = [x for x in out.splitlines() if x.startswith("-    own") or " own " in x]
        hit = ("越线 0/31 CP95%上界 11.2% ⇒ P(连续6轮全过)下界 49.0%" in out
               and "旧口径 0/33 ⇒ 10.6%/51.1%" in out and "剔除 2 行" in out)
        case("6 端到端：corpus 模式同一行里 31/11.2%/49.0% 与旧口径 0/33 10.6%/51.1% 都在",
             p.returncode == 0 and hit,
             "rc=%s\n%s" % (p.returncode, "\n".join(line[-2:])[:400]))

    badn = [c for c in CASES if not c[1]]
    for name, ok, why in CASES:
        print("%-6s %s%s" % ("PASS" if ok else "FAIL", name, "" if ok else "  ← " + why))
    print("\n合计 %d 条，失败 %d 条（合成档案自检，不是 GPU 实测）" % (len(CASES), len(badn)))
    return 1 if badn else 0


if __name__ == "__main__":
    sys.exit(main())
