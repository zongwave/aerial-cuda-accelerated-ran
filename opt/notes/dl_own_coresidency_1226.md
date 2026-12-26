# 把 §5.5.66 那句"最贵的两根槽贵在 own"再切一刀：own 里涨的是**核时长**，不是工作量

档案性质：**诊断件，不判分**（`DIAGNOSTIC_DO_NOT_SCORE`）。全部结论来自**已经入仓/已取档的旧档案**，
本件 **0 板窗、0 新采集、0 代码改动**。时间 2026-12-26 ~15:0x UTC，机器 `.30`（唯一 git/构建机）。

## 0 素材（两件，都是旧档）
| 素材 | 位置 | 身份 |
|---|---|---|
| D#6 诊断轮的 nsys 轨迹 `prof.sqlite` 78MB | 正本 `.31:runs31/zK50f13n_d6/`，取档快照 `.30:airan/RUN_ARCHIVE/d6f13nsys_1226/zK50f13n_d6/`；文本证据入仓 `silicraft:airan/evidence/patches1226/d6f13nsys_1226/` | 臂 F13（`libcuphy 81814e3a` + `libcuphy_ldpc fb83ddf9` + `bench 82f41c66`）、`K=50`、`.31` GPU#4 单卡、boost、4 帧 |
| F13 交付臂自己的 ncu 逐指令档案 | `ncu_f13base/raw.csv`（694 列 metric）+ 入仓件 `silicraft:airan/evidence/patches1226/f13attr_1226/rows_f13.json`（49,008 条静态指令 / 70,885,200 条已执行 warp 指令） | `fused_dl_rm_and_modulation<0>`，block (288,1,1)、grid (152,50,1)、**独占**稳态、`unmodified GPU clocks` |

工具四件（本件新增，都在 `opt/tools/`，只读档案）：
`dl_slot_kernel_diff_1226.py`（own 的逐核分解 + 位次相减）·
`dl_own_coresidency_1226.py`（形态同一性 + 共驻比例）·
`neighbor_press_1226.py`（整帧"谁在 DL 时间窗里跑"）·
`dlrm_mem_census_1226.py`（按 SASS 助记符的访存画像）。

## 1 事实 A：七根 DL 槽的**工作量逐位相同**（这条最值钱，先说）
`dl_own_coresidency_1226.py prof.sqlite` 的 A 段：五枚下行核在 **7 个位次的 (gridX/Y/Z, blockX, registersPerThread,
dynamicSharedMemory, localMemoryTotal) 取值集合大小全为 1**：

| 下行核 | 形态（七位次全同） |
|---|---|
| `crcDownlinkPdschCodeBlocksKernel` | (152,50,1) blk=128 r40 smem 2136+16 |
| `crcDownlinkPdschTransportBlockKernel` | (79,50,1) blk=128 r40 smem 128+0 |
| `ldpc_encode_in_bit_kernel` | (152,50,1) blk=64 r40 smem 1356+0 |
| `fused_dl_rm_and_modulation` | (152,50,1) blk=288 r54 smem 2252+1664 |
| `fused_dmrs` | (7,50,1) blk=256 r50 smem 0+256 |

⇒ **"槽 2/槽 7 活更多"这个解释被排除**：同一枚核、同一个 launch 形状、同一份数据规模。
所以 §5.5.66 那句"own med 322.5 / 325.2 比基线 308.6/309.2 贵 ~14µs"**只可能是核时长被抬高**，不是工作量。

## 2 事实 B：涨的那一点与"共驻"**同向**（`dl_own_coresidency_1226.py` B 段，跨帧中位，µs）
"共驻" = 该核自己的 duration 里，有多少微秒同时**有别链的真核在卡上跑**（区间交集）。
`gap` 类指标看不见这一段，因为那些时刻**本链确实有核在跑**。

| 位次（真实槽） | j0(0) | j1(1) | j2(2) | j3(6) | **j4(7)** | j5(8) | j6(9) |
|---|---|---|---|---|---|---|---|
| `fused_dl_rm_and_modulation` dur | 183.4 | 184.7 | 191.2 | 184.1 | **195.2** | 187.6 | 182.7 |
| 其中被别链覆盖 | 0.0 | 115.5 | **191.2（全共驻）** | 63.5 | **195.2（全共驻）** | 157.8 | 0.0 |
| Δdur vs 槽 0/1 基线 | −0.6 | +0.6 | **+7.1** | **+0.1** | **+11.1** | +3.5 | −1.4 |

读法：**几乎不共驻的 j3 只涨 0.1µs；全共驻的 j2/j4 涨 7.1 / 11.1µs**；半共驻的 j1/j5 涨 0.6 / 3.5µs。
另外四枚下行核同形但量级小（`crcTransportBlock` +1.2~+4.9、`ldpc_encode_in_bit` +1.9~+3.0、
`fused_dmrs` +2.1~+3.2、`crcCodeBlocks` −0.2~+1.4）⇒ **膨胀集中在那枚 183µs 的融合核上**，
其余核的膨胀是伴生的（它们本来也在全共驻窗口里）。

## 3 事实 C：邻居点名（`neighbor_press_1226.py`，每帧，µs）
| 核 | 每帧总时长 | 落在 DL 链窗口内 | 占自身 | launch 形状 |
|---|---|---|---|---|
| `fused_dl_rm_and_modulation` | 1307.2 | — | — | 152×50 / 288T r54 |
| **`eqMmseSoftDemapKernel`** | **791.4** | **591.4** | **75%** | 273×1×50 / **24×13=312T** r48 |
| `ldpc2_BG1_algo103_tb` | 404.7 | 213.4 | 53% | 1216 / 384T r168 |
| `windowedChEstPreNoDftSOfdm` | 154.9 | 105.9 | 68% | 69×4×50 / 48T r71 |
| `rsrpMeasKernel_v1` | 98.6 | 88.4 | 90% | 69×50 / 32T r44 |

⇒ 上行软解调是**整卡第二贵的核**，而且它 **75% 的寿命压在 DL 链窗口里**。

## 4 事实 D：独占之下这枚融合核**不是带宽受限**，也**没有 spill**（`ncu_f13base/raw.csv`）
`gpu__dram_throughput = 9.15%`（`dram__bytes.sum.per_second` 78.96 GB/s）、`lts__throughput = 10.9%`、
`l1tex__throughput = 63.3%`、`sm__inst_executed_pipe_lsu = 63.0%`、`sm__issue_active = 65.6%`、
`smsp__inst_executed_register_spilling = 0`、`derived__local_spilling_requests = 0`。
⇒ **"给下行融合核减 DRAM 字节"在独占口径下没有价格**； hottest unit 是 LSU/L1 与发射口。
⇒ 顺手判死一条猜想：板上 trace 里 `localMemoryTotal=94.9~120.6MB` **不是 spill**——
   每一枚核（包括只有 32 线程的 `delay_kernel_us`）都是 94.9MB，且 `localMemoryPerThread=0` ⇒ 那是驱动预留额度。

## 5 事实 E：指令形状——访存只占 3.7%，"向量化省 IO"没有体量（`dlrm_mem_census_1226.py`）
70,885,200 条已执行 warp 指令里：全局访存 `LDG/STG` **1.25%**、共享访存 `LDS/STS` **2.48%**；
整数 `IMAD/LOP3/LEA/SHF/IADD3` 族 **58.7%**、比较/选择 10.5%、`LOP3.LUT` 一项 10.1%、`LEA.HI` 7.8%。
全局访存内部：`LDG.E.64.CONSTANT` 615,600 条（69%）+ `LDG.E.U16/.U8` 等，**没有一条 128 位**——
但绝对量只有 0.87% 的指令 ⇒ 就算全部向量化，也动不了这枚核的时长。
⇒ 与 §F13 归因（建表 3.37% ≈ 查表 3.38%、扰码族 9.02%）合起来：**指令数这一维在 K=50 之上确实没有余量**。

## 6 事实 F：争用的物理来源更像**寄存器堆超额订阅**，不是显存带宽
按 launch 资源表算每 SM 能驻留几块（Ada/CC 8.9：65,536 regs/SM、1,536 thr/SM、24 blk/SM、100KB smem/SM）：

| 核 | 每块寄存器需求 | blk/SM 由谁限 | 线程槽占用 |
|---|---|---|---|
| `fused_dl_rm_and_modulation` | 288×54 = 15,552 | 寄存器 ⇒ **4 块** | 1,152/1,536 = **75%** |
| `eqMmseSoftDemapKernel` | 312×48 = 14,976 | 寄存器 ⇒ **4 块** | 1,248/1,536 = **81%** |
| `ldpc2_BG1_algo103_tb` | 384×168 = 64,512 | 寄存器 ⇒ **1 块** | 384/1,536 = 25%（与已判死的"ALGO103 占用率"一致） |

下行融合核 + 上行软解调**各自都要 4 块/SM**，两份满配合计 2×60K+ 寄存器 > 65,536 ⇒
**并发时谁都拿不到自己的满配**，只能交替驻留 ⇒ 双方时长互抬（与事实 B 的方向一致）。
这条同时解释了"为什么只有全共驻的位次涨"。

## 7 结论与边界（写给下一棒，别越界）
1. **对 §5.5.66 的修正是推论，不是数字**：那句"最贵的两根槽贵在 own 不在 gap"在数字上成立，
   但 own 里涨的 **~14µs 是核时长膨胀**，来源是同卡邻居，**不是自有工作量**。
   ⇒ "排程/争用"这一维**没有被 §5.5.66 关闭**，它只是换了形状：从"槽 6 迟到/被交接卡住"（已否证）
   变成"下行融合核与上行软解调并发时的时长互抬"（本件新证）。
2. **抓手体量**：最坏位次 j4/槽 7 **+11.1µs**。量级正好够把 F13@K=50 在册六发从 5/6 拉回 6/6
   （越线那一发只差 **4.9µs**），但**这不构成 K=51 的空间**，也不构成"买回 20µs"（那个靶子已撤销）。
3. **还剩两族可动的**：(i) 降 DL 融合核 / 上行软解调的**每线程寄存器**（4 blk/SM → 5，让两份满配能同时驻留）；
   (ii) 缩小两者的**重叠窗口**。已判死的 green-context 配额、降上行优先级、帧相位重排、ALGO103 占用率
   **不在**这两族里，不许借本件重开。
4. (i) 族**有 bit-exact 的余地**（改的是 `__launch_bounds__` / 编译期寄存器预算及其引起的分配重排，
   不改任何一次算术运算），但**离线只能验静态资源表**；位级 golden 与同臂容量轮必须上板 ⇒ **需要用户授权板窗**。
5. **限制**：① **n=4 帧**且带 nsys 插桩 ⇒ 只读同轮内相对量，绝对 µs 不与他轮混算；
   ② 事实 D/E 来自**独占**的 ncu 稳态，"不是带宽受限"**只对独占成立**，并发下的带宽争用没有被它排除；
   ③ 共驻是区间交集，包含"本来就该重叠"的设计意图 ⇒ 它说明"在一起跑"，不自动说明"该拆开"；
   ④ 本件**不判分**、**不改判定链**、**不动预算/门槛/样本数**；交付档仍是 **K=49 boost + 臂 F13**，
   升 K=50 / 换臂 C69 / 豁免 P5 = **用户裁定**；照旧**不得声称 CI 通过**。

## 8 离线定价（12-26 ~15:2x UTC，0 板窗 / 0 板端进程）：家族 (i) 的账本
**方法（可复现，不需要上板）**：取 12-22 构建目录里这个 TU 的**真实编译命令**
（`~/wzong/workspace/airan/build-1222/compile_commands.json` 里 `cuphy_ldpc` 目标那条，含 `--options-file`、
全部 `-D`、`--generate-code arch=compute_89,code=[sm_89]`、`-O3 -DNDEBUG`、`-Werror all-warnings`），
只把源文件换成"同目录副本 + 改第 48/49 行那两个 `constexpr`"，再追加 `-Xptxas -v -c -o /dev/null`。
⇒ 编译器 / 架构 / 宏与板上交付臂同源；**寄存器数与 spill 是静态可判定的**，本来就不该花板窗去问。
（`__launch_bounds__` 在 `dl_rate_matching.cu:1922` 就是引用这两个常量，所以改常量 = 改 launch bounds。）

| 形状 `__launch_bounds__(threads, blocks/SM)` | 每线程 regs | spill store/load | 每块 regs（按 256/warp 粒度） | 线程槽 | 判定 |
|---|---|---|---|---|---|
| (288, 4) ＝ **板上 F13 基线** | 54 | **0 / 0** | 9×1,792 = 16,128 | 1,152/1,536 = 75% | 参照（stack frame 160B） |
| (288, 5) | **40** | **142 B / 170 B** | 9×1,280 = 11,520 | 1,440 = 94% | **判死**：多驻留一块的代价是每线程 142B 走 local |
| (288, 6) | — | — | — | 1,728 > 1,536 | **非法**：`ptxas error: threads per SM ... out of range`（`.minnctapersm` 被忽略） |
| **(256, 5)** | **48** | **0 / 0** | 8×1,536 = 12,288 | 1,280 = **83%** | **唯一零 spill 的多驻留形状** |
| (224, 5) | 54 | 0 / 0 | 7×1,792 = 12,544 | 1,120 = **73%** | 零 spill，但线程槽**低于基线** ⇒ 没有收益动机 |

1. **"直接把 blocks/SM 从 4 调到 5" 这个形状判死**：54 → 40 一定要 spill（142B store / 170B load 每线程）。
   §6 的争用假说是"少占寄存器好让两份满配同驻"，而 spill 把寄存器压力**换成 local（L2/DRAM）访存**；
   我们手上只有 **4.9µs** 的缺口，方向未知甚至可能为负 ⇒ **不配占用板窗**。
   （§5 量过：这枚核独占时 DRAM 只 9.15%、访存指令只 3.7%，也就是说它**过去没在流 local**，开 spill 是**净新增流量**。）
2. **但家族 (i) 没有被关掉**——**(256, 5) 是零 spill 的**：ptxas 自己把 54 压到 48 且一次 spill 都没有，
   于是每块寄存器占用 16,128 → 12,288（**−24%**）、线程槽 75% → **83%**、每 SM 可驻留 4 块 → 5 块（粒度更细 ⇒ 尾部量化更粗的问题更轻）。
   这是**目前唯一"不需要 spill 就能多驻留"**的形状。
3. **bit-exact 的离线可辩护性（审计，不等于验证）**：体内 3 处 `atomicOr(&dl_rm_shmem[...], ...)`
   是可交换/可结合的按位或，与"哪个线程做哪一笔"无关；两处 `__syncthreads()` 都在**与 `threadIdx` 无关的一致作用域**；
   遍历全是 `for (i = threadIdx.x; i < N; i += blockDim.x)` 的元素级循环（无跨元素归约）；
   动态共享内存大小由数据量（scrambling / layer-mapping 元素数）决定，**与线程数无关**
   ⇒ 换 blockDim 只改"谁算这个元素"，不改"这个元素怎么算"。**但审计意见不算数，位级 golden 必须上板。**
4. **实现注意（别顺手动坏别的配置）**：`NUM_FUSED_DL_RM_GENERIC_THREADS` 同时被**非融合路径**的
   `dl_rate_matching`（72 regs）当 blockDim 用（第 3343 行）⇒ 候选应当**只给融合核另起一个常量**，
   不要把未走融合路径的那条一起改了。另：`fused_post_rm_scrambling` 的 `__launch_bounds__(288, 4)` 是**字面量**，
   与本候选无关，若要动它是另一件事。
5. **不许夸大**：这一族瞄准的只是 §2/§7 那个最坏位次 **+11.1µs**，目标只是"把 F13@K=50 的 5/6 拉成 6/6 并把余量抬到
   15µs 门槛之上"，**不构成 K=51/K=52 的空间**。能不能兑现，**只有板测能答**（逐位 golden + 同臂 6 轮容量）⇒ **需用户授权一次板窗**。
6. **本棒的自纠（写给下一棒的工具纪律）**：第一版探针脚本漏了"把命令里的源文件替换成探针文件"这一步，
   于是**静默重编了基线**，报告出来的 54 regs/0 spill 与基线一模一样——暴露它的唯一线索是
   **两枚核的 `Compile time` 与基线相同到小数点后一位**。⇒ **探针必须自证编译的是探针文件**：
   先 `diff` 出改动、再从日志里确认被编译的路径、并比对 compile time 是否与基线雷同。
   另两条照旧：`-maxrregcount` 对本 TU 无效（`Overriding global maxrregcount 45 with entry-specific value 56`）；
   后台跑必须 `setsid nohup … </dev/null &`。

### 8.1 原始 `ptxas -v` 摘录（`fused_dl_rm_and_modulation<false>`，sm_89；`<true>` 变体同值）
```
基线 __launch_bounds__(288, 4)   : 160 bytes stack frame, 0 spill stores, 0 spill loads
                                   Used 54 registers, 1 barrier, 1664 bytes smem   Compile time 13687.050 ms
探针 __launch_bounds__(288, 5)   : 176 bytes stack frame, 142 spill stores, 170 spill loads
                                   Used 40 registers, 1 barrier, 1664 bytes smem   Compile time 15637.355 ms
探针 __launch_bounds__(288, 6)   : ptxas error: Value of threads per SM for entry
                                   _Z26fused_dl_rm_and_modulationILb{0,1}EEvP19dlRateMatchingDescr
                                   is out of range. .minnctapersm will be ignored  ->  rc=255
探针 (threads,blocks) = (256, 5) : 160 bytes stack frame, 0 spill stores, 0 spill loads
                                   Used 48 registers, 1 barrier, 1664 bytes smem   Compile time 13455.325 ms
探针 (threads,blocks) = (224, 5) : 160 bytes stack frame, 0 spill stores, 0 spill loads
                                   Used 54 registers, 1 barrier, 1664 bytes smem   Compile time 13565.191 ms
```
（日志落盘在跑分机构建目录之外：`/tmp/frag/lbprobe/{b5,b6,b_t224,b_t256}.log`，一次性不落仓；
上面五行是**逐字摘出**，`<true>`（带预编码）变体与 `<false>` 在四档上的 regs/spill **完全同值**。）
