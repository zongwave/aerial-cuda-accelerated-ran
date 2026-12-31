# 棒 120 预登记（写于读数之前）：理论占用率没吃满的那些核，**真并发有没有吃满**？（一发 ncu 序列化，DIAGNOSTIC 不判分）

> **口径横幅**：单张 L20（GPU#6，只认 UUID `GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec`）｜不改精度｜不改 CMCC 冻结配置｜不动时钟／不动 SM 配额／不动流优先级｜
> **DIAGNOSTIC：ncu 序列化独占 ⇒ 墙钟与容量轮不可比；不判分、不写 `runs31/`、不产生轮形状 ⇒ 不进任何交付分母、不产交付 PASS、臂表与交付档一字未动**
> （判定权唯一 = 板上 `tools/score_run.py` = `31797b94`，本批一次都不调用；升 K／换臂 C69／登记 D15 = 用户裁定，清单 G11，本批不碰）。

## 0 这一发买的是什么（问题与已有证据）
棒 119（`opt/notes/occprice_result_1231.md`，0 板窗）把每图案 own-work 按"理论占用率被谁封顶"分了池：
**"寄存器只差 ≤16 个/线程就能多放一块"那一池 = 1616.4 µs = own-work 的 43.2 %**（头名 `fused_dl_rm_and_modulation` 1287.6 µs，理论占用 75 %，56 寄存器 → 45.5 就能从 4 块/SM 到 5 块 = 93.75 %）。
但**理论占用 ≠ 真并发**：如果序列化下这些核的**实测占用**已经把理论值吃满，或者首要停顿是 `not_selected`／`math_pipe_throttle`（= 发射端口/算力在忙，不是没人可发），
那么"多放几块"一分钱都不省，那一池要当场降级。本批只回答这一个问题。

## 1 靶单（四颗，一次 bench 内按正则采）
| 靶 | 每图案 µs（棒 116 序列化） | 理论占用 | 封顶 | 为什么要它 |
| --- | --- | --- | --- | --- |
| `fused_dl_rm_and_modulation` | 1287.6 | 75.0 % | regs 56（差 10.5） | 池 A 头名；它一倒整个"占用率杠杆"这一格塌一半 |
| `eqMmseSoftDemapKernel` | 496.9 | 83.3 % | **块线程数取整**（312 线程 = 10 warp，第 5 块要 50 warp > 48） | 对照组：理论值本就顶不到 100 %，看真并发贴不贴得到 83.3 % |
| `windowedChEstPreNoDftSOfdmKernel` | 97.4 | 58.3 % | regs 71（差 14.1） | 全场最"像等内存"的一颗（dram 8.7 %／sm 38.4 %） |
| `chEstFilterNoDftSOfdmDispatchKernel` | 90.4 | 75.0 % | regs 48（差 5.3） | 只差 5 个寄存器的形状，杠杆最便宜的样子 |
每图案匹配发射数 M = 13（7 + 2 + 2 + 2；一发 bench = 4 个 slot pattern）⇒ `--launch-count 34`（= 2M+8，同棒 116 最终态）`--launch-skip 0`。
指标（名字已在板上 `ncu --query-metrics` 里逐条核对存在）：
`gpu__time_duration.sum`、`sm__warps_active.avg.pct_of_peak_sustained_active`（实测占用 % of 48 warp）、`smsp__issue_active.avg.pct_of_peak_sustained_active`（发射端口忙度）、
以及 18 条 `smsp__average_warps_issue_stalled_<reason>_per_issue_active.ratio`（`selected`／`not_selected`／`math_pipe_throttle`／`long_scoreboard`／`short_scoreboard`／`wait`／`mio_throttle`／`lg_throttle`／`tex_throttle`／`barrier`／`membar`／`drain`／`dispatch_stall`／`no_instruction`／`branch_resolving`／`imc_miss`／`misc`／`sleeping`）。

## 2 判据（阈值现在就写死，跑完不许改）
- **C0 身份门**：bench `82f41c66`｜臂 d15 `51e544ff`+`c47c8edd`｜vectors 正本 `be50b5b7`（全图案档，只读）｜UUID 正查 index 6｜`numa_node=1`｜卡上无外来进程｜
  两把锁 `flock -n`（fd9 `/tmp/dev6.lock` + fd8 `/tmp/gpu6.flock`）｜`--clock-control none`（不锁频，与容量轮同）｜硬门不过不起跑。
- **C1 采集门**：四颗靶**每颗 ≥ 4 发**采样（丢 pattern 0 之后，即 `ID ≥ 13`）且 `sm__warps_active...pct` 与 `smsp__issue_active...` 两列**逐发非空**；
  形状自证 = raw 页 `Grid Size`/`Block Size` 对 `gridref_b116.txt`（`152b5773`）**越界 0**。
- **C2 时长可比门**：每颗靶本批 `gpu__time_duration.sum` 中位 ÷ 棒 116 同颗中位 ∈ **[0.85, 1.15]**；出带的靶**该靶读数作废**（口径不同，不进判读）。
- **C3 主判据（逐颗判，按顺序命中即停）**：记 `R = 实测占用 ÷ 理论占用`，首要停顿 = 去掉 `selected` 之后占比最大的一条。
  1. `smsp__issue_active ≥ 90 %` ⇒ 发射端口饱和 ⇒ 判**无效**（占用率搬不动它）；
  2. `R ≥ 0.90` ⇒ 理论并发已吃满 ⇒ 判**无效**；
  3. 首要停顿 ∈ {`not_selected`, `math_pipe_throttle`} ⇒ 判**无效**（有 warp 可发/算力在忙）；
  4. 首要停顿 ∈ 其余等待类 且 `R ≤ 0.70` ⇒ 判**有戏**（占用率类改动是候选，须另立臂 + C++ wrapper + 板级最小测试才准进 FFI）；
  5. 以上都不命中 ⇒ **灰带**，只分开报数不判。
- **C4 反向预言（命中就把话说死）**：
  (a) `fused_dl_rm_and_modulation` 命中 C3.1/C3.2/C3.3 任一条 ⇒ 池 A 头名作废，那一池从 1616.4 µs 降到 328.8 µs（own-work 的 8.8 %）⇒ **这条线降级为零头，当场停止**；
  (b) 四颗**全部**判"有戏" ⇒ 只许写"上限表"（各颗占用率提升上限 × 每图案 µs），**不许**写成"能省 128 µs"；
  (c) C1 没过 ⇒ 整批判废：不改阈值、不重跑第二发当判据；
  (d) 某靶 C2 出带 ⇒ 该靶作废，其余靶照判（作废这件事必须写在结果页最上面）。
- **C5 防孤儿（棒 118 第 10 条的修正第一次落地）**：靶进程 `setsid` 起独立进程组；看门狗到点写 `VOID_over_420s.txt` 并 `kill -TERM -PGID` → `kill -KILL -PGID`；
  **收尾除了杀看门狗子 shell，还要 `pkill -P` 掉它那份 `sleep` 并确认两把锁已放开**（棒 118 就是漏了这步，锁被 `sleep` 的 fd8/fd9 空握到 GTIME 到期）；
  组与组之间等 GPU#6 查不到残留计算进程才继续（CUPTI 独占，12-31 批次 #1 五组全灭的真实死因）。
- **C6 边界**：不锁频、不动配额/优先级、不碰冻结件与 vectors 正本、不写 `runs31/`、不停两支只读监测、`score_run.py` 零调用。

## 3 工装自检（0 判据，先于判读组）
`SMOKE=1` 打一发到 `smoke/`（核对器只扫 `gNN/` ⇒ 结构上进不了判据）：目标 = 证明这批指标名在 ncu 2025.3 上真能落进 CSV 的三列（实测占用／发射端口／停顿）都非空。
为什么必须先做：`ncu --metrics <名字> /bin/true` **不校验指标名**（板上实测：故意写一个假名字也只回 `No kernels were profiled`，rc=0）⇒ 名字对不对只有真打一发才知道。

## 4 批 #1（15:36:54Z→15:39:12Z，`rc=0`，34 发，看门狗未响）**判废**——原因写在下面，读数照印但不算判读
- **废因是判据自相矛盾，不是采集失败**：§1 把采样窗写成 `--launch-count 34`（照抄棒 116 的 `LC = 2M+8`），而 §2 的 C1 要求"每颗靶在**丢掉 pattern 0 之后**还有 ≥4 发"。
  本正则里 13 发/图案有 **6 发来自三颗"每图案只发 2 次"的 UL 核**，一发 bench 又只有 4 个 slot pattern（棒 116 §6 实测）⇒
  34 发只铺到 pattern 0/1/2 的前 8 发，丢 pattern 0 后剩 21 发 = 1.6 个图案 ⇒ 那三颗各只有 **2~3 发 < 4**，**C1 在我写下的这组参数下结构上不可能过**。
  登记为本棒自误第 11 条：抄来的配方参数没有按本批正则重新算一遍。
- 按 §2 C4(c) 的字面（"C1 没过 ⇒ 整批判废：不改阈值、不重跑第二发当判据"）：**本预登记到此为止，不重跑第二发。** 下一发要重新预登记，且必须把采样窗写成可满足 C1 的形式（全 4 个图案 = `4M` = 52 发；丢 pattern 0 后每颗 ≥6 发）。
- **已见读数照印（带污染声明）**：批 #1 里唯一过完 C1 的是 `fused_dl_rm_and_modulation`（14 发，C2 带内 1.001）——
  `实测占用 71.65 % / 理论 75.00 % ⇒ R = 0.955`、`smsp__issue_active = 68.76 %`、首要停顿 `wait 2.29(20 %)｜barrier 2.22(19 %)｜not_selected 1.82(16 %)` ⇒ 按 C3.2 是**无效**那一档。
  ⚠ **这个数已经被我看见过 ⇒ 它只能当旁证**：下一棒的归因必须连同这一条一起看，且**不许**拿它顶替批 #2 的判读；
  其余三颗靶本批**没有可用读数**（2~3 发，C1 未过）。
- 核对器两处**门的解析错**（阈值一字未改，都在批废之后修）：① raw 页 `Grid Size`/`Block Size` 是 `(x, y, z)`，第一版把 Grid 的第 2 个数当 block_x、又没把三个维度相乘 ⇒ 四颗靶全被误报"形状越界 1"（`gridref` 记的是总块数：`8208 = 152×54×1`）；
  ② 组目录匹配 `g0*` 把同名前缀的文件 `g01_metrics_raw.csv` 也当成了组目录。修完重跑核对器 ⇒ 形状越界 **0**，"作废"那一行只剩真作废的三颗。
  批 #1 的核对器输出原件 = `verdict_void_b120_batch1.txt`；驱动 = `run_occgap_b120.sh`（批 #1 用 `LCMULT=2`，`LC = 2M+8 = 34`）。
