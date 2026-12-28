# K=50 交付验收清单（离线工装）——逐格说明 12-28

工装：`opt/scripts/k50_delivery_checklist_1228.py`（自检：`opt/scripts/selftest_k50_delivery_checklist_1228.py`）
跑法（离线，只读，7.5 秒）：

    cd <fork 工作树> && python3 opt/scripts/k50_delivery_checklist_1228.py \
        --ev <silicraft 档案仓>/airan/evidence [--json 输出]

它回答一个具体问题：**K=50 升档到底还差哪几格**。它不判分、不新增判据、不改阈值、不替人裁定，
只把交付口径已经在册的每条验收项对着仓内档案原件跑一遍，然后按七类状态如实分类。

## 1 状态机（七类，互斥）

| 状态 | 含义 | 会不会挡住 rc=0 |
| --- | --- | --- |
| `OK` | 机械可核，且这次真的跑过了，必须附正本路径 | 否 |
| `FAIL` | 机械可核，跑了，没过 | 是 |
| `MISSING` | 该有档案的地方没有档案（fail-closed：缺档案 ≠ 未审 ≠ 通过） | 是 |
| `NOT_RUN` | 这一维验收本身还没做（今天只有 G8） | 是 |
| `UNAUDITED` | 这一维在本机读不到（本工具不联网） | 否 |
| `INFO` | 读数（通过率区间复算），不是判定 | 否 |
| `AUTH` | 只有用户能落的那一格，工具永远不许填 | 否 |

退出码：`0` = 无 `FAIL`/`MISSING`/`NOT_RUN`；`1` = 至少一格落在前三类；`2` = 前置塌了
（档案根/仓库根/评分器不在，或评分器拒评），`2` 既不是过也不是不过。

## 2 三条不变式（破任一 ⇒ `rc=2`，不是 NOTE）

- **I1 fail-closed**：一项的任何一个正本路径读不到 ⇒ 只能落 `MISSING`，不许降级成"未审"或"通过"。
- **I2 不越权**：判定权只在三把在册工具手里（`score_run.py`／`check_golden_run.py`／
  `xshell_pair_judread_1228.py`），通过率读数转述 `k50_corpus_sheet_1227.py --mode corpus`；
  全表不许出现"交付达成／可以升档／验收通过"这类结论行，且每次都必须印出 G11 那行 `AUTH`。
- **I3 不放宽、只读**：拼给评分器的命令行里除 `--need` 与 `--require-clock-audit` 之外不许有别的功能开关
  （一条 `--allow-*` 都不许有，也不传 `--min-margin`，用评分器缺省 15.0）；跑完之后档案 mtime 一字不动。

## 3 逐格（G1~G11）与正本

| 编号 | 验收项 | 判据来源（判定权在谁手里） | 缺档案时落哪 |
| --- | --- | --- | --- |
| G1 | 位级 golden 双臂同窗（正本批次 `k50swg_1227`） | `check_golden_run.py` 的 rc | `MISSING` |
| G2 | C69@K50 同指纹 12 轮容量 | `score_run.py --need 12 --require-clock-audit` 的 rc | `MISSING` |
| G3 | F13@K50 安静窗 6 轮容量 | `score_run.py --need 6 --require-clock-audit` 的 rc | `MISSING` |
| G4 | 时钟口径与流水覆盖（硬门 D 有没有真的执行） | 各批 `clocks/gpu4.csv` + 轮内 `[gpu-config]` | `MISSING` |
| G5 | CMCC 配置未改（冻结件 `109695bd`，有效指纹 `d50a4ff0`） | 各轮 `cfg_provenance.txt` 的 `cfg_md5` | `FAIL` |
| G6 | 单卡守卫（`on_target>=1`、`other=[]`、uuid 是指名那张 L20） | 各轮 `so_attr` 的 `gpu_guard` | `MISSING`／越界 `FAIL` |
| G7 | 臂血统（clone 即复现） | `arm_registry_check_1228.sh` 的 rc | `MISSING` |
| G8 | 跨壳同窗配对（own 壳 vs 仓库壳，四发 `xpair_*`） | `xshell_pair_judread_1228.py` 的 rc | 档案不齐 `MISSING`；没授权 `NOT_RUN` |
| G9 | 通过率证据强度（CP 上界与六连过下界） | `k50_corpus_sheet_1227.py --mode corpus` | `INFO`（不判定） |
| G10 | GitHub 离线门（CI） | 本工具不联网 ⇒ 恒 `UNAUDITED`，只写查法 | `UNAUDITED` |
| G11 | 升 K=50 交付档 / 换臂 C69 | 用户裁定 ⇒ 恒 `AUTH` | `AUTH` |

批次名与"要凑几轮"写死在源码常量里（`BATCH_C69`／`BATCH_F13`／`GOLDEN_SWG`），不给命令行留换池子的口子：
换池子等于换判读，那必须改代码并走评审。

## 4 真档案读数（12-28 11:02 UTC，`rc=1`，可引用）

    计数：OK 7｜FAIL 0｜MISSING 0｜NOT_RUN 1｜UNAUDITED 1｜INFO 1｜AUTH 1
    还差：G8 ⇒ **K=50 升档条件不成立**（本工具不判档位，只报还差哪几格）

也就是位级（G1）、两臂容量（G2/G3）、时钟（G4）、配置（G5）、单卡（G6）、血统（G7）七格这次真的对着
仓内原件跑通；唯一没做的一格还是**同窗跨壳配对**：它缺的是授权加约 2.5 小时板窗
（判据已预登记在 `opt/notes/xshell_pair_prereg_1228.md`，批次壳 `opt/scripts/xshell_pair_1228.sh` 缺省不起跑），
**不是脚本没写**。G9 那行把两个分母并列印（池级台账 own `n=31` 与预登记判读池 `n=30`），不许互换、
不许取较优的那个。

## 5 合成档案桩里那个值得记的坑

自检第一轮 20/21，卡在 T1 的容量两格。真因不在清单本身，而在时钟硬门 D：
`score_run.py --require-clock-audit` 要先把这一轮的**起跑~收摊窗口**对到时钟流水上，窗口来源是跑分壳
自己留下的两枚时刻——自研壳起跑 `touch .stamp`、收摊才写 `summary.txt`／`so_attr`／`result.json`
（见 `opt/scripts/clock_window_1223.py` 的 `window()`）。合成轮没这两枚 ⇒ 窗口"取不到" ⇒
硬门 D 把 12 轮全判 `NA`（"实测不可主张"）⇒ 清单落成 `FAIL`。

修法：`set_window()` 在 `mk_round()` 里补 `.stamp` 与收摊 mtime，把窗口落进本批 `clocks/gpu4.csv`
的采样区间。这个坑本身是好消息——**没有窗口来源的档案过不了硬门 D**，工装没法靠"造一份缺证据的档案"变绿。
修完 21/21；负控 T14（max 366 越线）仍是 `FAIL 12 / NA 0`，它红在余量线上，不是被"缺窗口"顺手洗绿的。

## 6 边界（读数时不许越过的线）

- 本件 0 新测、0 新 PASS、0 判分口径改动；`score_run.py` 一字未动，`run31.sh` 仍 `35c1b051`。
- 证据三分类互不替：自检 21/21 是**合成档案桩**，真档案跑的是**离线复算**，两者都不是 **GPU 实测**。
- CI 那一格恒 `UNAUDITED`，且写明那条 workflow 只跑离线门（无 GPU／无编译／无容量轮／无位级），
  绿也不能读成性能或位级被验证过。
- K=51 跨壳不一致、P5 灰色带挡 K=52 未被本件改变；交付档仍是 **K=49 boost + 臂 F13**，
  升 K=50／换臂 C69 是 G11 那一格，只有用户能落。
