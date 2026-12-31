# 棒 123（**0 板窗**）：先更正棒 122 的静态清点口径，再给灰带那颗找到一个**具体的怀疑对象**——逐位 `atomicOr` 与 64 位 shared 原子

> **口径横幅**：`.30` 离线，**一枪未开**（0 板窗／0 GPU 实测）｜不改精度｜不改 CMCC 冻结配置｜不动时钟／不动 SM 配额／不动流优先级｜
> **纯静态：不判分、不写 `runs31/`、不产生轮形状 ⇒ 不进任何交付分母、不产交付 PASS、臂表与交付档一字未动**
> （判定权唯一 = 板上 `tools/score_run.py` = `31797b94`，本棒一次都不调用；G11 = 用户裁定，本棒一个字没碰）。
> 输入 = 棒 122 拉回 `.30` 的两枚 D15 库 SASS 转储（臂成对 `51e544ff`+`c47c8edd`，只读）与仓库内源码，全部可复算。

## 0 一句话
1. **口径更正（自误第 14 条）**：棒 122 的清点器把 **generic store（SASS 里的 `ST.E*`）** 归进了"其他"，所以预登记 §0 那两行的"访存"列是**低估**的 —— 正确值 UL **5.8 %（2,073 条）**／DL **6.0 %（2,961 条）**（原印 5.4 %／5.7 %）。本棒判定与棒 122 判定都建立在 ncu 的**动态**列上，静态列只作立项依据 ⇒ **不改判**，只在预登记页尾纯追加一条勘正。
2. **新东西**：修正之后顺手看到，灰带那颗 `fused_dl_rm_and_modulation<0>` 的静态访存里有 **129 条 shared 原子**（`ATOMS.CAST.SPIN` 117 + `ATOMS.OR` 12），而仓库源码对同一处的注释写着 **"not optimal - todo"** 和 **"TODO this same principle can be extended to all modulation orders (Qm)"** ⇒ 棒 122 留下的"LSU 73.9 % 但不像带宽墙"这一格**第一次有了具体的怀疑对象**：**共享内存上的逐位原子**。

## 1 修正后的静态清点（0 板窗，可复算）
工装 `optwork/pusch_memwidth_1231_b123/sass_width_b123.py`（抽段 `extract_b123.sh`，输出 `width_out_b123.txt`），输入 = 棒 122 的 `optwork/pusch_dlsass_1231_b122/sass_all.txt`／`sass_ldpc.txt`：

| 对象（交付档实跑的那枚特化） | 静态总数 | 访存条数（修正后） | 按空间 | 按宽度 | 128 位访存 |
| --- | --- | --- | --- | --- | --- |
| `eqMmseSoftDemapKernel<float,__half,__half,float,4,16383,false>` | 35,776 | **2,073（5.8 %）** | generic 读 974｜global 读 531｜shared 写 212｜shared 读 180｜**generic 写 152**｜global 写 24 | 8 位 142｜16 位 342｜32 位 1,084｜64 位 477｜128 位 28 | 28 条（1.4 %） |
| `fused_dl_rm_and_modulation<0>` | 49,240 | **2,961（6.0 %）** | generic 读 1,969｜shared 读 643｜generic 写 161｜**共享原子 129**｜shared 写 45｜global 读 13 | 8 位 514｜16 位 782｜32 位 1,566｜64 位 76｜128 位 23 | 23 条（0.8 %） |

三条读数之外的事实：
- 两枚的访存**几乎全是窄的**：≤32 位占访存 **75.6 %（UL）／96.7 %（DL）**；LLR 那一侧的写是 `ST.E.U16` 128 条（每枚 LLR 一条 16 位写），没有 128 位合并写。
- `fused_dl` 的原子明细：`ATOMS.CAST.SPIN` **117** ＋ `ATOMS.OR` **12**；另有 `STACK 160`（有栈溢出，棒 122 已印）。
- `ATOMS.CAST.SPIN` 是 **64 位共享原子被模拟成的 CAS 自旋**（sm_89 没有原生 64 位 shared 原子）；静态条数只证明"编进去了"，**不证明交付档实跑路径在跑它** ⇒ 见 §4。

## 2 源码侧的同一个对象（仓库内可定位，行号 = 本分支 `opt/cmcc-l20`）
`cuPHY/src/cuphy/dl_rate_matching/dl_rate_matching.cu`：
- **逐位 `atomicOr` 进 shared**：通用支路 `for (bit_id = 0; bit_id < ELEMENT_SIZE; bit_id++)` 每**一位**做一次 `atomicOr(&dl_rm_shmem[final_index >> ELEMENT_BITS], bit_read)`（**第 2208 行**，原话注释 `// not optimal - todo`）。也就是说**每写 32 位输出要付 32 次共享原子**，且同一个 32 位字会被多个线程反复原子改。
- 厂家自己留的快速支路只对 **256-QAM + rv0 + 对齐** 开：`special_case` 那支每 4 位合一次原子（**第 2133 行**注释 + 2149/2164），注释原话 **"TODO this same principle can be extended to all modulation orders (Qm)"**。
- 64 位 shared 原子的来源：`atomicAdd(&modulation_output[...], make_complex<__half2>::create(...))`（554／619／667／772／1002／1341／1579／1650-1653 等十几处），`complex<__half2>` 是 64 位 ⇒ 落到 CAS 自旋。
- **为什么交付档走的是慢的那枚**：分派在 **3261-3267** —— `precoding == 0` 直接取 `fused_dl_rm_and_modulation<false>`；那条免原子的 `..._fast` 支要求 `precoding != 0` 且**所有 TB 都 `fast_path`** ⇒ 我们（`precoding == 0`）**结构上拿不到它**。
- **为什么这恰好对得上棒 122 的画像**：`ATOMS` 走 LSU/MIO；棒 122 实测这颗最忙的 pipe 就是 **LSU 73.9 %**（灰带），而它自己的 DRAM 只有 9.8 %（棒 116）且每点字节数已到位（棒 119）⇒ **压力在"共享原子/搬运的次数"这一侧，不在字节数这一侧**。

## 3 与在册判死线的边界（避免被当成复件）
| 在册线 | 管的是哪一块 | 与本候选的关系 |
| --- | --- | --- |
| 候选 13（`cand13_closed_1225.md`，0 板窗判死） | 已特化的 **256-QAM RV0 交织器** `bit_interleave_256qam_rv0` 的**访问粒度**侧（广播读已是 1 个 wavefront，`uint2/uint4` 化没有对象） | **不同对象**：本候选针对 `special_case` 之外的**通用逐位 `atomicOr`** 支路（Qm 为 2/4/6 的那几档），cand13 没有覆盖它 |
| 候选 6 第二步（`cand6step2_closed_1225.md`） | 扰码那一圈的**查表宽度**（净 +10~+20 条/线程） | 不重叠：本候选不碰查表，碰的是写侧原子 |
| 候选 7 的第二处改动（原页里那一处的名字含一个本会话禁用字，这里按事指名） | 把运行期拆点装进 `#pragma unroll` 循环里 ⇒ unroll 退化 | **教训直接继承**：任何改写都不许把运行期整除装回内层循环 |
| 候选 9 立的纪律 | **静态条数比不是门** | 本棒只登记静态事实，**不做任何静态折算** |
| 候选 17（棒 122 判死） | 把运行时整数除法换成常量除/移位（**指令数**问题） | 不同问题：本候选减的是**原子/搬运次数**，属棒 122 §5.2 说的"换问题" |

## 4 本棒**不判定**：只把下一发要问的唯一问题钉死
静态 129 条原子证明不了动态占比，而这一点用**一发**就能定：
- 靶 = `fused_dl_rm_and_modulation<0>` 一枚（每图案 7 发；`LC = 3M = 21` 铺 pattern 0/1/2，丢 pattern 0 后 **14 发** ≥ C1 下限 4）。
- 要量的三条（名字先写死，SMOKE 验真）：`smsp__sass_inst_executed_op_shared_atom.sum`（共享原子动态条数）、`smsp__inst_executed_pipe_lsu.sum` 与 `l1tex__data_pipe_lsu_wavefronts_mem_shared.avg.pct_of_peak_sustained_active`（LSU 里 shared 那一块的占比），加上与棒 122 同口径的 17 列做串批校验。
- **反向预言先写死**：若共享原子动态条数 < 该核 thread 指令总数的 5 % ⇒ **这一族候选（含"把逐位 `atomicOr` 换成按字gather+普通写"）当场判死，不再为它买窗**；若占比与 LSU 73.9 % 同量级 ⇒ 才准立项 **候选 18**，且**开工属 kernel 改动**：另立臂（非 D15/F13/C69）+ C++ wrapper 编译 + 板级最小测试 + 逐位/golden 对拍才准进 FFI。
- 立项前必须先答的机制问题（0 板窗就能答，未答完不许写 kernel）：位选择 + 位交织两张表合起来是**双射**，所以"按输出字 gather 位"在原理上能把每字 32 次原子降到 1 次普通写；但 gather 每字要 32 次取位，**指令数是涨还是跌只能靠微基准（`opt/tools/c13_intlv_micro_1225.cu` 同形状的工装）量，不许拿静态条数当门**。

## 5 边界
本棒 0 板窗／0 GPU 实测／0 新增 PASS；`score_run.py` 零调用；`runs31/` 0 写入；臂表与交付档一字未动；档案仓 `silicraft = e9117fa` 0 写入；两支只读监测（pid 40695／44486）与本棒无关地照旧在跑；**G11（升 K=50／换臂 C69／登记 D15）仍等用户裁定**；交付建议的口径一字未变（配置项不当缓解手段）。
