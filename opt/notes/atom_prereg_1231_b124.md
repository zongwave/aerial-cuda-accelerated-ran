# 棒 124 预登记（写于读数之前）：灰带那颗 LSU 73.9 % 里，**共享内存原子到底占多少**？（一发 ncu 序列化，DIAGNOSTIC 不判分）

> **口径横幅**：单张 L20（GPU#6，只认 UUID `GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec`）｜不改精度｜不改 CMCC 冻结配置｜不动时钟／不动 SM 配额／不动流优先级｜
> **DIAGNOSTIC：ncu 序列化独占 ⇒ 墙钟与容量轮不可比；不判分、不写 `runs31/`、不产生轮形状 ⇒ 不进任何交付分母、不产交付 PASS、臂表与交付档一字未动**
> （判定权唯一 = 板上 `tools/score_run.py` = `31797b94`，本批一次都不调用；升 K／换臂 C69／登记 D15 = 用户裁定，清单 G11，本批不碰）。

## 0 立项依据（全部来自在册档案与 0 板窗静态清点；**不是**本批读数）
- 棒 122（`opt/notes/insmix_result_1231_b122.md`）：`fused_dl_rm_and_modulation<0>` 最忙 pipe = **LSU 73.9 %** 落 `[65,80)` 灰带 ⇒ 按 C3.3 **不判**；该页 §5.2 明确写了"要动它属**换问题**（数据布局/搬运次数），不属指令数问题"，本页问的就是那个新问题。
- 棒 123（`opt/notes/dlatom_offline_1231_b123.md`）：同一枚特化的静态访存 2,961 条里有 **129 条 shared 原子**（`ATOMS.CAST.SPIN` 117 + `ATOMS.OR` 12），源码同处厂家原话 `// not optimal - todo`（`dl_rate_matching.cu:2208` 逐位 `atomicOr`）与 `TODO ... all modulation orders`；免原子的 `..._fast` 支要求 `precoding != 0` ⇒ 交付档（`precoding == 0`）拿不到。
- 已排除的别的解释：棒 116 `R_bw = 0.199`（不是 DRAM 带宽墙）＋这颗自身 DRAM 只有 9.8 %；棒 121 实测并发 `R = 0.955`（并发已贴理论占用）；棒 122 动态整数 69.2 % 但没有 pipe 顶住（不是"整数指令条数"问题）。
⇒ 唯一没量过的：**共享内存原子占掉多少 LSU 工位**。静态 129 条只证明"编进去了"，不证明交付路径在跑它 —— 这一发就回答这一句。

## 1 靶单、采样窗与可满足性自证
| 项 | 值 |
| --- | --- |
| 靶 | **只一颗** `fused_dl_rm_and_modulation<0>`（全场最贵：1287.6 µs/图案 = own-work 34.4 %；`grid 152×54×1`，`block 288`） |
| 每图案匹配发射数 M | **7**（= 1287.6 ÷ 183.9，棒 116/121/122 同口径；一发 bench = 4 个 slot pattern） |
| 采样窗 | `--launch-count 21`（= `3M`）`--launch-skip 0` ⇒ 铺 pattern 0/1/2；丢 pattern 0（`ID < 7`）后剩 **14 发** ⇒ 与 C1 的"≥4 发"同时成立；预算 21 发 × ≈4 s ≈ 90~110 s |
| 指标（**18 条 = 5 条新名 + 13 条与棒 122 同口径**，名字先列死，SMOKE 验真） | 新：`smsp__sass_inst_executed_op_shared_atom.sum`、`smsp__sass_inst_executed_op_shared.sum`、`smsp__inst_executed_pipe_lsu.sum`、`l1tex__data_pipe_lsu_wavefronts_mem_shared.sum`、`l1tex__data_pipe_lsu_wavefronts_mem_shared_op_atom.sum`；沿用：`gpu__time_duration.sum`、`sm__sass_inst_executed.sum`、`sm__sass_thread_inst_executed_op_{integer,memory,control,bit,conversion,uniform,misc,fp32,inter_thread_communication}_pred_on.sum`、`sm__inst_executed_pipe_{alu,fma,lsu,uniform}.avg.pct_of_peak_sustained_active`、`sm__warps_active.avg.pct_of_peak_sustained_active`、`smsp__issue_active.avg.pct_of_peak_sustained_active` |
| 名字核对 | 五条新名逐条在板上 `ncu --query-metrics` 缓存（`/tmp/qm_b120.txt`）里查到：`smsp__sass_inst_executed_op_shared_atom`（`ATOMS ATOM`）／`smsp__sass_inst_executed_op_shared`（`LDS, LD, STS, ST, ATOMS, ATOM, LDSM`）／`smsp__inst_executed_pipe_lsu`／`l1tex__data_pipe_lsu_wavefronts_mem_shared{,_op_atom}`；**因 `ncu --metrics <假名> /bin/true` 不校验名字，§3 的 SMOKE 必跑** |

**分母口径（不许混单位，先把话写死）**：原子与 LSU 的三条新计数都是 **warp 指令/波前**口径，所以比率高一律以 `sm__sass_inst_executed.sum`（warp 指令总数）为分母；`sm__sass_thread_inst_executed_op_*` 那九条是**线程**口径，只用于棒 122 已印的类别占比，**不许拿原子去比线程分母**。

## 2 判据（阈值现在就写死，跑完不许改；C0／C5／C6 与棒 122 一字不改）
- **C0 身份门**：bench `82f41c66`｜臂 d15 `51e544ff`+`c47c8edd`｜vectors-54 正本 `be50b5b7`（只读）｜UUID 正查 index 6｜`numa_node=1`｜卡上无外来进程｜两把锁 `flock -n`（fd9 `/tmp/dev6.lock` + fd8 `/tmp/gpu6.flock`）｜`--clock-control none`（不锁频）｜硬门不过不起跑。
- **C1 采集门**：`--launch-skip` 之后**每颗 ≥ 4 发**（本批只一颗，预期 14）且 **18 列逐发非空**；形状自证对 `gridref_b116.txt`（`152b5773`）**越界 0**。
- **C2 时长可比门**：本批 `gpu__time_duration.sum` 中位 ÷ 棒 116 同颗中位（`183.94 µs`）∈ **[0.85, 1.15]**；出带 ⇒ 本批判废（只有一颗靶）。
- **C3 主判据**：记
  `atom_wf_share = l1tex__data_pipe_lsu_wavefronts_mem_shared_op_atom.sum ÷ l1tex__data_pipe_lsu_wavefronts_mem_shared.sum`（**波前口径 = LSU 工位口径**，主判据），
  `atom_share = smsp__sass_inst_executed_op_shared_atom.sum ÷ sm__sass_inst_executed.sum`（warp 指令口径，副判据），
  `lsu_inst_share = smsp__inst_executed_pipe_lsu.sum ÷ sm__sass_inst_executed.sum`。中位取每发。
  1. `atom_wf_share ≥ 20 %` **且** `atom_share ≥ 10 %` ⇒ 原子的量级足以解释 LSU ⇒ **候选 18 可立项**（按输出字 gather 位替代逐位原子；开工属 kernel 改动，须另立臂 + C++ wrapper 编译 + 板级最小测试 + 逐位/golden 对拍，且**本批不做任何时间折算**）；
  2. `atom_wf_share < 5 %` ⇒ **这一族当场判死**（含逐位 `atomicOr` 改写与 64 位 shared 原子替换），**不许再为它买窗**；
  3. 落在 `[5 %, 20 %)` ⇒ 灰带：只分开报数不判，且**本线就此停止**（不为同一问题买第二发）。
- **C4 反向预言（命中就把话说死）**：
  (a) `smsp__sass_inst_executed_op_shared.sum ÷ sm__sass_inst_executed.sum < 10 %` ⇒ 共享访存本身在这颗核里就不是主体 ⇒ 那 129 条静态原子基本属**未被交付路径执行的支路**（`precoding != 0` 那一族），整族判死，与 C3 档号无关；
  (b) `atom_wf_share ≥ 20 %` 但 `lsu_inst_share < 20 %` ⇒ LSU 的 73.9 % 是**波前争用/延迟**而不是 LSU 指令条数 ⇒ 结论措辞必须按"工位"写，不许写成"LSU 指令太多"；
  (c) C1 没过 ⇒ 整批判废，且**这条线永久停止**，承诺不再为它买板窗；
  (d) C2 出带 ⇒ 本批判废（写在结果页最上面）。
- **C5 防孤儿**：`setsid` 独立进程组；看门狗 `GTIME=300` 到点写 `VOID_over_300s.txt` 并杀**整个进程组**；收尾 `pkill -P` + `pkill -f "sleep $GTIME$"`；组间等 GPU#6 无残留计算进程。
- **C6 边界**：不锁频、不动配额／优先级、不碰冻结件与 vectors 正本、不写 `runs31/`、不停两支只读监测、`score_run.py` 零调用。

## 3 工装自检（0 判据，先于判读组）
`SMOKE=1` 先打 6 发到 `smoke/`（核对器只扫 `gNN/` ⇒ 结构上进不了判据）。**本批必须先跑**：引入 5 条新指标名，而 `ncu --metrics <名字> /bin/true` 不校验名字（棒 120 §3 实测），只有真打才验得出。

## 4 停止规则
本批之后这条线只有三种收法：C3.1 命中 ⇒ 登记候选 18（编号接到 17 之后）与其立项前置清单，**开工不在本批授权内**；C3.2 或 C4(a) 命中 ⇒ 判死；C3.3 灰带或 C1 失败 ⇒ **永久停止**。读数之后不改阈值、不改 C1 发数、不为同一问题买第二发。
