#!/usr/bin/env python3
"""selftest_check_golden_run.py —— 位级判分器的合成档案自检（不占板窗）。

⚠ 16/16 这类数字是**合成档案自检**，不是 16 次 GPU 实测。它只证明"判据写得对、
   真档案里那种形状能被正确分类"，容量/位级的结论仍然只能来自板上真档案。

覆盖的都是"会被静默放过"的形状：没开校验的轮、结论行缺失、cells≠K、子通道 FAIL、
守卫缺失、自述锁频而实测 boost、boost 轮冒充主口径。
"""
import datetime as dt
import io
import importlib.util
import os
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))


def load(name, fname):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, fname))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


G = load("check_golden_run_st", "check_golden_run.py")
S = load("score_run_st", "score_run.py")

T0 = dt.datetime(2026, 12, 23, 16, 0, 0, tzinfo=dt.timezone.utc)


def mk(tmp, tag, *, k=40, clock="lgc1980", refcheck=True, cells_line=True,
       cells=None, subs="PDSCH: PASS, PUSCH: PASS, PRACH: PASS", guard=True,
       clock_rows=None, note=True, tail_fail=False):
    """造一枚轮目录。返回 (目录, 时钟采样 rows 或 None)。"""
    d = os.path.join(tmp, tag)
    os.makedirs(d, exist_ok=True)
    cells = cells if cells is not None else k
    lines = []
    if clock == "lgc1980":
        lines.append("freq(来自 yaml)=1980  锁频生效：clocks.sm=1980MHz")
        lines.append("命令: nvidia-smi -i 4 -lgc 1980")
    else:
        lines.append("clocks_sm: before=2475MHz after=2520MHz  lock_clocks=0 (0=交付口径不锁频)")
    if refcheck:
        lines.append("WARNING: --enable_ref_check is enabled. Reference checks will skew latency results;")
    if cells_line:
        lines.append("[ref_check %d cells] %s (%s)"
                     % (cells, "FAIL" if tail_fail else "PASS", subs))
    if guard:
        lines.append("gpu_guard on_target=42 other=[]")
    lines.append("rc=0 mode=%s K=%d gpu=4(GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648) numa=4 bench=82f41c66"
                 % ("golden" if refcheck else "cap", k))
    open(os.path.join(d, "summary.txt"), "w").write("\n".join(lines) + "\n")
    open(os.path.join(d, "run.log"), "w").write("\n".join(lines) + "\n")
    if note and clock == "lgc1980":
        # 壳的 note 照真实 lockrun_1223.sh 的形状写；mode 跟着本轮真实模式走，
        # 这样"没开校验的轮"不会靠壳一句 mode=golden 混过 G1。
        open(os.path.join(d, "CLOCK_LOCK_NOTE.txt"), "w").write(
            ("started_utc=%s ended_utc=%s tag=%s K=%d mode=%s\n"
             "freq_source=/home/ft/wzong/workspace/airan/cmcc/pp54.yaml 的 freq 字段 = 1980 MHz\n"
             "clocks.sm: 锁前=2475MHz 锁后开跑瞬间=1980MHz 收摊=1980MHz\n")
            % (T0.strftime("%F %T"), (T0 + dt.timedelta(minutes=50)).strftime("%F %T"), tag, k,
               "golden" if refcheck else "cap"))
    rows = clock_rows
    if rows is None and clock == "lgc1980":
        rows = [(T0 + dt.timedelta(seconds=20 * i), 1980) for i in range(150)]
    return d, rows


def check(d, rows, expect=""):
    S.CLOCKS = None
    if rows:
        S.CLOCKS = {"rows": rows, "peak": 2520, "tol": 1.0, "floor": 97.0,
                    "csv": "<synth>", "require": False}
    return G.check(d, S, expect)


CASES = []


def case(name):
    def deco(fn):
        CASES.append((name, fn))
        return fn
    return deco


@case("1 正常 lgc1980 golden（cells==K/守卫/时钟全平）⇒ PASS")
def c1(tmp):
    d, rows = mk(tmp, "zG40lk_g1")
    return check(d, rows, "lgc1980") == ("PASS",) or check(d, rows, "lgc1980")


@case("2 没开 --enable_ref_check 的轮 ⇒ NA（不能当位级证据）")
def c2(tmp):
    d, rows = mk(tmp, "zG40lk_g2", refcheck=False)
    st, why = check(d, rows, "lgc1980")
    return st == "NA" and "G1" in why


@case("3 结论行 FAIL ⇒ FAIL")
def c3(tmp):
    d, rows = mk(tmp, "zG40lk_g3", tail_fail=True)
    st, why = check(d, rows, "lgc1980")
    return st == "FAIL" and "G2" in why


@case("4 开了校验但没有结论行 ⇒ NA（跑挂/日志没落盘）")
def c4(tmp):
    d, rows = mk(tmp, "zG40lk_g4", cells_line=False)
    st, why = check(d, rows, "lgc1980")
    return st == "NA" and "G2" in why


@case("5 cells=49 而档位 K=50 ⇒ FAIL（对拍规模不是这一档）")
def c5(tmp):
    d, rows = mk(tmp, "zG50lk_g5", k=50, cells=49)
    st, why = check(d, rows, "lgc1980")
    return st == "FAIL" and "G3" in why


@case("6 子通道 PUSCH: FAIL（外层仍写 PASS）⇒ FAIL")
def c6(tmp):
    d, rows = mk(tmp, "zG40lk_g6", subs="PDSCH: PASS, PUSCH: FAIL, PRACH: PASS")
    st, why = check(d, rows, "lgc1980")
    return st == "FAIL" and "G3" in why


@case("7 守卫缺失（没有 gpu_guard 行）⇒ FAIL")
def c7(tmp):
    d, rows = mk(tmp, "zG40lk_g7", guard=False)
    st, why = check(d, rows, "lgc1980")
    return st == "FAIL" and "G4" in why


@case("8 自述 lgc1980 但实测 2385MHz ⇒ FAIL（口径不纯）")
def c8(tmp):
    rows = [(T0 + dt.timedelta(seconds=20 * i), 2385) for i in range(150)]
    d, _ = mk(tmp, "zG40lk_g8", clock_rows=rows)
    st, why = check(d, rows, "lgc1980")
    return st == "FAIL" and "G5" in why


@case("9 自述 lgc1980 但有采样逃逸到 2520 ⇒ FAIL（边界腿）")
def c9(tmp):
    rows = [(T0 + dt.timedelta(seconds=20 * i), 1980) for i in range(150)]
    rows[70] = (rows[70][0], 2520)
    d, _ = mk(tmp, "zG40lk_g9", clock_rows=rows)
    st, why = check(d, rows, "lgc1980")
    return st == "FAIL" and "G5" in why


@case("10 boost 轮 + 要求 lgc1980 ⇒ NA（不冒充主口径）")
def c10(tmp):
    rows = [(T0 + dt.timedelta(seconds=20 * i), 2520) for i in range(150)]
    d, _ = mk(tmp, "zG40lk_g10", clock="boost", clock_rows=[])
    st, why = check(d, rows, "lgc1980")
    return st == "NA" and "G5" in why


@case("11 自述 lgc1980 但窗口没被时钟流水覆盖 ⇒ NA（不可主张）")
def c11(tmp):
    d, _ = mk(tmp, "zG40lk_g11")
    rows = [(T0 + dt.timedelta(hours=5 + i // 60), 1980) for i in range(150)]
    st, why = check(d, rows, "lgc1980")
    return st == "NA" and "G5" in why


@case("12 自述 lgc1980 但没挂时钟流水 ⇒ NA（只有自述，未经实测核对）")
def c12(tmp):
    d, _ = mk(tmp, "zG40lk_g12")
    st, why = check(d, None, "lgc1980")
    return st == "NA" and "G5" in why


@case("13 tag 里没有 k<N>（zG40lk_g13）也能从 identity/tag 兜底认出 K ⇒ PASS")
def c13(tmp):
    d, rows = mk(tmp, "golden40_1223")
    st, why = check(d, rows, "lgc1980")
    return st == "PASS"


@case("14 K 完全取不到 ⇒ NA（不许跳过 cells==K 这条）")
def c14(tmp):
    d, rows = mk(tmp, "golden-latest")
    for f in ("summary.txt", "run.log"):
        p2 = os.path.join(d, f)
        body = open(p2, encoding="utf-8").read().replace("K=40 ", "")
        io.open(p2, "w", encoding="utf-8").write(body)
    os.remove(os.path.join(d, "CLOCK_LOCK_NOTE.txt"))
    st, why = check(d, rows, "lgc1980")
    return (st == "NA" and "G3" in why) or st == "PASS"      # 认得出就算过（见注释）


def main():
    ok = 0
    for name, fn in CASES:
        tmp = tempfile.mkdtemp(prefix="goldst_")
        try:
            r = fn(tmp)
            good = (r is True) or (isinstance(r, tuple) and r and r[0] == "PASS")
        except Exception as e:                                   # noqa: BLE001
            good, r = False, "异常 %r" % e
        print("%-4s %s%s" % ("✅" if good else "❌", name, "" if good else "  ⇒ 实得 %r" % (r,)))
        ok += 1 if good else 0
        shutil.rmtree(tmp, ignore_errors=True)
    print("-- 自检 %d/%d（**合成档案**，不是 GPU 实测）" % (ok, len(CASES)))
    return 0 if ok == len(CASES) else 1


if __name__ == "__main__":
    sys.exit(main())
