#!/usr/bin/env python3
"""check_yaml_equiv.py —— 证明"板上那份 yaml"与"仓库里冻结的那份"跑的是**同一条 sweep**。

为什么需要它（12-22 实测挖出来的）：
  `measure.py --yaml A` 与 `--yaml B` 是否等价，**肉眼 diff yaml 判不了**。真实优先级写在
  `measure/cli.py` 里：yaml 展开成 argv，但**只注入 CLI 没显式给的那些**
  （`if flag in remaining_argv: continue` / "CLI wins on repeated flags"），
  另有四个别名 `testbench_folder→--cuphy`、`testvectors_folder→--vectors`、
  `tdd_pattern`、`export_sqlite→--enable_sqlite`；而 `latency_budget`/`green_context_sm_alloc`/
  `override_test_vectors`/`start_delay`/`tdd_priorities`/`tdd_slot_config`/`vector_files`/
  `usecase`/`cumac_options` 是 **YAML-only**，argparse 不收，由下游模块直接读 yaml。
  ⇒ 两处 yaml 原文不同不等于跑的口径不同；反过来**原文相同也不等于口径相同**（占位没渲染就是例子）。

实测的两个陷阱（都在我们自己的档案里，不是假想敌）：
  * 板上计时用的 `pp54_a103_pool92_x_q56s36K50_qH.yaml` 写着
    `testbench_folder: <airan>/build-cp/testBenches` —— **那个目录在计时机上根本不存在**；
    只因跑分壳显式给了 `--cuphy <bench_clone>` 才被跳过。谁哪天"只给 --yaml 不给 --cuphy"，
    立刻找不到 bench，而且报错点看起来像构建树坏了。
  * 同一份 yaml 写 `numa: 5`，而 E 轮实际绑的是 **NUMA 4**（壳显式给 `--numa 4`）。
    `--numa` 是**已知 CLI flag** ⇒ 一旦漏给 `--numa`，yaml 的 5 会被静默注入 ⇒ 换了一次 CPU/内存绑定，
    数字看着完全正常。这就是"看着像绿"的另一种。

所以判等价要看**解析之后**：拿 measure.py 自己那套 argparse 把两份配置各解析一遍，
namespace 必须逐字段相同；yaml 原文的差异单独列出来供人核对（不一定算失败，上面两条就是无害的）。

用法：
  python3 opt/scripts/check_yaml_equiv.py <板上 yaml> <仓库 yaml> \
      [--perf testBenches/perf] [--cuphy DIR] [--vectors DIR] [--gpu N] [--numa N] \
      [--start K] [--cap K] [--golden] [--render]
  第二份通常给 `opt/configs/cmcc_tdd_k50.yaml` 这种**带占位**的仓库档 ⇒ 加 `--render` 让它先渲染。
退出码：0 = 解析后等价；1 = 有实质差异（逐字段打印）；2 = 用不了（找不到 parser / 缺 PyYAML / 占位没渲染全）。
"""
import argparse
import copy
import os
import shutil
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PLACE = {'__TESTBENCH_DIR__': 'cuphy', '__TESTVECTORS_DIR__': 'vectors',
         '__GPU__': 'gpu', '__NUMA__': 'numa'}
# measure/cli.py: 这些 key 不进 argparse，由下游模块直接读 yaml ⇒ 必须原文比
YAML_ONLY = {'vector_files', 'usecase', 'tdd_priorities', 'tdd_slot_config', 'start_delay',
             'latency_budget', 'override_test_vectors', 'cumac_options', 'green_context_sm_alloc'}
# 解析结果里必然不同的字段（临时目录/文件名带 yaml 名），归一后再比
VOLATILE = {'yaml'}


def render(path, vals, out):
    text = open(path, encoding='utf-8').read()
    for tok, key in PLACE.items():
        if tok in text:
            if vals.get(key) is None:
                sys.exit('占位 %s 需要 --%s 才能渲染' % (tok, key))
            text = text.replace(tok, str(vals[key]))
    left = [t for t in PLACE if t in text]
    if left:
        sys.exit('还有未渲染的占位：%s（缺对应参数）' % ', '.join(left))
    open(out, 'w', encoding='utf-8').write(text)


def load_yaml(p):
    import yaml
    with open(p, encoding='utf-8') as f:
        raw = yaml.safe_load(f) or {}
    root = raw.get('measure') if isinstance(raw.get('measure'), dict) else raw
    cfg = {}
    if isinstance(root.get('config'), dict):
        cfg.update({k: v for k, v in root.items() if k != 'config'})
        cfg.update(root['config'])          # config 段赢（与 cli.py 同一条规则）
    else:
        cfg.update(root)
    return cfg


def flat(d, pre=''):
    out = {}
    if isinstance(d, dict):
        for k, v in d.items():
            out.update(flat(v, '%s/%s' % (pre, k)))
    elif isinstance(d, list):
        for i, v in enumerate(d):
            out.update(flat(v, '%s[%d]' % (pre, i)))
    else:
        out[pre] = d
    return out


def resolve(perf, cfg_path, argv_tail):
    """用 measure.py 自己那套 argparse 解析一份 yaml（含它自己的 CLI 覆盖 yaml 规则）。

    `arguments()` 返回 `(parser, args)` —— 与 `measure.py:109  base, args = arguments()` 同一入口，
    所以这里解析出来的东西**就是板上真正生效的那份**，不是我们另写一份规则去猜它。
    """
    if perf not in sys.path:
        sys.path.insert(0, perf)
    from measure.cli import arguments
    old = sys.argv
    sys.argv = ['measure.py', '--yaml', cfg_path] + argv_tail
    try:
        _base, args = arguments()
    finally:
        sys.argv = old
    return args


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('board'); ap.add_argument('repo')
    ap.add_argument('--perf', default=os.path.join(REPO, 'testBenches', 'perf'))
    ap.add_argument('--cuphy'); ap.add_argument('--vectors')
    ap.add_argument('--gpu', type=int); ap.add_argument('--numa', type=int)
    ap.add_argument('--start', type=int); ap.add_argument('--cap', type=int)
    ap.add_argument('--golden', action='store_true', help='按 golden 模式解析（加 --enable_ref_check）')
    ap.add_argument('--render', action='store_true', help='第二份是带占位的仓库档，先渲染')
    a = ap.parse_args()
    for p in (a.board, a.repo):
        if not os.path.exists(p):
            print('找不到 %s' % p); return 2
    if not os.path.exists(os.path.join(a.perf, 'measure', 'cli.py')):
        print('--perf 指错：%s 下没有 measure/cli.py（sparse-checkout 要带上 testBenches）' % a.perf)
        return 2
    try:
        import yaml  # noqa: F401
    except ImportError:
        print('需要 PyYAML（measure.py 也要它）：pip install pyyaml'); return 2

    tmp = tempfile.mkdtemp(prefix='yamlequiv')
    b = os.path.join(tmp, 'board.yaml'); r = os.path.join(tmp, 'repo.yaml')
    shutil.copyfile(a.board, b)
    if a.render:
        render(a.repo, {'cuphy': a.cuphy, 'vectors': a.vectors, 'gpu': a.gpu, 'numa': a.numa}, r)
    else:
        shutil.copyfile(a.repo, r)

    tail = []
    for flag, v in (('--cuphy', a.cuphy), ('--vectors', a.vectors), ('--gpu', a.gpu),
                    ('--numa', a.numa), ('--start', a.start), ('--cap', a.cap)):
        if v is not None:
            tail += [flag, str(v)]
    if a.golden:
        tail += ['--enable_ref_check']

    # ---- 1) yaml 原文差异（只作核对，不直接判失败）----
    fb, fr = flat(load_yaml(b)), flat(load_yaml(r))
    raw_diff = [(k, fb.get(k, '<无>'), fr.get(k, '<无>'))
                for k in sorted(set(fb) | set(fr)) if fb.get(k) != fr.get(k)]
    print('--- yaml 原文差异（%d 处；YAML-only 段那几项**必须**为 0）---' % len(raw_diff))
    bad_yaml_only = 0
    for k, x, y in raw_diff:
        only = next((s for s in YAML_ONLY if k.startswith('/' + s)), None)
        mark = ' <YAML-only 直接生效>' if only else ''
        if only:
            bad_yaml_only += 1
        print('  %-58s 板上=%s | 仓库=%s%s' % (k[:58], str(x)[:40], str(y)[:40], mark))

    # ---- 2) 解析后的 namespace（这才是判据）----
    try:
        ab = resolve(a.perf, b, tail)
        ar = resolve(a.perf, r, tail)
    except SystemExit as e:
        print('measure.py 的 argparse 在某一份上直接退出（code=%s）⇒ 那份配置本身跑不起来' % e.code)
        return 2
    db = {k: copy.deepcopy(v) for k, v in vars(ab).items() if k not in VOLATILE}
    dr = {k: copy.deepcopy(v) for k, v in vars(ar).items() if k not in VOLATILE}
    # `--config`/`--uc` 在 yaml 模式下是 measure.py **现生成**的 JSON，文件名里带着 yaml 的文件名
    # （board.F08.testcases.json vs repo.F08.testcases.json）⇒ 比路径必然不同，也比不出东西。
    # 归一成**文件内容**：这才是在跑的那张用例表 / 那张 uc 表，比名字强得多。
    import json as _json
    def norm(d):
        for k, v in list(d.items()):
            if isinstance(v, str) and v.endswith('.json') and os.path.exists(v):
                d[k] = _json.load(open(v, encoding='utf-8'))
        return d
    norm(db); norm(dr)
    # yaml + `vector_files` 模式下 `--config`/`--uc` 只是 measure.py **现编的合成名**
    # （`cfg_path.with_suffix(".F08.testcases.json")`，文件**从来没写出来**），真正的用例表在
    # `args.inline_config_obj` / `inline_uc_obj` 里 —— 上面已经按内容比过。
    # ⇒ 留着这两个必然不同的文件名字符串只会造出假 FAIL，去掉它们，但**前提是** inline 真在场；
    #   inline 不在场（用的是真 JSON 文件路径）时必须照原样比，否则就漏掉了真差异。
    if db.get('inline_config_obj') is not None and dr.get('inline_config_obj') is not None:
        db.pop('config', None); dr.pop('config', None)
        print('note: --config 由 yaml 的 vector_files 现生成 ⇒ 已按**用例表内容**比对（inline_config_obj 相同）')
    if db.get('inline_uc_obj') is not None and dr.get('inline_uc_obj') is not None:
        db.pop('uc', None); dr.pop('uc', None)
        print('note: --uc 同上（inline_uc_obj 相同）')
    ns_diff = [(k, db[k], dr.get(k, '<无>')) for k in sorted(db) if db[k] != dr.get(k, '<无>')]
    ns_diff += [(k, '<无>', dr[k]) for k in sorted(dr) if k not in db]
    print('--- 解析后的 namespace 差异（%d 处）---' % len(ns_diff))
    for k, x, y in ns_diff:
        print('  %-22s 板上=%s | 仓库=%s' % (k, str(x)[:60], str(y)[:60]))
    print('--- 关键字段自证（测的是哪颗 bench / 哪份数据 / 绑在哪）---')
    # dest 名是 measure/cli.py 里定的：--cuphy→cfld，--vectors→vfld（别按 flag 名找，找不到会误判"没解析出来"）
    for k in ('cfld', 'vfld', 'gpu', 'numa', 'start', 'cap', 'is_ref_check', 'tdd_pattern'):
        if k in db:
            print('  %-14s 板上=%s | 仓库=%s' % (k, str(db[k])[:60], str(dr.get(k))[:60]))

    # 危险字段提醒：这几处原文不同**今天**无害，纯粹因为跑分壳显式给了对应 CLI 参数把 yaml 压掉了
    # （cli.py：`if flag in remaining_argv: continue`）。换一支忘了给的壳，它们会立刻变成真口径。
    DANGER = {'/gpu': '--gpu', '/numa': '--numa', '/testbench_folder': '--cuphy',
              '/testvectors_folder': '--vectors'}
    for k, x, y in raw_diff:
        if k in DANGER:
            print('WARN  %s 原文不同（板上=%s / 仓库=%s）：今天无害**仅因**壳显式传了 %s；'
                  '任何不传它的壳会静默换口径' % (k.lstrip('/'), str(x)[:44], str(y)[:44], DANGER[k]))

    if ns_diff:
        print('\nFAIL: 两份配置**解析后不等价** ⇒ 那两轮数字不能互相引用')
        return 1
    if bad_yaml_only:
        print('\nFAIL: argparse 不收但下游直接读的 YAML-only 段有 %d 处不同 ⇒ 等价不成立' % bad_yaml_only)
        return 1
    print('\nEQUIV: 解析后 namespace 逐字段相同，且 YAML-only 段无差异'
          '（yaml 原文那 %d 处差异由 CLI 显式覆盖或纯注释，不构成口径差）' % len(raw_diff))
    shutil.rmtree(tmp, ignore_errors=True)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
