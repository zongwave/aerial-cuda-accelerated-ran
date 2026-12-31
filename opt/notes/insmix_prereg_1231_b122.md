# 棒 122 预登记（写于读数之前）：两颗最热的核现在是被**指令**顶住，还是被**延迟**顶住？（一发 ncu 序列化，DIAGNOSTIC 不判分）

> **口径横幅**：单张 L20（GPU#6，只认 UUID `GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec`）｜不改精度｜不改 CMCC 冻结配置｜不动时钟／不动 SM 配额／不动流优先级｜
> **DIAGNOSTIC：ncu 序列化独占 ⇒ 墙钟与容量轮不可比；不判分、不写 `runs31/`、不产生轮形状 ⇒ 不进任何交付分母、不产交付 PASS、臂表与交付档一字未动**
> （判定权唯一 = 板上 `tools/score_run.py` = `31797b94`，本批一次都不调用；升 K／换臂 C69／登记 D15 = 用户裁定，清单 G11，本批不碰）。

## 0 立项依据（全部来自 0 板窗的离线清点与在册档案；**不是**本批读数）
棒 121 把"占用率/并发"这条线判死之后，`opt/notes/occgap_result_1231_b121.md` §5 留下的唯一出路是**真减活**。本棒先把"减指令算不算减活"这一格量出来。

**静态 SASS 清点（新做，0 板窗，可复算）**：工装 `optwork/pusch_dlsass_1231_b122/sass_census_b122.py`，输入 = 板上 D15 两枚库（`51e544ff`／`c47c8edd`）的 `cuobjdump -sass` 转储，按函数切段数操作码：
| 对象（交付档实跑的那枚特化） | 静态指令总数 | 整数类 | 浮点类 | 访存 | 值得注意 |
| --- | --- | --- | --- | --- | --- |
| `eqMmseSoftDemapKernel<float,__half,__half,float,4,16383,false>` | 35,776 | **61.0 %** | 2.1 % | 5.4 % | `MUFU.RCP` 445＋`I2F.U32.RP` 440＋`F2I.*` 440 ⇒ **440 处"按运行时除数的整数除法"**；REG 48／SHARED 8784（= 候选 3 的 `__maxnreg__(48)` 落地形态） |
| `fused_dl_rm_and_modulation<0>` | 49,240 | **54.5 %** | 1.2 % | 5.7 % | 位操作 `RMT`+`PRMT`+`OPC` 3,395 条；REG 56 且 **STACK 160（有栈溢出）**／SHARED 3712 |
**在册档案已排除的别的解释**：棒 121 ⇒ 实测并发已贴理论占用（R = 0.955／0.949）；棒 116 ⇒ `R_bw = 0.199` 不是带宽墙；棒 119 ⇒ `eqMmseSoftDemap` 每点 DRAM 22.8 B ≈ 它自己的访存下限（LLR 写 6×2 B + 4 副天线读摊两层 ≈ 8 B）**字节数这一侧没有肉**。
⇒ 唯一没量过的可能就是**指令本身太多**（索引/取整数学，不是算术）。但**静态占比会因分支铺开虚高**，所以必须先测动态画像才准立项。本批只回答这一个问题。

## 1 靶单、采样窗与可满足性自证
| 靶 | 每图案 µs（棒 116 序列化） | 每图案发射数 | 为什么是它 |
| --- | --- | --- | --- |
| `eqMmseSoftDemapKernel` | 496.9 | 2 | UL 单颗最贵（= UL own-work 38.2 %）；静态 61 % 整数 + 440 处运行时除法 ⇒ 候选 17（按调制阶数特化把除法换成常量除/移位）的对象 |
| `fused_dl_rm_and_modulation` | 1287.6 | 7 | 全场最贵的一颗（own-work 34.4 %）；静态 54.5 % 整数且 STACK 160 ⇒ 同一问法的对照位 |

每图案匹配发射数 **M = 9**（2 + 7；一发 bench = 4 个 slot pattern，棒 116 §6 实测）⇒ **`--launch-count 27`（= `3M`）`--launch-skip 0`**，覆盖 pattern 0/1/2。
**可满足性自证（把棒 120 自误第 11 条的反面检查写死在这里）**：丢掉 pattern 0（`ID < 9`）之后 ⇒ `eqMmseSoftDemapKernel` 剩 **4** 发、`fused_dl_rm_and_modulation` 剩 **14** 发 ⇒ 与 §2 C1 的"每颗 ≥4 发"**同时成立**；预算 27 发 × 3~4 s ≈ 100~110 s（棒 121 实测 21 指标 3.75 s/发）。
指标 17 条（名字先列死，SMOKE 验真）：`gpu__time_duration.sum`、`sm__sass_inst_executed.sum`、
`sm__sass_thread_inst_executed_op_{integer,memory,control,bit,conversion,uniform,misc,fp32,inter_thread_communication}_pred_on.sum`（9 条类别）、
`sm__inst_executed_pipe_{alu,fma,lsu,uniform}.avg.pct_of_peak_sustained_active`（4 条 pipe）、
`sm__warps_active.avg.pct_of_peak_sustained_active`、`smsp__issue_active.avg.pct_of_peak_sustained_active`（这两条与棒 121 同口径，用来把两批读数串起来）。

## 2 判据（阈值现在就写死，跑完不许改；C0／C6 与棒 121 一字不改）
- **C0 身份门**：bench `82f41c66`｜臂 d15 `51e544ff`+`c47c8edd`｜vectors 正本 `be50b5b7`（全图案档，只读）｜UUID 正查 index 6｜`numa_node=1`｜卡上无外来进程｜
  两把锁 `flock -n`（fd9 `/tmp/dev6.lock` + fd8 `/tmp/gpu6.flock`）｜`--clock-control none`（不锁频，与容量轮同）｜硬门不过不起跑。
- **C1 采集门**：两颗靶**每颗 ≥ 4 发**采样（丢 pattern 0 之后，即 `ID ≥ 9`）且 17 列**逐发非空**；形状自证 = raw 页 `Grid Size`/`Block Size` 对 `gridref_b116.txt`（`152b5773`）**越界 0**。
- **C2 时长可比门**：每颗靶本批 `gpu__time_duration.sum` 中位 ÷ 棒 116 同颗中位 ∈ **[0.85, 1.15]**；出带的靶该靶作废。
- **C3 主判据（逐颗判）**：记 `pipe_max = max(ALU, FMA, LSU, UNI)` 的 `pct_of_peak_sustained_active` 中位。
  1. `pipe_max ≥ 80 %` ⇒ 这条 pipe 是约束 ⇒ **减指令直接换时间**（候选 17 可立项，折算只许用"该 pipe 上被抹掉的指令占比"这一个口径）；
  2. `pipe_max < 65 %` ⇒ 没有任何 pipe 顶住 ⇒ 与棒 121 的"并发贴理论 + `long_scoreboard` 主导"同型 ⇒ **判延迟墙，减指令不直接换时间**，候选 17 判死；
  3. 落在 `[65, 80)` ⇒ **灰带**，只分开报数不判。
- **C4 反向预言（命中就把话说死）**：
  (a) `eqMmseSoftDemapKernel` 的**动态**整数类占比 `< 25 %`（thread 指令口径）⇒ 静态那 61 % 是分支铺开造成的假象 ⇒ **"运行时整数除法"这一族候选当场判死，不许再为它买窗**；
  (b) `UNI ≥ 80 %` 且 `ALU < 50 %` ⇒ 索引数学走在 1/4 速率的 uniform datapath 上 ⇒ 每省一条的汇率是 ALU 的 4 倍 ⇒ 候选优先级**上调**（但仍要另立臂 + C++ wrapper + 板级最小测试）；
  (c) C1 没过 ⇒ 整批判废，且**这条线永久停止，承诺不再为它买板窗**；
  (d) 某靶 C2 出带 ⇒ 该靶作废、其余照判，作废这件事写在结果页最上面。
- **C5 防孤儿**：靶进程 `setsid` 起独立进程组；看门狗 `GTIME=300` 到点写 `VOID_over_300s.txt` 并 `kill -TERM/-KILL -PGID`；收尾 `pkill -P` + `pkill -f "sleep $GTIME$"` 并确认两把锁放开；组间等 GPU#6 无残留计算进程。
- **C6 边界**：不锁频、不动配额／优先级、不碰冻结件与 vectors 正本、不写 `runs31/`、不停两支只读监测、`score_run.py` 零调用。

## 3 工装自检（0 判据，先于判读组）
`SMOKE=1` 先打一发到 `smoke/`（核对器只扫 `gNN/` ⇒ 结构上进不了判据）。**本批必须先跑**，理由与棒 121 恰好相反：本批引入 13 条新指标名，而 `ncu --metrics <名字> /bin/true` 不校验名字（棒 120 §3 实测），只有真打一发才验得出。

## 4 停止规则
本批之后这条线只有三种收法：C3.1 命中 ⇒ 登记候选 17 与其折算上限，**开工属 kernel 改动，须另立臂 + C++ wrapper 编译 + 板级最小测试，不在本批授权内**；C3.2 命中 ⇒ 判死；C1/C4(c) 命中 ⇒ 永久停止。读数之后不改阈值、不改 C1 发数、不为同一问题买第二发。

## 5 勘正（**写于任何新读数之前**；本批 C0~C6 与四个阈值一字未动，判定不受影响）
- **§0 那张静态表的"访存"列低估了**：清点器 `optwork/pusch_dlsass_1231_b122/sass_census_b122.py` 的访存名单里只有 `STG`，**漏了 generic store（SASS 里写作 `ST.E*`）** ⇒ 这些条落进了"其他"。
  修正后的正确值（工装 `optwork/pusch_memwidth_1231_b123/sass_width_b123.py`，同一份输入可复算）：`eqMmseSoftDemapKernel` 访存 **2,073 条 = 5.8 %**（原印 5.4 %）｜`fused_dl_rm_and_modulation<0>` 访存 **2,961 条 = 6.0 %**（原印 5.7 %）。同一次复算还看到 `fused_dl` 里有 **129 条 shared 原子**（`ATOMS.CAST.SPIN` 117 + `ATOMS.OR` 12），已另立一页 `opt/notes/dlatom_offline_1231_b123.md`。
- **为什么不改判**：本页 §2 的 C1/C2/C3/C4 全部只吃 **ncu 的动态列**（`gpu__time_duration.sum`、`sm__sass_thread_inst_executed_op_*`、`sm__inst_executed_pipe_*`），静态那一列只是 §0 的立项依据 ⇒ 棒 122 的判定（一颗延迟墙、一颗灰带）与 `verdict_out_b122.txt` 的每个数**一个字都不受影响**，也不重跑。
- 登记为本会话**自误第 14 条**：与第 12/13 条同族——**工装的口径本身也要过一遍对账**（这次是操作码分类表少了一项，而且是"写"侧那一半）。
