#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""src_csv_to_rows_1224.py —— 把 `ncu --page source --csv` 的导出转成 `sass_dyn_hot_1224.py` 吃的 rows_dedup.json。

为什么要这个转换：`sass_dyn_hot_1224.py` 只吃 [[地址, SASS 文本, warp 级 inst_executed], …]，
而 ncu 2026.1.1 的 `--page source --csv` 给了 70 列（含 stall_* 与 LSU 细分），**不需要** -lineinfo
就能直接按 SASS 行拿到动态计数 ⇒ 想给新核（如 crc CB）做逐行动态归因时，只差这一层解析。

用法：python3 src_csv_to_rows_1224.py SRC.csv OUT.json [--col "Instructions Executed"]
"""
import argparse
import csv
import json
import sys

ap = argparse.ArgumentParser()
ap.add_argument("csv_in")
ap.add_argument("json_out")
ap.add_argument("--col", default="Instructions Executed",
                help="计数列名。默认 warp 级 Instructions Executed（与 metric inst_executed 同单位）；"
                     "传 'Thread Instructions Executed' 得到线程级")
ap.add_argument("--dedup", default="1", help="1=同地址只留第一次（多趟采集会重复行）")
a = ap.parse_args()

rows = []
seen = set()
with open(a.csv_in, newline="") as f:
    rd = csv.reader(f)
    header = None
    for r in rd:
        if not r:
            continue
        if r[0] == "Address":
            header = r
            try:
                i_addr = header.index("Address")
                i_src = header.index("Source")
                i_cnt = header.index(a.col)
            except ValueError:
                sys.exit("缺列：可用列示例 %s" % header[:6])
            continue
        if header is None or len(r) <= i_cnt:
            continue
        addr = r[i_addr].strip()
        if not addr.startswith("0x"):
            continue
        if a.dedup == "1" and addr in seen:
            continue
        seen.add(addr)
        try:
            cnt = float(r[i_cnt])
        except ValueError:
            continue
        rows.append([int(addr, 16), r[i_src].strip(), cnt])

tot = sum(r[2] for r in rows)
json.dump(rows, open(a.json_out, "w"))
print("行数 = %d    %s 合计 = %.6g    -> %s" % (len(rows), a.col, tot, a.json_out))
