#!/usr/bin/env python3
"""sass_fn_stats_1224.py —— 从 cubin 的 SASS 里取**单枚核**的静态画像（条数 / 关键助记符 / 寄存器）。

为什么自己切而不用 `cuobjdump -fun`：本机 cuobjdump 13.0 对 `--function <mangled>` 报
"Function listed in --function ... not found"（档案里踩过，见 optwork/lineattr_1224/err.txt），
所以退回到"整包 dump + 按 `Function :` 头切片"，这个只依赖输出格式，不依赖版本匹配规则。

口径：
  · **条数 = 静态 SASS 指令条数**（不是动态执行次数）⇒ 只能当"编译器有没有照做"的门，
    **不许**据此宣布收益（§5.5.21 的 LATENT 教训：减指令在占用率受限的核上不一定兑现）。
  · 助记符归一：剥掉谓词前缀 `@!P0`/`@P1` 和行尾 `;`，去掉 `R#`/`0x..` 之类操作数。
用法：python3 sass_fn_stats_1224.py <cubin> [函数名子串...]
      不带子串 ⇒ 列出所有核的条数/REG。
"""
import re
import subprocess
import sys
from collections import Counter

HDR = re.compile(r"^\s*Function : (\S+)")
INS = re.compile(r"/\*[0-9a-f]{4,}\*/\s+\S")


def dump(cubin):
    return subprocess.run(["cuobjdump", "-sass", cubin], capture_output=True, text=True, check=True).stdout


def res_usage(cubin):
    out = subprocess.run(["cuobjdump", "-res-usage", cubin], capture_output=True, text=True, check=True).stdout
    reg = {}
    cur = None
    for line in out.splitlines():
        m = re.match(r"\s*Function (\S+):", line)
        if m:
            cur = m.group(1)
            continue
        m = re.search(r"REG:(\d+)\s+STACK:(\d+)", line)
        if m and cur:
            reg[cur] = (int(m.group(1)), int(m.group(2)))
    return reg


def split_functions(text):
    fns, cur, buf = {}, None, []
    for line in text.splitlines():
        m = HDR.match(line)
        if m:
            if cur:
                fns[cur] = buf
            cur, buf = m.group(1), []
        elif cur is not None:
            buf.append(line)
    if cur:
        fns[cur] = buf
    return fns


def mnemonic(line):
    s = line.split("*/", 1)[1].strip()
    s = re.sub(r"^@!?!?U?P\d+\s+", "", s)      # 谓词前缀
    s = s.split(";")[0].split(".")[0]           # 第一段 = 助记符主干
    return s


def full_mnemonic(line):
    s = line.split("*/", 1)[1].strip()
    s = re.sub(r"^@!?!?U?P\d+\s+", "", s)
    return s.split(";")[0].split()[0]


def main():
    cubin = sys.argv[1]
    pats = sys.argv[2:]
    fns = split_functions(dump(cubin))
    reg = res_usage(cubin)
    if not pats:
        for name, buf in sorted(fns.items()):
            n = sum(1 for l in buf if INS.search(l))
            print(f"{n:8d}  REG={reg.get(name, ('?', '?'))[0]:>3}  {name}")
        return
    rc = 0
    for pat in pats:
        hits = [n for n in fns if pat in n]
        if len(hits) != 1:
            print(f"[FAIL] 匹配 {pat!r} 的核有 {len(hits)} 枚（必须恰好 1 枚，否则画像无法归因）", file=sys.stderr)
            rc = 2
            continue
        name = hits[0]
        ins = [l for l in fns[name] if INS.search(l)]
        hist = Counter(mnemonic(l) for l in ins)
        full = Counter(full_mnemonic(l) for l in ins)
        key = {k: hist.get(k, 0) for k in ("MUFU", "I2F", "F2I", "IABS", "IMAD", "ISETP", "BRA", "LOP3", "SHF")}
        print(f"FN\t{name}\tins={len(ins)}\tREG={reg.get(name, ('?', '?'))[0]}\tSTACK={reg.get(name, ('?', '?'))[1]}")
        print("KEY\t" + "\t".join(f"{k}={v}" for k, v in key.items()))
        for m in ("MUFU.RCP", "MUFU", "IABS", "I2F.RP", "F2I", "IMAD.HI"):
            print(f"MNE\t{m}\t{full.get(m, 0)}")
    sys.exit(rc)


if __name__ == "__main__":
    main()
