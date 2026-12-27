#!/usr/bin/env python3
"""selftest_score_run.py —— 用合成档案证明 score_run.py 的每道硬门**真的会咬人**。

为什么要有这个文件：调优报告里的 PASS 数字很多，但"自动评分器能不能独立挡住不合格档案"这件事
只能靠**反例**证明。每一例都是"把一个本来会 PASS 的档案改坏一处"，期望从 PASS 翻成 NA/FAIL。

    python3 opt/scripts/selftest_score_run.py        # 全过 ⇒ 退出 0；任何一例翻车 ⇒ 退出 1
"""
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SCORER = os.path.join(HERE, "score_run.py")
GOOD_SO = "639ca66a /abs/libs/E/libcuphy.so\ne5db91ea /abs/libs/E/libcuphy_ldpc.so\n"
GOOD_GUARD = "gpu_guard uuid=GPU-aaaa on_target=37 other=[]\nrc=0 mode=cap K=50 tag=t bench=82f41c66\n"
GOOD_HARNESS = ("harness_md5=10c6e315a4abef148e68116a46b1b26f /abs/tools/run31.sh "
                 "mtime=2026-12-22T14:12:23Z 回溯归档\n")


def make_run(root, tag, n_pdsch=28, guard=GOOD_GUARD, so=GOOD_SO, summary_extra="",
             with_summary=True, cfg=True, ref=False, margin=0.0, harness=GOOD_HARNESS,
             run_log=None, clock_note=None, affinity=None):
    """造一份**本来完全合格**的轮目录，然后按需把某一处改坏。"""
    d = os.path.join(root, tag)
    os.makedirs(d)
    base = {"PDSCH": 358.0 - margin, "PUSCH1": 1215.0, "PUSCH2": 1195.0, "PRACH": 375.0}
    vals = {"PDSCH": [base["PDSCH"]] * n_pdsch, "PUSCH1": [base["PUSCH1"]] * 4,
            "PUSCH2": [base["PUSCH2"]] * 4, "PRACH": [base["PRACH"]] * 4}
    json.dump({"008_042_042": vals,
               "constraints": {"PDSCH+DLBFW": 375.0, "PUSCH1": 1250.0,
                               "PUSCH2": 1250.0, "PRACH": 1196.0}},
              open(os.path.join(d, "result.json"), "w"))
    if with_summary:
        io.open(os.path.join(d, "summary.txt"), "w", encoding="utf-8").write(
            "rc=0 mode=%s K=50 tag=%s bench=82f41c66\n%s\n" % ("golden" if ref else "cap", tag, summary_extra))
    if guard is not None:
        io.open(os.path.join(d, "so_attr"), "w", encoding="utf-8").write(so + guard)
    if cfg:
        io.open(os.path.join(d, "cmcc_k50.yaml"), "w", encoding="utf-8").write("frozen: true\n")
    if harness is not None:
        io.open(os.path.join(d, "harness_provenance.txt"), "w", encoding="utf-8").write(harness)
    if run_log is not None:
        io.open(os.path.join(d, "run.log"), "w", encoding="utf-8").write(run_log)
    if clock_note is not None:
        io.open(os.path.join(d, "CLOCK_LOCK_NOTE.txt"), "w", encoding="utf-8").write(clock_note)
    if affinity is not None:
        io.open(os.path.join(d, "effective_affinity.txt"), "w", encoding="utf-8").write(affinity)
    return d


def run(paths, need=1, extra=()):
    r = subprocess.run([sys.executable, SCORER, "--need", str(need)] + list(extra) + list(paths),
                       capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr

BOOST = ("[gpu-config] apply=False requested_freq=1980MHz clocks_at_start=2475MHz "
         "power_limit=350.0W  (GPU left untouched; --freq NOT applied)")
LOCKED = ("[gpu-config] apply=True requested_freq=1980MHz clocks_at_start=2475MHz power_limit=350.0W")
LGCFAIL = ("[opt1222LOCAL] nvidia-smi ['-i', '4', '-lgc', '1980'] failed; "
             "continuing with GPU in its current state\n")
NOTE = ("== 这一轮的频率口径与前 20 轮不同\nfreq_source=/x/cmcc_k50.yaml 的 freq 字段 = 1980 MHz\n")


def main():
    cases = []
    root = tempfile.mkdtemp(prefix="scoretest-")
    try:
        # 1) 基准：完全合格 ⇒ PASS 且 rc=0
        a = make_run(root, "ok")
        rc, out = run([a])
        cases.append(("基准合格轮判 PASS", rc == 0 and " PASS " in out, out))

        # 2) 硬门 A：PDSCH 只有 27 个样本
        b = make_run(root, "badn", n_pdsch=27)
        rc, out = run([b])
        cases.append(("样本数 27≠28 必须 NA", rc == 1 and "样本数不符" in out, out))
        rc, out = run([b], extra=["--allow-any-n"])
        cases.append(("放宽开关能把 A 降回 NOTE", rc == 0 and "放宽" in out, out))

        # 3) 硬门 B：守卫整条缺失 / other 非空 / on_target=0 / 缺 summary
        for name, kw, why in (("守卫记录缺失", {"guard": ""}, "抓不到 gpu_guard"),
                              ("other 非空", {"guard": "gpu_guard uuid=GPU-aaaa on_target=37 other=[GPU-bbbb]\n"}, "other="),
                              ("on_target=0", {"guard": "gpu_guard uuid=GPU-aaaa on_target=0 other=[]\n"}, "on_target=0"),
                              ("缺 summary.txt", {"with_summary": False}, "缺 summary.txt")):
            d = make_run(root, "g_" + why.replace(" ", "_").replace("=", "")); shutil.rmtree(d)
            d = make_run(root, "g_" + why.replace(" ", "_").replace("=", "_x").replace("[", "").replace("]", ""), **kw)
            rc, out = run([d])
            cases.append(("硬门 B：%s 必须 NA" % name, rc == 1 and why in out, out))

        # 4) 硬门 C：指纹缺项 / 配置未归档 / 混臂
        d = make_run(root, "noso", so="")
        rc, out = run([d])
        cases.append(("缺 .so 指纹必须 NA", rc == 1 and "指纹不全" in out, out))
        d = make_run(root, "nocfg", cfg=False)
        rc, out = run([d])
        cases.append(("配置未归档必须 NA", rc == 1 and "配置指纹未归档" in out, out))
        d2 = make_run(root, "prov")
        shutil.rmtree(d2)
        d2 = make_run(root, "prov", cfg=False)
        io.open(os.path.join(d2, "cfg_provenance.txt"), "w", encoding="utf-8").write(
            "cfg_md5=%s /abs/cmcc/pp54.yaml mtime=2026-12-22T00:33:46Z 回溯归档\n" % ("0" * 32))
        rc, out = run([d2])
        cases.append(("回溯 provenance 可当配置指纹", rc == 0 and "回溯" in out, out))
        # 4b) 仓库自带壳的档案：summary.txt 里没有 .so 行，md5 在 provenance.txt
        #     （12-23 实测 K=50 golden 那轮就是这个形状；不认 provenance 会被自家硬门误杀成"缺 so"）
        d3 = make_run(root, "reposhell", guard=None, summary_extra=GOOD_GUARD)
        io.open(os.path.join(d3, "provenance.txt"), "w", encoding="utf-8").write(
            "e2_head=a9341d12f098912eeb466642cf2278fa1e944062\ne2_tracked_dirty=0\n"
            + GOOD_SO.replace("639ca66a ", "639ca66aebf24881471e54f963adeb96 ")
                      .replace("e5db91ea ", "e5db91eab85ac1d8b2eba0466a3213e4 "))
        rc, out = run([d3])
        cases.append(("仓库壳：so 指纹在 provenance.txt 也算数",
                      rc == 0 and "指纹不全" not in out and "libcuphy_ldpc.so=e5db91ea" in out, out))
        # 4c) 同一颗 .so 两处记的不一样 ⇒ 判 NA 并把两边打出来（不靠读取顺序决定谁赢）
        #     两对都要测：so_attr vs provenance.txt、summary.txt vs so_attr
        #     （12-23 复审：早先"以某一份为准"的实现其实靠 read_all 的顺序，顺序一改结论就变）
        for cname, kw, extra in (
                ("so_attr vs provenance", {}, "ffffffffffffffffffffffffffffffff /abs/libs/A/libcuphy_ldpc.so\n"),
                ("summary vs so_attr",
                 {"summary_extra": "ffffffffffffffffffffffffffffffff /abs/libs/A/libcuphy_ldpc.so\n"},
                 "e2_head=a9341d12f098912eeb466642cf2278fa1e944062\n")):
            d4 = make_run(root, "conf_" + cname.split()[0], **kw)
            if extra:
                io.open(os.path.join(d4, "provenance.txt"), "w", encoding="utf-8").write(extra)
            rc, out = run([d4])
            cases.append(("so 指纹冲突（%s）必须 NA 并报两边" % cname,
                          rc == 1 and "md5 对不上" in out and "ffffffff" in out and "e5db91ea" in out, out))
        # 4b-2) 12-23 06:1x 实测：跨壳那轮的壳身份字段叫 `repo_head=a9341d1`（短 sha），
        #       不是 golden 那轮的 `e2_head=<40位>`。字段名漏了会把**档案齐全**的跨壳轮判成
        #       "harness 未归档"⇒ 跨壳确认白跑（真出过一次：cloneRepo_k50_r1 余量 +18.7µs 被 NA）。
        #       同时留反例：档案里压根没有 head ⇒ 照旧 NA，不许因为"有 repo_provenance.txt"就放行。
        d9 = make_run(root, "repohead", guard=None, harness=None, summary_extra=GOOD_GUARD)
        io.open(os.path.join(d9, "repo_provenance.txt"), "w", encoding="utf-8").write(
            "tag=cloneRepo_k50_r1  K=50  band=mid\n"
            "repo_shell=/abs/E2/acar/opt/scripts/run_cmcc_bench.sh\nrepo_head=a9341d1\n"
            + GOOD_SO)
        rc, out = run([d9])
        cases.append(("repo_head=<短 sha> 也算壳身份（跨壳轮别再误判 NA）",
                      rc == 0 and "git:a9341d1" in out, out))
        d10 = make_run(root, "nohead", guard=None, harness=None, summary_extra=GOOD_GUARD)
        io.open(os.path.join(d10, "repo_provenance.txt"), "w", encoding="utf-8").write(
            "tag=x K=50\nconfig=/abs/cmcc_tdd_k50.yaml\n" + GOOD_SO)
        rc, out = run([d10])
        cases.append(("有 repo_provenance.txt 但没有任何 head ⇒ 照旧 NA",
                      rc == 1 and "harness)身份未归档" in out, out))

        # 4b2) 仓库壳的 uuid 只认 `rc=…  gpu=N(GPU-…)`；日志里别的 GPU-… 是诱饵
        d8 = make_run(root, "decoy", guard=None,
                      summary_extra="gpu_guard on_target=9 other=[]\n"
                                    "rc=0 mode=cap K=50 numa=4 bench=82f41c66\n")
        io.open(os.path.join(d8, "provenance.txt"), "w", encoding="utf-8").write(
            "e2_head=a9341d12f098912eeb466642cf2278fa1e944062\n" + GOOD_SO)
        io.open(os.path.join(d8, "run.log"), "w", encoding="utf-8").write(
            "gpu_watcher: 同机还看到 GPU-ffffffff-0000-1111 上有别人的进程\n")
        rc, out = run([d8])
        cases.append(("诱饵 GPU uuid 不被当跑分卡", rc == 0 and "未记uuid" in out
                      and "GPU-ffffffff-0000-1111" not in out, out))

        # 4c2) 硬门 C-3：跑分壳身份没归档 ⇒ NA；放宽开关放行；换了壳 ⇒ 不许与原壳轮合并
        d6 = make_run(root, "noharness", harness=None)
        rc, out = run([d6])
        cases.append(("harness 未归档必须 NA", rc == 1 and "harness)身份未归档" in out, out))
        rc, out = run([d6], extra=["--allow-unrecorded-harness"])
        cases.append(("放宽 harness 门可放行（并告知）", rc == 0 and "放宽" in out, out))
        d7 = make_run(root, "armX_h")                       # 同一组 .so，但跑分壳换过
        io.open(os.path.join(d7, "harness_provenance.txt"), "w", encoding="utf-8").write(
            "harness_md5=ffffffffffffffffffffffffffffffff /abs/tools/run31.sh "
            "mtime=2026-12-23T02:00:00Z 改动后\n")
        rc, out = run([make_run(root, "base_h"), d7], need=2)
        cases.append(("换了跑分壳不许凑同臂轮数", rc == 1 and "多个指纹" in out and "harness=md5:10c6e315" in out, out))

        # 4d) 仓库壳的 uuid 写在 `gpu=4(GPU-…)` 里，不在 gpu_guard 行 ⇒ 也要认得出来
        #     （否则硬门 C 的"同一张卡"这一维退化成常量，分组等于少一维）
        d5 = make_run(root, "nouuid", guard=None,
                      summary_extra="gpu_guard on_target=12 other=[]\n"
                                    "rc=0 mode=cap K=50 gpu=4(GPU-ccccdddd-11112222) numa=4 bench=82f41c66\n")
        io.open(os.path.join(d5, "provenance.txt"), "w", encoding="utf-8").write(
            "e2_head=a9341d12f098912eeb466642cf2278fa1e944062\n" + GOOD_SO)
        rc, out = run([d5])
        cases.append(("仓库壳的 uuid 从 gpu=4(GPU-…) 取",
                      rc == 0 and "GPU-ccccdddd-11112222" in out and "未记uuid" not in out, out))
        x = make_run(root, "armX")
        y = make_run(root, "armY")
        io.open(os.path.join(y, "so_attr"), "w", encoding="utf-8").write(
            "90b64846 /abs/libs/A/libcuphy_ldpc.so\n639ca66a /abs/libs/A/libcuphy.so\n" + GOOD_GUARD)
        rc, out = run([x, y], need=2)
        cases.append(("混臂不许合并凑轮数", rc == 1 and "多个指纹" in out, out))

        # 4e) 跨壳确认的两个边界（12-23 复核跨壳 K=50 时发现；两条都会让那一轮**读不出结论**）
        #     ① 同一颗库：仓库壳 provenance.txt 记满 32 位 md5，自研壳 so_attr 只记 8 位。
        #        前缀相容必须算同一颗并分进同一组，否则"换个壳跑出同一个数"永远没法机械证明；
        #        前缀不相容（真换了库）照旧判冲突。
        #     ② 跨壳轮用的是仓库**模板**渲染的配置，与自研壳那份逐字节必然不同 ⇒ 需要
        #        "有效配置指纹"：只折机器字段（gpu/numa/两个目录前缀），测试口径字段不折。
        w1 = make_run(root, "width_a")                       # 自研壳形状：so_attr 记 8 位
        w2 = make_run(root, "width_b", guard=None, summary_extra=GOOD_GUARD)
        io.open(os.path.join(w2, "provenance.txt"), "w", encoding="utf-8").write(
            "e2_head=a9341d12f098912eeb466642cf2278fa1e944062\n"
            + GOOD_SO.replace("639ca66a ", "639ca66aebf24881471e54f963adeb96 ")
                      .replace("e5db91ea ", "e5db91eab85ac1d8b2eba0466a3213e4 "))
        rc, out = run([w1, w2], need=2)
        cases.append(("so 记 8 位 vs 32 位（前缀相容）算同一颗并成一组",
                      rc == 0 and "多个指纹" not in out and "md5 对不上" not in out, out))
        w3 = make_run(root, "width_bad")
        io.open(os.path.join(w3, "provenance.txt"), "w", encoding="utf-8").write(
            "e2_head=a9341d12f098912eeb466642cf2278fa1e944062\n"
            "11112222333344445555666677778888 /abs/libs/E/libcuphy_ldpc.so\n")
        rc, out = run([w3])
        cases.append(("so 记 8 位与 32 位前缀不相容仍判冲突",
                      rc == 1 and "md5 对不上" in out and "e5db91ea" in out, out))
        CFG_A = ("# 冻结配置：预算与 TDD 图案不许改\nconfig:\n  gpu: 7\n  numa: 5\n"
                 "  testvectors_folder: /a/cmcc\n  testbench_folder: /a/build-cp/testBenches\n"
                 "  latency_budget: 375\n  vectors:\n  - /a/cmcc/PEAK54_REF_UL_PUSCH_gNB_CUPHY_s0p0.h5\n")
        CFG_B = ("config:\n  gpu: 4\n  numa: 4\n"
                 "  testvectors_folder: __TESTVECTORS_DIR__\n  testbench_folder: __TESTBENCH_DIR__\n"
                 "  latency_budget: 375\n  vectors:\n"
                 "  - __TESTVECTORS_DIR__/PEAK54_REF_UL_PUSCH_gNB_CUPHY_s0p0.h5\n")
        c1 = make_run(root, "cfg_host_a")
        io.open(os.path.join(c1, "cmcc_k50.yaml"), "w", encoding="utf-8").write(CFG_A)
        c2 = make_run(root, "cfg_host_b")
        io.open(os.path.join(c2, "cmcc_k50.yaml"), "w", encoding="utf-8").write(CFG_B)
        rc, out = run([c1, c2], need=2)
        cases.append(("同一份冻结配置换机器/换壳 ⇒ 有效指纹判同",
                      rc == 0 and "多个指纹" not in out, out))
        c3 = make_run(root, "cfg_budget")
        io.open(os.path.join(c3, "cmcc_k50.yaml"), "w", encoding="utf-8").write(
            CFG_B.replace("latency_budget: 375", "latency_budget: 350"))
        rc, out = run([c1, c3], need=2)
        cases.append(("改了 latency_budget 不许按有效指纹判同",
                      rc == 1 and "多个指纹" in out, out))
        c4 = make_run(root, "cfg_vector")
        io.open(os.path.join(c4, "cmcc_k50.yaml"), "w", encoding="utf-8").write(
            CFG_B.replace("PEAK54_REF_UL_PUSCH_gNB_CUPHY_s0p0", "PEAK54_REF_UL_PUSCH_gNB_CUPHY_s0p9"))
        rc, out = run([c1, c4], need=2)
        cases.append(("换了参考向量文件名不许判同（只折目录不折文件名）",
                      rc == 1 and "多个指纹" in out, out))

        # 5) golden 轮（带 ref_check）不得判容量 PASS
        d = make_run(root, "gold", ref=True, summary_extra="WARNING: --enable_ref_check is enabled.")
        rc, out = run([d])
        cases.append(("golden/ref_check 轮不证容量", rc == 1 and "只证位级" in out, out))

        # 5d) **频率口径**必须分臂（12-23 用户批准"可按 CMCC 配置锁频"之后新增）
        l1 = make_run(root, "lockext", run_log=BOOST, clock_note=NOTE)      # 壳外 -lgc，measure 自己没动手
        l2 = make_run(root, "lockown", run_log=LOCKED)                      # measure 自己 apply=True
        rc, out = run([l1, l2], need=2)
        cases.append(("壳外锁频与 measure 自锁算同一口径（都=lgc1980）", rc == 0 and "多组" not in out, out))
        l3 = make_run(root, "boost1", run_log=BOOST)
        rc, out = run([l3, l1], need=2)
        cases.append(("锁频轮不许与不锁频轮凑同臂轮数", rc == 1 and "多个指纹" in out, out))
        l4 = make_run(root, "n clockev")
        rc, out = run([l4])
        cases.append(("没有频率证据的轮标 clock=未记（不因此杀档）",
                      rc == 0 and "clock=未记" in out, out))
        rc, out = run([l3, l4], need=2)
        cases.append(("clock=boost 与 clock=未记 不同组（宁可拆开也不糊）", rc == 1, out))
        # note 里没写频率：只能承认"锁过但不知道锁到几" ⇒ lgc? 单独一组，
        # 且必须是字符串（这里曾把 return 写成元组，把 ('lgc?', …) 打进了指纹）
        l5 = make_run(root, "note_nofreq", run_log=BOOST,
                      clock_note="== 锁频说明（故意没写频率）\n命令: nvidia-smi -i 4 -lgc\n")
        rc, out = run([l5])
        cases.append(("note 没写频率 ⇒ clock=lgc?（不猜数、也不误判成 boost）",
                      rc == 0 and "clock=lgc?" in out and "('lgc" not in out, out))
        rc, out = run([l1, l5], need=2)
        cases.append(("clock=lgc? 与 clock=lgc1980 不同组", rc == 1, out))
        # 老一批档案没有 [gpu-config] 那行，但 measure.py 自己写了 "-lgc … failed"
        # ⇒ 口径是**实证**的"没锁"，应与 apply=False 同组（否则跨壳比对被自己的新维度误伤）
        l6 = make_run(root, "lgc_failed", run_log=LGCFAIL)
        rc, out = run([l6])
        cases.append(("measure 自证 -lgc 失败 ⇒ clock=boost（实证归并，不算未记）",
                      rc == 0 and "clock=boost" in out, out))
        rc, out = run([l3, l6], need=2)
        cases.append(("锁频失败轮与 apply=False 同组（跨壳比对口径不被误伤）",
                      rc == 0 and "多个指纹" not in out, out))
        # 5e) **生效亲和性**必须分臂（复审点名的隐患：yaml 里 numa: 5 只是 CLI 没给时的默认值，
        #     实测那几轮跑的是壳显式传的 --numa 4 ⇒ 拿 yaml 当证据会记错口径）
        AFF4 = "08:57:01  numactl --cpunodebind=4 --membind=4  CUDA_VISIBLE_DEVICES=4\n"
        AFF5 = "08:57:01  numactl --cpunodebind=5 --membind=5  CUDA_VISIBLE_DEVICES=4\n"
        a1 = make_run(root, "aff4a", affinity=AFF4)
        a2 = make_run(root, "aff4b", affinity=AFF4)
        rc, out = run([a1, a2], need=2)
        cases.append(("numactl 实测亲和性一致才算同臂", rc == 0 and "aff=numa4/4" in out, out))
        a3 = make_run(root, "aff5", affinity=AFF5)
        rc, out = run([a1, a3], need=2)
        cases.append(("numa 4 与 numa 5 不许凑同臂轮数", rc == 1 and "多个指纹" in out, out))
        a4 = make_run(root, "aff_none")
        rc, out = run([a4])
        cases.append(("没有亲和性证据 ⇒ aff=未记 + NOTE（不因此杀档）",
                      rc == 0 and "aff=未记" in out and "生效亲和性" in out, out))
        rc, out = run([a1, a4], need=2)
        cases.append(("aff=未记 与 aff=numa4/4 不同组", rc == 1, out))

        # 7) 硬门 D：**实测时钟**与自述口径必须一致（12-23 用它抓到 zE50lk_r8
        #     自述 lgc1980、时钟流水实测均值 2385MHz ⇒ 那枚其实是 boost 口径的轮）
        def wcsv(name, samples):
            pth = os.path.join(root, name)
            with io.open(pth, "w", encoding="utf-8") as f:
                f.write("ts_utc,gpu,sm_clock_MHz,mem_clock_MHz,util_pct,power_W,temp_C,persistence\n")
                for ts, clk in samples:
                    f.write("%s,4,%d,6301,99,240.0,60,1\n" % (ts, clk))
            return pth

        W0, W1 = "2026-12-23 09:00:00", "2026-12-23 09:37:00"
        CN = ("== 这一轮的频率口径与前 20 轮不同\n"
              "freq_source=/x/cmcc_k50.yaml 的 freq 字段 = 1980 MHz\n"
              "started_utc=%s\nended_utc=%s\n" % (W0, W1))
        c_ok = make_run(root, "clk_ok", clock_note=CN)
        csv_ok = wcsv("clk_ok.csv", [("2026-12-23 09:05:00", 1980),
                                     ("2026-12-23 09:20:00", 1980),
                                     ("2026-12-23 09:35:00", 1980)])
        rc, out = run([c_ok], extra=["--clocks-csv", csv_ok])
        cases.append(("硬门 D：自述 lgc1980 + 实测 1980 ⇒ PASS 且登记实测",
                      rc == 0 and "硬门 D 已启用" in out and "时钟实测对得上自述" in out, out))
        c_bad = make_run(root, "clk_bad", clock_note=CN)
        csv_bad = wcsv("clk_bad.csv", [("2026-12-23 09:05:00", 2385),
                                       ("2026-12-23 09:20:00", 2520),
                                       ("2026-12-23 09:35:00", 2385)])
        rc, out = run([c_bad], extra=["--clocks-csv", csv_bad])
        cases.append(("硬门 D：自述 lgc1980 实测 2430 ⇒ FAIL（不许记 NA 掩掉）",
                      rc == 1 and " FAIL " in out and "时钟自述与实测不符" in out
                      and "不计入交付" not in out, out))
        c_nc = make_run(root, "clk_nocover", clock_note=CN)
        csv_nc = wcsv("clk_nc.csv", [("2026-12-23 05:00:00", 1980),
                                     ("2026-12-23 05:01:00", 1980),
                                     ("2026-12-23 05:02:00", 1980)])
        rc, out = run([c_nc], extra=["--clocks-csv", csv_nc])
        cases.append(("硬门 D：流水没覆盖只 NOTE（老档案没有实测列 ≠ 造假）",
                      rc == 0 and "时钟流水未覆盖" in out, out))
        rc, out = run([c_nc], extra=["--clocks-csv", csv_nc, "--require-clock-audit"])
        cases.append(("硬门 D：--require-clock-audit 把未覆盖升成 NA",
                      rc == 1 and "不计入交付" in out, out))
        # boost 口径允许 DVFS 下沉 ⇒ 只能 NOTE。写死成硬门会把共享机上正常的轮全杀，
        # 那是"把判据改紧到另一种错"。窗口走仓库壳那条路（repo_provenance.txt 的 started_utc）。
        c_b = make_run(root, "clk_boost_dip", run_log=BOOST)
        io.open(os.path.join(c_b, "repo_provenance.txt"), "w", encoding="utf-8").write(
            "started_utc=%s\n" % W0)
        csv_b = wcsv("clk_boost.csv", [("2026-12-23 09:05:00", 2385),
                                       ("2026-12-23 09:20:00", 2520),
                                       ("2026-12-23 09:35:00", 2385)])
        rc, out = run([c_b], extra=["--clocks-csv", csv_b])
        cases.append(("硬门 D：boost 口径实测下沉 ⇒ 只 NOTE 不判死",
                      rc == 0 and "只提醒不判死" in out, out))
        # 同一条流水覆盖两枚、但两枚各自窗口里的实测不同 ⇒ 一枚真锁频 PASS，一枚串口径 FAIL，
        # --need 2 就凑不齐（这才是"分组 + 硬门 D"合起来咬人的样子）
        CN2 = ("== 这一轮的频率口径与前 20 轮不同\n"
               "freq_source=/x/cmcc_k50.yaml 的 freq 字段 = 1980 MHz\n"
               "started_utc=2026-12-23 08:00:00\nended_utc=2026-12-23 08:37:00\n")
        c_mixed = make_run(root, "clk_mixed", clock_note=CN2)
        csv_two = wcsv("clk_two.csv", [("2026-12-23 08:05:00", 2385),
                                       ("2026-12-23 08:20:00", 2385),
                                       ("2026-12-23 08:35:00", 2385),
                                       ("2026-12-23 09:05:00", 1980),
                                       ("2026-12-23 09:20:00", 1980),
                                       ("2026-12-23 09:35:00", 1980)])
        rc, out = run([c_ok, c_mixed], need=2, extra=["--clocks-csv", csv_two])
        cases.append(("硬门 D：串口径的轮不许和真锁频轮凑同臂轮数",
                      rc == 1 and " PASS " in out and "时钟自述与实测不符" in out
                      and "PASS 1/2" in out, out))

        # 硬门 D 的第二条腿：**短暂逃逸**。真锁频轮的实测是 min=max=1980（板上 r3/r5/r6 三枚全平），
        # 而 r7 有 5 个采样窜到 2520（我当时误 `-rgc`）——均值 2003.9 刚好越过 1% 才被均值判据抓到；
        # 同样形状只要 3 个采样（均值 1994.3，偏 0.72%）均值判据就放过了，可那一枚里有一根 slot
        # 翘到 3118.9µs。**锁住的卡不可能读出高于锁值的采样**，所以这里按定义查边界，不按偏移查。
        c_esc = make_run(root, "clk_escape", clock_note=CN)
        # 15s 一采 × 37min ≈ 113 个采样（与板上真实流水同量级——样本数决定均值能被几次逃逸抬起来，
        # 只有 36 个采样的话 3 次逃逸就把均值推过 1% 了，那条旁证就失去意义）
        esc = []
        for i in range(111):
            tot = 5 + 20 * i                       # 09:00:05 起，每 20s 一个
            esc.append(("2026-12-23 %02d:%02d:%02d" % (9 + tot // 3600, (tot // 60) % 60, tot % 60), 1980))
        for i in (30, 31, 32):                     # 三次逃逸，和 r7 同量级（r7 是 5 次）
            esc[i] = (esc[i][0], 2520)
        csv_esc = wcsv("clk_escape.csv", esc)
        rc, out = run([c_esc], extra=["--clocks-csv", csv_esc])
        cases.append(("硬门 D：均值在容差内但采样逃逸到 2520 ⇒ 仍 FAIL",
                      rc == 1 and "锁没保持住" in out, out))
        # 均值判据在这个形状下确实会放过——用来证明"第二条腿不是装饰"
        mean_only = sum(c for _t, c in esc) / float(len(esc))
        cases.append(("（旁证）该形状均值偏离 %.2f%% < 1%% ⇒ 只看均值会漏" % (abs(mean_only - 1980) / 1980 * 100),
                      abs(mean_only - 1980) / 1980 * 100.0 < 1.0, ""))

        # --- 12-27 补的口：`--require-clock-audit` 自己失效时不许静默通过 -------------
        # 板上踩过：时钟切片缺表头 ⇒ rows_from_csv 解析出 0 行 ⇒ 硬门 D 关闭，而屏幕上
        # 只剩一句"（本次没有时钟流水，硬门 D 未启用）"，rc 还是 0。要求了门却没执行门，
        # 那个 rc=0 会被读成"过了硬门 D"⇒ 现在改成**拒绝评分**（rc=2，既非 PASS 也非 FAIL）。
        rc, out = run([c_ok], extra=["--clocks-csv", os.path.join(root, "does_not_exist.csv"),
                                     "--require-clock-audit"])
        cases.append(("硬门 D：要求它但流水路径不存在 ⇒ 拒绝评分 rc=2",
                      rc == 2 and "拒绝评分" in out and "不存在" in out, out))
        NOHDR = os.path.join(root, "clk_nohdr.csv")
        with io.open(NOHDR, "w", encoding="utf-8") as f:
            f.write("2026-12-23 09:05:00,4,1980,6301,99,240.0,60,1\n"
                    "2026-12-23 09:20:00,4,1980,6301,99,240.0,60,1\n"
                    "2026-12-23 09:35:00,4,1980,6301,99,240.0,60,1\n")
        rc, out = run([c_ok], extra=["--clocks-csv", NOHDR, "--require-clock-audit"])
        cases.append(("硬门 D：要求它但切片缺表头（0 行）⇒ 拒绝评分 rc=2",
                      rc == 2 and "拒绝评分" in out and "缺表头" in out, out))
        # 同一切片，**不带** require ⇒ 老行为（缺省不许变：老档案旁边没有流水是常态）
        rc, out = run([c_ok], extra=["--clocks-csv", NOHDR])
        cases.append(("硬门 D：缺表头且未要求它 ⇒ 照旧 PASS，只把关闭原因说清楚",
                      rc == 0 and " PASS " in out and "硬门 D 未启用" in out
                      and "缺表头" in out, out))
        rc, out = run([c_ok], extra=["--clocks-csv", csv_ok, "--require-clock-audit",
                                     "--no-clock-audit"])
        cases.append(("硬门 D：require 与 --no-clock-audit 叠加 ⇒ 矛盾，拒绝评分 rc=2",
                      rc == 2 and "互相矛盾" in out, out))
        # 流水在、窗口也覆盖了，但档案**没自述口径** ⇒ 实测值无处归属。老行为只 NOTE，
        # 于是"这一枚跑在什么口径下"完全靠读者自觉 ⇒ require 下升成 NA（与 NOCOVER 同后果）。
        c_unk = make_run(root, "clk_unknown", run_log="rc=0 mode=cap K=50 tag=t bench=82f41c66\n")
        io.open(os.path.join(c_unk, "repo_provenance.txt"), "w", encoding="utf-8").write(
            "started_utc=%s\n" % W0)
        rc, out = run([c_unk], extra=["--clocks-csv", csv_ok, "--require-clock-audit"])
        cases.append(("硬门 D：require + 档案没自述口径 ⇒ NA（不许只 NOTE 就记账）",
                      rc == 1 and "不计入交付" in out and "没有自述频率口径" in out, out))
        rc, out = run([c_unk], extra=["--clocks-csv", csv_ok])
        cases.append(("硬门 D：没自述口径且未要求它 ⇒ 仍只 NOTE（老档案旁证不杀）",
                      rc == 0 and " PASS " in out and "时钟口径无法核对" in out, out))
        # 回归：require 加在**本来就合格**的轮上，不许误伤（这条挡住"收紧收过头"）
        rc, out = run([c_ok], extra=["--clocks-csv", csv_ok, "--require-clock-audit"])
        cases.append(("硬门 D：require + 实测对得上 ⇒ PASS 不受影响",
                      rc == 0 and " PASS " in out and "一律 NA" in out, out))

        # 6) 真超预算 ⇒ FAIL（不是 NA）
        d = make_run(root, "late", margin=-40.0)
        rc, out = run([d])
        cases.append(("超预算判 FAIL", rc == 1 and "FAIL" in out, out))
    finally:
        shutil.rmtree(root, ignore_errors=True)

    bad = 0
    for name, ok, out in cases:
        print("%-34s %s" % (name, "OK" if ok else "翻车"))
        if not ok:
            bad += 1
            print("---- 评分器原样输出 ----\n%s--------------------------" % out)
    print("-- 自检：%d/%d 通过" % (len(cases) - bad, len(cases)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
