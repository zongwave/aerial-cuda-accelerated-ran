# 棒 121 预登记（写于读数之前）：占用率这条线的最后一次采集——采样窗铺满全部 4 个图案（一发 ncu 序列化，DIAGNOSTIC 不判分）

> **口径横幅**：单张 L20（GPU#6，只认 UUID `GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec`）｜不改精度｜不改 CMCC 冻结配置｜不动时钟／不动 SM 配额／不动流优先级｜
> **DIAGNOSTIC：ncu 序列化独占 ⇒ 墙钟与容量轮不可比；不判分、不写 `runs31/`、不产生轮形状 ⇒ 不进任何交付分母、不产交付 PASS、臂表与交付档一字未动**
> （判定权唯一 = 板上 `tools/score_run.py` = `31797b94`，本批一次都不调用；升 K／换臂 C69／登记 D15 = 用户裁定，清单 G11，本批不碰）。

## 0 污染声明（写于判据之前）
- 头名 `fused_dl_rm_and_modulation` 的实测占用**已经被我看见过**：棒 120 批 #1 留下 `R = 0.955`（实测 71.65 %／理论 75 %）、`smsp__issue_active = 68.76 %`、首要停顿 `wait｜barrier`（`opt/notes/occgap_result_1231_b120.md` §3，14 发）。
- 因此本批的身份是**混合的**：对头名是**复验**，对另外三颗 UL 核是**首测**（它们上一批各只有 2~3 发，没拿到判据级读数）。结果页必须把这两件事分开陈述，不许合并成一句话。
- **不许**拿棒 120 那条旁证顶替本批判读；也不许因为"预期它会无效"就少印读数。

## 1 靶单与采样窗（相对棒 120 只改这一节）
| 靶 | 每图案 µs（棒 116 序列化） | 理论占用 | 封顶 | 为什么要它 |
| --- | --- | --- | --- | --- |
| `fused_dl_rm_and_modulation` | 1287.6 | 75.0 % | regs 56（差 10.5） | 池 A 头名；它一倒整个"占用率杠杆"这一格塌一半 |
| `eqMmseSoftDemapKernel` | 496.9 | 83.3 % | **块线程数取整**（312 线程 = 10 warp，第 5 块要 50 warp > 48） | 对照组：理论值本就顶不到 100 %，看真并发贴不贴得到 83.3 % |
| `windowedChEstPreNoDftSOfdmKernel` | 97.4 | 58.3 % | regs 71（差 14.1） | 全场最"像等内存"的一颗（dram 8.7 %／sm 38.4 %） |
| `chEstFilterNoDftSOfdmDispatchKernel` | 90.4 | 75.0 % | regs 48（差 5.3） | 只差 5 个寄存器的形状，杠杆最便宜的样子 |

每图案匹配发射数 M = 13（7 + 2 + 2 + 2；一发 bench = 4 个 slot pattern）⇒ **`--launch-count 52`（= `4M`）`--launch-skip 0`**。
**为什么这次是 `4M` 而不是棒 116／棒 120 的 `2M+8`**：三颗 UL 核每图案只发 2 次，采样窗必须真的覆盖到第 4 个图案才可能有足量样本；`2M+8 = 34` 只铺到 1.6 个图案 ⇒ 那三颗各剩 2~3 发（= 棒 120 登记的自误第 11 条，其 C1 在那组参数下结构上不可能过）。
按 `4M = 52` 铺满 4 个图案 ⇒ 丢掉 pattern 0（`ID < 13`）之后：头名 **21 发**、三颗 UL 各 **6 发**。
指标（名字已在板上 `ncu --query-metrics` 里逐条核对存在）：
`gpu__time_duration.sum`、`sm__warps_active.avg.pct_of_peak_sustained_active`（实测占用 % of 48 warp）、`smsp__issue_active.avg.pct_of_peak_sustained_active`（发射端口忙度）、
以及 18 条 `smsp__average_warps_issue_stalled_<reason>_per_issue_active.ratio`（`selected`／`not_selected`／`math_pipe_throttle`／`long_scoreboard`／`short_scoreboard`／`wait`／`mio_throttle`／`lg_throttle`／`tex_throttle`／`barrier`／`membar`／`drain`／`dispatch_stall`／`no_instruction`／`branch_resolving`／`imc_miss`／`misc`／`sleeping`）。

## 2 判据（阈值现在就写死，跑完不许改；C0／C2／C3／C5／C6 与棒 120 一字不改，只有 C1 的发数下限按 §1 的新采样窗重算）
- **C0 身份门**：bench `82f41c66`｜臂 d15 `51e544ff`+`c47c8edd`｜vectors 正本 `be50b5b7`（全图案档，只读）｜UUID 正查 index 6｜`numa_node=1`｜卡上无外来进程｜
  两把锁 `flock -n`（fd9 `/tmp/dev6.lock` + fd8 `/tmp/gpu6.flock`）｜`--clock-control none`（不锁频，与容量轮同）｜硬门不过不起跑。
- **C1 采集门（本批唯一改动）**：四颗靶**每颗 ≥ 6 发**采样（丢 pattern 0 之后，即 `ID ≥ 13`）且 `sm__warps_active...pct` 与 `smsp__issue_active...` 两列**逐发非空**；
  形状自证 = raw 页 `Grid Size`/`Block Size` 对 `gridref_b116.txt`（`152b5773`）**越界 0**。
- **C2 时长可比门**：每颗靶本批 `gpu__time_duration.sum` 中位 ÷ 棒 116 同颗中位 ∈ **[0.85, 1.15]**；出带的靶**该靶读数作废**（口径不同，不进判读）。
- **C3 主判据（逐颗判，按顺序命中即停）**：记 `R = 实测占用 ÷ 理论占用`，首要停顿 = 去掉 `selected` 之后占比最大的一条。
  1. `smsp__issue_active ≥ 90 %` ⇒ 发射端口饱和 ⇒ 判**无效**（占用率搬不动它）；
  2. `R ≥ 0.90` ⇒ 理论并发已吃满 ⇒ 判**无效**；
  3. 首要停顿 ∈ {`not_selected`, `math_pipe_throttle`} ⇒ 判**无效**（有 warp 可发／算力在忙）；
  4. 首要停顿 ∈ 其余等待类 且 `R ≤ 0.70` ⇒ 判**有戏**（占用率类改动是候选，须另立臂 + C++ wrapper + 板级最小测试才准进 FFI）；
  5. 以上都不命中 ⇒ **灰带**，只分开报数不判。
- **C4 反向预言（命中就把话说死）**：
  (a) 头名再判**无效**且与棒 120 旁证同号 ⇒ 池 A 从 1616.4 µs 改按 **328.8 µs** 计（own-work 3741.8 µs 的 8.8 %，额度下沿 128 µs 是它的 2.6 倍）⇒ **占用率这条线当场停止**；
  (b) 头名判**有戏**或**灰带**（即与旁证 `R = 0.955` 矛盾）⇒ 以本批读数为准，但矛盾必须写在结果页最上面，且**不许据此开工**（要第三发，另起预登记）；
      同一句的另一半：即使四颗**全部**判"有戏"，也只许写"上限表"（各颗占用率提升上限 × 每图案 µs），**不许**写成"能省 128 µs"；
  (c) C1 这次**再过不去** ⇒ **这条线永久停止，承诺不再为它买板窗**（连续两批在同一格上采不到东西，说明工装撑不起这个问题）；
  (d) 某靶 C2 出带 ⇒ 该靶作废、其余靶照判，且**作废这件事必须写在结果页最上面**。
- **C5 防孤儿（棒 118 第 10 条的修正，已在棒 120 驱动里落地）**：靶进程 `setsid` 起独立进程组；看门狗到点写 `VOID_over_420s.txt` 并 `kill -TERM -PGID` → `kill -KILL -PGID`；
  收尾除了杀看门狗子 shell，还要 `pkill` 掉它那份 `sleep` 并确认两把锁已放开；组间等 GPU#6 查不到残留计算进程才继续（CUPTI 独占）。
- **C6 边界**：不锁频、不动配额／优先级、不碰冻结件与 vectors 正本、不写 `runs31/`、不停两支只读监测、`score_run.py` 零调用。

## 3 工装自检（0 判据）与"这一批为什么不重跑 SMOKE"
棒 120 的 `SMOKE=1` 那一发（15:33Z，12 发 `rc=0`，48 s）已经把三件事证完：指标名在 ncu 2025.3 上真能落进 CSV；实测占用／发射端口／停顿三列非空；驱动本身两处缺陷（相对 `$0`、`set -u` 下 `LD_LIBRARY_PATH` unbound ⇒ `rc=127`）已修好。
随后判读组 34 发又跑通一次（`rc=0`，看门狗未响，两列非空）。**本批相对棒 120 判读组只改 `LCMULT` 与输出目录，没有新指标名、没有新 argv** ⇒ 重跑 smoke 只是多买 48 s 板窗，不增加任何自证 ⇒ 本批不重跑。
核对器 `occgap_verdict_b121.py` = `f1f8d169`（相对棒 120 只改 `MIN_N` 4→6 与 C4(a)/(c) 措辞，`BAND`／`R_HI`／`R_LO`／`HARD` 四个阈值一字未动）；驱动 `run_occgap_b121.sh` = `df9fe6d6`（`LCMULT` 缺省 4 ⇒ `LC = 52`）。两者都写于读数之前。

## 4 停止规则
本批是这条线的**最后一发**：无论判出哪一档都就此收口——(a) 命中就停止；(c) 命中就永久停止；判出"有戏"也只登记候选与上限表，**不在此页开工**（要另立臂 + C++ wrapper + 板级最小测试，且属 kernel 改动，不在本批授权内）。
读数之后不改阈值、不改 C1 发数下限、不为同一问题买第三发（除非 C4(b) 逼出的那发第三验证，且要另起预登记）。
