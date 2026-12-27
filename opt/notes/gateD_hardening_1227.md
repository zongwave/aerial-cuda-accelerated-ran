# 硬门 D 的「静默失效」修补（12-27，批次 `gateD_1227`，离线 0 板窗）

## 1 这件事为什么值得单独一棒
`--require-clock-audit` 的设计意图是：把「窗口没被时钟流水覆盖」从 NOTE 升成 NA，
让新档案不能拿"没有实测"冒充"实测对得上"。12-27 出 `k50swg_1227` 判读时顺手撞到一处边界：
**当评分器根本没拿到可用的时钟流水时，这个 flag 什么都不做** —— 屏幕上只留一句
「（本次没有时钟流水，硬门 D 未启用）」，`rc` 还是 0。
那个 0 会被下游脚本和读报告的人当成「硬门 D 过了」，而实际是这道门压根没上。

同一族的还有两处（12-26/12-27 复审提出，已修）：同名 `.so` 在 `summary.txt` 与 `so_attr`
里 md5 不一致时该取谁（现在是**报冲突判 NA**，不再让读取顺序决定结论）、
以及 `gpu_id()` 用全局正则抓 `GPU-…` 可能被诱饵 uuid 带偏（现在限定在壳的 `rc=… gpu=N(GPU-…)` 行内）。
本文件补最后一条：**要求了门 ⇒ 门必须真的执行，否则拒绝评分。**

## 2 复现（改之前）
用 `opt/scripts/selftest_score_run.py` 的 `make_run()` 造一枚完全合格的轮
（`optwork/gateD_1227/runs/demo`），时钟流水两份内容相同、只差首行表头：

| 命令（都跑同一枚合格轮） | 改前 | 改后 |
|---|---|---|
| `--clocks-csv` 缺表头切片 + `--require-clock-audit` | **rc=0**，打「未启用」 | **rc=2** 拒绝评分 |
| `--clocks-csv` 指向不存在的路径 + `--require-clock-audit` | **rc=0** | **rc=2** 拒绝评分 |
| `--require-clock-audit` 与 `--no-clock-audit` 同时给 | rc=0（后者赢） | **rc=2** 判为矛盾组合 |
| 同一枚缺表头切片，**不带** require | rc=0，PASS | rc=0，PASS（只多打一句关闭原因） |
| 带表头切片 + require | rc=0，PASS，「已启用 3 采样」 | 同左（不受影响） |

根因：`clock_window_1223.rows_from_csv()` 用 `csv.DictReader` 按**列名**取值，缺表头时第一次
取 `r["ts_utc"]` 就 `KeyError` 被逐行 `except` 吞掉，返回空列表 ⇒ `score_run` 的 `if rows:`
不成立 ⇒ `CLOCKS` 保持 `None` ⇒ 硬门 D 关闭。老代码里没有任何一条路径把「要求了 D」和
「D 没开」这两件事放在一起对照。
`--clocks-csv` 指错路径也是同一个形状：`rows_from_csv()` 对不存在的文件静默返回 `[]`
（它本来是给"追加写截断的尾行"设计的），所以路径打错会穿上一件"缺表头"的误导性外衣 ——
现在 `score_run` 自己先 `os.path.isfile()` 认一遍，两种原因分开报。

## 3 改了什么（只有 `opt/scripts/score_run.py`，四行判据级改动 + 注释）
1. `--require-clock-audit` 且（流水找不到 / 路径不存在 / 读不动 / 解析出 0 行）
   ⇒ 打明确原因后 `return 2`。复用「没有可判定的档案」那枚退出码：既不是 PASS 也不是 FAIL，
   是**评分条件没满足**，脚本拒绝给结论。
2. `--require-clock-audit` + 档案没自述频率口径（`clock_gate` 返回 `UNKNOWN`）⇒ 判 **NA**。
   原来只有 `NOCOVER` 会升 NA，`UNKNOWN` 只 NOTE —— 那是同一条缺口的另一半：
   实测值摆在手里但无处归属，同样不构成"这一枚跑在某某口径"的主张。
3. `--require-clock-audit` 与 `--no-clock-audit` 叠加 ⇒ 判矛盾组合 `rc=2`。
   现网调用一律二者只给其一（`replay_k50_audit_1225.sh` 是分成两条命令分别跑的），所以这条不破坏任何历史复算命令。
4. 汇总行改为**说实话**：分别陈述「已启用（并在 require 下写明未覆盖/未自述一律 NA）」/
   「被 `--no-clock-audit` 显式关掉」/「本次没有可用流水且本次没有要求它」。

**缺省（不带 `--require-clock-audit`）的判定行为一字未改**：缺流水 ⇒ 硬门 D 关闭 + 如实记，
不追溯杀轮。12-23 之前那批轮没有实测列，属缺仪器；把它们杀光是把判据改紧成另一种错。
这一棒**没有任何 `--allow-*` 被放宽**，只往紧的方向动。

## 4 验证（四道，逐条实跑）
| 验证 | 结果 |
|---|---|
| `opt/scripts/selftest_score_run.py`（合成档案） | **55/55**（原 48/48，新增 7 例：路径不存在 / 缺表头 / 未要求时行为不变 / require+no-clock 矛盾 / require+未自述 NA / 未要求时未自述仍 NOTE / require+对得上不误伤） |
| `opt/scripts/k50_archive_replay_hardgate_1227.sh`（仓内档案原件，硬门全开 0 放宽） | **七案 ALL OK**，判定逐条不翻转（R3 `zE50f13q_b2` 仍 FAIL、R7 `cloneRepo_abB2_r1` 仍 FAIL）。逐案输出 `silicraft:airan/evidence/patches1226/gateD_1227/R*.txt` |
| 七案的硬门 D 状态 | 七份输出**全部**印「硬门 D 已启用」⇒ 在册那几批判定确实是带着实测算出来的，**本缺口没有污染任何在册读数** |
| 本棒上一批锚的复算（`.30` 本地副本） | `zE50c69w_a1` + `optwork/k50swg_1227/clocks/gpu4.csv`（680 采样，带表头）+ require ⇒ **rc=0**，读数与 §5.5.81 一致；同一份去掉表头 + require ⇒ **rc=2**。这一正一反就是修法生效的直接证据 |
| `opt/scripts/selftest_check_golden_run.py` | **14/14**（位级侧本来就是**fail-closed**：第 12 例「自述 `lgc1980` 但没挂时钟流水 ⇒ NA」在册，所以 golden 判定不受这个缺口影响） |

## 5 边界与不主张
- 这是**判分工具**的改动，不是性能改动：**0 板窗、0 代码改动到 cuPHY、`run31.sh` 仍 `35c1b051`**；
  K=49 交付档、K=50 的在册读数（C69 18 轮 / F13 28 轮 / 跨壳 / 天花板）**一条不变**。
- 它不追溯改判：只会让「本该有实测却没实测」的新档案被判 NA 或拒评，不会把已经 PASS 的在册轮改成 FAIL。
- `UNKNOWN` 升 NA 只作用于**要求了 require 的调用**。老档案复算不带该 flag，行为与历史一致。
- 自检是**合成档案**，七案重放是**离线**，锚的复算是**本地副本**；本棒没有 GPU 实测轮。
- 不宣布 GitHub CI 通过（Actions 的 push workflow runs 与 combined status 仍查无记录）。
- 交付口径不动：**升 K=50 / 换臂 C69 / 豁免 P5 = 用户裁定**。
正文见 [`../OPTIMIZATIONS.md`](../OPTIMIZATIONS.md) §5.5.82。
