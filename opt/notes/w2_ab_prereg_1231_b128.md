# 棒 128 预登记（出数之前落盘并 push；**起跑须用户授权，本棒一枪未开**）：K=54 唯一还便宜、且**过得了在册逐位门**的实验——`W2`（只给 `windowedChEstPre` 一枚挂 `__maxnreg__(48)`）4 发容量轮 ABBA + 1 发 `[ref_check 50 cells]`

> **口径横幅**：本页是**预登记**：判据先写死再谈开跑；诊断授权已用尽（`opt/notes/k54_lever_offline_1231_b126.md` 横幅）⇒ **本发授权 = 用户点头，执行 = wuyi 从 d15 另立臂（AGENTS.md：新改动先过 C++ wrapper 编译 + 板级最小测试才准进 FFI）**。
> 板 = 单张 L20 GPU#6，只认 UUID `GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec`（本机 `.30` 的 GPU#6 UUID `GPU-5c4abdb1-…` 不是它）｜臂 = `d15`（`51e544ff`+`c47c8edd`）正本一字不动，新 `.so` 走独立副本｜冻结件 `cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml = 109695bd`、vectors 正本 `be50b5b7`、臂表、G11 三件：全部不碰｜交付判定权唯一 = 板上 `tools/score_run.py = 31797b94`——**本发 DIAGNOSTIC：不调用它、不写 `runs31/`、不产交付 PASS**；数值判定用板上既有 `[ref_check 50 cells]`（只读现成流程）。
> 本页新事实只有两类：①在册文档里现成的**交付逐位门**（§0.1，出处逐条）；②`.30` 本机 `nvcc` 编译探针 1 发（78 s，0 GPU 调用）。

## 0 这一页先改掉棒 127 留下的那个问题
### 0.1 交付门是**逐位**，不是容差（在册，出处 `opt/BUILD_REPRO.md`）
- 交付判据原文（该页第 1 段）：**"四通道全在预算内且最差余量 ≥15µs，且 `[ref_check 50 cells] PASS`（与 CMCC 参考逐位一致）"**；其"必跑的验收门"第 3 条再钉一句：**"位级门：板上 `[ref_check 50 cells] PASS`（PDSCH/PUSCH/PRACH 全 PASS）是唯一有效的 bit-exact 判据"**。
- ⇒ **RAN 交付线不存在"golden 容差验收"这一档**。棒 127 把 `W3`（聚类 4→8，改抽头聚类的窗边界 = **改数值**）的验收写成"只能按 golden（PSNR/SSIM/maxdiff）"——那是 AGENTS.md 里**渲染/多模态那条线**的口径，不是这条线的。⇒ **`W3` 族（W3／W3b／W3+W2）在交付门下永久不可上线**：输出数值必动 ⇒ `[ref_check]` 必红。棒 127 留给用户的"要不要买 W3 那一发对拍+计时"**作废**——那一发只能买知识，不能买交付。
- 登记为棒 127 自误追加条（原文在 `opt/notes/ulocc_ladder_offline_1231_b127.md` §5.3/§9 格 B，不改原文，在此追加）：**自误六**：验收口径拿错线（渲染 golden ≠ RAN 逐位门）。**自误七**：§6 合算表把 W3 族计入"全算 44.8/25.9 µs"——按交付口径应重算为 **E2 + W2 = 乐观 36.1／保守 25.9 µs**（对需求 30.7 µs = 118%／84%，仍是灰带 ⇒ **总结论不变，账面数字修正**）。
### 0.2 于是"最便宜的一格"换人：`W2`
`W2` = 只给 `ch_est::windowedChEstPreNoDftSOfdmKernel` 模板挂 `__maxnreg__(48)`（`ch_est.cu:1808` 那一枚模板；机理 = **寄存器分配旋钮，不动任何算术运算** ⇒ 预期逐位不变，预期错了由 C4(a) 当场抓住）。
在册账（`opt/notes/ulocc_ladder_offline_1231_b127.md` §5.3）：交付 `71 枚/STACK 80/实占 2944 B` → 14 块/SM = 672 活通道；W2 后 `48 枚/STACK 128` → **21 块 = 1008 活通道（+50 %）= 乐观 17.4 µs／保守 14.1 µs，双档过 10 µs 门**。b127 对它"离线不许判"的唯一理由 = **+48 B/线程 的溢出流量代价未知**。
⇒ **本发只买一问：这 +48 B/线程 的 local 溢出，吃不吃掉 672→1008 活通道这一档收益。** 它是 K=54 路上现存最便宜、且唯一"可能过逐位门 + 双档过门"的实验。
交付可得余账（只算逐位可保的格）：**W2（17.4/14.1）+ E2（eq tile sym 维分段重写，18.7/11.8，`opt/notes/ulocc_ladder_offline_1231_b127.md` §5.1，属 wuyi 工时）** = 乐观 36.1／保守 25.9 µs，需求 30.7 µs 落在带内 ⇒ **本发 + E2 评估之前，K=54 离线既判不死也许不了诺**（与 b127 同判，账面修正后仍成立）。

## 1 判据（出数之前写死，事后不许改口径）
- **C0 身份门（任一不过 ⇒ 不起跑）**：bench `82f41c66`｜harness `35c1b051`｜臂基座 = `d15`（`51e544ff`+`c47c8edd`）**只加本页 §3 那一枚补丁**（一处守卫宏，页内附 diff）｜新 `.so` 与 d15 正本的构建配方逐字相同，构建机与板上加载环境同一（若构建机 ≠ 板机，起板前先在板上做一次"能加载 + 174 枚 res-usage 与本机探针逐枚吻合"的 SMOKE，不算一发窗）｜UUID 正查在 index 6 且 `numa_node=1`｜卡上无外来进程｜boost 不动时钟｜两把锁 `/tmp/dev6.lock` + `/tmp/gpu6.flock` 全程 `flock`｜clocklog 照跑。
- **C1 资源门（起板前，0 板窗，本机已完成）**：新树 `cuobjdump -res-usage` 对照未挂属性的同 overlay 基线：**差异必须恰好 = `windowedChEstPreNoDftSOfdmKernel` 模板的 12 枚实例**（3 标量组合 × `N_DMRS_SYMS∈{1,2}` × 簇 ∈{4,12}；交付夹具只执行 `<float,__half,float,2,1,4>`，其余 11 枚是同模板未被执行的变体 ⇒ 无害），且这 12 枚全部 `REG:48`、`SHARED` 不变；**其余 162 枚逐枚一致（ndiff=0）**。实测读数见 §3。**⚠ 显式禁用棒 127 的 `ov_chest` overlay 做本发补丁**：它的 `-DCH_EST_MN` 同时给 `chEstFilterNoDftSOfdmDispatchKernel` 也封顶（48/0→**48/8** 回退）并牵连 4 枚兄弟实例，实测 `ndiff=15`——那会污染 A/B（一次挂两枚，归因就死了）。
- **C2 可比门**：4 发**容量可比轮**（无 ncu/nsys，argv = 在册 K54 容量轮配方 `opt/notes/d15_kladder_result_1231.md` 的 `nsh54d15_*` 腿，唯一差异 = `LD_LIBRARY_PATH` 头路径），新 `.so` 与交付正本各 2 发、**ABBA 交错**（在册 K54 两枚轮间飘移 14.2 µs = 1280.7−1266.5，必须成对同侧对照）；**组内两发差 > 10 µs ⇒ 整组重测**（重测记进窗口成本，不许换口径）；每发过时钟审计同带。
- **C3 主判据**：`Δ = mean(PUSCH1 最差值 | 新 .so 两发) − mean(PUSCH1 最差值 | 正本两发复跑)`（与 b113 表同口径读数）：
  - **Δ ≤ −10 µs ⇒ W2 成立**——K=54 路上第一个**可交付**格进账（还须 `[ref_check]` 绿，见 C4a），并入 E2 合算账，是否开工 E2 届时再请用户裁定；
  - **−10 < Δ ≤ −4 µs ⇒ 灰带**：不再买加测轮，记"不足以独立成立，降为 E2 附赠项"；
  - **Δ > −4 µs ⇒ W2 死 ⇒ 占用率/块形/寄存器这一族当场封盘**（b121 §6 + b122 §2/§6 + b127 §5/§6 + 本页四页同判），K=54 交付可得只剩 E2 一个结构性重写，其代价/收益与"锁 K=53"一起交用户裁决。
- **C4 反向预言（作废条件，写在开跑前）**
  - **(a) 逐位门**：新 `.so` 上板上跑 `[ref_check 50 cells]`——**任一通道 FAIL ⇒ "分配旋钮保逐位"的期望被推翻** ⇒ W2 死（不重试），并且这条会**连坐抬高 E2 的逐位风险**：wuyi 的代价核算里"逐位可保"从承诺降级为待自证项。
  - **(b)** C1 差异面 ≠ 12 枚 ⇒ 补丁不干净：作废，修好可重试一次，记自误。
  - **(c)** 4 发里任何一发时钟偏带 / 出现外来进程 ⇒ 该组整组作废重测，不许只换一发。
  - **(d)** 若 Δ < −25 µs（比乐观档 17.4 还快 44 %）⇒ 超物理上界，疑读数污染或掉频，本发不计分，另查因，不许当场宣布大丰收。
- **C5 停止规则**：单发看门狗按容量轮在册纪律；`rc≠0` 不重试成第二套口径。
- **C6 不做什么**：不调用 `score_run.py`；不写 `runs31/`；不改臂表/交付档/冻结件/vectors 正本；不碰 G11；**不登记候选编号（编号停在 17，W2 若成立其编号由 wuyi 立臂时按规矩请用户定）**；不动 `shared_mem_config` / 时钟 / SM 配额 / 流优先级。
- **窗口成本（诚实账）**：4 发容量轮 + 1 发 ref_check ≈ **一发窗的量级**（单轮时长以板上 clocklog 在册记录为准）；比 b127 设想的"W3 两发 A/B"多 2 发的原因 = 逐位门与 14.2 µs 轮间飘移都要求成对 + 位级验收，省不得。

## 2 配方（写死）
- **补丁 = 唯一一处**（`ch_est.cu` 第 1813~1818 行的模板声明守卫，宏名 `CH_EST_MN_PRE`，构建时 `-DCH_EST_MN_PRE=48`；`chEstFilter` 的 `CH_EST_MN` 守卫**不定义**）：
  ```diff
  -#ifdef CH_EST_MN
  - static __maxnreg__(CH_EST_MN) __global__ void
  +#ifdef CH_EST_MN_PRE
  + static __maxnreg__(CH_EST_MN_PRE) __global__ void
   #else
    static __global__ void
   #endif
    windowedChEstPreNoDftSOfdmKernel(...)
  ```
  正本化 = 由 **wuyi** 从 `opt/cmcc-l20-d15` 切臂支（建议名 `w2ab-1231` 后缀的臂支名，立臂时定）提交，本棒只留过程件不建臂支。
- 新 `.so` = 全量 cuPHY 构建（配方同 d15）；4 发轮 + ref_check 的产物只落 `optwork/w2_ab_1231_b128/`（板端与本机同名目录），不碰 `acar/testBenches/perf`。
- 判据核对器 `w2_verdict_b128.py` **成文于开跑之前**（只读 4 发的 buffer 读数 + 时钟 csv，不碰板），先在 b113 那两枚 K54 在册轮读数上打通管道（SMOKE）。

## 3 起板前的离线自检（本棒已完成，0 板窗）
| 项 | 结果 |
| --- | --- |
| 干净单枚探针 | `optwork/w2_ab_prereg_1231_b128/probe_w2_b128.sh`（argv 同 b127 在册那套）`rc=0`（78 s）；产物 `w2_mn48.cubin` = `dc362599…`、`w2_mn48.res.txt` = `2f9d76d8…`、补丁源 `ov_w2/ch_est.cu` = `395ad11b…` |
| C1 预演（对照基线 `optwork/ulocc_ladder_1231_b127/mn_off.res.txt` = `51e3adff…`） | **ndiff = 12，全部落在 `windowedChEstPreNoDftSOfdmKernel` 模板内**；交付实例 `<float,__half,float,2,1,4>`：`71/80/1808 → 48/128/1808`（与 b127 W2 档逐位吻合，SHARED 不变）；`N_DMRS_SYMS=2` 的变体 77/78 → 48/STACK 144（未被夹具执行，仅记账）；**其余 162 枚逐枚一致**，`chEstFilter` 无 48/8 回退 |
| 污染 overlay 排除 | b127 `ov_chest` 的 `mn48` 实测 ndiff=15（含 `chEstFilter` `48/0→48/8` 与 4 枚兄弟实例）⇒ 已写进 C1 禁用条 |
| grid/共驻体检 | 交付 windowed = block (48,1,1) × grid (69,4,54)（`optwork/pusch_occgap_1231_b121/g01/metrics.csv` 在册读数；与源码 `gridDimX=div_round_up(nMaxPrb,4)`、`blockDimX=12×4` 的算式吻合，`opt/notes/ulocc_ladder_offline_1231_b127.md` §4 同源）；W2 **不动块形不动 grid**，只动常驻 14→21 块/SM ⇒ 总块数 14,904 不变 ⇒ 波数 11.57 → 7.71（尾波利用率是唯一新增不确定项，落在灰带/负值即 C3 灰带/判死档的答案） |
| 需求口径复核 | K54 两枚独立轮 PUSCH1 最差 1280.7/1266.5，线 1250 ⇒ 需求 −30.7 µs（`opt/notes/d15_kladder_result_1231.md`）；W2 单独最多 17.4 µs（乐观）⇒ **W2 单独到不了 K=54，这是预期内**——本发买的是"这一族到底给不给钱"的裁决，不是 K=54 的诺 |

## 4 与在册收口线的关系（授权声明，不是重开）
b121 §6 / b122 §6 停的是"算得更快"族的**板窗追问**；b127 以 0 板窗重算了全阶梯并登记冲突。本页**不买任何新量法**：它把 b127 全阶梯里唯一同时满足〔双档过门 × 逐位门可过 × 单枚补丁〕的一格压成一次预登记实验，判据先落盘。若用户裁决"这一族彻底封盘"：**本页连同 b127 一并作废即可，零副作用**（补丁未建臂支、未上板、正本未动）。

## 5 边界声明
本页 = 预登记 + 过程件（全在仓外 `optwork/w2_ab_prereg_1231_b128/`，不进 git）；**不登记候选编号（停在 17）、不起跑、零板窗、零 GPU 调用、零判分、`runs31/` 零写入**；E2 的立项规格维持 b127 §9 格 A 不变（逐位可保性 = 其硬前置之首）。

## 6 勘正（12-31 棒 129，开跑之前、出数之前；核对器先成文再彩排，彩排把主判据设计打出了假阳性 ⇒ 当场重写）
**三条 SMOKE 新事实（全部 0 板窗，读的是在册轮池）**
1. **通道读数的同配置噪声地板**（b113 在册同配轮池 n=24，`optwork/k51_1231_b113/pull_k/` 的 `result.json['K+0']['PUSCH1']` 取 max）：K51 十发极差 **12.0**｜K52 十发 **10.3**｜K53 两发 **10.9**｜K54 两发 **14.2** µs ⇒ 通道均值差这把尺对 14~17 µs 效应的 **SNR ≈ 1**。
2. **原 C3 被彩排当场证伪（假阳性）**：判据核对器 `w2_verdict_b128.py`（`d9a9fc79…`）拿 b113 K54 **同配置**两枚在册轮对跑，读出 **Δ = −14.24 µs** ⇒ 按原 C3 "≤ −10 = 成立" 会判**成立**——真效应为零。彩排件 `smoke_verdict_on_b113_k54.txt`（`dbb195b7…`）。**登记棒 128 自误八**：阈值成文于核对器之前，没先拿现成同配置轮池彩排（池子是现成的、彩排零成本）。教训落字：**任何"均值差"阈值，落笔前必须先在同配置历史轮池上彩排一遍。**
3. **更细的尺够用**（b118 在册 census `optwork/pusch_ulgap_1231_b118/census.sqlite`）：靶核 `windowedChEstPreNoDftSOfdmKernel` 逐发射时长 8 发/4 图案 = **50.4~52.3 µs（轮内极差 ±1 µs）**，均值 51.27 ≈ ncu 在册 52.2（与 b118 §4 两把尺对表 −0.2 % 自洽）⇒ nsys 逐发射口径对此效应的 **SNR ≈ 10**；W2 不动 grid ⇒ 两臂按 start 排序**逐枚配对**成立。提取管道已在此档打通：`w2_nsys_ab_b128.py`（`c696607b…`）→ `smoke_nsys_extract_on_b118.txt`（`7d4306b3…`）。

**由此重写判据（替换 §1 C2/C3 的主判地位；其余 C0/C1/C4/C5/C6 与逐位门一字不动）**
- **阶段 0（新增，前置止损）＝ `[ref_check 50 cells]` 一发先跑**：逐位红 ⇒ W2 当场死，后面一发都不买（原设计里 ref_check 排在最后，错了要等 4 发才知道）。
- **阶段 1 ＝ 新主判据 `P0/P1`（nsys 四发 ABBA，b118 那条 UL-only 配方逐字沿用，含 vectors 副本 `33973688`；唯一差异 = `LD_LIBRARY_PATH`）**：
  - **P0 仪表门**：base 两发、new 两发各自自配对 ⇒ 逐枚配对 `|Δ|` 中位 **≤ 2.0 µs** 且发数相等（8=8）；不过 ⇒ 报"采不到"，不判。
  - **P1 主判**：`Δmean = mean(new₁ 逐发) − mean(base₁ 逐发)`（旁证打印同序 base₂/new₂ 对与逐枚分布）：**≤ −8 µs 成立**（对应在 nsys 尺上兑现 14.1~17.4 µs 乐观/保守账的大半）｜**(−8, −3] 灰带**（降为 E2 附赠项，不买加测）｜**> −3 判死**（占用率族四页同判封盘）｜**< −25 µs = C4(d) 仪表可疑不计分**。
- **阶段 2 ＝ 确证层（仅 P1 成立才买，容量可比 2+2 ABBA）**：主判 = ΔPUSCH1(均值) **≤ −8 µs** 且各组组内极差 **≤ 15 µs**（原 10 µs 门低于观测噪声地板 10.3~14.2，废）⇒ 记"**落在通道上**"，W2 才算可交付格进账；通道不同向 ⇒ 记"核快了但通道不落"，不计。
- **窗口成本重算（诚实账）**：失败路径 = 1 ref_check（+0 nsys）或 1 ref_check + 4 发 nsys（≈6 min 板窗）；只有 P1 成立才追加 2+2 容量轮。原"4 发容量轮打头"的设计作废——它把最贵最钝的尺放在了主判位。
- **开跑前工装（全部已成文，md5 钉死）**：`w2_verdict_b128.py`（通道/确认层）+ `w2_nsys_ab_b128.py`（主判层）+ 两份 SMOKE 件；两脚本只读 sqlite/result.json/时钟，不碰板。
- **授权声明不变**：本节仍是"出数之前"的勘正；起跑 = 用户点头 + wuyi 立臂。若用户裁决封盘，本页与 b127 页一并作废，零副作用。

## 7 勘正二（12-31 棒 130，开跑之前；把 W2 赌注里最后一个可离线量的量——溢出代价——用静态 SASS 挤出先验）
对照交付实例与 `w2_mn48` 的**同一枚目标核** SASS（`cuobjdump -sass -fun <mangled>`，基线 = b127 在册 `chest_base.cubin` 的 71/80 档，W2 = `w2_mn48.cubin` 48/128 档；产物 `sass_base.txt`=`33372aa8…`、`sass_w2.txt`=`478db461…`、普查 `spill_census_b130.txt`=`75521238…`）：
| 项 | base(71/80) | W2(48/128) | 读 |
| --- | --- | --- | --- |
| 静态指令 | 2800 | 2944（+5.1 %） | 增量几乎全是 IMAD（地址算术 +93） |
| LDL/STL 静态枚数 | 37 | 68 | **+31，但环体内两边都只有 1 枚**——增量全部落在冷段：入口 0x01b0~0x0600 一段 STL 连排 + 出口 ≥0x3da0 的 LDL.LU 回读 = **每 launch 一次性进出的冷溢出** |
| 回边/热环体 | 12 / 584 条 | 12 / 614 条 | 热环体形状不变（BRA 117 同） |
| **DFMA / LDG / LD / ST 计数** | **168 / 82 / 74 / 10** | **168 / 82 / 74 / 10** | **算术构成与 global/shared 访存构成逐枚同数**——"分配旋钮不动算术"的静态佐证（最终仍由 C4a `[ref_check]` 说话） |
**判读（只动先验，不动判据）**：b127 把 W2 卡在"溢出代价未知"——现在静态证据说这笔溢出是**每发射一次性、冷路径、量级 ~31 次访问/线程**（对 51 µs 的核时长是零头），热路径不变 ⇒ **乐观/保守两档的下沿风险被削弱，W2 的先验向"兑现 14~17 µs 账"倾斜**。⚠ 静态 ≠ 动态（环体执行次数、L1 命中都未量）⇒ **P0/P1/确证三档一字不改**，本节只是让用户那一刀更好切。
**同日顺带**：`opt/notes/ulocc_ladder_offline_1231_b127.md` 页头已加"W3 族被逐位门作废、便宜格换人 W2"的前置指针（防后来者按旧建议行动；b127 正文一字未动）。

## 8 勘正三（12-31 棒 131，开跑之前）：W2 的**逐位保持**从"预期"升级为"静态证明"——C4(a) 从决定性风险降为程序性复核
**新证据（0 板窗，2 发 `nvcc -ptx` 编译，各 ~55 s，0 GPU）**：把同一枚目标核的**前端 PTX** 两版对拍（基线 = 同一 overlay 不挂宏 `ptx_off.ptx` = `73098b5e…`，W2 = `-DCH_EST_MN_PRE=48` 的 `ptx_mn48.ptx` = `12e94768…`，脚本 `ptx_diff_b131.sh` = `6ac37f3c…`）：**全流 16.4 MB 逐位相同，唯一差异 = 12 行 `.maxnreg 48` 资源指令**（`ptx_diff.txt` = `61ecf527…`，与 §3 那 12 枚模板实例一一对应）。
**机理**：能改算术语义的重写（FP 收缩、fast_math 改写、归约次序）全部发生在**前端**（nvcc/前端优化器 → PTX），而 `__maxnreg__` 是 **ptxas 层的资源 directive，前端不可见** ⇒ 两版的 PTX = 同一份指令流与语义 ⇒ ptxas 侧只会发生寄存器分配/溢出/调度差异，而这些按编译器契约不改数值。**结论**：`[ref_check 50 cells]` 在 W2 上 FAIL 的先验被压到"编译器违约"量级 ⇒ **阶段 0 的 ref_check 保留为程序性复核（仍先跑、仍一票否决），但 W2 赌注现在只剩纯计时一问**（P1）。
**顺带登记（防后来者重走）**：曾评估"本机 `.30` GPU 上跑配对 A/B"路线——`nvidia-smi` 实测 **8×L20 全部被团队 vLLM 推理后端占满**（每卡 ~45 GB、util 100 %），本地 GPU A/B 路当前不成立（资源问题，非授权问题；且干扰自用的 inference 后端属自伤）。**E2 亦不做伪骨架探针**：`rmFuseWriteTile` 的线程-单元映射是 312T↔8×13×3 的一一刚性映射（`channel_eq.cu:3577~3589`），半环探针必须真改 `eqMmseSoftDemapKernel_v4` 的环结构，假骨架只会出误导性的 REG 数 ⇒ E2 维持 b127 §9 格 A 规格（wuyi 工时），无离线捷径。
**判据一字不改**：阶段 0→1→2、P0/P1/确证、C0~C6 全部维持；本节只继续削先验、不预支结论。

## 9 勘正四（12-31 棒 132，开跑之前）：立臂预演——W2 臂的**全量构建 + 逐核普查**已在 CPU 上真跑过一遍（0 板窗）
**动机**：b128~131 的干净性证据都停在**单文件探针**（cubin/PTX 层），"点头→上板"链上还剩一处可能现挂现修的
风险 = 打过 overlay 的臂树**全量 configure→编译→链接**从没真跑过。本棒把它挤掉：D15 快照 `src` 只读 →
optwork scratch 副本 → `ch_est.cu` 原位覆盖为在册干净补丁 `ov_w2`（`395ad11b` 一字未改）→ 树内
`opt/scripts/build_repro.sh lib` 全量出臂。**结果 `rc=0`**（19:15:28Z→19:23:24Z，JOBS=64；gate b `.dynsym`
S2 旋钮命中 2/2；产物 `libcuphy.so` = `d432b13c…`、`libcuphy_ldpc.so` = `28d82a4c…`）。

**弯路登记（对 wuyi 立臂是硬操作学）**：`build_repro.sh` 尾参 `-DCH_EST_MN_PRE=48` 只落进 CMakeCache
（`CH_EST_MN_PRE:UNINITIALIZED=48`），**不进 `flags.make`/nvcc** —— 第一次 run 实为基线形（`build_run1_reject.log`
当场用 `grep NOT_IN_FLAGS` 抓出并中止）。宏进全量构建的唯一正路 = **源码 bake**（c12 先例"分支即臂、字面量
进源码"；`configure_repro.sh` 的复现口径本就拒绝命令行第二个真值）。本次 scratch 形 = overlay 头 + 4 行
`#ifndef CH_EST_MN_PRE→48` 兜底（scratch 文件 `aae13f86`；正本 overlay 未动）。

**普查门对拍**（vs 1230 在册 base 同树同工具链，`opt/tools/sassmulti.py`）：`libcuphy.so` kernels=1082，
naive differing=152，拆两堆——① 真差异 **12 枚全部** 是 `windowedChEstPreNoDftSOfdm`（2800~4216 → +136~+288
条静态指令，方向与 §7 溢出普查一致）；② 其余 140 = **70/70 对称**的 name-only 伪项，计数多重集逐枚相等
（脚本核验 True），根因 = 匿名命名空间核的 mangled 名内嵌 nvcc TU 哈希（含编译目录），换臂目录必现，涉及
的全是**未触碰 TU**（tensor_fill/tile/reduction/modulation_mapper/rng）⇒ 归因干净。`cuobjdump -res-usage` 对
成品 .so：靶模板 12 实例 REG 直方图 = **48×12**，与探针口径在全库层闭合；ldpc 库 361 核 differing=0。
**顺带一条对阶段 1 有用的操作学**：靶核名 `ch_est32windowed…` 非匿名命名空间、**跨臂目录稳定** ⇒ nsys 逐发射
按名配对不受臂目录影响；匿名命名空间核名跨目录不稳（不在靶上，无涉）。

**边界与判据**：本棒**不产生任何性能读数**（0 板窗、0 GPU 调用；`score_run` 零调用、`runs31/` 零写入、D15 树
/臂表/冻结件一字未动、编号停在 17）；§1/§6 判据一字未改。至此"点头→上板"链前置**实物级零缺项**：
wuyi 立臂只剩"切分支 + 按上述 bake 形提交 + 按 §2 配方上板"。过程件 = `~/wzong/workspace/airan/optwork/
w2_ab_prereg_1231_b128/build_rehearsal_1231_b132/`（判词 `verdict_b132.txt` = `98730ec3…`，md5 全钉）。

## 10 勘正五（12-31 棒 133，开跑之前）：主判管道负控彩排——同一把尺在"真效应=0"上不打红，阈值层四场景全兑现；顺手修掉核对器一处误导性打印
**方法（0 板窗、纯合成，非性能读数）**：拿 b118 在册 census 的 8 枚靶核真实时长，切成奇/偶两半当"两臂"喂
`w2_nsys_ab_b128.py`（正本 §6 的提取+配对+档位全链），另在偶半上**注入**已知位移做正控。四场景（判词
`negctrl_out_b133.txt` = `a2844042`）：**A 真效应 0** ⇒ P1 落"判死"区（正确，无假阳性）；**B 注入 −14 µs** ⇒
"P1 成立"；**C 注入 −4.5 µs** ⇒ "灰带"；**D 发数不等 4v3** ⇒ "配对失败" rc=1。阈值层与守卫全部按 §1/§6 兑现。

**量出来的一枚真数（对开跑有用，不改判据）**：**跨图案序号配对自带 −1.30 µs 系统偏置**（同轮奇偶发射索引
分组，真效应=0 而 Δmean=−1.296、|Δ|max=1.63）⇒ ① 坐实"按 start 同图案序逐枚配对"是刚需（正本配方本就如此）；
② P0 门 2.0 µs 的松紧被校准在正确量级（本次坏配对下 |Δ|med=1.31 仍过 P0——P0 验的是仪表，图案序偏置由配对
纪律挡，两层各管各的）。**别拿奇偶切分当 ABBA**：正本 ABBA 每发都是整轮（含全部图案序），此偏置天然对消。

**工装勘正（出数之前，print-only）**：同序旁证行原文案"（与主判不一致 ⇒ 按灰带处理）"**无条件打印**，主判旁证
一致时也照打，开跑当天易误读。改为仅在不一致时打印（tier/配对/返回码逻辑**字节级未动**）；md5 换钉
`c696607b → 24c78d24`，重跑四场景判词同上。派生 sqlite 六枚 md5 全钉 `negctrl_b133/`。
**边界**：本棒 0 板窗、0 GPU、零在册读数；`score_run` 零调用；编号停在 17；冻结件未动；§1/§6 判据一字未改。

## 11 勘正六（12-31 棒 134，开跑之前）：阶段 0→1 一键驱动成文（0 板窗、0 板动作；解闸仍握用户手里）
把 §2/§6 的"配方逐字"落成实物：`optwork/w2_ab_prereg_1231_b128/run_w2ab_b134.sh`（md5 `26725792`）。
**默认 --dryrun/--selftest（纯离线，已跑绿）**：工装在位 + 核对器 `24c78d24` + 判词链拿 b133 负控喂通（判死区，
与棒 133 一致）。**--stage0/--stage1 唯一解闸 = 环境变量 `W2_USER_NOD=YES`**（用户点头的落盘凭据），另加硬前置
`board_run/new_arm.md5`（wuyi 立臂指纹未落盘 ⇒ 拒跑）。远程半区全部走**在册工装零自造**：stage0 = 板端
`run31.sh golden`（壳 md5 钉 `35c1b051`，判分 = 位级线 `check_golden_run.py`=`15bb929f`/`golden_verdict_repo_1228.sh`，
`score_run` 全程零调用）；shot×4 = b118 C0 身份门 + nsys argv **逐字**（vectors 副本 `33973688` 由在册派生器
重算自验、不动时钟、flock、UUID@#6 独占）。解闸纪律写死：stage0 位级 PASS 才准 --stage1；P1"成立"才准阶段 2
（`W2_STAGE2=YES` 另闸）。
**残余风险如实登记（开跑当天按此盯）**：① 远程半区未在板上实测（ssh/pull 通道本身 b110~125 多次实测在手）；
② shot 的超时只 `timeout -k 10` 到 nsys 一层，b118 外层"看门狗杀整个进程组"未内联——执行当天复用 b118 外层
包裹或人盯；③ stage0 的 50-cells 位级门是 **K=50 形**（与 b108 D15 在册同形），K54 逐通道预算归阶段 2，
别把 stage0 读成"K54 位级已过"。

**勘正六补记（12-31 棒 135，开跑之前，0 板动作）**：驱动升 v2 —— 身份常量全参数化（含 FIX_MD5）、SSH/SCP 可替换、
新臂指纹门（new_arm.md5 → env NEW1/NEW2 → 远程 gate 校验 libs/w2ab）、双锁（dev6.lock+gpu6.flock）、b118 看门狗
杀进程组**已内联**（残余风险②解除）；mock 沙箱（/tmp stub ssh/nsys/golden）E2E 全链跑绿：--selftest/--stage0 PASS、
--stage1 DRIVER_RC=0（四发+改名回传+判词链全行，合成 −14us→P1 成立；另证 C4d 上界护栏有效）。**mock 抓出 4 条
真缺陷并已修**：FIX_MD5 硬编码；看门狗/setsid 继承锁 fd → 4 发连跑第 2 发必"锁被占"；看门狗继承 stdout →
输出走管道时脚本卡到 GTIME 不 EOF；回传各发同名 census.sqlite 互相覆写 + sqlite3 对缺文件静默建空库 → 判词空
（修 = 按发改名 $TAG.sqlite + 判词前四件 -s 存在性门）。驱动 md5 换钉 `26725792 → 0efafe96`；证据落盘
`optwork/w2_ab_prereg_1231_b128/e2e_mock_b135/`（README+两份 stage1 日志+判词）。残余风险收敛为一条：板上真臂
真卡实测（①的"板"字面义）；③ K=50 形边界不变。零在册读数、编号停在 17、score_run 零调用、冻结件未动。

**勘正六补记二（12-31 棒 136，开跑之前，0 板动作）**：mock 沙箱续跑勘出**判分器指路错误**——本页与驱动 stage0 原指
`golden_verdict_repo_1228.sh`，但那支只吃**仓库自带壳**的 `summary.txt`+`provenance.txt`；stage0 用板端 `run31.sh`
golden，写的是 `so_attr` ⇒ 正路判分器 = 在册 `opt/scripts/golden_verdict_1228.sh`（md5 钉 `26dafa97`，C1 rc 行身份 /
C2 恰好 K 格+三子通道逐条 / C3 两颗 .so 臂身份 exact / C4 gpu_guard；golden_gate_1228.md §2 在册，selftest 24/24 在手）。
误指不会假 PASS（_repo_ 支读不到 summary.txt 即 rc=2 fail-closed），但执行当天会当场卡壳。驱动升 **v3**：stage0 指路
改正 + 新增本地子命令 `--stage0-verdict <轮目录>`（want_pair 唯一来源 = `board_run/new_arm.md5`；判分器 md5 硬门；
G1 四件齐才解 --stage1；只读本机档案，无需解闸）+ selftest 增判分器在位检查。**mock 双向验证**：正控合成轮 ⇒ G1
四件齐 rc=0；负控篡改 so_attr 的 .so 行 ⇒ G1 不过 rc=2（`e2e_mock_b135/stage0verdict_{positive,negative}_b136.log`）；
stage1 回归 DRIVER_RC=0。操作学一条：selftest 的 $W 随 AIRAN_P 解析，mock 树缺 negctrl_b133 会假红（软链即愈，非驱动缺陷）。
驱动 md5 再换钉 `0efafe96 → e315662f`。至此"点头→stage0→位级判分→stage1→P1 判词"每一环都有离线实证；板上仅剩
真臂真卡实测一项。零在册读数、编号停在 17、score_run 零调用、冻结件未动。

## 12 勘正七（12-31 棒 137，开跑之前）：执行日一页 runbook（0 板动作；把"点头后 30 分钟"压成查表）
**T-0 预检（解闸后第一步；全部只读，任何一条红 = 先汇报再议，不开轮）**：
① 驱动机 `bash …/run_w2ab_b134.sh --selftest` rc=0（核对器 `24c78d24`/判分器 `26dafa97`/b133 负控判词链三件）；
② `board_run/new_arm.md5` 在位且两行格式（缺 = 等 wuyi 立臂，见③）；
③ **wuyi 立臂操作卡**（板上，一次）：D15 快照副本 + `ov_w2`(`395ad11b` 原样) + arm 形**源码 bake**（b132 操作学：
cmake `-D` 不进 nvcc flags，宏唯一正路是 bake）→ 全量 `build_repro.sh lib` rc=0 → **以普查 12 枚为臂真身**、
臂支产物两枚 .so 的 md5 落 `board_run/new_arm.md5`（**别拿 b132 scratch 的 `d432b13c` 预填**——匿名命名空间 TU 路径哈希，跨目录必不等）；
④ 板端只读六钉（远程 gate 会全核，先手核一遍免浪费窗口）：bench `82f41c66`、run31 壳 `35c1b051`、vectors `be50b5b7`、
fixture `109695bd`、d15 两枚 `51e544ff`+`c47c8edd`、卡 `GPU#6=c1c62524` 空闲（b124/12-31 在册复测仍为这张，主机更换未动卡）。
**开轮序列（解闸凭据 `W2_USER_NOD=YES` 唯一）**：`--stage0`（golden 轮 rc≠0 不 abort——查板端 `runs31/wr2g0/run.log`，
判分反正不看 run.log）→ scp 回轮目录 → `--stage0-verdict <轮目录>` G1 四件齐 → `--stage1`（四发 ABBA，看门狗 GTIME 内联，
任一 die 整案停）。**读数口径唯一正本 §6**：P0 `|Δ|med≤2.0us`；P1 ≤−8 成立/(−8,−3] 灰带/>)−3 判死/<−25 不计分（C4d 查仪表）。
**红灯速查**：die rc=2 = 身份门/锁占/缺 new_arm.md5/W2_USER_NOD 未给｜die rc=4 = sqlite 导出坏｜
`VOID_over_*` = 超 GTIME 整组已杀（该发作废，查 nvidia-smi 残留）｜"回传缺 X.sqlite" = scp 半路断（板端 `board_run/X/` 原件还在，补拉即可）｜
判词 rc≠0 = 四件不齐或表坏，**勿信半截判词**。
**跑完归档**：`verdict_stage1.txt`+四发 `provenance.txt`+`census.sqlite`×4 随证据入 `e2e_mock_b135/` 同级新证据目录（真数据勿混入 mock 证据）；
P1"成立"才准谈阶段 2（`W2_STAGE2=YES` 另闸，另棒成文）。本页 §1/§6 判据一字未改；本页为流程文档，零新读数。

**§12 补注（12-31 棒 140，开跑之前，0 板动作）**：argv 逐字审计落盘（`optwork/w2_ab_prereg_1231_b128/e2e_mock_b135/argv_audit_b140.txt`）——基准取 **b118 真驱动** `run_ulgap_b118.sh`(`e9029db5`) 而非 prereg 示例行（示例行的 `-M 8,42,42` 是旧形，真驱动为 `-M 92`，与 W2 逐字符一致）；bench argv/nsys 头/env 尾段/numactl/TMPDIR/WARM=200/GTIME=700 全对齐，唯一差 = LD 头路径（§6 在册）。**一条未登记机制差补上**：b118 是双保险（内层 `timeout -k 10` + 外层 watchdog 杀组），W2 只留 watchdog——杀整组语义更强不更弱，但执行日须知 **GTIME 到点只有 VOID 文件一个信号，没有 timeout 退出码可看**（VOID 在 = 已杀整组，该发作废）。

**§12 勘正七补（12-31 棒 141，开跑之前，0 板动作）**：拿 §1 C0/C4c 对驱动 v2/v3 逐条过筛，**抓出三漏即补（驱动升 v4，md5 换钉 `e315662f→9f47f034`）**：① **numa_node 门整个缺失**（b118 逐字 `pci.bus_id`→sysfs `numa_node` 必须 =1——§1 C0 明列，v2/v3 没查）；② **C4c"每发时钟审计同带"无米下锅**——provenance 现落每发 SM 两点读数 `clock_pre/clock_post`（boost 不动钟，读数为证不读为盲）；③ nsys 版本行入 provenance（b118 格式）。mock 回归 stage0/stage1 rc=0（P1 判词链不动）、**负控 numa=0 ⇒ die 拒跑**；操作学一条：`${BUS#0000}` 剥域形态经 b118 板上实证，mock sysfs 桩目录名须用剥后名。§1/§6 判据一字未改、零在册读数、编号停 17、score_run 零调用、冻结件未动。

**§12 勘正七续（12-31 棒 142，开跑之前，0 板动作）**：拿 §1 C5"单发看门狗按在册纪律"对驱动 v4 过筛，**抓出 stage0 golden 腿裸跑**（`gate; locks; bash run31.sh golden …` 无看门狗无 timeout）——golden 轮若挂 = 板窗无限挂起且**两把锁（fd8/fd9）被 run31 孤儿持**（b135 bug#2 同类，shot 段已修而 stage0 漏）。驱动升 **v5**（md5 换钉 `9f47f034→c40b1a69`）：golden 腿复用 shot 段 b118 形态（setsid 独立进程组 + `8>&- 9>&-` 关锁 fd + 看门狗超时杀整组 + VOID 留痕），轮日志落 `board_run/GOLDEN0/stage0_run.log`；**新 env `GOLDEN_T` 缺省 1800s 在此登记**（板上 golden 墙钟无在册历史记录，诚实取上限；超时同 GTIME 机制——只有 VOID 文件一个信号，棒 140 补注已册）；另补一行起炮前清 `$OUTG/VOID_over_${GOLDEN_T}s.txt`——stage0 独有"同参复跑"场景，防上一轮超时残留 VOID 被误读（shot 段 tag 一发一名无此患）。**mock 回归六项全绿**（`e2e_mock_b135/b142_suite_final.log`，驱动 `c40b1a69`/run31 桩 `6535c150`）：selftest｜stage0 正控｜--stage0-verdict 正控｜**超时负控** `GOLDEN_T=1`+`MOCK_SLOW=30` ⇒ 1.1 s 返回 + VOID 落盘 + 精确查零孤儿｜**同参紧接复跑** ⇒ 双锁握上（锁未泄漏）+ 残 VOID 被起炮前清掉｜stage1 四发回归 P1 判词链 rc=0。生产树（真 AIRAN_P）--selftest rc=0（`selftest_prod_b142.log`）。操作学两条：① mock env 多变量挤一行时 sed 整行替换会静默丢钉（本次 CGR/FIX 被吞，靠 gate fail-closed 当场抓出）——证据 env 一律一行一 export；② mock run31 桩常设 `MOCK_SLOW`（缺省不设 = 行为逐字节不变），超时路径从此可常态化彩排。§1/§6 判据一字未改、零新读数、编号停 17、score_run 零调用、runs31/ 零写入、冻结件未动。

**§12 勘正七续续（12-31 棒 143，开跑之前，0 板动作）**：**GOLDEN_T 由"诚实拍 1800"换成"有据钉 600"**——W2 stage0 的 golden 调用与在册 b108/12-31 三枚 golden **逐字节同形**（壳 `35c1b051`/冻结件 `109695bd`/K=50/GPU#6/boost/当前主机当前卡，见 `golden_newshell_k50_prereg_1231.md` §1/§2 与 `d15k50_pool211_result_1231.md` 勘误：`dur=157/157/156 s`），取 600s = 实测 max 162s 的 3.7 倍余量（新主机 CPU 只快不慢）；12-27 的 `dur=4118s` 为 GPU#4 他形，**勿混**（c69_k50_power 页 69min 同）。驱动 md5 换钉 `c40b1a69→f92a9660`。mock 回归七项全绿（`e2e_mock_b135/b143_suite_final.log`）：selftest｜stage0 正控（600 生效路径）｜verdict 正控｜**verdict 负控 wr2g0_evil ⇒ rc=2 禁 stage1**（b136 结论在最终驱动线上复现）｜超时负控｜同参复跑锁+残 VOID｜stage1 四发 P1 判词链。生产树 selftest rc=0。§1/§6 判据一字未改、零新读数、编号停 17、score_run 零调用、runs31/ 零写入、冻结件未动。

**§12 勘正七续续续（12-31 棒 144，开跑之前，0 板动作）**：**stage0 判词链拆掉最后一处自证盲区**——此前 `--stage0-verdict` 的正/负控都喂自造 mock 桩（桩与判分器可能合谋）。本棒改喂**真壳真档案**：b108/12-31 三枚在册 golden 原件（`optwork/golden6_1231/rounds/`，md5 对 `md5_local_b108.txt` 全验；当前主机+当前卡产物）过 `golden_verdict_1228.sh`(`26dafa97`)——**正控三枚 G1 四件齐 rc=0**（C1 含真档尾缀 `bench=82f41c66` 不影响、C4 真值 `on_target=12/11` 过 `>=1` 门）；**负控两枚 rc=3**（D15 轮喂 F13 指纹 ⇒ C3a/C3b 双不过；K 喂 49 ⇒ C1/C2 双不过）。证据 `optwork/w2_ab_prereg_1231_b128/golden_replay_b144/`（真档案目录，按 §12 归档纪律不混 mock）。执行日 wr2g0 的 PASS 形态 = 此三枚逐字段同款。驱动未动（`f92a9660` 不变）。§1/§6 判据一字未改、零新读数（回放不产读数）、编号停 17、score_run 零调用、runs31/ 零写入、冻结件未动。

**§12 勘正七续续续续（12-31 棒 146，开跑之前，0 板动作）**：应用户关切"**板窗宝贵，要一次过完**"两件事。① **板窗时长给出实测锚**：b118 单发 nsys 端到端 **80 s**（`driver.log` 15:08:46→15:10:06，同 argv/同机/同卡，含 CUPTI 慢路径+收尾+sqlite 导出）⇒ stage1 四发标称 ≈6 min（与在册"4 发 ≈6 min"折价吻合，今有单发实测背书）；golden 157 s（b143）⇒ **stage0+stage1 标称合计 ≈10 min，建议订 20 min 连续窗**（标称+一次重试余量）。硬上界（全坏最坏：golden 超时 + 首发超时）：(600+15)+(700+15)+收尾 ⇒ **≤ 23 min 必释放板窗**。② **驱动 v6 = VOID 即 abort**（换钉 `f92a9660→84b9530b`）：v5 的 VOID 只留痕不中止（rc=0 收摊 ⇒ stage1 会把后面三发烧在犯病的板上）；现 stage0/shot 见 VOID ⇒ die rc=3 整案停即放两锁——红灯速查补一行：**die rc=3 = VOID 超时被杀**。mock 回归：正控四发全绿；stage0 超时 rc=2+复跑握锁 OK；stage1 超时首发即整案停。§1/§6 判据一字未改、零新读数、编号停 17、score_run 零调用、runs31/ 零写入、冻结件未动。

**§12 勘正七续×5（12-31 棒 147，开跑之前，0 板动作）**：并掉执行日最后一个手工环——驱动升 **v7**（换钉 `84b9530b→660760c2`）：新子命令 `--stage0-pull` = scp 回传 `runs31/wr2g0` → 自动跑 `--stage0-verdict`（同闸 `W2_USER_NOD=YES`；本地已有 `board_run/wr2g0` 即 die，防新旧档案混淆；回传失败指路"板端原件还在可重试"）。**执行日开轮序列自此全命令化**：`--stage0` → `--stage0-pull` → `--stage1`，无人工敲判分。mock 回归七项全绿（`e2e_mock_b135/b147_suite_final.log`，含重复-pull 负控与 pull 档案直对拍）；生产树 selftest rc=0。§1/§6 判据一字未改、零新读数、编号停 17、score_run 零调用、runs31/ 零写入（mock 树除外）、冻结件未动。

**§12 勘正七续×6（12-31 棒 148，开跑之前，0 板动作）**：b146 同类残留补刀——v7 的 stage1 回传是 `$SCP_CMD … && say`，**scp 失败只沉默不进 die**，会把后面板发烧在丢档的链上（b135 的四件 `-s` 门要到判词前才拦）。驱动升 **v8**（换钉 `660760c2→0666d51c`）：回传失败 ⇒ die 整案停 + 指路"板端原件 `board_run/$TAG/census.sqlite` 还在，可补拉后从该发续"；--dryrun 计划行同步对齐三命令形态（含 GOLDEN_T=600 与两类即停）。mock 回归：正控全链绿；负控 `MOCK_SCP_FAIL=1` ⇒ 首发完成回传失败即停、后续零烧（`e2e_mock_b135/b148_suite_final.log`）。**执行日红灯速查自此三类即停：die rc=2 身份/闸/重复拉｜die rc=3 VOID 超时｜die rc=4 导出坏｜回传失败 die（含补拉续跑指路）**。§1/§6 判据一字未改、零新读数、编号停 17、score_run 零调用、runs31/ 零写入（mock 树除外）、冻结件未动。

## 13 勘正八（12-31 棒 149，开跑之前，0 板动作）：执行日快照 = v8 终形（§12 正文自此停更，执行日只查本节）
**为什么再来一节**：§12 正文是 b137 原稿，其后 b140/143/144/146/147/148 六条勘正把它的操作动作改了个遍
（开轮序列全命令化、GOLDEN_T 1800→600、VOID 升 die、scp 失败升 die、dryrun 对齐）。执行日 30 分钟内不该
让人翻六条补注拼现形——**执行日只查本节**。本节 = §12 正文 + 六条补注的纯复述合成，零新判据、零新读数；
与 §12 正文或补注冲突处**一律以本节为准**；§1/§6 判据一字未改。

**T-0 预检（解闸后第一步；全部只读；任何一条红 = 先汇报再议，不开轮）**——四条沿用 §12 正文，钉按 v8 更新：
① 驱动机 `bash ~/wzong/workspace/airan/optwork/w2_ab_prereg_1231_b128/run_w2ab_b134.sh --selftest` rc=0
（驱动钉 = **v8 `0666d51c`**；内含核对器 `24c78d24`／判分器 `26dafa97`／b133 负控判词链三件）；
② `board_run/new_arm.md5` 在位且两行格式（libcuphy.so + libcuphy_ldpc.so 各一行 md5）；
③ wuyi 立臂操作卡照 §12 正文③ + §9 b132 操作学（源码 bake 唯一正路；全量 build rc=0；普查 12 枚为臂真身；
别拿 scratch 的 `d432b13c` 预填）；
④ 板端只读六钉（远程 gate 会全核）：bench `82f41c66`、run31 壳 `35c1b051`、vectors `be50b5b7`、
fixture `109695bd`、d15 两枚 `51e544ff`+`c47c8edd`、卡 `GPU#6=c1c62524` 空闲（NUMA=1）。

**开轮序列 = 三条命令**（解闸凭据 `W2_USER_NOD=YES` 唯一；**pull 也碰板，同闸**；双锁 `/tmp/gpu6.flock`+`/tmp/dev6.lock` 驱动内握）：
```bash
export W2_USER_NOD=YES
D=~/wzong/workspace/airan/optwork/w2_ab_prereg_1231_b128/run_w2ab_b134.sh
bash $D --stage0        # golden 轮 wr2g0（K=50，50cells，看门狗 GOLDEN_T=600）
bash $D --stage0-pull   # scp 回传 + 自动位级判分；PASS（G1 四件齐）才放行
bash $D --stage1        # 四发 ABBA(B1,N2,N3,B4) → 自动判词 verdict_stage1.txt
```
- `--stage0`：golden 轮 rc≠0 **不** abort（判分不看 run.log）；但 VOID ⇒ **die rc=3 整案停**。
- `--stage0-pull`：本地已有 `board_run/wr2g0` ⇒ die（防混档，先移走）；判分 PASS 形态 = b144 三枚真档
  （`golden_replay_b144/`）逐字段同款；判分 rc≠0 驱动内嵌同闸 ⇒ 纪律上到不了 `--stage1`。
- `--stage1`：逐发 gate（bench/run31/判分器/fixture/vectors 身份 + 臂指纹 NEW1/NEW2 对 new_arm.md5 + NUMA），
  任一 die 即整案停；四发齐后自动出判词（`w2_nsys_ab_b128.py`，pipefail，勿信半截判词）。

**窗口预算（b146 实测锚）**：golden 实测 157s + 四发 ≈80s/发 ⇒ 全链标称 ≈10min；**订 20min 窗**；全坏最坏硬上界 ≤23min 必释放。

**红灯速查（v8 终形：四类全部整案停，无一类沉默续跑）**：
| 信号 | 含义与处置 |
| --- | --- |
| die rc=2 | 身份门不过 / 双锁被占 / 缺 `new_arm.md5` 或格式坏 / `W2_USER_NOD` 未给 / 本地 `wr2g0` 重复拉 |
| die rc=3 | VOID 超时（stage0=GOLDEN_T=600s、stage1=GTIME=700s，**两腿均 exit 3**）⇒ 该发作废、整组已被杀；**到点只有 VOID 文件一个信号，没有 timeout 退出码可看**（b140）；查 nvidia-smi 残留 |
| die rc=4 | sqlite 导出坏 |
| 回传失败 die | scp 半路断 ⇒ 整案停；板端原件还在（stage0=`runs31/wr2g0`、stage1=`board_run/<TAG>/census.sqlite`），补拉后可从该发续（b148） |

**读数口径唯一正本仍是 §6**（P0 `|Δ|med≤2.0us`；P1 四档：≤−8 成立 / (−8,−3] 灰带 / >−3 判死 / <−25 不计分且 C4d 查仪表）——本节一字未改，只指路。
**跑完归档**：`verdict_stage1.txt` + 四发 `provenance.txt` + `census.sqlite`×4 入 `e2e_mock_b135/` 同级新证据目录（真数据勿混 mock）；P1"成立"才准谈阶段 2（`W2_STAGE2=YES` 另闸，另棒成文）。
**钉表（v8）**：驱动 `0666d51c`｜核对器 `24c78d24`｜判分器 `26dafa97`｜b118 真驱动 `e9029db5`（argv 基准）｜GOLDEN_T=600（b143 钉）｜GTIME=700｜卡 `GPU#6=c1c62524`｜NUMA=1。
**边界**：零新读数、`score_run` 零调用、`runs31/` 零写入、候选编号停 17、G11 不碰；本页 §1/§6 判据一字未改。

## 14 勘正九（12-31 棒 150，开跑之前，0 板动作）：主判尺实时身份门——§13 钉表唯一更新行 = 驱动 v9
**抓到的不对称（对 §13 快照做逐行审计的产出）**：判尺身份两处腿两样待遇——stage0 位级判分器 `26dafa97` 在
`--stage0-verdict` **运行时**有 md5 门；stage1 主判尺 `w2_nsys_ab_b128.py`（`24c78d24`，§10 换钉在册）却只被
`--selftest` 检查，而 selftest 与 `--stage1` 是两个独立调用——T-0 预检之后尺被改动/损坏，四发烧完、判词照出，
事后才知尺坏（档案虽在本地可重判，但白烧 ≈6 min 板窗且当日易误读"已出判词"）。
**v9 换钉 `0666d51c → 262658b5`**：`--stage1` 入口（**烧发前**，非判词前）加 `md5sum w2_nsys_ab_b128.py` 门，
不等 ⇒ die rc=2 整案零烧。取"烧发前"与 b148"不烧后续发"同哲学：尺坏一枚发都不烧。
**同类残留排查（本轮全扫，结论=仅此一处）**：`--stage0-verdict` 有运行时门（`26dafa97`，本棒复核在场）；
`gen_yaml_b115.py` 本体未钉但**产物端**有 ULO 身份门（输出钉比本体钉更强，不动）；`w2_verdict_b128.py`(`d9a9fc79`)
系 b128 烟测件不在执行日链上，无涉。
**mock 回归**（`e2e_mock_b135/b150_suite_final.log`）：正控全链 stage0→pull→stage1 rc=0（mock 树核对器与生产
逐位同 `24c78d24`，P1 判词链照打）；负控篡改 mock 树核对器一行 ⇒ stage1 入口 die rc=2，**shot 计数 0、
B4 provenance mtime 不变**（四发零烧实证）；dryrun 计划行未受扰动；生产树 selftest rc=0。证据 `driver_md5_b150final.txt`。
**对执行日的影响（只此一行）**：§13 钉表"驱动"行以本棒 **v9 `262658b5`** 为准——T-0① selftest 验的是驱动真身，
解闸后自动核到 v9，无需人工比对；§13 其余内容（流程/红灯表/窗口预算/其余钉）照旧有效，红灯类别不变（新门即 rc=2 身份类）。
**边界**：§1/§6 判据一字未改、零新读数、编号停 17、`score_run` 零调用、`runs31/` 零写入（mock 树除外）、冻结件未动。

## 15 勘正十（12-31 棒 151，开跑之前，0 板动作）：门矩阵全景审计收口 + v9 头注同步换钉 `262658b5 → efa1fc1e`
**审计范围（承 §14 逐行审计法，把"哪层身份在哪被咬"全图扫一遍，四项现场核实）**：
① **两腿远程全门共用同一 `gate()`**：stage0 golden 也跑在 `libs/w2ab` 上 ⇒ 与 shot 同样吃六钉 + 臂指纹
（w2ab 腿 `NEW1/NEW2` 未注入直接拒跑）+ UUID@#6 + numa + 空闲 + 双锁——stage0 与 shot **无不对称**
（`gate "$P/libs/w2ab"` 与 `gate "$L"` 同函数现场）；
② 判词管道"pipefail 已开"非虚言：驱动第 11 行 `set -uo pipefail` 在场（§12/§13 红灯表该条背书落实）；
③ `set -u` 下无裸引用：`BASE_MD1/2`=`51e544ff`/`c47c8edd` 及 BENCH/VEC/ULO/R31/CGR/FIX 缺省全在位
（ULO 缺省 `33973688` = b139 在册钉，与 §13 六钉一致）；
④ **唯一瑕疵 = 头注仍写 v8**——执行日操作者打开文件第一眼读到旧版本行（150 的门不在其列）。
**处置**：头注同步 v9 并补 150 行，换钉 `262658b5 → efa1fc1e`——python 整行唯一匹配替换（count==1 断言）
证明**仅头注一行变，行为字节不变**。**§13/§14 两处"驱动"钉值一律以本棒 `efa1fc1e` 为准**；
§14 立的规则不变且本棒恰为其首个活学：T-0① selftest 验驱动真身，钉值刷新无人工比对负担。
**回归**（`e2e_mock_b151_suite.log`）：mock 正控全链 stage0→pull→stage1 rc=0（P1 判词链照打）；生产树 selftest rc=0。
钉证 `e2e_mock_b135/driver_md5_b151final.txt`。
**门矩阵收口结论**：判尺身份（§14）+ 两腿板门（本节①）+ 管道语义（②）+ 裸引用（③）四层全闭，
"点头→上板"链上身份类风险自此无已知未钉环节。
**边界**：§1/§6 判据一字未改、零新读数（mock 合成不产在册读数）、编号停 17、`score_run` 零调用、
`runs31/` 零写入（mock 树除外）、冻结件未动。

## 16 勘正十一（12-31 棒 152，开跑之前，0 板动作）：臂语义门成文——堵上 md5 门的自证盲区
**抓到的最后实物缺口（Q1 关键路径唯一未工具化环节）**：驱动远程门对臂只做 `.so md5 == new_arm.md5`，
而该 md5 本就是 wuyi 从同一产物导出 ⇒ **自证**：防"落盘后漂移"，不防"臂压根不是 W2 形"。b132 run1 恰是活例
（`-DCH_EST_MN_PRE` 不进 nvcc，全量构建 rc=0 实为基线形——md5 若照该产物导出，全链照样绿到烧完 20min 窗）。
§9 操作学"以普查 12 枚为臂真身"至今只是散文，无执行日工具。
**交付**：`opt/scripts/armcheck_w2arm_b152.sh`（钉 `414ec4c5`；只读 cuobjdump，秒级 CPU，板上/本地皆可）。
判据 = 靶模板 `ch_est32windowedChEstPreNoDftSOfdm` **12 枚实例 REG 全 48**。区分力非拍脑袋：本棒真档对拍实测
两臂 REG 分布**完全分离**——W2 形（b132 scratch 真臂 `d432b13c`）= `12×48`；基线形（在册臂 `c69_1225`）
= `6×71+3×77+3×78`（枚数同为 12，唯 REG 堆不同 ⇒ 必须比 REG 堆不能只比枚数）。
**四用例回归全兑现**：正控 scratch 真臂 PASS rc=0｜负控 1 基线形臂 REJECT rc=1（恰命中 b132 弯路形）｜
负控 2 无靶模板的 ldpc 库 REJECT rc=1｜负控 3 不存在路径 rc=2。**过程留痕**：首版脚本自身 awk 漏 `want=0`
状态复位被正控当场打回（全库 1000 枚入窗），即修重跑四例——工具先被自己的正控烧过才算数。
**执行日位置 = T-0 预检新增第⑤条**（wuyi 立臂落盘后、上板前，对臂树 `libcuphy.so` 跑一次；纯只读，与 T-0
其余四条同边界）。与 §9 全量普查**互不替代**：普查（指令数差 +136~288×12）留在 wuyi 立臂操作卡③做深门，
armcheck 做 T-0 快门。**驱动不动**（v9 md5 门防漂移、armcheck 防错形，各司其职，不再换钉）。
**边界**：§1/§6 判据一字未改、零新读数（对拍为静态资源普查非性能读数）、编号停 17、`score_run` 零调用、
`runs31/` 零写入、冻结件未动。

## 17 勘正十二（12-31 棒 153，开跑之前，0 板动作）：wuyi 立臂操作合成页指针
§12 正文③ + §9 b132 操作学 + §16 语义门合成**可照抄链**，落独立页
`opt/notes/w2_arm_bake_card_1231_b153.md`（零新机制/零新读数，判据正本不动）：在册输入五件全带钉
（含 bake 形实物 `aae13f86` 与演练模板 `run_rehearsal2_b132.sh` 现场在盘核实）、bake 四行原文、
尾参 -D 禁用红线、三道语义门（gate b / 普查 12 枚 / armcheck 12×48，含"只比枚数会漏必看 REG"速记）、
第 6 步执行日碰板段与 `new_arm.md5` 原生 md5sum 两行格式、"别拿 d432b13c 预填"照登。
wuyi 立臂自此单页可执行；本页 §1/§6 一字未改，编号停 17，冻结件未动。

## 18 勘正十三（12-31 棒 155，开跑之前，0 板动作）：快照 v2 = §13 的接替件（执行日自此只查 §18）
**为什么再来一版快照（自造缺陷自纠）**：§13 立约"执行日只查本节"，但其后 §15 换了驱动钉（`efa1fc1e`）、
§16 加了 T-0 第⑤条（armcheck）、§17+wuyi 卡把立臂改造成 T-0 的前置工序（`new_arm.md5` 的产生方式在 §13
成文时还不成立）——literal 执行"只查 §13"会同时漏掉这三处。快照契约再次碎在增量勘正下，这次一次修净：
**本节接替 §13 成为唯一快照；§13 停更留存；与 §12~§17 任何文字冲突以本节为准。本节 = 纯复述合成，
零新判据零新读数；§1/§6 判据一字未改。**

**T-0 预检（解闸后第一步；全只读；任何一条红 = 停手汇报，不开轮）**——五条：
① 驱动机 `bash ~/wzong/workspace/airan/optwork/w2_ab_prereg_1231_b128/run_w2ab_b134.sh --selftest` rc=0
（驱动真身应 = v9 `efa1fc1e`；selftest 内含核对器 `24c78d24`/判分器 `26dafa97`/b133 负控判词链）；
② `optwork/w2_ab_prereg_1231_b128/board_run/new_arm.md5` 在位且两行 `md5sum` 原生格式
（**由 wuyi 卡 §6"本地导出"产生**——别改用板端导出，那会把驱动臂门退化为自证，卡 棒154 机理注）；
③ wuyi 卡第 4 步三门证据齐（gate b 2/2｜普查真差异恰 12 枚 windowed + ldpc 0｜armcheck PASS）随臂支落档；
④ 板端只读六钉照 §13④（bench `82f41c66`/run31 壳 `35c1b051`/vectors `be50b5b7`/fixture `109695bd`/
d15 `51e544ff`+`c47c8edd`/卡 `GPU#6=c1c62524` NUMA=1）——远程门当日还会全核，先手核省窗口；
⑤ 对臂树 `libcuphy.so` 跑 `opt/scripts/armcheck_w2arm_b152.sh`（钉 `414ec4c5`）复认 **PASS(12×REG48)**
（卡 1~5 步已跑过，此处为 T-0 快门复认；REJECT ⇒ 停，绝不带基线形上板）。

**开轮三命令、窗口预算、红灯四类表：全部照 §13 原文继续有效**（`--stage0`→`--stage0-pull`→`--stage1`，
`W2_USER_NOD=YES` 唯一解闸凭据且 pull 同闸；GOLDEN_T=600/GTIME=700；全链标称 ≈10min、订 20min、硬上界
≤23min；红灯 rc=2/rc=3 VOID 两腿/rc=4/回传 die 含补拉续跑——见 §13 表，一字未动）。
**判词 PASS 形态**仍 = b144 三枚真档逐字段同款（`golden_replay_b144/`）。

**钉表终版（v2，本节为唯一正本）**：驱动 `efa1fc1e`（v9）｜armcheck `414ec4c5`｜核对器 `24c78d24`｜
判分器 `26dafa97`｜b118 真驱动 `e9029db5`｜overlay `395ad11b`（bake 形实物 `aae13f86`）｜
GOLDEN_T=600｜GTIME=700｜卡 `GPU#6=c1c62524`｜NUMA=1。
**边界**：编号停 17、`score_run` 零调用、`runs31/` 零写入、G11 不碰、冻结件未动。
