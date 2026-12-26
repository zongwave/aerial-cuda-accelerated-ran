# 预登记：现行臂 F13 + boost 下，D#6 那根槽的超出量落在 gap 还是 kernel 自己身上（判据先于数据，12-26 11:0x UTC）

## 0 一句话 + 这一棒补的是哪一格

§5.5.48 已经用**旧 E 臂 + 锁 1980** 那份 nsys 档（`zP50lk_n1`，K=50，4 帧）判过 **D1 成立**：槽 6 相对同轨迹
槽0/槽1 逐帧中位超出 **16.8µs**，其中 **93% 在 gap**、**4/4 帧复现**，压住下行的是上行链
（`ldpc2_BG1_algo103_tb` 重叠 315.7µs）。但那条结论自己写着边界：**方向可迁移、数值不可迁移**，
而现在的交付臂是 **F13**、口径是 **boost**（`freq:1980` 是模板继承值，不是 CMCC 政策，12-26 已删掉那条错误溯源）。
⇒ 外部目标那句"PDSCH 尾部从约 358µs 压到 338µs 以下，每个 slot 买回 20µs"要落成**可动手的靶子**，
必须在**现行臂 + 现行口径**上重测一遍：D#6 的超出量现在还剩多少、还剩在哪一边（gap 还是 own）。

**这一棒只回答归因，不写解法。** 判据 N1 成立也只等于"允许做调度类实验"；
`green-context 分区 / 降上行优先级 / cp.async 预取 / 帧相位重排 / opt1222-MERGE` 都已判死，不在授权范围内。

## 1 口径（跑之前锁死，与容量档唯一差别是加了 nsys）

| 项 | 值 |
|---|---|
| 机器/卡 | `.31` **GPU#4 单张 L20**（`GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648…` 同前）；走 `flock /tmp/gpu4.flock` 独占 |
| 臂 | **F13** = `libs/F13`（`libcuphy 81814e3a` + `libcuphy_ldpc fb83ddf9`），起跑前实测 md5，不符 `exit 5` |
| bench | `bench_clone/cubb_gpu_test_bench` = `82f41c66`（与交付档同一颗，不符 `exit 5`） |
| 配置 | `vectors-50.yaml` + CMCC 那份 `pp54_a103_pool92_x_q56s36K50_qH.yaml`；K=50 由脚本给；**不改 CMCC 测试配置** |
| 频率 | **boost**（不 `-lgc`；全程采 `clocks_during.txt` 自证没被锁） |
| 插桩 | `/usr/local/cuda-13.0/bin/nsys profile -t cuda,nvtx --cuda-graph-trace=node --export=sqlite`（非交互 ssh 的 PATH 上没有 nsys ⇒ 必须写全路径）；`TMPDIR=$P/runs31/nsystmp` |
| 诊断轮纪律 | **不判分**：不落 `result.json`/`summary.txt`，写 `DIAGNOSTIC_DO_NOT_SCORE.txt`；带 nsys 的墙钟**绝不与容量轮比绝对值** |
| 待窗 | 不插队：场上有 `ab_shell_1226.sh` / bench / ncu / nsys ⇒ 不动；`flock` 连击 3 次才起 |
| 工时 | 1 发 ≈ 50min（`-w 10000` 与判分档同源，不许缩） |
| 工装 | `opt/scripts/nsys_f13_d6_1226.sh`（prof50lk 的三处受控差异版）；分析复用 `opt/tools/dl_gap_who_1224.py --csv=` 与 `opt/tools/s6_d1d2_1225.py`、`kprof_slot_position.py` |

## 2 判据（先落盘，后出数；事后不许改字）

* **N1 交接成立** ⇒ 允许针对 D#6 做**调度类**实验（一颗 kernel 都不改）：
  D#6 相对**同帧** D#0/D#1 的 `span` 超出量（逐帧中位）**≥10µs**，**且**超出量 **≥60%** 落在
  `gap = span − busy(并集)`（不是 `own`），**且**在 **≥3/4 帧**复现。阈值与 §5.5.48 逐字相同，
  就是为了能和旧档那三个数（16.8µs / 93% / 4-4）并排读。
* **N2 交接否证** ⇒ 在**现行臂 + boost** 下**封闭这个位置**，此后不得再为它花板窗：
  超出量 <10µs，**或** gap 占比 <30%。落在 30%~60% = 说不清 ⇒ 只允许追加一发，且另立预登记。
* **N3 观测者效应（先记数，再决定能读什么）**：把该轮 DL 槽墙钟中位与无插桩 F13 六轮的 med 带
  （PDSCH med 325~328µs / max 346.1~349.2µs）对照，印出抬高量。
  抬高 **>10µs** ⇒ **绝对 µs 一律不进任何表**，只许读**同轮内相对量**（D#6 相对 D#0/D#1 的超出量、gap 占比、
  逐 kernel 排队延迟差）——这些量对均匀插桩开销免疫。抬高 ≤10µs ⇒ 绝对值可作定性参考，仍不判分。
* **N4 必须同帧对照四列**：`D#0`、`D#1`（同一根下行连续段的前两根，基准）、**`D#6`**（上行块后第一根，怀疑对象）、
  `D#7`（帧末下行槽，另一端的无上行紧邻参照）。逐帧印 `span / own / busy(并集) / gap / 争用重叠来源`，
  并给出 gap 里**压住下行的是哪颗 kernel**（按 kernel 名列前二 + 重叠 µs）。
  判决只用 `D#6` 对 `D#0/D#1`（与 §5.5.48 逐字同一把尺，否则旧档那三个数没法并排读）；**`D#7` 只列不判**。
* **N5 身份与口径红线**（任一不符 ⇒ 整档作废，不进归因表）：`so` 两枚仍是 F13 那两枚；bench `82f41c66`；
  单卡 GPU#4；`clocks_during.txt` 里 SM **不得**全程钉在某个常数（若恒等于 1980±很小 ⇒ 说明这张卡被谁锁了频，
  本档口径就不成立）；**槽号映射只认 `dl_gap_who_1224.py` 的按链实例切段**（每帧固定 7 根 DL 槽、`slot` 列已是真实槽号）——
  跳过它自己按周期数出的十槽标签串在旧档上长得像 `.DDUUDUU..`，与 `dddsuudddd` 对不上，
  硬拿它当槽号会把归因算错（坑已写在 `opt/tools/s6_d1d2_1225.py` 头注）。
* **N6 结论上限**：最多说"**现行臂 + boost 下 D#6 的超出量是 X µs，其中 Y% 在 gap，压住它的是 kernel Z**"，
  以及"N1 成立 / N2 否证 / 说不清"。**不得**据此宣布 K=50 可交付、不得改预算/门槛/样本数定义、
  不得顺手写 patch（解法要另立预登记，且不得重开已判死清单）。

## 3 出数后的固定动作（0 板窗）

1. `scp -p` 取 `zK50f13n_d6/`（含 `prof.sqlite`、`clocks_during.txt`、`CLOCK_LOCK_NOTE.txt`、`run.log`）；
2. `python3 opt/tools/dl_gap_who_1224.py prof.sqlite DL --csv=dl.csv` 出逐帧逐槽表，再用
   `python3 opt/tools/s6_d1d2_1225.py dl.csv --mode gapwho --target 6 --base 0,1 --clocks <boost 实测均值> --trace zK50f13n_d6`
   出 `N1 成立 / N2 否证 / 说不清`。这条命令与 §5.5.48 **逐字相同**（只换 `--clocks` 与 `--trace`），
   阈值取脚本里的默认值 `D_EXCESS=10.0`/`D_GAP_PASS=0.60`（与 §2 同源）⇒ **不得为新档临时改参数**；
3. `kprof_slot_position.py` 出四列位次的逐 kernel 账（`own` / `foreign` / 排队延迟），gap 来源前二点名；
4. 结果与限制写台账 **§5.5.66**（预留号）+ `silicraft:airan/evidence/patches1226/d6f13nsys_1226/`（含 `manifest.md5`）+
   报告 §12 相应位置；**不许**反向修改 §5.5.48 已印的数，只允许在它下面加按语。

## 4 结果回填（12-26 14:1x UTC 追加；**以上 §1~§3 的判据原文一字未改**）

档案 `silicraft:airan/evidence/patches1226/d6f13nsys_1226/`；逐条对号：

| 判据 | 实测 | 判定 |
|---|---|---|
| **N5 身份** | `libcuphy.so=81814e3a` / `libcuphy_ldpc.so=fb83ddf9` / `bench=82f41c66`（与在册 F13 容量档同一枚 `.so`）；`.31` GPU#4 单卡 | 通过 |
| **N1 充分性** | 4 帧 × 每帧 7 根 DL 槽，`n_gap` 全为 2、最小 gap 3.2µs（每槽都有缺口） | 通过 |
| **主判据（N1 成立 / N2 否证 / 说不清）** | 逐帧超出 wall **20.2 / 8.2 / 5.3 / 7.2µs，中位 7.7µs**；gap 占比 50% / −2% / −1% / 6%；迟到差 0.0 | **N2 否证** |
| **N2 时钟** | `clocks_during.txt` 轮询 261 条均值 **2493MHz**（245 条 2520 + 6 条偶发低值），未锁频 | 通过（口径=boost 成立） |
| **N3 观测者效应** | 诊断轮 28 个 span **med 319.1µs** vs 无插桩六轮 PDSCH med 带 325~328µs ⇒ **−5.9 ~ −8.9µs** | 未越 +10µs 红线（但方向为负 ⇒ 绝对值仍不与他轮混算） |
| **N4 四列位次** | `kprof_slot_position.py` 位次**不可信**（槽标签串 `.DDUUDUD…` 对不上 `dddsuudddd`，7 槽糊成 5 桶 ⇒ §5.5.48 第 4 条同一个坑）⇒ 四列账改由 `dl_gap_who --only=` 逐位次出；"排队延迟"这一维由主判决的迟到差 0.0µs 承担 | 已回落，见档案 `n4_position_table_1226.txt` |
| **N6 结论上限** | 只写"现行臂 + boost 下槽 6 超出中位 7.7µs、额外开销不成立、压住它的是上行链"，不动预算/门槛/样本数、不写 patch | 遵守 |

出数命令（逐字）：

```
python3 opt/tools/dl_gap_who_1224.py prof.sqlite DL --csv=dl.csv
python3 opt/tools/s6_d1d2_1225.py dl.csv --mode gapwho --target 6 --base 0,1 --clocks 2493 --trace zK50f13n_d6
```

**探索性、未预登记**（不作结论，只作下一轮预登记的候选）：把同一命令的 `--target` 换成 8 / 2 得到
"槽 8 超出 15.9µs、gap 占 63%、但只 2/4 帧复现 ⇒ 按判据是**说不清**"与"槽 2 超出 17.0µs 但 gap 只占 16% ⇒
**D2 否证（这根槽自己贵）**"。这两发**不授权任何改动**，也不适用本节"只允许追加一轮对照"的老写法——
是否跟进 = 用户裁定，且必须先另立预登记。
