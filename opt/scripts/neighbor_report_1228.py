#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""`neighbor_watch_1228.py` 的档案 ⇒ 一张"这一轮邻居情况"的读数表（只读，不判分）。

口径写死：
* **`apps_ok=0` 的拍先剔掉**——没查到不等于没有（`coverage` 会印出剔了多少拍）；
* 每**张卡**给三档措辞，绝不合并成一句"干净"：
    `有 N 拍有进程` / `N 拍全无进程` / **`从未出现在任何一拍`**（第三种**不能**读成"这张卡没人"，
    只能读成"取样期间这张卡上没有计算进程被查到"）；
* `other_beats_tail` 单独算：轮尾那几拍常常是**我们自己收摊**的竞态，混进去会把我们读成邻居
  （同 `probe_round_window_1226.py` 的 `foreign_beats_body` 那条教训）；
* 输出**没有** PASS/FAIL——邻居情况是**解释量**，不是判据；判据在 `score_run.py`；
* 入参可以是**档案**也可以是**取样器输出目录**（含 12-28 前批次壳把 `--out` 当文件用造成的
  `neighbor.txt/neighbor.txt` 那层嵌套）；**解析不到档案 ⇒ rc=2 响亮拒收**，
  绝不允许把「拿不到档案」读成「没有邻居」。
"""
import argparse
import json
import os
import re
import sys

LINE = re.compile(r"^(?P<hh>\S+) (?P<ms>\d+) seq=(?P<seq>\d+) apps_ok=(?P<ok>[01]) "
                  r"load5=(?P<load>\S+) ncards_seen=(?P<seen>\d+) "
                  r"mine=\[(?P<mine>[^\]]*)\] other=\[(?P<other>[^\]]*)\] offcard=\[(?P<off>[^\]]*)\]$")
CARD = re.compile(r"^# card idx=(?P<idx>\S+) uuid=(?P<uuid>\S+) bdf=(?P<bdf>\S+) numa=(?P<numa>\S+)(?P<star> target)?$")
ENT = re.compile(r"^(?P<idx>[^:]+):(?P<pid>[^:]+):(?P<mem>-?\d+):(?P<cmd>.*)$")
TAIL_BEATS = 3


NESTED = ("内部又套了一层 neighbor.txt/ ⇒ 12-28 前批次壳把取样器的 --out 当**文件**用的形状"
          "（档案没丢，但那条命令的形状是错的）")


def resolve_input(path):
    """把入参解析成**真正要读的那份档案**，并说明是按哪种形状解析的。

    为什么必须容形状：12-28 之前的批次壳把取样器的 `--out` 指成了 `<目录>/neighbor.txt`，
    而取样器把 `--out` 当**目录**（`makedirs` 后写 `<out>/neighbor.txt`）⇒ 真档案落在
    `<目录>/neighbor.txt/neighbor.txt`。读数器若把这条路当文件读会 `IsADirectoryError`
    ⇒ 整批邻居取证白烧（12-28 abort1228a 那 388 拍真档案上复现过）。
    解析不到 ⇒ 抛 `LookupError`（main 里落 **rc=2**）：**绝不允许**把「拿不到档案」读成「没有邻居」。
    """
    def nested_dir(p):                     # 入参这层目录自己就叫 neighbor.txt
        return os.path.basename(os.path.abspath(p)) == "neighbor.txt"

    def nested_file(p):                    # 入参档案的父目录叫 neighbor.txt
        return os.path.basename(os.path.dirname(os.path.abspath(p))) == "neighbor.txt"

    tried = []
    if os.path.isdir(path):
        for cand, why in ((os.path.join(path, "neighbor.txt"), "入参是目录 ⇒ 读其下的 neighbor.txt"),
                          (os.path.join(path, "neighbor.txt", "neighbor.txt"), NESTED)):
            tried.append(cand)
            if os.path.isfile(cand):
                if why.startswith("入参是目录") and nested_dir(path):
                    why += "｜" + NESTED
                return cand, why
    elif os.path.isfile(path):
        why = "入参本身就是档案，原样读"
        if nested_file(path):
            why += "｜" + NESTED
        return path, why
    raise LookupError(
        "拿不到可读的 neighbor 档案：入参=%s（存在=%s 是目录=%s）｜找过：%s"
        "⇒ 这只说明**档案不在**，不能读成「没有邻居」"
        % (path, os.path.exists(path), os.path.isdir(path), ", ".join(tried) or "<无>"))


def parse(path):
    cards, rows = {}, []
    with open(path, encoding="utf-8") as fh:
        for ln in fh:
            ln = ln.rstrip("\n")
            m = CARD.match(ln)
            if m:
                cards[m.group("idx")] = m.groupdict()
                continue
            m = LINE.match(ln)
            if m:
                rows.append(m.groupdict())
    return cards, rows


def split(entries):
    out = []
    for e in entries.split():
        m = ENT.match(e)
        if m:
            out.append(m.groupdict())
    return out


def report(path):
    cards, rows = parse(path)
    r = {"file": path, "requested": path, "input_note": "", "beats": len(rows), "beats_ok": sum(1 for x in rows if x["ok"] == "1"),
         "beats_query_failed": sum(1 for x in rows if x["ok"] == "0"),
         "cards_in_map": sorted(cards, key=lambda z: (z == "?", int(z) if z.isdigit() else 0)),
         "load5_min": None, "load5_max": None, "per_card": {}, "foreign_procs": [],
         "offcard_beats": 0}
    r["coverage"] = round(r["beats_ok"] / r["beats"], 4) if rows else None
    loads = [float(x["load"]) for x in rows if x["load"] != "?"]
    if loads:
        r["load5_min"], r["load5_max"] = min(loads), max(loads)
    body_seqs = {int(x["seq"]) for x in (rows[:-TAIL_BEATS] if len(rows) > TAIL_BEATS else rows)}
    own_idx = set()          # 自家进程**实际出现在**哪些卡上（含目标卡）
    procs = {}
    for x in rows:
        if x["ok"] != "1":
            continue                                  # 没查到的拍不进任何一栏（含"没有"这一栏）
        seq = int(x["seq"])
        in_body = seq in body_seqs
        for e in split(x["mine"]):
            own_idx.add(e["idx"])
        for e in split(x["off"]):
            r["offcard_beats"] += 1
        for e in split(x["other"]):
            k = (e["idx"], e["pid"], e["cmd"])
            d = procs.setdefault(k, {"first": seq, "last": seq, "beats": 0,
                                     "beats_body": 0, "mem_max": 0})
            d["last"] = max(d["last"], seq)
            d["beats"] += 1
            d["beats_body"] += 1 if in_body else 0
            d["mem_max"] = max(d["mem_max"], int(e["mem"]))
    r["idx_with_own"] = sorted(own_idx, key=lambda z: (z == "?", int(z) if z.isdigit() else 0))
    r["foreign_procs"] = [{"idx": k[0], "pid": k[1], "cmd": k[2], **v}
                          for k, v in sorted(procs.items(), key=lambda kv: (kv[0][0], -kv[1]["beats"]))]
    foreign_idx = {p["idx"] for p in r["foreign_procs"]}
    for idx in r["cards_in_map"]:
        hit = idx in foreign_idx
        r["per_card"][idx] = {
            "uuid": cards[idx]["uuid"], "bdf": cards[idx]["bdf"], "numa": cards[idx]["numa"],
            "target": bool(cards[idx]["star"]),
            "verdict": ("有邻居进程（见 foreign_procs）" if hit else
                        ("取样期间未见计算进程（≠ 确认无人：只覆盖 apps_ok=1 的 %d 拍）" % r["beats_ok"]))}
    return r


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("neighbor_txt")
    ap.add_argument("--json-out", default="")
    a = ap.parse_args()
    try:
        resolved, why = resolve_input(a.neighbor_txt)
    except LookupError as exc:
        print("rc=2 拒收：%s" % exc)
        return 2
    r = report(resolved)
    r["requested"] = a.neighbor_txt
    r["input_note"] = why
    print("邻居读数：%s" % r["file"])
    print("  入参：%s ⇒ %s" % (r["requested"], r["input_note"]))
    print("  拍数 %d（查询成功 %d / 失败 %d ⇒ coverage %s）｜load5 %s~%s"
          % (r["beats"], r["beats_ok"], r["beats_query_failed"], r["coverage"],
             r["load5_min"], r["load5_max"]))
    print("  自家进程出现在这些卡上：%s｜自家进程出现在非目标卡的拍：%d" % (r["idx_with_own"], r["offcard_beats"]))
    for idx in r["cards_in_map"]:
        c = r["per_card"][idx]
        print("  idx=%s%s numa=%s %s ⇒ %s" % (idx, "（目标卡）" if c["target"] else "      ",
                                              c["numa"], c["uuid"][:14] + "…", c["verdict"]))
    if r["foreign_procs"]:
        print("  邻居进程明细（idx/pid/显存峰值/拍数/去尾拍数/首轮~末轮）：")
        for p in r["foreign_procs"]:
            print("    idx=%s pid=%s mem_max=%sMiB beats=%d body=%d seq %s..%s cmd=%s"
                  % (p["idx"], p["pid"], p["mem_max"], p["beats"], p["beats_body"],
                     p["first"], p["last"], p["cmd"][:60]))
    else:
        print("  邻居进程明细：无（**只覆盖 apps_ok=1 的拍**；coverage 不满 1.0 时别读成整机安静）")
    if a.json_out:
        with open(a.json_out, "w", encoding="utf-8") as fh:
            json.dump(r, fh, ensure_ascii=False, indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
