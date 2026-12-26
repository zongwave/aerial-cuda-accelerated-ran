#!/usr/bin/env python3
"""selftest_f13k50quiet_report_1226.py —— 合成档案自检（**不是 GPU 实测**）。

要证明的是"拼装器不会把判定拼装错"这三件事：
  A. §4 三档档位**只由 score_run 的 FAIL 计数决定**，拼装器不自己判分、不美化；
  B. 档案不全 / 有 NA 时**拒绝给判读表结论**（不能把 5 轮说成 6 轮，也不能把 NA 当 PASS）；
  C. 探针与尾率是**读数**：缺探针档案只能写"原因未定"，尾率的 n/越线数必须与池子一致。

    python3 opt/scripts/selftest_f13k50quiet_report_1226.py     # 全过 ⇒ rc=0
"""
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPORT = os.path.join(HERE, "f13k50quiet_report_1226.py")
sys.path.insert(0, HERE)
_sst = importlib.util.spec_from_file_location("sst", os.path.join(HERE, "selftest_score_run.py"))
sst = importlib.util.module_from_spec(_sst)
_sst.loader.exec_module(sst)

F13_SO = "81814e3a /home/ft/libs/F13/libcuphy.so\nfb83ddf9 /home/ft/libs/F13/libcuphy_ldpc.so\n"


def mk_run(root, tag, margin=0.0, n_pdsch=28):
    """合格轮目录：臂认得出 F13、壳算自研、样本 28/4/4/4；margin 只挪 PDSCH。"""
    return sst.make_run(root, tag, n_pdsch=n_pdsch, so=F13_SO, margin=margin)


def patch_key(root, tag):
    """把 result.json 的 sweep 键换成真实 bench 的 `50+00` 形状（尾率模块按 startswith('50') 认 K）。"""
    p = os.path.join(root, tag, "result.json")
    j = json.load(open(p))
    vals = {}
    for k, v in j.items():
        if k not in ("testConfig", "constraints") and isinstance(v, dict):
            vals = v
    out = {"testConfig": j.get("testConfig", {}), "50+00": vals, "constraints": j["constraints"]}
    json.dump(out, open(p, "w"))


def mk_probe(root, tag, beats=60, foreign=0, proc="9999:1024MiB someone_els", foreign_at=None):
    """foreign_at=None ⇒ foreign 打在**每一拍**（= 量测中段真有外部进程）。
       传一组拍号 ⇒ 只在那几拍打（用来复现 12-26 的"轮尾自家退场残留"形状）。
       proc 带 `?` 当名字 = 那一拍 /proc 已消失，与板上实测形态一致。"""
    d = os.path.join(root, tag + "_probe1s")
    os.makedirs(d, exist_ok=True)
    at = set(range(beats)) if foreign_at is None else set(foreign_at)
    with open(os.path.join(d, "window_probe1s.txt"), "w", encoding="utf-8") as fp:
        fp.write("# start=2026-12-26T18:45:20Z gpu=4 interval=1 self_mark=/home/ft/wzong/workspace/airan\n")
        for i in range(beats):
            f = foreign if i in at else 0
            fp.write("18:%02d:%02d.000 %d load5=12.3 util=90 sm=2520 mem=9001 self=1 "
                     "foreign=%d apps_ok=1%s\n"
                     % (45 + i // 60, i % 60, i * 1000, f,
                        (" fapps=[%s]" % proc) if f else ""))
    return d


def six(root, prefix, margins=(0.0,) * 6, probes=True, foreign=(0,) * 6, n_pdsch=(28,) * 6):
    tags = []
    for i, m in enumerate(margins, 1):
        tag = "%s%d" % (prefix, i)
        mk_run(root, tag, margin=m, n_pdsch=n_pdsch[i - 1])
        patch_key(root, tag)
        if probes:
            mk_probe(root, tag, foreign=foreign[i - 1])
        tags.append(tag)
    return tags


def run_report(args, expect_rc=None):
    r = subprocess.run([sys.executable, REPORT] + args, capture_output=True, text=True)
    if expect_rc is not None and r.returncode != expect_rc:
        raise AssertionError("rc=%d 期望 %d\n%s" % (r.returncode, expect_rc, r.stdout + r.stderr))
    return r.returncode, r.stdout + r.stderr


def main():
    cases = []
    root = tempfile.mkdtemp(prefix="f13q-")
    try:
        # ---- 1) 6/6 全合格 ⇒ 第一档、rc=0
        w = os.path.join(root, "runs")
        six(w, "zE50f13q_b")
        out = os.path.join(root, "rep1")
        rc, o = run_report(["--root", w, "--prefix", "zE50f13q_b", "--n", "6", "--need", "6",
                            "--pool-root", os.path.join(root, "nopool"), "--out", out], 0)
        cases.append(("6/6 合格 ⇒ rc=0", rc == 0, o[-400:]))
        cases.append(("6/6 ⇒ 档位写 6/6 PASS", "档位：**6/6 PASS**" in o, o))
        cases.append(("6/6 ⇒ 引第一档（单点扰动成立）", "『越线是单点扰动』**成立**" in o, o))
        cases.append(("6/6 ⇒ 不宣布升档（写明用户裁定）", "升档 = 用户裁定" in o and "K=49 boost + 臂 F13" in o, o))
        cases.append(("探针段落出现且声明不判分", "只记录不判分" in o and "foreign>0 的拍=0" in o, o))
        for f in ("report.md", "readings.json", "score_stdout.txt"):
            cases.append(("落盘 %s" % f, os.path.isfile(os.path.join(out, f)), out))
        cases.append(("score_run 原样输出被保留", "判读：PASS=6 FAIL=0" in o, o))
        cases.append(("指纹分组被引用", "指纹分组：PASS 6/6" in o, o))
        cases.append(("缺池时尾率行不装样子", "池为空" in o, o))

        # ---- 2) 恰 1 轮 FAIL（max 364 ⇒ 余量 +11）+ 该轮探针有外部进程
        w2 = os.path.join(root, "runs2")
        six(w2, "zE50f13q_b", margins=(0, 0, -6.0, 0, 0, 0), foreign=(0, 0, 3, 0, 0, 0))
        rc, o = run_report(["--root", w2, "--n", "6", "--pool-root", os.path.join(root, "nopool")], 1)
        cases.append(("恰 1 FAIL ⇒ rc=1", rc == 1, ""))
        cases.append(("恰 1 FAIL ⇒ 档位写第二档", "档位：**恰 1 轮 FAIL**" in o, o))
        cases.append(("恰 1 FAIL ⇒ 点名那一轮", "zE50f13q_b3" in o.split("## 5")[1], o.split("## 5")[1]))
        cases.append(("恰 1 FAIL ⇒ 必须找 foreign 证据 / 否则写原因未定",
                      "原因未定" in o and "外因（有观测）" in o, o))
        cases.append(("该轮探针确有外部进程被列出", "someone_els" in o, o))

        # ---- 2b) 恰 1 轮 FAIL，但该轮 foreign **只在轮尾**且名字读成 `?`
        #      （= 12-26 安静窗实测形状：自家 bench/measure.py 退场残留）
        #      ⇒ 报告必须写明"量测中段 foreign=0"，且**不许**把它当成『外因（有观测）』的证据。
        w2b = os.path.join(root, "runs2b")
        six(w2b, "zE50f13q_b", margins=(0, 0, -6.0, 0, 0, 0))
        mk_probe(w2b, "zE50f13q_b3", beats=60, foreign=1,
                 proc="3977136:286:?", foreign_at=(56, 57, 58, 59))
        rc, o = run_report(["--root", w2b, "--n", "6", "--pool-root", os.path.join(root, "nopool")], 1)
        sec2 = o.split("## 2")[1].split("## 3")[0]
        cases.append(("轮尾残留 ⇒ 中段栏打成 0", "量测中段 0 / 轮尾" in sec2, sec2))
        cases.append(("轮尾残留 ⇒ 条目带［只在轮尾］", "［只在轮尾］" in sec2, sec2))
        cases.append(("轮尾残留 ⇒ 条目带归属未定提示", "归属未定" in sec2, sec2))
        cases.append(("轮尾残留 ⇒ 明写不能据此写外因", "不能**据此写『外因（有观测）』" in sec2, sec2))
        #      对照：同样 4 拍 foreign 但打在**中段** ⇒ 不该出现那句"不能据此写"
        w2c = os.path.join(root, "runs2c")
        six(w2c, "zE50f13q_b", margins=(0, 0, -6.0, 0, 0, 0))
        mk_probe(w2c, "zE50f13q_b3", beats=60, foreign=1,
                 proc="3977136:286:somebody", foreign_at=(10, 11, 12, 13))
        rc, o = run_report(["--root", w2c, "--n", "6", "--pool-root", os.path.join(root, "nopool")], 1)
        sec2c = o.split("## 2")[1].split("## 3")[0]
        cases.append(("中段真有 foreign ⇒ 不写那句『不能据此写外因』",
                      "不能**据此写『外因（有观测）』" not in sec2c and "量测中段 4 / 轮尾" in sec2c, sec2c))

        # ---- 3) 2 轮 FAIL ⇒ 第三档（否证）
        w3 = os.path.join(root, "runs3")
        six(w3, "zE50f13q_b", margins=(0, -6.0, -6.0, 0, 0, 0))
        rc, o = run_report(["--root", w3, "--n", "6", "--pool-root", os.path.join(root, "nopool")], 1)
        cases.append(("2 FAIL ⇒ 第三档否证", "否证" in o and "回到结构" in o, o))
        cases.append(("2 FAIL ⇒ 不写单点扰动成立", "『越线是单点扰动』**成立**" not in o, o))

        # ---- 4) 档案不全（第 6 轮没跑完）⇒ 拒绝给判读表
        w4 = os.path.join(root, "runs4")
        six(w4, "zE50f13q_b", margins=(0,) * 5 + (0,))
        shutil.move(os.path.join(w4, "zE50f13q_b6", "summary.txt"),
                    os.path.join(w4, "zE50f13q_b6", "summary.txt.bak"))
        rc, o = run_report(["--root", w4, "--n", "6", "--pool-root", os.path.join(root, "nopool")], 1)
        cases.append(("缺档 ⇒ 标出未完成轮", "档案不全 1 个" in o and "zE50f13q_b6" in o, o))
        cases.append(("缺档 ⇒ 判读表暂不适用", "**暂不适用**" in o, o))
        cases.append(("缺档 ⇒ 不写任何档位结论", "档位：" not in o, o))
        cases.append(("缺档 ⇒ 只判了 5 个", "只判了 5 个" in o, o))

        # ---- 5) NA 轮（样本 27）⇒ 单列且不进分子
        w5 = os.path.join(root, "runs5")
        six(w5, "zE50f13q_b", n_pdsch=(28, 27, 28, 28, 28, 28))
        rc, o = run_report(["--root", w5, "--n", "6", "--pool-root", os.path.join(root, "nopool")], 1)
        cases.append(("NA 轮被单列", "有 1 轮判 NA" in o and "zE50f13q_b2" in o, o))
        cases.append(("NA 不当 PASS 用（PASS=5）", "PASS=5 FAIL=0 NA=1" in o, o))

        # ---- 5b) 六轮**全 NA**（FAIL=0 但档案全废）⇒ 绝不允许落第一档
        w5b = os.path.join(root, "runs5b")
        six(w5b, "zE50f13q_b", n_pdsch=(27,) * 6)
        rc, o = run_report(["--root", w5b, "--n", "6", "--pool-root", os.path.join(root, "nopool")], 1)
        cases.append(("全 NA ⇒ 不落第一档", "『越线是单点扰动』**成立**" not in o, o))
        cases.append(("全 NA ⇒ 明确不给档", "档位：**不给档**" in o and "此刻不适用" in o, o))

        # ---- 5c) 5 PASS + 1 NA（不是六轮口径）⇒ 同样不给档
        w5c = os.path.join(root, "runs5c")
        six(w5c, "zE50f13q_b", n_pdsch=(28, 28, 28, 28, 28, 27))
        rc, o = run_report(["--root", w5c, "--n", "6", "--pool-root", os.path.join(root, "nopool")], 1)
        cases.append(("5 PASS + 1 NA ⇒ 不给档", "档位：**不给档**" in o, o))

        # ---- 6) 探针档案缺失 ⇒ 只能写原因未定，不许写干净
        w6 = os.path.join(root, "runs6")
        six(w6, "zE50f13q_b", probes=False)
        rc, o = run_report(["--root", w6, "--n", "6", "--pool-root", os.path.join(root, "nopool")], 0)
        cases.append(("无探针 ⇒ 明写原因未定", "找不到探针档案" in o and "原因未定" in o, o))

        # ---- 7) 尾率：把合格池当在册池，合并后 n 与越线数必须对得上
        pool = os.path.join(root, "pool")
        for i, m in enumerate([0.0, 0.0, -6.0], 1):        # 在册 own 壳：2 过 + 1 越线
            tag = "zOld13_r%d" % i
            mk_run(pool, tag, margin=m)
            patch_key(pool, tag)
        w7 = os.path.join(root, "runs7")
        six(w7, "zE50f13q_b", margins=(6.0, 0, 0, 0, 0, 0))   # max 352 的那轮触发观察者效应自查
        rc, o = run_report(["--root", w7, "--n", "6", "--pool-root", pool], 0)
        sec3 = o.split("## 3")[1].split("## 4")[0]
        cases.append(("尾率在册池 n=3 越线=1", "pool n=3 越线=1" in sec3, sec3))
        cases.append(("尾率本批 n=6 越线=0", "fresh n=6 越线=0" in sec3, sec3))
        cases.append(("尾率合并 n=9 越线=1", "merged n=9 越线=1" in sec3, sec3))
        cases.append(("尾率越线轮点名", "zOld13_r3" in sec3, sec3))
        cases.append(("max 352 触发观察者效应提示（不改判读）", "探针扰动可疑" in o and "档位：**6/6 PASS**" in o, o))

        # ---- 8) --runs 显式清单与 --root/--prefix 展开等价
        tags = [os.path.join(w, "zE50f13q_b%d" % i) for i in range(1, 7)]
        rc, o2 = run_report(["--runs"] + tags + ["--pool-root", os.path.join(root, "nopool")], 0)
        _, o3 = run_report(["--runs"] + tags + ["--pool-root", os.path.join(root, "nopool")], 0)
        a = o2.split("## 2")[1].split("## 3")[0]
        b = o3.split("## 2")[1].split("## 3")[0]
        cases.append(("--runs 与 --root 两种展开的判定段一致", a == b, a[:300]))
        _, o4 = run_report(["--root", w, "--n", "6", "--pool-root", os.path.join(root, "nopool")], 0)
        c = o4.split("## 2")[1].split("## 3")[0]
        cases.append(("两种写法的轮次清单一致", b == c, b[:300]))

        # ---- 9) 空输入 ⇒ rc=2
        rc, _ = run_report(["--pool-root", os.path.join(root, "nopool")], 2)
        cases.append(("没给轮次 ⇒ rc=2", rc == 2, ""))
    finally:
        shutil.rmtree(root, ignore_errors=True)

    bad = 0
    for name, ok, hint in cases:
        print("%s %s" % ("ok  " if ok else "FAIL", name))
        if not ok:
            bad += 1
            print("     ↳ " + (hint or "").replace("\n", "\n     ")[:900])
    print("-- 自检 %d/%d 通过（合成档案，**不是 GPU 实测**）" % (len(cases) - bad, len(cases)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
