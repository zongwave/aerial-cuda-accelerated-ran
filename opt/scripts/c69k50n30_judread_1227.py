#!/usr/bin/env python3
"""批次 `c69k50n30_1227` 的**判读表执行器**（离线，0 板窗，只读 result.json）。

为什么要有这个件：预登记 `opt/notes/c69k50n30_prereg_1227.md` §4 把判读表钉在出数之前，
但"钉住一张表"和"照着表读数"是两件事 —— 后者仍然要有人手算 CP 上界、手挑尖刺格、手比中位偏移。
本工具把 §4 的六行变成**可执行**的：判据一个都不新造，全部继承在册工装
  池定义   = `k50_tail_rate_1226.load_rounds()`（28 样本门 / 臂只认 so_attr / summary 对账）
  格向量   = `f13_k50_cell_ceiling_1227.load_vectors()`
  尖刺     = `k50_arm_tail_fisher_1227.spike_stats()`（阈值 20µs，同 §5.5.77）
  区间     = `k50_tail_rate_1226.clopper_pearson()`（双侧 α=0.05，与 §5.5.7x 同尺）
本文件只做一件事：**把"落在哪一档、那一档只允许怎么写"打成字**。
它在数据落地之前（12-27 20:5x UTC）就进仓库 ⇒ 事后没人能说法是照着数写的。

边界：本表只交"同指纹下越线率的估计精度"这一件事 —— **不换臂、不升档、不判分**。
判定权在 `opt/scripts/score_run.py` + `airan/evidence/` 档案原件那一侧。
"""
import argparse
import hashlib
import json
import os
import statistics as st
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from f13_k50_cell_ceiling_1227 import label, load_vectors          # noqa: E402
from k50_arm_tail_fisher_1227 import spike_stats                   # noqa: E402
from k50_tail_rate_1226 import clopper_pearson                     # noqa: E402


def pct(x, nd=1):
    return "未定义" if x is None else "%.*f%%" % (nd, 100.0 * x)


def merge_roots(roots, k, budget, margin, drop, arm, shell):
    """跨根取池：**同名 tag 只允许有一份内容**。

    在册 `k50_arm_tail_fisher_1227.py` 的做法是"按 tag 去重、先到先得"；这里更严一档 ——
    两格里同名但 `result.json` 不同 ⇒ 直接拒绝出表。池是率统计的分母，
    静默挑一份 = 分母取决于参数顺序，那是比"少一轮"更脏的错。
    """
    by_tag, src = {}, {}
    for root in roots:
        recs = load_vectors(os.path.expanduser(root), k, budget, margin, drop, arm, shell)
        for r in recs:
            p = os.path.join(os.path.expanduser(root), r["tag"], "result.json")
            digest = hashlib.md5(open(p, "rb").read()).hexdigest()
            if r["tag"] in by_tag and by_tag[r["tag"]]["_md5"] != digest:
                raise SystemExit("同名轮 %s 在两个根里内容不同：%s(%s) vs %s(%s)"
                                 " ⇒ 池分母不确定，拒绝出表（先去重取一份正本再跑）"
                                 % (r["tag"], src[r["tag"]], by_tag[r["tag"]]["_md5"][:8],
                                    root, digest[:8]))
            r["_md5"] = digest
            r["_root"] = root
            by_tag[r["tag"]] = r
            src[r["tag"]] = root
    return [by_tag[t] for t in sorted(by_tag)]


def exceed_stats(recs, margin, need):
    """越线（余量 < 门槛）计数 + Clopper–Pearson + P(连续 need 轮全过) 的上下界。"""
    n = len(recs)
    fails = [r for r in recs if r["margin"] < margin]
    lo, hi = clopper_pearson(len(fails), n)
    return {"n": n, "fails": len(fails), "tags": [r["tag"] for r in fails],
            "p": (len(fails) / float(n)) if n else None,
            "cp": (lo, hi),
            "all_pass": [None if n is None else (1.0 - p) ** need for p in
                         ((len(fails) / float(n)) if n else None, lo, hi)]}


def row_overline(e, need):
    """§4 第 1~3 档（越线数决定落哪档，三档互斥）。"""
    n, f = e["n"], e["fails"]
    if f == 0:
        return ("第 1 档｜**0 轮越线**：%d 轮 0 越线，CP 95%% 上界 **%s** ⇒ "
                "P(同指纹 %d 连过) 下界 **%s**\n"
                "        同段必须带上：① 要下界 ≥90%% 需 ~170 轮，本批不承诺；"
                "② 该下界只在轮间独立假设下成立，轮间独立性未证。\n"
                "        **换臂与否仍归用户裁定**，本批只交精度。"
                % (n, pct(e["cp"][1]), need, pct(e["all_pass"][2])))
    if f == 1:
        return ("第 2 档｜**恰 1 轮越线**（%s）：点估计 **%s**（上界 %s）⇒ 与 F13 的 1/28 = 3.6%% "
                "**分不开**；「换臂能买到通过率」不成立，换臂理由退回位置差（整条下移 14.4µs）那一条。"
                % (" ".join(e["tags"]), pct(e["p"]), pct(e["cp"][1])))
    return ("第 3 档｜**≥2 轮越线**（%d/%d = %s）⇒ 与 F13 同量级或更差 ⇒ "
            "台账里**不许**再出现「C69 通过率更高」。越线轮：%s"
            % (f, n, pct(e["p"]), " ".join(e["tags"])))


def row_spike(s, ref_rate, thr=20.0, note_zero_ok=True):
    """§4 第 4 档（与越线档并行单列，不互相覆盖）。"""
    if s["hits"]:
        return ("第 4 档｜**抓到尖刺 %d 处 / %d 读数（尖刺轮 %d/%d）**，幅度 中位 %.1f / 最大 %.1fµs："
                "「尾部风险更低」这一维**仍未证**。尖刺轮：%s ｜格位：%s"
                % (s["hits"], s["n_read"], s["rounds_hit"], s["n"], s["amp_med"], s["amp_max"],
                   " ".join(s["tags"]),
                   " ".join("%s×%d" % (lbl, c) for lbl, c in
                            sorted(((label(i), c) for i, c in s["per_cell"].items()),
                                   key=lambda x: -x[1]))))
    p0 = (1.0 - ref_rate) ** s["n"]
    txt = ("第 4 档｜**%d 轮仍未抓到尖刺**（格读数 %d，全池「格读数 − 该格跨轮中位」< %.0fµs）"
           % (s["n"], s["n_read"], thr))
    if note_zero_ok:
        txt += "；同段须报：若率同 F13（轮级 %.1f%%）则抓到 0 发的概率仍有 **%s**" % (100 * ref_rate, pct(p0))
    return txt


def row_cell(rounds, cell, thr):
    """§4 第 5 档：某个固定格的跨轮偏移（二值观测，不改判）。"""
    base = st.median([r["v"][cell] for r in rounds])
    devs = [(r["v"][cell] - base, r["tag"]) for r in rounds]
    worst = max(devs, key=lambda x: x[0])
    hit = worst[0] >= thr
    txt = ("第 5 档｜%s：跨轮中位 %.1fµs，偏移 min %+.1f / 中位 %+.1f / max **%+.1fµs**（%s）⇒ %s"
           % (label(cell), base, min(d for d, _ in devs), st.median([d for d, _ in devs]),
              worst[0], worst[1],
              "触发二值观测：位置在两臂都出现 ⇒ 属链路/排程，不属 kernel 选择"
              if hit else "未触发（< %.0fµs 阈值）" % thr))
    return hit, txt


def main():
    ap = argparse.ArgumentParser(description="c69k50n30_1227 判读表执行器（读数，不判分）")
    ap.add_argument("--root", action="append", default=[], help="档案根目录（可重复）")
    ap.add_argument("--arm", default="C69")
    ap.add_argument("--k", default="50")
    ap.add_argument("--shell", default="own", choices=["own", "repo", "all"])
    ap.add_argument("--budget", type=float, default=375.0, help="CMCC 配置预算，勿改")
    ap.add_argument("--margin", type=float, default=15.0, help="交付余量门槛，勿改")
    ap.add_argument("--spike", type=float, default=20.0, help="尖刺阈值（µs），同 §5.5.77")
    ap.add_argument("--cell", type=int, default=19, help="§4 第 5 档那个固定格（19 = 帧2槽7(j5)）")
    ap.add_argument("--need", type=int, default=6, help="交付口径要连续几轮全过")
    ap.add_argument("--pool-expect", type=int, default=30, help="预登记的池规模（在册 18 + 本批 12）")
    ap.add_argument("--baseline-med", type=float, default=333.8,
                    help="在册 18 轮的轮 max 中位（§4 第 6 档的基准，勿改）")
    ap.add_argument("--med-drift-flag", type=float, default=5.0, help="窗口不安静阈值（µs），预登记写死")
    ap.add_argument("--ref-spike-rate", type=float, default=2.0 / 28.0,
                    help="F13 自研壳轮级尖刺率（§4 第 4 档那句『抓到 0 发的概率』用）")
    ap.add_argument("--drop", nargs="*", default=["zE50lk", "zE50c69w", "zE50f13w"],
                    help="前缀黑名单：lk=锁频口径，*w=同窗位级 golden 的容量锚（只列不折，不进分母）")
    a = ap.parse_args()
    if not a.root:
        raise SystemExit("至少要给一个 --root")

    rounds = merge_roots(a.root, a.k, a.budget, a.margin, a.drop, a.arm, a.shell)
    if not rounds:
        raise SystemExit("池为空（arm=%s k=%s shell=%s roots=%s）⇒ 拒绝出空表"
                         % (a.arm, a.k, a.shell, a.root))
    print("=" * 88)
    print("批次 c69k50n30_1227 判读表执行器｜池 = %s:K=%s:%s｜预算 %.0f − 门槛 %.0f = 越线线 %.0fµs"
          % (a.arm, a.k, a.shell, a.budget, a.margin, a.budget - a.margin))
    print("roots: " + "  ".join(a.root))
    print("黑名单前缀（不进分母）：" + " ".join(a.drop))
    print("读到的轮（n=%d，按 tag 去重，同名不同内容 ⇒ 直接拒绝）：" % len(rounds))
    for r in rounds:
        print("   %-26s max %7.1f  余量 %+7.1f  壳 %-4s  %s"
              % (r["tag"], r["max"], r["margin"], r["shell"], r["_root"]))
    if len(rounds) != a.pool_expect:
        print("⚠ **池规模 %d ≠ 预登记 %d** ⇒ 下面的百分比不是 §4 那三个数；"
              "只许照实报规模，不许把 §4 的百分比搬过来用" % (len(rounds), a.pool_expect))
    e = exceed_stats(rounds, a.margin, a.need)
    s = spike_stats(rounds, a.spike)
    med_max = st.median([r["max"] for r in rounds])
    drift = med_max - a.baseline_med

    print("\n【§4 逐档落点】")
    print("  [越线层 1~3 档] " + row_overline(e, a.need))
    print("  [尖刺层 第 4 档] " + row_spike(s, a.ref_spike_rate, a.spike))
    hit5, txt5 = row_cell(rounds, a.cell, a.spike)
    print("  [位置层 第 5 档] " + txt5)
    print("  [安静度 第 6 档] 轮 max 中位 %.1fµs vs 在册基准 %.1fµs ⇒ 偏移 %+.1fµs ⇒ %s"
          % (med_max, a.baseline_med, drift,
             ("**「窗口不安静」嫌疑**（>%.0fµs）：只记不改判，须与探针 foreign_beats_body 与 load5 一起报"
              % a.med_drift_flag) if abs(drift) > a.med_drift_flag else "未触发（<=%.0fµs）" % a.med_drift_flag))

    print("\n【逐格明细：越线格与尖刺格】")
    line = a.budget - a.margin
    for r in rounds:
        bad = [(i, x) for i, x in enumerate(r["v"]) if x > line]
        if bad:
            print("   %s 越线样本 %s" % (r["tag"], "  ".join("%s %.1fus(余量 %+.1f)"
                                                              % (label(i), x, a.budget - x) for i, x in bad)))
    print("   （无越线样本的轮不在这里出现；尖刺格位见第 4 档）")

    print("\n【口径与边界】（固定文本，不随数变）")
    print("  · 这是**离线重放 result.json**，不是 GPU 实测轮；判定权在 `score_run.py` + evidence 原件。")
    print("  · 本表只收紧一件事：**同指纹下越线率的估计精度**；不换臂、不升档、不改判分口径。")
    print("  · 必须并列保留的反证：F13@K50 自研壳 28 轮仍有 1 次真越线（`zE50f13q_b2` −13.1µs）；"
          "K=51 跨壳**不一致**；**P5 灰色带**仍挡 K=52 追加。")
    print("  · 交付档仍是 **K=49 boost + 臂 F13**；升 K=50 / 换臂 C69 / 豁免 P5 = **用户裁定**。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
