# base bump 26-2 → 26-3：迁移台账与**口径作废清单**

> **先读这一段。** 本分支 `opt/cmcc-l20-rebase-26r3` 是把 `opt/cmcc-l20`（基线
> `4f65f97` "Release 26-2"，tag `prebase-26r2-1223` = `d1e221d`）整体 rebase 到上游
> `1e1dc27` "Release 26-3" 之后得到的**迁移基线**，不是交付档。
>
> * 交付档仍在 `opt/cmcc-l20`（26-2 基）：K=49 交付 / K=50 严判据档、全部 md5 锚点、
>   逐核 SASS 期望值都只对那一支成立。
> * 本分支**还没有在板子上跑过任何一轮** golden / 容量。下面"逐枚处置"里凡是
>   "被上游取代 / 前提失效"的枚次，收益一律按 **0** 计，直到在 26-3 上重测。
> * rebase 只保证两件事：**(1) 文本按上游新核体逐处核对过，没有静默改数值；
>   (2) 从本分支重建能配通、编通**。数值口径要靠后面的板上重测重新结清。

## 1 迁移坐标

| | |
|---|---|
| 上游新基线 | `1e1dc27` "Release 26-3"（`aerial-sdk-version` = `26-3-cubb`）|
| 上游中间被跨过的 3 枚 | `1d15a7e` 26.2.1 / `8881528` **26-3**（约 4900 文件）/ `1e1dc27` Doc |
| 旧基线（交付档所在） | `4f65f97` "Release 26-2"，分支 `opt/cmcc-l20` @ tag `prebase-26r2-1223` |
| merge-base | `4f65f97` |
| 本分支 | `opt/cmcc-l20-rebase-26r3` = 63 枚重放 + 排雷/构建修复 |
| 编译门 | `.30` + `/usr/local/cuda-12.8`：`bash opt/scripts/build_repro.sh bench` |

`rerere.enabled=true`：所有冲突解法已进 rerere 缓存，后续再 rebase 不会重解一遍。

## 2 为什么 26-3 上部分优化"不是冲突问题，而是前提没了"

26-3 恰好重写了我们收益最大的几个文件，而且用的是**另一套设计**：

| 我们的手段（26-2） | 26-3 的对应改动 | 结论 |
|---|---|---|
| optN/optU：把 `prepare_crc_buffers` 的搬运折进 DL CRC 核 + 收缩空转网格 | 新增 `crcDownlinkPdschAlignedCodeBlocksKernel` + `consumeSegmentsFromTbKernel`（TB 核直接把 CB 分段写进最终 LDPC 布局）| **同一件事上游做了**；fold 调用点摘除，宏缺省复位 0 |
| sp4：DL CB-CRC 分段（`cbCrcSeg24`） | `crcDownlinkPdschCodeBlocksKernel` 重写为 `PDSCH_TB_WORDS_PER_THREAD=4` 分段/clmul | helper 无消费点 ⇒ `CUPHY_DL_CRC_CB_SEG` 复位 0 |
| OPT1221：上行 CRC per-UE 前缀递推 thread0 化 | 描述符新增 `usePrecomputedOffsets`，前缀和改由 **host 预计算**（`tbOutputByteOffsets` / `precedingCodeBlocks`）| 前提（核内每线程重算前缀和）消失 ⇒ 整枚不带 |
| S2：软解调按 deRM 布局散射写 HARQ | `eqMmseSoftDemapKernel_v4` 的 smem/系数瓦片所有权重构 | **需要人工重写的特性移植**，非机械冲突 ⇒ 整簇回退 |
| DL CRC-24 逐字乘法改查表分段（下行部分） | 下行 TB/CB 两核都重写 | 只保留**上行 PUSCH** TB-CRC 分段（`CRC24A_SEG_WORDS`，仍生效）|
| 7.2-E 专用 `update72e*` 图更新路径上的改动 | 上游删除该路径（`pusch_rx.cpp` 净 −1130 行） | 落点消失，取上游 |

**移植判据（本分支唯一硬规矩）**：先读 26-3 核体确认前提（早退条件 / grid 语义 / shmem 布局 /
描述符签名）是否成立；成立才叠加，不成立就**宁可不带并在本文件写明"前提失效/被上游取代"**，
绝不静默改数值路径。尤其警惕"开关缺省 0 但交付构建用 `-D` 打开"的静默错误陷阱 ⇒ 一律摘除调用点。

## 3 仍然保留的优化（26-3 上语义不变，收益待重测）

* `1dd8992` deRM 前置 helper 空转塌缩（缺省几何改挂上游 `bufferGridDim`）
* `29ac6bd` 上行 PUSCH TB-CRC 查表分段 + `f6a5d5c` 上行 CB staging 向量化出栈
* `39e8515` CC 8.9 注册 ALGO201/203/103（26-3 把 200 系列改名 `z256up`→`z32up`，按新名注册）
* `3abea3b` ⭐ deRM「DTX 尾区零填充」裁剪（单项最大收益）
* `320c4c6` deRM `half2` 向量化落盘（与上游新 fast path 并存，三条路径写入值逐位一致）
* `fa59b54` + `5c8e311` ALGO103 位签名迭代早停（ET）+ 宏缺省固化
* `b600171` 规避 driver 570.86.10 aarch64 `cuGraphUpload` SIGSEGV
* `1677e65` [PDBG] 编译期默认关闭（6/8 站点存活，另 2 处随 `update72e*` 一起消失）
* `a696dd2` 里的 opt1219A（RSRP/RSSI 挂到 deRM clamp 之后）与 opt1219 图调度改动

## 4 逐枚处置台账（rebase 现场记录）

- [2/67] 1dd8992 rate_matching OPT1218 helper 空转塌缩：保留，缺省几何改挂上游 bufferGridDim（helper 核已 grid-stride）。
- [3/67] crc seg24：**只保留上行 PUSCH TB-CRC**；下行 crcDownlinkPdschTransportBlockKernel 的 seg24 改动**丢弃取 26-3**
  （26-3 重写为 PDSCH_TB_WORDS_PER_THREAD=4 分段/clmul + tbProduct 分组折叠 + cbSegmentedGridSizeTBX(+1 tile) 几何，
   我们的 tbSize/blockSize 平铺前提不存在）。DL setup 的 gridSizeTBX 同样取 26-3。
- [4/67] ldpc 注册：26-3 把 200 系列改名 z256up -> **z32up**（201/203 同号）；注册行按新名重写；
  ALGO103 上游已在 CC_8_9 自注册 ⇒ 删掉我们的重复行。200 系列上游仍只在 CC_9_0/10_0/12_x 注册 ⇒ 本枚前提仍成立。
- [5/67] crc 向量化出栈 crcCopyStagedBytes：**只保留上行 PUSCH CB**（helper 仍被上行使用）；
  下行 crcDownlinkPdschCodeBlocksKernel 的 byte-wise 出栈循环已被 26-3 重写成分段/clmul 形态 ⇒ **丢弃取 26-3**。
- [6/67] pusch_rx cuGraphUpload/PATCH(dbg)/opt1219A：两处冲突块都是 26-3 **已删除的 update72e* 函数**
  （7.2-E 专用 update 路径被上游删掉，pusch_rx.cpp 净 -1130 行）⇒ 取 HEAD（这些函数不再存在）。
  存活部分：构造函数 2 处 PATCH(local)、updateFullSlotGraph / updateFullSlotOffloadingGraph 里的
  PATCH(dbg) 4 枚 env 开关 + PATCH(local) 注释、**opt1219A（RSRP/RSSI 挂到 deRM clamp 之后）两处 create*Graph 完整保留**。
- [7/67] rate_matching OPT1219J（deRM half2 向量化落盘）：26-3 在同一位置新增了自己的 fast path
  （无 overlap + 无回绕 + k0<Kd 的完整 tile 直接算下标，仍是 2B 标量写）。处置 = **两条都留**：
  先走上游 fast path，`else if constexpr (ndi && half)` 接我们的 half2 向量化，再 `else` 回落标量。
  三条路径写入值逐位一致；**性能归属要在 26-3 上重测**（CMCC 工作点大概率落上游 fast path，
  我们的向量化可能只在部分 tile 生效 ⇒ 这一项的收益不能沿用旧数字）。
  同时清掉 crc.cu 里 git 把我们的 `crc24aRingMul(...)` 尾巴当 context 漏进 DL 核的两行（会导致括号失衡）。
- [8/67] ⭐optN（下行 FEC 转置拷贝折叠进 CRC 消费者，省 13.7MB/slot）+ optU（prepare_crc_buffers 网格收缩）：
  **两条在 26-3 上都没有落点，判为"前提失效/被上游取代"，只保留了工具与 inert 脚手架**：
  * 26-3 把 `crcDownlinkPdschCodeBlocksKernel` 整体重写，并新增 `crcDownlinkPdschAlignedCodeBlocksKernel`
    + `consumeSegmentsFromTbKernel`（TB 核直接把 CB 分段写进 d_codeBlocks，注释原话
    "Data and filler bytes are already in final LDPC layout"）⇒ **上游用另一套办法做了同一件事**
    （消掉"先转置落盘再读回"的往返）。我们的 fold 依赖旧核的 `shmem_CB_input_bytes/CB_input_words` 布局，
    在 26-3 里无处安放。
  * 因此 fold 的**全部调用点**（general CB 的 `#if(CRC_KEEP_PREPARE_COPY)` 分支、prepare_crc_buffers 的
    `if(not_in_testing_mode) return;`、`g_crcOrigTBBase` 发布、CRC_PREP_H2D、optU 网格收缩）**已从 26-3 树上摘掉**。
    这步是**主动排雷**：这些开关默认 0（inert），但交付构建习惯是 `-DCRC_FOLD_PREPARE=1 -DCRC_PREP_MIN=1`，
    在新核体上打开会**静默改写 shmem/停掉 prepare 的 staging** ⇒ 数据错但不报错。宁可摘掉。
  * 保留：PROBE（CRC_DL_FP 指纹）与 fold 计算本体 `crcFoldStageWord/crcFoldTbOrigin`（仍在 `#if(CRC_FOLD_PREPARE)` 内），
    以及 general CB 核出口的 `g_dlfp_crc/g_dlfp_ctas` 指纹与 setup 里的 `dlfpReport` ⇒ 将来重做 optN 时可直接复用。
  * `cuphySetupPrepareCRCEncode` 的网格计算**已还原成上游原样**（含 `max_TB_elements` 的 +1 语义）。
  * ⇒ **交付影响**：optN/optU 的容量收益（§7.8/§7.9：42→43、K=43 上行 3.5%→4.7%）在 26-3 基上**不成立也不可沿用**，
    要用 26-3 的 aligned/consumeSegments 路径重新量一版；K=49/50 的数字全部属于 `prebase-26r2-1223` 旧基线。
- [9/67] ⭐channel_eq S2 融合（软解调按 deRM 布局散射写 HARQ，省掉 LLR 一写一读）：**整枚未移植**。
  26-3 把 `eqMmseSoftDemapKernel_v4` 的 smem/系数瓦片所有权重构了（`eqSdScRaw` 由入口分配后传入、
  `eqSdPrbGroupSize/eqSdBlockTones/eqSdSymRows` 几何函数化），而我们的 S2 尾段假设 `sC[N_BS_ANTS][N_MAX_DMRS_SYMS][2*133]`
  这种共享数组直接按引用传入 ⇒ 9 处冲突全是同一处签名/几何冲突。**这是需要人重写的特性移植，不是机械冲突**。
  处理：`channel_eq.cu` **还原成 26-3 原样**（含删掉可干净落地的 222 行 S2 脚手架
  `g_rmFuseDesc/g_s2RmDelta/cuphySetRmFuseDesc/...`，以及 `layerIdx = s2FoldGeo ? ... : blockIdx.y` 那一行）。
  排雷理由：交付档 `g_s2Fold=1` 是缺省，若只留下这一行几何改写而删掉散射尾段，
  `layerIdx` 会按折叠几何取值但后面按 blockIdx.y 的语义读 ⇒ **静默数值错**。宁可整枚不带。
  ⇒ 后续 dd5f9ac（pusch_rx 侧 S2 门控）、3e849e4（deRM 瘦核化）、470601b（S2 缺省开关）、
     fd28d2e（cuphy.map 导出 S2 旋钮）都失去落点，一并取上游；S2 整簇要在 26-3 上重做+板验。
- [dd5f9ac→fb8f2b1] pusch_rx S2 宿主侧门控：能干净落地但**引用了已删除的 channel_eq 侧符号** ⇒ 与 3e849e4 一起回退
  （见下条"残留清扫"）。
- [3e849e4] deRM 融合态瘦核化 + gridDim.x 2→1：**未移植**（`g_rmFuseOn`/`g_s2RmFuseOnHost` 随 S2 一起没了落点）。
  冲突 3 处取上游，另外把可干净落地的 S2 残留全部清扫回上游形态：
  `s2FuseSkipData` 声明与 6 处门（llr_vec_in 三元 / layer_map 填充 / llr0,llr1 预取 / smem_cli 广播 /
  `__syncthreads()` / 主循环跳过注释）、`de_rate_matching_global2` 序言里的 `g_rmLastOut/g_rmLastDesc` 探针、
  宿主侧 `S2_THIN_GX1` 的 gridDim.x 2→1。**为什么必须扫**：这些门读的是 `g_rmFuseOn`；一旦 channel_eq 的散射核不在
  而门仍被打开（交付档 S2 缺省 on），数据段会**没人写**⇒ 静默错误。现在该文件对 S2 的引用数=0。
- [bf309f4] ⭐OPT1221 上行 PUSCH CRC 前缀递推 thread0 化：**被上游 26-3 原生取代 ⇒ 整枚丢弃（取 HEAD，3 处冲突全 keep HEAD）**。
  26-3 给 `puschRxCrcDecodeDescr_t` 加了 `usePrecomputedOffsets`，并在 `cuphySetupUplinkPuschCrcDecode`
  里走 host 侧预计算（`desc.tbOutputByteOffsets[blockIdx.y]` / `desc.precedingCodeBlocks[blockIdx.y]`，
  见 /tmp/crc_26r3.cu:633/772/880/2702）——**连"块内每线程重算前缀和"这个前提本身都没了**，
  比我们的"thread0 算一次再广播"更彻底（前缀和挪出了 kernel）。
  另外 ours 侧引用了 26-3 已删除的 `cbBase` 局部量 ⇒ 强行保留根本编不过。
  ⇒ **交付影响**：OPT1221 的收益（§7.15：48→49）在 26-3 基上**不可沿用**；
     26-3 是否更快/更慢要重新测（预计算偏移多一次 host 侧 H2D，但省掉 kernel 内的 O(y) 串行链）。
     K=49/50 全部数字仍只属于 `prebase-26r2-1223`。
  ⇒ 后续 8ad1757（把 OPT1221_T0PREFIX=1 烤成交付缺省）同判：取 HEAD，不移植。
- [8ad1757] build(crc) 把 `-DOPT1221_T0PREFIX=1` 烤进源码默认值：随 bf309f4 同判 **整枚丢弃**（冲突 1 处 keep HEAD，结果空提交 ⇒ skip）。
  26-3 的 `usePrecomputedOffsets` 已经把这段前缀和挪出 kernel，"缺省 0 会静默丢掉 12µs"这个复现性缺陷在本基上不存在。
- [02b43de 排雷 ⇒ 见 rebase 完成后的专门 commit] ⚠ 该枚（把 `-DCRC_FOLD_PREPARE=1 -DCRC_PREP_MIN=1` 烤成源码缺省）**自动合上了**，
  但 a696dd2 已在 26-3 基上摘掉 optN/optU 的**全部消费点**（26-3 用 `crcDownlinkPdschAlignedCodeBlocksKernel`
  + `consumeSegmentsFromTbKernel` 另做了一遍同一件事）⇒ 这两枚缺省 1 在本基上**没有任何消费点，只剩误导性**，
  而且 `#if(CRC_FOLD_PREPARE)` 里的 `crcFoldTbOrigin(const PdschPerTbParams*)` 读的是旧描述符字段，
  26-3 若改过 PdschPerTbParams 会**直接编不过**。
  ⇒ 处置：rebase 跑完后单独一枚 commit 把缺省**复位为 0**（inert 脚手架保留但不参与编译），
     并在说明里写死：optN/optU 的 109µs 收益属于 26-2 基，26-3 上要用 aligned/consumeSegments 路径重新量。
- [b65d14c] ⭐sp4 DL CB-CRC 分段化进默认：**DL 核部分整枚丢弃（取 HEAD），只保留 crc_seg24.cuh 的勘误 8 行**。
  26-3 已把 `crcDownlinkPdschCodeBlocksKernel` 重写（`PDSCH_TB_WORDS_PER_THREAD=4` 分段/clmul +
  `consumeSegmentsFromTbKernel` 直接落 LDPC 布局），ours 侧那 153 行是**旧树 DL 核体被 git 当 context 漏进来**的形态，
  强留会把 26-3 的新核体踩掉。
  ⇒ 副作用（排雷项，rebase 后专门 commit 处理）：`cbCrcSeg24()`（`#if CUPHY_DL_CRC_CB_SEG`，缺省 4）
     在本基上**没有任何调用点**（唯一消费者就是被丢弃的 DL 分支）⇒ 缺省复位 0，
     避免"看起来 DL 分段已开"的误导（上行 TB-CRC 的分段是另一条：`CRC24A_SEG_WORDS`，仍生效）。
  ⇒ 交付影响：sp4 的 PDSCH 收益（K=50 max 359.4）属于 26-2 基；26-3 的 DL CB-CRC 已是另一套实现，需重量。
- [1677e65] ⭐[PDBG] 编译期默认关闭：**保留（6/8 站点存活）**。冲突那 744 行是 26-3 已删除的
  `update72eFullSlotGraph` / `update72eFullSlotOffloadingGraph` 两个函数体（7.2-E 专用路径）⇒ 该 2 个站点随之消失，取 HEAD。
  存活：文件头 `CUPHY_PUSCH_RX_PDBG`(缺省 0) + `CUPHY_PDBGF` 宏 + `updateFullSlotGraph` 3 处 + `updateFullSlotOffloadingGraph` 2 处；
  全文件裸 `fprintf(stderr,"[PDBG]` 计数 = 0（验收门 `strings bench | grep -c PDBG` 前提成立）。
- [76d319e 预判修正] 原以为"pusch_rx 交付态=tip+S2 fuse delta ⇒ 取 HEAD"，实际按上面逐枚判定。
- [470601b] S2 运行期开关缺省改交付态（S2_FOLD=1 / S2_THIN_GX1=ON）：**整枚丢弃**（两文件冲突均 keep HEAD ⇒ 空提交 skip）。
  S2 融合簇在 26-3 上无落点（见 [9/67]），"缺省开"失去对象。
  ⇒ 复核：channel_eq.cu 现在与 26-3 **逐字节相同**；rate_matching.cu 内 S2 引用数 = 0；
     唯一残留是 pusch_rx.cpp 的 5 处 S2 引用（extern cuphySetRmFuseDesc/cuphySetRmFuseOn + 宿主门控块）
     ⇒ **会导致 libcuphy_channels 链接期 undefined reference**，rebase 完成后第一枚 sweep commit 处理。

## rebase 跑完之后的排雷（已提交）
- [排雷①] a4ac156 S2 宿主侧残留 169 行 + cuphy.map 4 枚导出回退。
  原因：extern "C" cuphySetRmFuseOn/cuphySetRmFuseDelta 已无定义体 ⇒ libcuphy_channels 链进 bench 时
  是链接期 undefined reference；且 rate_matching.cu 的 g_rmFuseOn 门已随瘦核化回退，宿主再下发"融合开"=数据段没人写。
- [排雷②] 83e3637 CRC_FOLD_PREPARE/CRC_PREP_MIN→0、CUPHY_DL_CRC_CB_SEG→0，
  并删掉 rebase 在 crcDownlinkPdschCodeBlocksKernel 里留下的**孤立 #endif**（"#endif without #if"，直接编不过）。
- [门 b] opt/scripts/build_repro.sh 的门 b 原要求 .dynsym 里 S2 fuse 旋钮"恰好 2"，26-3 上判据反向 ⇒ 改成"必须 0"；
  收尾的运行期 NOTE 同步刷成 26-3 口径（S2_* 三枚旋钮在本基上不存在）。
- [新环境坑] 26-3 把 pyaerial 从 **pybind11 换成 nanobind**（要求 2.5...<3），本机 oran venv 是 nanobind 3.1.0
  ⇒ configure 直接失败。库+bench 不需要 pyaerial ⇒ 复现口径加 `-DENABLE_PYAERIAL=OFF`（待写进 configure_repro.sh 头部与 BUILD_REPRO.md）。

## 5 口径作废清单（**别把这些数字搬到 26-3**）

| 项目 | 状态 |
|---|---|
| K=49 交付 / K=50 严判据、`PUSCH1 med/max` 全部数值 | 属 `prebase-26r2-1223`（26-2），本分支未测 |
| 六件产物 md5 锚点（`libcuphy.so 639ca66a` / `libcuphy_ldpc.so e5db91ea` / bench `82f41c66` …） | 属旧基线 + 旧工具链组合，本分支重建必然不同 |
| `BUILD_REPRO.md` 钉的 `d3a009d`、`fdbc3b9` 里的 md5 锚点表 | 26-3 上全部失效 |
| 逐核 SASS 期望 `kernels_total=361` / `differing=7` 名单 | 26-3 核集已变（新增/改名/重写），期望值待重测 |
| optN/optU 的 `UL +85.6µs / PDSCH +23.5µs`、sp4 的 `PDSCH max 359.4`、OPT1221 的 `−12µs`、S2 的 `+109µs 核时换墙钟` | 前提没了 ⇒ 按 0 计 |
| `S2_FOLD` / `S2_THIN_GX1` / `S2_NO_FUSE` 三枚运行期旋钮 | 本基上**不存在**（`channel_eq.cu` 与上游逐字节相同）|

## 6 本分支的验收状态

| 门 | 状态 |
|---|---|
| 63 枚逐处人工核对 + 三重自检（冲突标记 / 与上游逐 hunk / 花括号+预处理配平）| ✅ |
| 41 个改动文件 pp/括号配平、`.py` py_compile | ✅ |
| CUDA 12.8 `build_repro.sh bench`（configure → 编译 → 硬门 a/b/d + 普查门 c → md5）| ✅ 12-23 06:47 UTC @ `.30`：门 a `PDBG]`=0 / 门 b S2 fuse 导出=0 / **门 d：278 个 target 零 conda 依赖，且无 WARN**（关掉 python 模块后）/ 门 c `kernels_total=360 differing=0`。产物 md5 `libcuphy.so 8a7c3360369d37a98a53a9a2d7e1d874`、`libcuphy_ldpc.so 27a9b73087b7358a55b344dc5edce301`、`cubb_gpu_test_bench 7160e06eb128d12bdf296ef1a234ecb2`——**关 python 模块前后这三枚逐字未变** ⇒ 那扇门动的不是交付面。|
| 门 d 自身的反例自检（判据改过，必须自证）| ✅ 四条假建树：交付面混 conda fmt ⇒ FAIL；非交付 target 命中 conda include ⇒ FAIL；干净 ⇒ PASS；只带 `$PYBIN` 的 CPython 头 ⇒ PASS+WARN。沙箱 `~/wzong/workspace/airan/logs1223/gated/`（在树外，不进档案）|
| 板上位级 golden（`[ref_check K cells] PASS`）| ❌ 未跑 |
| 板上容量（同臂 ≥6 轮 PASS）| ❌ 未跑 |
| 跨壳复现 | ❌ 未跑（旧基线上也还没结清）|

⇒ 在此之前，**交付档位不因本分支改变**。

## 7 26-3 上的构建配方变更（复现必读）

1. `bash opt/scripts/build_repro.sh bench` 现在自带三枚缺省关闭的子栈开关：
   * `-DENABLE_PYAERIAL=OFF`：26-3 把 pyaerial 从 pybind11 换成 **nanobind**，硬要求
     `find_package(nanobind 2.5...<3)`；跑分 venv 里是 nanobind 3.1.0 ⇒ configure 直接失败。
     要 python 绑定：另建 venv 装 `nanobind>=2.5,<3`，再追加 `-DENABLE_PYAERIAL=ON`。
   * `-DENABLE_YANG_PARSER=OFF`：OAM 要 libyang/libyang-cpp 头文件在 pkg-config 报的 includedir 里，
     无 root 前缀树不满足 ⇒ 停在 `Could not find LIBYANG_INCLUDE_DIR`。与旧基 effective cache 一致。
   * `-DENABLE_GPU3GPPCHAN_PYTHON=OFF`（+ 子目录那枚 `ACAR_GPU3GPPCHAN_BUILD_NANOBIND=OFF`）：
     gpu3GPPChan 的 nanobind wheel **不在交付面上**（交付只要 `libcuphy` / `libcuphy_ldpc` /
     `cubb_gpu_test_bench`），而它是要 CPython 头的唯一 target ⇒ 本机 `PYBIN` 那棵 venv 是
     **用 miniconda 的 python 建的**（`pyvenv.cfg: home=~/miniconda3/bin`），于是它的
     `flags.make` 里必然出现 `~/miniconda3/include/python3.13`，把门 d 顶成 FAIL（12-23 实测）。
     ⚠ 真正的总闸是**顶层** `CMakeLists.txt:214` 的 `ENABLE_GPU3GPPCHAN_PYTHON`（缺省 ON）；
     只关子目录那枚**没用**，两枚 target 照样生成（同样实测过）。
     ⚠ `CMakeLists.txt:353`：`ENABLE_PYAERIAL=ON` 会把它 **FORCE 成 ON** ⇒ 两枚必须成对关。
2. `-DAERIAL_SDK_VERSION` 不再写死 `26-2-cubb96`，改为 `${SDKVER:-26-3-cubb}`（跟树的 `aerial-sdk-version` 走）。
3. `opt/cmake/inject.cmake` 里预定义 `wise_enum::wise_enum -> $HOME/acar-prefix/include`：
   26-3 的 `cmake/Dependencies.cmake` 把它写死成容器路径 `/usr/local/include/wise_enum`，
   无 root 前缀树下会在 generate 阶段报 "includes non-existent path"。
4. `ldpc2_algo204.cu` 一处上游写法 nvcc 12.8 编不过（range-based for 里的 braced-init-list 无法推类型），
   改成具名数组，值/顺序一字未动。
5. `build_repro.sh` 门 b 判据**反向**：旧基要求 `.dynsym` 里 S2 fuse 旋钮"恰好 2"，
   本基要求**恰好 0**（定义体已随 S2 簇回退消失）。
6. `build_repro.sh` **新增门 d：依赖树纯净性**（兜"绕过 configure_repro.sh 直接 cmake"的门）。
   判据在 12-23 修过一次，别退回原样：原写法是"全树 flags.make 里 grep 到 conda 就 FAIL"，
   会把上面那条 **CPython 自带头**误判成依赖污染（差点因此把整扇门关掉——那是比误报更坏的选择）。
   现在的判据分两类，各有四条沙箱反例：
   * 任何 target 命中 **除 `$PYBIN` 解释器 sysconfig include 之外**的 conda 路径 ⇒ **硬 FAIL**
     （这才是 12-23 fmt v10/v11 混版的真机制）；
   * 只命中解释器自己的 CPython 头 ⇒ **PASS + WARN**（列出 target，提示去看那两枚开关）。
   白名单是问 `$PYBIN` 的 `sysconfig.get_paths()["include"]`，**不硬编码版本号/路径**。

### 7b 依赖门槛：26-3 抬了三处，旧前缀树满足不了（12-23 实测）

这三条都不是"我们改坏了"——报错的 `prach_receiver.cu` / `ch_est/ml_chest/*` / `srs_chEst.cu`
**本分支一枚 commit 都没碰过**（`git diff --name-only 1e1dc27 HEAD` 里查不到）。取法全部进
`opt/scripts/get_26r3_deps.sh`（钉 sha256 / commit，幂等，**不动旧基线共用的那两份**）。

| # | 依赖 | 旧值 | 26-3 需要 | 症状（第一现场很容易被误读成"我们改的"）|
|---|---|---|---|---|
| 1 | **cuFFTDx** | 1.5.0（pip `nvidia-mathdx` 25.6.0 wheel，`BlockDim` **真没实现**）| **≥ 1.6 + 后门宏** ⇒ MathDx **25.12.0-cuda12**（cuFFTDx 1.6.0，sha256 `aa89730f…`）+ `-DCUFFTDX_IGNORE_BLOCK_DIM_UNSUPPORTED`（已烤进 `inject.cmake`）| `static assertion failed: "BlockDim<> feature is not implemented yet"` ×32，外加一片级联的 `FFT::working_group` / `SampleCount does not name a type`。26-3 的 PRACH 融合前端对 **800/860/870/890/900/1000/1200/1210 全部 8 个 arch** 都实例化 `cufftdx::BlockDim<>`，1.5.0 里该特性是 `static_assert` ⇒ 与 `-D` 开关、与只出 sm_89 都无关，只要编这个 TU 就炸。上游自己 `cuPHY/src/cuphy/CMakeLists.txt:27` 找的是 `/usr/local/nvidia/mathdx/26.03/`（cuFFTDx 1.7.0），佐证门槛。|
| 2 | **NamedType** | 没装 | `joboccara/NamedType@76668abe`（**仓库自己钉的**：`cuPHY-CP/cuphyl2adapter/lib/nvPHY/nv_cell_id_types.hpp:46`）| `fluent does not name a type` ⇒ `using SampleCount = fluent::NamedType<uint32_t, …>` 整行作废 ⇒ 下游报 `MlBasedAdmission has no member named 'samples'`、`MlBasedBatchAssembler has not been declared`、`expected declaration before '}'` 等 **~90 条假错误**。上游 `cmake/Dependencies.cmake` 把它写死 `/usr/local/include` 且**没有 phmap 那种 FetchContent 兜底**，缺头时不报"头文件找不到"，只报解析失败。|
| 3 | **fmtlog 访问性** | `fmtlog-2.0.0`（aerial-fork，26-2 交付档共用）| 同类补丁副本 `fmtlog-2.0.0-26r3` | `fmtlogT<0>::registerLogInfo … is private within this context`。26-3 的 `ml_chest_logging.hpp:58` 从类外调 `fmtlog::registerLogInfo` / `fmtlog::formatTo`；2.0.0 把这俩放在 private 区，**上游 master 已改 public** ⇒ 本补丁只是对齐访问说明符（+6 行，函数体零改动，见 `opt/patches/fmtlog-2.0.0_acar26r3_visibility.patch`）。**为什么不原地改**：`fmtlog-2.0.0` 是 K=49 交付档重建要用的源，改了登记在册的 `libfmtlog-shared.so 10032ee8…` 就对不上。|

### 7c 最阴的一条：conda base 一直在替 26-3 顶包（**跨机器复现失败的典型成因**）

排查 `fmtlog.h` 里那片 `arg_mapper is not a member of fmt::v11::detail` 时，第一反应都是
"fmtlog 补丁写坏了"。真相是**依赖被两个来源各供一半**：

1. 26-3 新增硬依赖 `tl::expected`（`cuPHY/src/cuphy_channels/CMakeLists.txt:34` 直接
   `target_link_libraries(cuphy_channels PRIVATE tl::expected)`，
   `cmake/Dependencies.cmake:32` 又 `find_package(tl-expected CONFIG REQUIRED)`）。
2. `acar-prefix` 里没有它，但**发起构建的那个 shell 恰好激活了 conda base** ⇒
   `find_package` 命中 `~/miniconda3/share/cmake/tl-expected`，configure **照样通过**。
3. conda 那份 config 的 `INTERFACE_INCLUDE_DIRECTORIES` 是 `${_IMPORT_PREFIX}/include`
   ⇒ 凡是 link `tl::expected` 的 target 都白拿一条 `~/miniconda3/include`，
   而 conda 里有 **fmt 11**，`acar-prefix` 里是 **fmt 10.2.1** ⇒ **同一个 so 里
   一半 TU 走 `fmt::v10`、一半走 `fmt::v11`**。实测被污染的 target 有 **22 个**
   （`cuphy_channels`、整个 `nvphy`/`ru_emulator`/`cuphydriver` 线）。
   报错位置却离真实原因十万八千里（fmtlog 内部），极容易误判成自己的改动。

⇒ 三处落地修死，不靠口头约定：

| 落点 | 做了什么 |
|---|---|
| `opt/scripts/configure_repro.sh` | 开头**无条件剔除** conda：`unset CONDA_*` + 把 `PATH / CPATH / C_*_INCLUDE_PATH / LIBRARY_PATH / LD_LIBRARY_PATH / CMAKE_PREFIX_PATH / PKG_CONFIG_PATH` 里指向 conda/miniconda/anaconda 的条目剪掉，并打 NOTE 说明为什么。这样"谁在什么壳里发起构建"不再影响结果。 |
| `opt/scripts/get_26r3_deps.sh` 第 3/4 步 | 自己供 `tl::expected` = TartanLlama/expected **v1.1.0**（与 conda 那份同版本，tarball sha256 `cc7e4136…`）+ 一份正经的 `tl-expectedConfig.cmake`（导出 `tl::expected`，`IMPORTED GLOBAL`）；`configure_repro.sh` 显式 `-Dtl-expected_DIR=$PREFIX/lib/cmake/tl-expected`。 |
| `opt/scripts/build_repro.sh` **新增门 d（硬门）** | 验收阶段 grep 全部 `flags.make`。判据**分两类**（12-23 修正，原判据"见 conda 就 FAIL"会把 CPython 自带头误杀成污染）：命中**除 `$PYBIN` 自己 `sysconfig` include 之外**的任何 conda 路径 ⇒ **FAIL** 并提示"旧 cache 已把 conda 路径记进 `*_INCLUDE_DIR`，光改环境变量不清 cache 没用，得换 BUILD 目录"；只命中解释器自带头 ⇒ **PASS + WARN**（见 §7 第 6 条，四条沙箱反例）。 |

顺带记两个事实，省得下次重查：
* 同一台机器上 `find_package(Python)` 也被 conda 顶过（`_Python3_INCLUDE_DIR` 指到
  `miniconda3/include/python3.13`）。两棵 venv 不是一回事，别再混着记（12-23 实测 `pyvenv.cfg`）：
  **编译机 `.30` 的 `~/wzong/venvs/oran` 是 3.13.11 且基底就是 `~/miniconda3/bin`**
  （⇒ 任何要 CPython 头的 target 必然带 conda 路径，这就是门 d 要分两类的原因）；
  **计时机 `.31` 的 `~/wzong/venvs/oran31` 是 3.10.12、基底 `/usr/bin`**（与 conda 无关）。
  本配方 `ENABLE_PYAERIAL=OFF` + `ENABLE_GPU3GPPCHAN_PYTHON=OFF`，python 只影响绑定、
  不影响三颗产物，但**别拿这个 cache 去开 pyaerial**。
* 剔除 conda 后 configure **第一次是真失败的**（报 `Could not find tl-expected`）——这是好事：
  说明依赖缺口从"被环境悄悄补上"变成了"构建配方里写明白"。

另有一条**不属于依赖、属于工具链**的：

* `srs_chEst.cu:4729` 在 **GCC 12.3** 下报 `-Werror=stringop-overflow`（"writing 1 byte into a region
  of size 0"，实为 12 字节数组 + 运行期变址，越界条件为假 ⇒ 假阳性）。上游在同一处已经用
  `-Wno-stringop-overread` 压过同族假阳性，26-3 新增代码踩到了兄弟项；它的容器里是更新的 gcc，不触发。
  ⇒ `inject.cmake` 只把**这一条**降回 warning（`-Wno-error=stringop-overflow`，警告照打，不是关掉），
  不改上游源码、不改代码生成。已实测 GCC 的 `-Wno-error=<具体>` **无论排在裸 `-Werror` 前还是后都压得住**
  （gcc 12.3 两个顺序都只剩 warning），所以放在 inject 这层比上游 `-Werror` 更早也安全。

**`BlockDim` 这条门槛的真面目（12-23 逐版实测，别再重复踩）**：cuFFTDx 头里写死

```c
#define CUFFTDX_BLOCK_DIM_UNSUPPORTED ((nvcc 版本) <= 130180)      // 1.6.0 与 1.7.3 一字不差
#if CUFFTDX_BLOCK_DIM_UNSUPPORTED && !defined(CUFFTDX_IGNORE_BLOCK_DIM_UNSUPPORTED)
static_assert(!has_block_dim_defined, "BlockDim operator is not officially supported with
             CUDA Toolkit 13.1.0 (NVCC 13.1.80) and earlier …");   // 想编就自己定义那个 IGNORE 宏
#endif
```

* ⇒ **只要 nvcc ≤ 13.1.80 就必然触发**。本机可选的是 12.6 / 12.8 / 13.0，**全都 ≤ 13.1**
  ⇒ "为了 BlockDim 升 CUDA 13.0"是**无效动作**（13.0 照样炸，实测）。
* 1.5.0（旧交付档用的）那条是 `"BlockDim<> feature is not implemented yet"`，开关是
  `CUFFTDX_DETAIL_TEST_ENABLE_BLOCKDIM`——带 `DETAIL_TEST` 前缀 = 库自己的测试钩子，
  1.5.0 里这特性**真没实现**，不是"没官方支持"，别拿它凑数。
* 1.7.3（MathDx 26.06.1，只有 cuda13 包）另有**硬**门槛 `static_assert(CUDART_VERSION >= 13000)`，
  且**不在任何 IGNORE 保护内** ⇒ CUDA 12.8 下彻底无解。头里另一句 NVRTC 判定倒是有
  `CUFFTDX_IGNORE_DEPRECATED_COMPILER` 保护，容易看错。
* ⇒ 当前工具链下唯一能编的组合 = **1.6.0 + `CUFFTDX_IGNORE_BLOCK_DIM_UNSUPPORTED`**。

⚠ **这条是本轮迁移里唯一一处"用了库未官方支持的代码路径"**，不是零风险：NV 没对 nvcc ≤13.1.80 上的
`BlockDim` 作支持承诺，所以**板上位级 golden 是它的唯一去处**（CMCC 口径含 PRACH 样本，正好覆盖
这条 PRACH 融合 FFT 路径）。golden 不过 → 先退回 26-2 交付档，再谈 CUDA 13.2+ 或重写融合前端。


⚠ **换 cuFFTDx 1.5.0 → 1.6.0 会改 PRACH 的代码生成** ⇒ `libcuphy.so` md5 必变，位级 golden 必须重跑；
这一条已经包含在"§5 六件 md5 锚点全废"里，但值得单独点名：它不是我们手写数值路径造成的差异。

## 8 下一步（顺序别换）

1. `.31` GPU#4 上重跑位级 golden（bit-exact）——先证明"没改数值"，再谈性能。
2. 同一棵树重跑容量扫描，重新定档位；旧 K 数字只作假设，不作期望。
3. 跨壳（仓库壳 / 自研壳）各确认一轮同指纹。
4. 想要 S2 的收益：按 `opt/patches/opt1223_bench_prx_fuse_delta.diff` 的语义在 26-3 的
   `eqMmseSoftDemapKernel_v4` 上**重写**融合尾段，再走 c++ wrapper → 板级最小测试 → golden。
