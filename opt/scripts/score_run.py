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

**两处"归一"只服务于跨壳可比，都有边界，别读成放宽**：
  * so 宽度：同一颗库仓库壳记满 32 位、自研壳 `so_attr` 只记 8 位 ⇒ **仅当短串正好是长串的
    前缀**时算同一颗（权威值取长串），分组用前 8 位。前缀不相容照旧判冲突。
    代价照实写：分组键缩到 8 位十六进制，理论上要两颗库前 8 位相撞才会误并；
    逐轮明细里仍然打完整 md5，人随时能复核。
  * 配置：跨壳轮跑的是仓库**模板**（`__GPU__`/`__NUMA__`/两个目录占位符由壳渲染），
    与自研壳那份渲染好的 yaml 逐字节必然不同 ⇒ 另算一维"有效配置指纹"
    （`cfg_effective()`：丢注释，只折 gpu/numa/两个目录前缀）。`latency_budget`、
    `tdd_pattern`、`slots`、`ldpc_algorithm_index`、向量**文件名**一个都不折 ⇒ 真动测试口径
    照样分不到同一组。逐字节 md5 仍然照打。
跨壳确认的正确读法：harness 那一维**本来就该不同**（这正是跨壳的目的），所以它必然单独成组；
要比的是两组的 `so`/`bench`/`K`/`cfg(有效)` 四项一致，而不是把两组并成一组去凑 `--need`。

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
import importlib.util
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
# 频率口径（12-23 加）：CMCC 的 yaml 自己写着 `freq: 1980`，上游 measure.py 进门就该
# `sudo nvidia-smi -lgc 1980`；我们交付那批走的是 fork 加的 `--no_gpu_config`（档案里明写
# `apply=False … --freq NOT applied`，实测 SM 起 2475 收摊能掉到 1530）。两种口径的数
# **不可互相引用** ⇒ 频率必须是指纹的一维，否则锁频轮会去和不锁频轮凑 --need。
GPU_CONF_RE = re.compile(r"\[gpu-config\] apply=(\w+)\s+requested_freq=(\d+)MHz")
CLOCKS_OBS_RE = re.compile(r"clocks_sm:\s*before=(\d+)MHz\s+after=(\d+)MHz")
# measure.py 自己承认"想锁但没锁成"（sudo 要口令）⇒ 这行本身就是"没锁"的实证
LGC_FAIL_RE = re.compile(r"-lgc[^\n]*failed; continuing with GPU in its current state")
# 生效亲和性：只认 bench 那条 `sh -c` 前缀里的 numactl（measure.py 现场拼的），不认 yaml
AFF_RE = re.compile(r"--cpunodebind=(\d+)\s+--membind=(\d+)")
SO_LINE_RE = re.compile(r"^([0-9a-f]{8,32})\s+(\S+/lib[^/]*\.so)\s*$")
CFG_MD5_RE = re.compile(r"^cfg_md5=([0-9a-f]{32})\s+(\S+)")
REFCHECK_RE = re.compile(r"enable_ref_check is enabled|mode=golden|--enable_ref_check")
HARNESS_MD5_RE = re.compile(r"^harness_md5=([0-9a-f]{32})\s+(\S+)")
E2_HEAD_RE = re.compile(r"^e2_head=([0-9a-f]{7,40})")
# 12-23 06:1x 实测补的**字段名**口子（不是阈值）：跨壳那轮的壳身份写在
# `repo_provenance.txt` 的 `repo_head=a9341d1`（短 sha），而自研壳/更早那轮 golden 写的是
# `e2_head=<40位>`。两个都是"钉到 commit"的同一类证据 ⇒ 都认；**没有 head 就照旧 NA**。
# 修的是"档案里有却读不出"，不是"没档案也放行"——下面 selftest 有反例。
REPO_HEAD_RE = re.compile(r"^repo_head=([0-9a-f]{7,40})")


HERE = os.path.dirname(os.path.abspath(__file__))

# ---- 硬门 D：**实测时钟**必须对得上档案自述的口径（12-23 加的）-----------------
# 起因：`zE50lk_r8` 自述 `clock=lgc1980` 且被判过 PASS，但 15s 一采的时钟流水在它窗口内的
# 实测均值是 **2385MHz**（偏 20.5%）——那一枚其实是 boost 口径的轮。评分器原来只看档案
# **自述**（`CLOCK_LOCK_NOTE.txt` / `run.log` 的 `[gpu-config]`），自述一致就并组，
# 于是"同一物理条件凑 N 轮"这条硬门可以被一张假自述糊过去。
# 判据的**单一事实源**在 `clock_window_1223.verdict()`；本文件只决定它换算成哪种后果：
#   自述锁频 + 实测对不上 ⇒ **FAIL**（锁频口径下时钟本该钉死，偏出去就是自相矛盾，不是噪声）
#   自述 boost + 实测有下沉 ⇒ **NOTE**（boost 口径本来就允许 DVFS 下沉，拿它当门会把
#                              共享机上正常的轮全杀了——那是把判据改紧到另一种错）
#   流水没覆盖 / 自述没写 ⇒ NOTE（老档案旁边没有流水是常态，缺流水不等于造假）
# `--require-clock-audit`（新档案的交付口径）把上面两条 NOTE 升成 NA，并且**流水本身不可用
# 也算评分条件没满足**：12-27 撞到缺表头的切片让 rows_from_csv 解析出 0 行 ⇒ 硬门 D 静默
# 关闭，而 `--require-clock-audit` 当时照样 rc=0（要求了门却没执行门）。现在这种情形直接
# 拒绝评分（rc=2）——它既不是 PASS 也不是 FAIL。不带该 flag 的缺省行为一字未改。
DSTAT = ""               # main() 填：on / off-missing / off-explicit，只为汇总行说实话
CLOCKS = None            # main() 填：{"rows":[(ts,sm)…], "peak":int, "tol":f, "floor":f, "csv":path}
_CW = None


def _clockwin():
    """按需加载 clock_window_1223（模块名带数字，只能走 importlib）。加载失败不拖垮评分。"""
    global _CW
    if _CW is None:
        path = os.path.join(HERE, "clock_window_1223.py")
        spec = importlib.util.spec_from_file_location("clock_window_1223", path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        _CW = mod
    return _CW


def find_clocks_csv(runs):
    """自动找时钟流水：先在该批档案旁边的 `clocks/gpu4.csv`，再退到板上默认位置。"""
    cand = []
    for _tag, _rj, rundir in runs:
        d = os.path.abspath(rundir)
        cand += [os.path.join(os.path.dirname(d), "clocks", "gpu4.csv"),
                 os.path.join(os.path.dirname(os.path.dirname(d)), "clocks", "gpu4.csv")]
    cand.append(os.path.expanduser("~/wzong/workspace/airan/runs31/clocks/gpu4.csv"))
    for c in cand:
        if os.path.isfile(c):
            return c
    return None


def clock_gate(rundir, claim):
    """返回 `(status, 文本)`：status ∈ OFF / OK / MISMATCH / NOCOVER / UNKNOWN。"""
    if not CLOCKS or not CLOCKS.get("rows"):
        return "OFF", ""
    cw = _clockwin()
    st, en, how = cw.window(rundir, None, None)
    mm = cw.measure(CLOCKS["rows"], st, en) if st else None
    if mm is None:
        return "NOCOVER", "时钟流水未覆盖本轮窗口（窗口来源 %s）⇒ 实测不可主张" % how
    avg, cmin, cmax, n = mm
    stt, why = cw.verdict(claim, avg, CLOCKS["peak"], CLOCKS["tol"], CLOCKS["floor"],
                         cmin=cmin, cmax=cmax)
    txt = "实测 SM %d~%d 均值 %.0fMHz（%d 采样）vs 自述 %s" % (cmin, cmax, avg, n, claim or "未记")
    return stt, (txt + " — " + why if why else txt)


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


# 只有这四个字段是"机器相关"的（仓库模板里是 __GPU__/__NUMA__/两个目录占位符，由跑分壳渲染）
CFG_HOST_KEY_RE = re.compile(r"^(\s*)(gpu|numa|testbench_folder|testvectors_folder)\s*:")


def cfg_effective(path):
    """配置的**有效指纹**：丢注释与空行，把四个机器相关字段折成 `<host>`，其余逐字保留。

    为什么必须有这一维（12-23 复核跨壳确认时发现的）：跨壳那一轮用的是仓库自带**模板**
    `opt/configs/cmcc_tdd_k50.yaml`（`__GPU__`/`__NUMA__`/两个目录由 run_cmcc_bench.sh 渲染），
    自研壳那几轮用的是渲染好的 yaml ⇒ 两份文件**逐字节必然不同**，光看逐字节 md5
    永远分不到同一组，"同一份冻结配置换个壳"这句话就只能靠人眼比 diff，等于没有硬门。
    这里只折机器字段：`latency_budget` / `tdd_pattern` / `slots` / `green_context_sm_alloc` /
    `override_test_vectors`（含 `ldpc_algorithm_index`）这些**测试口径字段一个都不折**
    ⇒ 谁真改了预算或 TDD 图案，照样分不到同一组。缩进保留 ⇒ 挪段落也算改。
    """
    try:
        raw = open(path, "r", errors="replace").read()
    except OSError:
        return None
    lines = raw.splitlines()
    # 先按**本文件自己**记的两个目录取值建映射：渲染后的文件里它是绝对路径，仓库模板里它
    # 是 __TESTVECTORS_DIR__ 这种占位符 —— 各自折成同一个标记，两边才能对上。
    # 只折"目录前缀"，向量文件名（PEAK54_REF_UL_PUSCH_gNB_CUPHY_s0p0.h5）照旧逐字比，
    # 因为换参考向量是测试口径，不是机器差异。
    dirs = {}
    for key, mark in (("testvectors_folder", "<vectors>"), ("testbench_folder", "<bench>")):
        for ln in lines:
            m = re.match(r"^\s*%s\s*:\s*(\S+)" % key, ln)
            if m:
                dirs[m.group(1)] = mark
                break
    out = []
    for ln in lines:
        stripped = ln.strip()
        if not stripped or stripped.startswith("#"):
            continue
        line = ln.rstrip()
        m = CFG_HOST_KEY_RE.match(line)
        if m:
            out.append(m.group(1) + m.group(2) + ": <host>")
            continue
        for pre, mark in sorted(dirs.items(), key=lambda kv: -len(kv[0])):
            if pre in line:
                line = line.replace(pre, mark)
        out.append(line)
    return hashlib.md5("\n".join(out).encode("utf-8")).hexdigest()


def cfg_identity(rundir, k):
    """配置指纹：返回 `(逐字节 md5, 来源, 有效指纹)`。

    优先轮目录里归档的渲染后 yaml；其次 `cfg_provenance.txt` 的回溯记录——回溯那条只有
    在它引用的源文件**还在且 md5 仍对得上**时才顺带算出有效指纹，否则有效指纹记 None
    （宁可分组保守，不许拿一份对不上号的 yaml 冒充同一份配置）。
    """
    for cand in sorted(glob.glob(os.path.join(rundir, "cmcc_k*.yaml"))) or \
            (sorted(glob.glob(os.path.join(rundir, "*.yaml"))) if k else []):
        try:
            return (hashlib.md5(open(cand, "rb").read()).hexdigest(),
                    os.path.basename(cand), cfg_effective(cand))
        except OSError:
            pass
    prov = os.path.join(rundir, "cfg_provenance.txt")
    if os.path.isfile(prov):
        for ln in open(prov, errors="replace"):
            m = CFG_MD5_RE.match(ln.strip())
            if m:
                eff = None
                src = m.group(2)
                try:
                    if os.path.isfile(src) and \
                            hashlib.md5(open(src, "rb").read()).hexdigest() == m.group(1):
                        eff = cfg_effective(src)
                except OSError:
                    eff = None
                return m.group(1), "回溯:" + os.path.basename(src), eff
    return None, None, None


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
            ln = ln.strip()
            m = E2_HEAD_RE.match(ln) or REPO_HEAD_RE.match(ln)
            if m:
                key = "e2_head" if ln.startswith("e2_head") else "repo_head"
                return "git:" + m.group(1)[:8], key + "@" + name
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
        variants = sorted(per[name], key=lambda x: (-len(x), x))
        longest = variants[0]
        # 前缀相容 = 同一颗库：仓库壳记满 32 位、自研壳的 so_attr 只记 8 位是既有事实，
        # 短的那个是长的那个的前缀时不许判成"对不上"（否则跨壳两轮永远自相矛盾）。
        # 取最长的那个当权威值；真正对不上的（短的不是长的前缀）照旧判冲突。
        if len(variants) > 1 and not all(longest.startswith(v) for v in variants[1:]):
            conflicts.append("%s[%s]" % (name, " vs ".join(
                "%s@%s" % (md5[:8], "+".join(sorted(set(per[name][md5]))))
                for md5 in sorted(variants))))
            sos[name] = "冲突"
        else:
            sos[name] = longest
    return sos, conflicts


def clock_identity(rundir):
    """这一轮的**频率口径**。优先看壳外锁频留下的 `CLOCK_LOCK_NOTE.txt`（run31.sh 固定传
    `--no_gpu_config`，所以 measure.py 那行会写 `apply=False`，而卡其实被人从外面 `-lgc` 锁住了
    ⇒ 只读 run.log 会把锁频轮误判成 boost）；其次看 measure.py 自证的 `[gpu-config] apply=…`。
    返回 `(口径, 来源)`；两处都读不到 ⇒ `("未记", None)`（不猜：没证据就标未记）。"""
    note = os.path.join(rundir, "CLOCK_LOCK_NOTE.txt")
    if os.path.isfile(note):
        body = open(note, errors="replace").read()
        m = re.search(r"freq_source=.*?(\d{3,4})\s*MHz", body, re.S)
        if not m:
            # 频率没写进 note ⇒ 只能承认"锁过但不知道锁到几"，标 lgc? 单独一组
            # （绝不能退回去读 gpu-config：那行会说 apply=False，把锁频轮误判成 boost）
            return "lgc?", "CLOCK_LOCK_NOTE.txt"
        return "lgc%s" % m.group(1), "CLOCK_LOCK_NOTE.txt"
    txt = read_all(rundir, ("run.log", "shell.out", "summary.txt"))
    m = GPU_CONF_RE.search(txt)
    if m:
        if m.group(1).lower() in ("true", "1", "yes"):
            return "lgc%s" % m.group(2), "run.log:gpu-config"
        return "boost", "run.log:gpu-config"
    # 没有 `[gpu-config]` 那行不等于"口径不明"：老一批档案里 measure.py 自己写了
    # `-lgc … failed; continuing with GPU in its current state` ⇒ **它想锁而没锁成**，
    # 物理口径与 `apply=False` 是同一个（不锁频/DVFS）。认成 boost 是**有实证**的归并，
    # 好处是跨壳比对不会把"E 臂 未记 vs 仓库壳 boost"当成两种口径（那会误伤跨壳结论）。
    if LGC_FAIL_RE.search(txt):
        return "boost", "run.log:lgc_failed"
    return "未记", None


def affinity_identity(rundir):
    """这一轮**实际生效**的 CPU/内存亲和性。返回 `(标签, 来源)`；没档案证据 ⇒ `("未记", None)`。

    为什么不能读 yaml：`measure/cli.py` 是"CLI 给了就覆盖 yaml"，而档案里那份 yaml 一直写着
    `numa: 5`，实测那几轮跑的是壳显式传的 `--numa 4` ⇒ **拿 yaml 当证据会记错口径**（复审点名的隐患）。
    可信的只有 bench 那条 `sh -c ... numactl --cpunodebind=N --membind=N ...` 前缀，
    所以跑分壳外面趁轮子活着把它抄进 `effective_affinity.txt`。
    """
    txt = read_all(rundir, ("effective_affinity.txt",))
    m = AFF_RE.search(txt)
    if not m:
        return "未记", None
    return "numa%s/%s" % (m.group(1), m.group(2)), "effective_affinity.txt"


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
    cfg, cfgsrc, cfgeff = cfg_identity(rundir, mk.group(1) if mk else None)
    harness, hsrc = harness_identity(rundir)
    clk, clksrc = clock_identity(rundir)
    aff, affsrc = affinity_identity(rundir)
    return {
        "so": "+".join("%s=%s" % (k, sos[k]) for k in sorted(sos)) or None,
        # 分组用 8 位归一键：仓库壳(32 位)与自研壳(8 位)记的是同一颗库时必须分进同一组，
        # 完整 md5 只进逐轮明细，不参与分组。
        "so_key": "+".join("%s=%s" % (k, sos[k][:8]) for k in sorted(sos)) or None,
        "so_conflicts": so_conf,
        "bench": mb.group(1) if mb else None,
        "K": mk.group(1) if mk else None,
        "gpu": gpu_id(txt, mg),
        "cfg": cfg, "cfgsrc": cfgsrc, "cfgeff": cfgeff,
        "harness": harness, "harness_src": hsrc,
        "clock": clk, "clock_src": clksrc,
        "aff": aff, "aff_src": affsrc,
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
    # 频率口径的**实测**旁证（只提醒，不设门）：不锁频时 SM 会随功率下沉，一轮之内跨度可达 ~900MHz，
    # 这足以解释"同一份 workload 的 7 根 DL 槽为什么位次不同"——所以它必须出现在逐轮输出里，
    # 但拿它当门会把共享机上正常的轮全杀了，那是放宽判据的反面（过紧也是错）。
    clk, _ = clock_identity(rundir)
    mc = CLOCKS_OBS_RE.search(read_all(rundir, ("summary.txt", "shell.out", "run.log")))
    if mc and clk == "boost":
        b0, b1 = int(mc.group(1)), int(mc.group(2))
        if b0 - b1 >= 300:
            notes.append("不锁频口径：SM 从 %dMHz 掉到 %dMHz（-%dMHz）⇒ 逐 slot 数里含功率下沉，别当纯 kernel 差读"
                         % (b0, b1, b0 - b1))
    if affinity_identity(rundir)[0] == "未记":
        notes.append("本轮没有生效亲和性的档案证据：yaml 里的 gpu/numa 只是 CLI 没给时的默认值，不作证据"
                         "（取证办法见 affinity_identity 的注释）")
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

    # ⑤b 硬门 D：实测时钟 vs 自述口径（见文件头 CLOCKS 的注释）
    cstat, ctxt = clock_gate(rundir, ident.get("clock") or "未记")
    hard_fail = []
    disq_clock = False
    disq_clock_why = ""
    if cstat == "MISMATCH":
        if (ident.get("clock") or "").startswith("lgc"):
            hard_fail.append("时钟自述与实测不符 ⇒ 这一枚不属于它自述的那个口径：" + ctxt)
        else:
            # boost 口径**本来就允许 DVFS 下沉**，这里只提醒不判死（判死等于把共享机上
            # 正常的轮全杀了，那是把判据改紧到另一种错；要查降频用 clock_audit_1223.py）
            notes.append("自述 boost 但实测有下沉（只提醒不判死）：" + ctxt)
    elif cstat == "OK":
        notes.append("时钟实测对得上自述（" + ctxt + "）")
    elif cstat in ("NOCOVER", "UNKNOWN"):
        notes.append(ctxt if cstat == "NOCOVER" else "时钟口径无法核对：" + ctxt)
        disq_clock = bool(CLOCKS and CLOCKS.get("require")
                          and cstat in ("NOCOVER", "UNKNOWN"))
        if disq_clock:
            disq_clock_why = ("按时钟实测硬门（--require-clock-audit）：本轮窗口没有被时钟流水覆盖，"
                              "时钟口径不可主张" if cstat == "NOCOVER" else
                              "按时钟实测硬门（--require-clock-audit）：档案没有自述频率口径，"
                              "实测值无法归属到任何口径 ⇒ 这一枚不能进同臂主张")

    disq = []
    if disq_clock:
        disq.append(disq_clock_why)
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
    idlabel = "id[so=%s bench=%s K=%s cfg=%s gpu=%s harness=%s clock=%s aff=%s]" % (
        ident["so"] or "-", ident["bench"] or "-", ident["K"] or "-",
        (ident["cfg"][:8] + ("@" + ident["cfgsrc"] if ident["cfgsrc"] else "")
         + ("/有效" + ident["cfgeff"][:8] if ident.get("cfgeff") else "/有效未归档"))
        if ident["cfg"] else "未归档",
        ident["gpu"][:20],
        (ident["harness"] or "未归档") + ("@" + ident["harness_src"] if ident["harness_src"] else ""),
        ident.get("clock") or "未记",
        ident.get("aff") or "未记")
    line += " | " + idlabel

    if disq:
        return tag, "NA", line + "  ⇒ 不计入交付（%s）" % "; ".join(disq), ident
    if worst is None:
        return tag, "NA", line + "  ⇒ 无有效样本，废轮", ident
    if hard_fail:
        # 判 FAIL 而不是 NA：自述造假/串了口径的轮若记 NA，就会"既不进分子也不进分母"，
        # 反而把一次真实的越界掩掉（NA 掩盖低余量这个坑 12-23 已经栽过一次）。
        return tag, "FAIL", line + "  ⇒ " + "; ".join(hard_fail), ident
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
    ap.add_argument("--clocks-csv", default=None,
                    help="GPU 时钟流水 CSV（tools/clocklog31.sh 产物）。缺省自动找档案旁边的 "
                         "clocks/gpu4.csv；找不到 = 硬门 D 关闭")
    ap.add_argument("--no-clock-audit", action="store_true", help="显式关掉硬门 D（只用于复算老档案）")
    ap.add_argument("--clock-tol", type=float, default=1.0, help="锁频口径允许的实测均值偏离（%%）")
    ap.add_argument("--clock-boost-floor", type=float, default=97.0,
                    help="boost 口径要求的峰值占比（%%），低于它只 NOTE 不判死")
    ap.add_argument("--require-clock-audit", action="store_true",
                    help="把『窗口没被流水覆盖』『档案没自述口径』也升成 NA；且流水缺失、读不动、"
                         "解析出 0 行时**拒绝评分**（rc=2），不再静默关掉这道门。"
                         "新档案应当全覆盖；老档案别用")
    a = ap.parse_args()
    if a.require_clock_audit and a.no_clock_audit:
        print("--require-clock-audit 与 --no-clock-audit 互相矛盾（一枚要求硬门 D、一枚显式关掉）"
              "⇒ 拒绝评分。复算老档案只留后者；按交付口径判只留前者。", file=sys.stderr)
        return 2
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
    global CLOCKS, DSTAT
    DSTAT = "off-explicit" if a.no_clock_audit else "off-missing"
    if not a.no_clock_audit:
        csv_path = a.clocks_csv or find_clocks_csv(runs)
        rows = []
        why = ""
        if not csv_path:
            why = (("--clocks-csv 指的 %s 不存在" % a.clocks_csv) if a.clocks_csv else
                   "档案旁边和默认位置（~/wzong/workspace/airan/runs31/clocks/gpu4.csv）"
                   "都没找到时钟流水")
        elif not os.path.isfile(csv_path):
            # rows_from_csv 对不存在的文件静默返回 []（它是给"追加写坏的尾行"设计的），
            # 所以这里自己先认一遍，别让"路径打错"穿上一件"缺表头"的误导性外衣。
            why = "--clocks-csv 指的 %s 不存在" % csv_path
        else:
            try:
                rows = _clockwin().rows_from_csv(csv_path)
            except Exception as e:                          # noqa: BLE001
                why = "时钟流水读不动（%s）" % e
            if not why and not rows:
                why = ("时钟流水 %s 解析出 0 行——多半缺表头（首行须是 "
                       "ts_utc,gpu,sm_clock_MHz,…）或整档损坏" % csv_path)
        if rows:
            DSTAT = "on"
            CLOCKS = {"rows": rows, "peak": max(c for _, c in rows), "tol": a.clock_tol,
                      "floor": a.clock_boost_floor, "csv": csv_path,
                      "require": a.require_clock_audit}
            print("   硬门 D 已启用：流水 %s（%d 采样，峰值 %dMHz，锁频容差 %.1f%%）"
                  % (csv_path, len(rows), CLOCKS["peak"], a.clock_tol))
        elif a.require_clock_audit:
            # 要求了这道门却没有可用的流水 = **评分条件没满足**，不是"某一轮不合格"。
            # 老行为是打一行提示然后照常评分 ⇒ 缺表头的切片能把 --require-clock-audit
            # 静默绕过（照样 rc=0），而那个 rc=0 不能叫"过了硬门 D"。
            print("错误：要求硬门 D（--require-clock-audit）但时钟流水不可用：%s"
                  " ⇒ 拒绝评分（既不是 PASS 也不是 FAIL）" % why, file=sys.stderr)
            return 2
        elif why:
            # 没要求它 ⇒ 照旧放行（老档案旁边没有流水是常态），但把原因说明白
            print("%s ⇒ 硬门 D 关闭（本次未要求它；加 --require-clock-audit 则这种情况直接拒绝评分）"
                  % why, file=sys.stderr)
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
          "GPU 守卫(on_target>=1 且 other=[]) + 指纹齐 + 同一指纹凑 %d 轮%s"
          % (a.min_margin, a.need,
             (" + 时钟实测须与自述口径一致"
              + ("，窗口未覆盖或口径没自述的轮一律 NA" if a.require_clock_audit else ""))
             if DSTAT == "on" else
             ("（--no-clock-audit 显式关掉：本次**没有**审时钟实测）" if DSTAT == "off-explicit"
              else "（本次没有可用的时钟流水，硬门 D 未启用，且本次没有要求它）")))
    if allow:
        print("   ⚠ 用了放宽开关：%s ⇒ 这不是交付口径，结论里必须写明放宽了什么"
              % ",".join(sorted(allow)), file=sys.stderr)
    # 硬门 C：按指纹分组，只有**同一组**的轮数才算数（混臂/混配置凑数在这里被挡住）
    groups = {}
    for tag, status, _detail, ident in results:
        if status != "PASS":
            continue
        cfgkey = (("eff:" + ident["cfgeff"][:8]) if ident.get("cfgeff")
                  else (("raw:" + ident["cfg"][:8]) if ident.get("cfg") else None))
        key = (ident.get("so_key"), ident.get("bench"), ident.get("K"), cfgkey,
               ident.get("gpu"), ident.get("harness"), ident.get("clock"), ident.get("aff"))
        groups.setdefault(key, []).append(tag)
    if not groups:
        print("   没有一轮过硬门 ⇒ 谈不上轮数", file=sys.stderr)
        return 1
    ranked = sorted(groups.items(), key=lambda kv: -len(kv[1]))
    best_key, best_tags = ranked[0]
    print("   按指纹分组（这才是 --need 的口径）：")
    for key, tags in ranked:
        so, bench, kk, cfg, gpu, harness, clock, aff = key
        print("     so=%s bench=%s K=%s cfg=%s gpu=%s harness=%s clock=%s aff=%s ⇒ PASS %d/%d：%s"
              % (so or "-", bench or "-", kk or "-", cfg or "未归档",
                 (gpu or "-")[:24], harness or "未归档", clock or "未记", aff or "未记",
                 len(tags), a.need, " ".join(tags)))
    if len(ranked) > 1:
        print("   ⚠ 这批档案里存在**多个指纹**（上面 %d 组）⇒ 混臂/混配置的轮不许合并计数；"
              "跨壳确认本来就 harness 不同 ⇒ 分成两组是目的本身，此时要比的是两组的 "
              "so/bench/K/cfg 三项是否一致，不是把两组并一组" % len(ranked), file=sys.stderr)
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
