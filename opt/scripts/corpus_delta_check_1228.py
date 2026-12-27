#!/usr/bin/env python3
"""corpus_delta_check_1228.py —— 把"c69k50n30_1227 收摊后只允许出现三处差异"从人眼核对变成 rc。

背景（为什么要机器化）：批次前基线已入库（opt/notes/k50_corpus_pre_c69n30_1227.md +
optwork/corpus_pre_c69n30_1227.txt），§3 写死了收摊后**唯一允许**的差异只有三条。
"只许差 12 行"这种话由人去对 116 行表格，出错方式是"看漏第 87 行"，而漏掉的恰好是被改动的旧轮。

允许的差异（三条，与预登记 §3 逐字对应）：
  A 只许**新增** 12 行轮次，轮名必须是 zE50c69n_b1..b12，批次列必须落在 airan/evidence/patches1228/ 下，
    且这 12 行的 臂=C69 / 壳=own / 硬门D=on（否则它根本没进该进的那一组）；
  B 汇总行「共 N 条档案轮次 … 按轮名去重 M 轮」两个数各自 **+12**（不多不少）；
  C 分组表只许 **C69/own** 那一行变，且 n 从 21 变 **33**；其余七组按空白归一后必须逐字相同。
任何别的东西（少一行、多一行、旧轮读数变了、别的组变了、PASS/FAIL 翻转）⇒ rc=1 并列出原因。

用法:
  python3 opt/scripts/corpus_delta_check_1228.py --baseline <旧.txt> --current <新.txt>
  python3 opt/scripts/corpus_delta_check_1228.py --selftest
退出码: 0 = 差异恰好等于三条 / 1 = 有第 4 种差异（逐条打印） / 2 = 用法或输入不可解析
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import time

ALLOWED_ROUNDS = {f"zE50c69n_b{i}" for i in range(1, 13)}
# 缺省与本批出档脚本的缺省目标逐字相同（build_archive_c69k50n30_1228.sh 的 ARCH）。
# 在册先例是 patches1226/c69k50pow_1227（数据日期写在批次名里，目录按归档树走），所以这里不是 patches1227。
DEFAULT_ALLOW_BATCH = "airan/evidence/patches1226/c69k50n30_1227"
COUNT_RE = re.compile(r"共\s+(\d+)\s+条档案轮次.*按轮名去重\s+(\d+)\s+轮")
GROUP_ARMS = 8          # 基线分组表固定 8 行
DELTA = 12

ROUND_RE = re.compile(
    r"^(?P<batch>\S+)\s+(?P<round>\S+)\s+(?P<verdict>PASS|FAIL|NA)\s+(?P<arm>\S+)\s+"
    r"(?P<shell>\S+)\s+(?P<max>\S+)\s+(?P<margin>\S+)\s+(?P<d>\S+)\s*$")


def parse(text, label):
    """把 sheet 文本切成 (轮次行 dict by round+batch, 汇总计数, 分组行 dict by (arm,shell))。"""
    rounds, groups, counts = {}, {}, None
    for ln in text.splitlines():
        if not ln.strip():
            continue
        m = COUNT_RE.search(ln)
        if m:
            counts = (int(m.group(1)), int(m.group(2)))
            continue
        if ln.startswith("臂") and "PASS" in ln:      # 分组表表头
            continue
        m = ROUND_RE.match(ln)
        if m:
            key = (m.group("batch"), m.group("round"))
            if key in rounds:
                raise ValueError(f"{label}: 同批次同轮名出现两行 {key}")
            rounds[key] = m.groupdict()
            continue
        parts = ln.split()
        if counts is not None and len(parts) >= 7 and parts[0] != "批次":
            # 分组行：臂 壳 D n PASS FAIL NA …（列宽会变，按 token 归一）
            if re.fullmatch(r"\d+", parts[3] if len(parts) > 3 else ""):
                groups[(parts[0], parts[1])] = parts
    if counts is None:
        raise ValueError(f"{label}: 找不到「共 N 条档案轮次 … 按轮名去重 M 轮」那行 ⇒ 不是本工装的输出")
    if len(groups) < 2:
        raise ValueError(f"{label}: 分组表没解析出行来（只有 {len(groups)} 组）⇒ 别拿半截文件来比")
    return rounds, groups, counts


def check(baseline_text, current_text, allow_batch=DEFAULT_ALLOW_BATCH):
    b_rounds, b_groups, b_counts = parse(baseline_text, "baseline")
    c_rounds, c_groups, c_counts = parse(current_text, "current")
    bad, notes = [], []

    # ── A 轮次行：只许新增那 12 行 ──────────────────────────────────────────
    added = sorted(set(c_rounds) - set(b_rounds))
    removed = sorted(set(b_rounds) - set(c_rounds))
    for key in removed:
        bad.append(f"少了旧轮 {key[0]} {key[1]}（档案 append-only ⇒ 任何删除都不许）")
    for key in added:
        batch, rnd = key
        if rnd not in ALLOWED_ROUNDS:
            bad.append(f"新增行 {batch} {rnd}：轮名不在 zE50c69n_b1..b12 之内")
            continue
        if not batch.startswith(allow_batch):
            bad.append(f"新增行 {batch} {rnd}：批次列不是本批归档目录 {allow_batch}")
        r = c_rounds[key]
        if (r["arm"], r["shell"], r["d"]) != ("C69", "own", "on"):
            bad.append(f"新增行 {rnd}：臂/壳/硬门D = {r['arm']}/{r['shell']}/{r['d']}，应为 C69/own/on")
    if len(added) != DELTA:
        bad.append(f"新增 {len(added)} 行，应为 {DELTA} 行")
    names_added = {k[1] for k in added}
    if names_added and not names_added <= ALLOWED_ROUNDS:
        bad.append(f"新增轮名里有名单外的：{sorted(names_added - ALLOWED_ROUNDS)}")
    notes.append(f"A 新增轮次 {len(added)} 行、删除 {len(removed)} 行")

    # 旧轮读数一字不许变（同名同批次的整行必须逐字相同）
    for key in sorted(set(b_rounds) & set(c_rounds)):
        if b_rounds[key] != c_rounds[key]:
            diff = {k: (b_rounds[key][k], c_rounds[key][k])
                    for k in b_rounds[key] if b_rounds[key][k] != c_rounds[key][k]}
            bad.append(f"旧轮 {key[0]} {key[1]} 的字段变了 {diff}")

    # ── B 汇总计数：各 +12 ─────────────────────────────────────────────────
    if (c_counts[0] - b_counts[0]) != DELTA or (c_counts[1] - b_counts[1]) != DELTA:
        bad.append(f"汇总计数差 = 条目 {c_counts[0]-b_counts[0]} / 去重 {c_counts[1]-b_counts[1]}，"
                   f"两者都应为 {DELTA}（基线 {b_counts} → 现在 {c_counts}）")
    notes.append(f"B 汇总 {b_counts[0]}/{b_counts[1]} → {c_counts[0]}/{c_counts[1]}")

    # ── C 分组表：只许 C69/own 那行变 ──────────────────────────────────────
    for key in sorted(set(b_groups) | set(c_groups)):
        arm, shell = key
        b_row, c_row = b_groups.get(key), c_groups.get(key)
        if b_row is None:
            bad.append(f"分组表多出新的组 {arm}/{shell}")
            continue
        if c_row is None:
            bad.append(f"分组表少了组 {arm}/{shell}")
            continue
        if b_row == c_row:
            continue
        if key != ("C69", "own"):
            bad.append(f"分组表 {arm}/{shell} 变了：{b_row} → {c_row}（只许 C69/own 那行动）")
            continue
        if int(c_row[3]) != int(b_row[3]) + DELTA:
            bad.append(f"C69/own 的 n：{b_row[3]} → {c_row[3]}，应为 {int(b_row[3])+DELTA}")
        if int(c_row[6]) != int(b_row[6]):
            bad.append(f"C69/own 的 NA：{b_row[6]} → {c_row[6]}，本批 12 轮都该是判分轮，NA 不该变")
        notes.append(f"C 分组 C69/own：n {b_row[3]}→{c_row[3]} "
                     f"PASS {b_row[4]}→{c_row[4]} FAIL {b_row[5]}→{c_row[5]} 带 {c_row[7]} 中位 {c_row[8]}")
    if len(c_groups) != len(b_groups):
        bad.append(f"分组数 {len(b_groups)} → {len(c_groups)}")

    return bad, notes, len(b_rounds), len(c_rounds)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--baseline")
    ap.add_argument("--current")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--scratch")
    ap.add_argument("--allow-batch", default=DEFAULT_ALLOW_BATCH,
                    help="本批 12 行该落在哪个归档目录（前缀匹配），缺省见 DEFAULT_ALLOW_BATCH")
    a = ap.parse_args()

    if a.selftest:
        return selftest(a.scratch)

    if not (a.baseline and a.current):
        print("用法：--baseline <旧.txt> --current <新.txt>（或 --selftest）")
        return 2
    try:
        bad, notes, nb, nc = check(open(a.baseline).read(), open(a.current).read(), a.allow_batch)
    except (OSError, ValueError) as e:
        print(f"输入不可用：{e}")
        return 2
    for n in notes:
        print("  · " + n)
    if bad:
        print(f"⇒ 存在第 4 种差异 {len(bad)} 条（基线 {nb} 行 / 现在 {nc} 行）：")
        for x in bad:
            print("  ✗ " + x)
        return 1
    print(f"⇒ 差异恰好等于预登记 §3 的三条（基线 {nb} 行 → 现在 {nc} 行）")
    return 0


def selftest(scratch):
    """正反例：正例必须放行，四类反例必须拦住。用真基线的一小段，不造空表。"""
    here = os.path.dirname(os.path.abspath(__file__))
    fork = os.path.dirname(os.path.dirname(here))
    base_txt = """批次                                             轮                        判定   臂    壳        轮max      余量 硬门D
airan/evidence/patches1226/c69k50pow_1227      zE50c69p_b1              PASS C69  own     331.8   +43.2 on
airan/evidence/patches1226/c69k50pow_1227      zE50c69p_b2              PASS C69  own     330.8   +44.2 on
airan/evidence/patches1226/c69xsh_1226         cloneRepo_c69b_k50_r1    PASS C69  repo    332.8   +42.2 on
airan/evidence/patches1226/abshell_1226        zK50f13s_ab2             PASS F13  own     344.1   +30.9 on

共 4 条档案轮次（golden/探针/合成轮已按名字与样本数排除）；按轮名去重 4 轮

按 臂/壳/硬门D 分组（唯一轮名口径；越线 = 余量 < 15µs，即轮 max > 360µs）
臂        壳    D      n  PASS  FAIL  NA 轮max带                中位 越线与六连过下界
C69      own  on     2     2     0   0 330.8~331.8       331.3 越线 0/2 CP95%上界 79.4% ⇒ P(连续6轮全过)下界 5%
C69      repo on     1     1     0   0 332.8~332.8       332.8 越线 0/1 CP95%上界 97.5% ⇒ P(连续6轮全过)下界 0%
F13      own  on    31    27     1   3 344.1~388.1       348.2 越线 1/31 CP95%上界 16.7% ⇒ P(连续6轮全过)下界 33%
"""
    new_lines = "".join(
        f"airan/evidence/patches1226/c69k50n30_1227      zE50c69n_b{i:<4}              PASS C69  own     33{2+i%6}.8   +4{1+i%4}.2 on\n"
        for i in range(1, 13))
    ok_now = base_txt.replace("共 4 条档案轮次", "共 16 条档案轮次").replace("按轮名去重 4 轮", "按轮名去重 16 轮") \
                     .replace("C69      own  on     2     2     0   0 330.8~331.8       331.3 越线 0/2",
                     "C69      own  on    14    14     0   0 330.8~338.9       333.8 越线 0/14")
    # 12 行插在汇总行之前
    ok_now = ok_now.replace("\n共 16 条", new_lines + "\n共 16 条")

    cases = [("正例：恰好新增 12 行 + 两处汇总", ok_now, 0),
             ("反例 1：只加了 11 行", ok_now.replace(new_lines.splitlines()[11] + "\n", ""), 1),
             ("反例 2：旧轮读数被改动", ok_now.replace("zE50c69p_b2              PASS C69  own     330.8",
                                                  "zE50c69p_b2              PASS C69  own     329.8"), 1),
             ("反例 3：别的组跟着变（F13/own 的 n 31→32）",
              ok_now.replace("F13      own  on    31", "F13      own  on    32"), 1),
             ("反例 4：多出一行名单外轮次",
              ok_now.replace("\n共 16 条", "airan/evidence/patches1226/c69k50n30_1227      zE50c69n_b13             PASS C69  own     331.8   +43.2 on\n\n共 16 条"), 1),
             ("反例 5：汇总数没跟着动（改了组却漏改计数）",
              ok_now.replace("共 16 条档案轮次", "共 4 条档案轮次"), 1)]
    d = scratch or os.path.expanduser(f"~/wzong/workspace/airan/optwork/selftest_corpusdelta_{int(time.time())}")
    os.makedirs(d, exist_ok=True)
    bpath = os.path.join(d, "baseline.txt")
    open(bpath, "w").write(base_txt)
    passed = failed = 0
    for name, cur, want in cases:
        cpath = os.path.join(d, "current.txt")
        open(cpath, "w").write(cur)
        rc = subprocess.run([sys.executable, os.path.abspath(__file__),
                             "--baseline", bpath, "--current", cpath],
                            capture_output=True, text=True).returncode
        tag = "ok " if rc == want else "FAIL"
        if rc == want:
            passed += 1
        else:
            failed += 1
        print(f"[{tag}] want rc={want} got rc={rc} :: {name}")
    print(f"自检 {passed}/{passed+failed} 通过（临时目录 {d}）")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
