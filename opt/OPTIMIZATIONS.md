# CMCC AI-RAN 单张 L20 交付链（12-18 ~ 12-21，容量上限 K=22/26 → K=49）

本分支 `opt/cmcc-l20` = 这些天全部**已交付**优化的可复现历史。逐提交都是
「一个手段 = 一个 commit」，且每一步的产物 md5 都能与板级自检链对上。

## 0 基线（务必看清，别拿 main 当基线）

上游仓库：`https://github.com/NVIDIA/aerial-cuda-accelerated-ran`

| | |
|---|---|
| 本分支基线 | **`4f65f97` "Release 26-2"**（`aerial-sdk-version` = `26-2-cubb`，板上串 `26-2-cubb96`）|
| 上游 `main` | `1e1dc27`（`26-3-cubb`，2026-12-19）—— **已漂移，四个锚点全不命中，不可作基线** |
| 判定依据 | 板上投递树四个源文件 md5 与 `4f65f97` 逐字节相同：`rate_matching.cu 458db575` / `ldpc2_algo103.cu 3a17f431` / `pusch_rx.cpp e2549fee` / `channel_eq.cu 559d7139` |

## 1 提交序列与锚点表

| 序 | 提交主题 | 文件 | 变更后 md5(前8) | 报告 | 实测收益 |
|---|---|---|---|---|---|
| 0 | ⭐ 投递树就地编译修复（11-16 建库前置，非性能） | 11 个文件：`cupti_helper.cpp` / `ldpc2_split_index_bp_x2_desc_dyn.cu` / `cmake/toolchains/native` + `cuPHY-CP/*` | 见该提交锚点表 | — | 前置条件（缺它整树编不出来） |
| 1 | deRM 前置 helper 核空转消除 | `rate_matching/rate_matching.cu` | `7564d5c5` | §7.1 | 每 slot −39.6µs 空转；30→31 |
| 2 | CRC-24 查表分段切片（+`crc_seg24.cuh`） | `crc/crc.cu` | `907da20f` | §7.3 | K=31 上行余 1.2%→3.1%；首个交付口径 |
| 3 | CC 8.9 注册 ALGO201/203/103 | `error_correction/ldpc.cpp` | `473c0904` | §6/§7.5 | 打开替换通道；ALGO201 核时 −48.8% |
| 4 | CRC staging 出栈向量化 | `crc/crc.cu` | `be658d81` | §7.3/7.4 | 写侧事务数 1/4 |
| 5 | 规避 driver 570.86.10 `cuGraphUpload` SIGSEGV | `cuphy_channels/pusch_rx.cpp` | `dc954063` | — | 环境阻塞项（非性能） |
| 6 | ⭐ deRM DTX 尾区零填充裁剪 | `rate_matching/rate_matching.cu` | `1c4940cf` | §7.6 | −85.8MB/slot；deRM 396.2→165.4µs；34→**39** |
| 7 | deRM 落盘 `half2` 向量化 | `rate_matching/rate_matching.cu` | `be7ef961` | §7.7 | 写侧事务数减半；39→40 |
| 8 | ALGO103 迭代早停（ET）+ 去冗余探针 | `error_correction/ldpc2_algo103.cu` | `195751cf` | §7.7 | ET 实停 3 迭代（≈40µs/迭代）；40→42 |
| 9 | optN 下行 FEC 死流量 + optU 2.7 万 no-op 块 | `crc/crc.cu` | `bd381341` | §7.8/§7.9 | −13.7MB/slot（3607 亿字全等）；42→43→44 临界 |
| 10 | ⭐ 软解调→deRM 融合（散射写 HARQ）+ 两层化 | `channel_eq/channel_eq.cu` | `ffb4bd53` | §7.13 | 核时 +109µs 而墙钟净赚；→**47 稳定** |
| 11 | S2 融合宿主侧门控 | `cuphy_channels/pusch_rx.cpp` | `c4b097e2` | §7.13 | 融合的单一真源门控 |
| 12 | 融合态瘦核化 + `gridDim.x` 2→1 | `rate_matching/rate_matching.cu` | `26dd3754` | §7.14 | deRM 102.2→52.6µs；→**48 稳定** |
| 13 | ⭐ 上行 CRC `O(blockIdx.y)` 前缀递推 thread0 化 | `crc/crc.cu` | `993f8d1e` | §7.15 | 48→**49 交付**（10/10，max 1229.8~1239.9）|
| 14 | ET 三宏固化为源码默认值 | `error_correction/ldpc2_algo103.cu` | （见该提交）| 本提交说明 | 堵住静默退化的配方缺口 |
| 15 | 本文档 + bench 侧 fuse-delta 依赖 | `opt/` | — | — | 复现口径 |
| 16 | **本文档口径刷新**：12-21 下午三条实测封线（合并 launch / 同-CTA 交决定价 / 配额位置）+ K=50 收口 + 定价方法学 | `opt/OPTIMIZATIONS.md` | — | §7.19~§7.21 | 复现口径（不改任何源码）|

## 2 构建配方（照做，否则会**静默**退化）

* **先决条件（0 号提交）**：投递树必须先带上 11-16 的就地编译修复（`cupti_helper.cpp` 的 `<thread>`、`ldpc2_split_index_bp_x2_desc_dyn.cu` 的模板默认实参位置、`toolchains/native` 的 armv8.2-a，以及 `cuPHY-CP` 的 root-free 静态链），否则在本板 aarch64/gcc11/nvcc 12.8/root-free DOCA 环境下连基线都编不过。母本 `airan/patches/acar-repo-inplace.patch` 是手工拼接的 diff（行号有损，`git apply` 报 malformed），重放时以 `scratch1221/acar1216/` 的文件原文 + `manifest.txt` 为准。
* **ALGO103 TU 的 ET 宏**：`-DALGO1219K_ET_PROBE=2 -DALGO1219K_ET_LAG=1 -DALGO1219K_ET_MIN=3`。
  自 14 号提交起已写成 `#ifndef` 默认值，plain 编译即交付态；回滚到 8~13 号任一提交都必须手工注入。
  **自检（唯一可靠判据）**：
  `cuobjdump -sass -fun ldpc2_BG1_algo103_tb <obj> | grep -cE '^[[:space:]]+/\*[0-9a-f]{4,}\*/'`
  = **2112** ⇒ 交付核；= **1824** ⇒ 非 ET 慢核（K=49 实测慢 ≈155µs，无编译错误无告警）。
* 其余 TU 与 `build-cp/.../cuphy_ldpc.dir/flags.make` 完全一致即可（无额外宏）。
  注：`.cu` 的 obj **不能**用 md5 做复现判据 —— nvcc 把每次调用的 `tmpxft_<id>` 嵌进 obj；
  obj 级比对一律用 SASS。
* 板级不跑 cmake/make：单 TU 用 `nvcc` 直编，再按现成 `link.txt` 重链，产物放私有 shadow 目录
  （`LD_LIBRARY_PATH` 优先于 RUNPATH ⇒ bench 加载的必是本次产物）。

## 3 运行期开关（只选路径，不改数值）

| 变量 | 作用 | 未置位 |
|---|---|---|
| `S2_FOLD=1` | 软解调→deRM 融合（10/11/12 号提交）| 完全走投递路径，可与融合态同库 A/B |
| `S2_THIN_GX1=1` | 融合态瘦核 + `gridDim.x`=1 | 保持旧几何（x=2）|

交付档 = 两者都置位。

## 4 验收门槛（口径，历史各档都按此判定）

1. **逐位对拍**：`[ref_check N cells] PASS`（PDSCH / PUSCH / PRACH 全 PASS）—— 硬门槛，先过再谈性能。
2. 四通道（CMCC 判定）：`PUSCH1`、`PUSCH2` max < 1250µs；`PDSCH` < 375µs；`PRACH` < 1196µs。
3. **≥10 轮**；同一 build 的 `PUSCH1` max 自然摆动 ≈±13µs ⇒ **余量 <15µs 的档不得称"稳定达标"**，
   只能报"N 测 M 过 + 最差值"。
4. 有效轮硬判据：轮日志出现 `slots run`（bench 空跑仍返回 `rc=0`，打分脚本会给假 PASS）。
5. **CMCC 测试配置冻结**：帧相位 `start_delay`（PDSCH=120 / PUSCH1=1796 / PRACH=694）、
   green-context SM 配额、TV 迭代数一律不得为凑数值而改 —— 容量增益必须来自 kernel/图结构侧。
6. 硬件：**1×NVIDIA L20**，boost 未锁频口径；不改数值精度（定点 short2/int2、位级整型路径原样）。

## 5 已封线路径（负面结论，勿重走）

流优先级（跷跷板证伪）· L2 `evict_last/first` 两侧净负 · 上行 CB-CRC `OPT1221_CBSTRIDE` 整族 ·
下行 CRC TB/CB 拆双核并发 · `deRM` 降寄存器提占用（溢到 local 反增 DRAM 流量）·
DL FEC 挪进 UL 空闲段（装不下）· `OPT1221_DLRED`（PDSCH −7µs 但上行 +8~10µs）·
**一切"删写"类杠杆**（写侧定价 ≈0.04µs/MB）·
`ldpc2` 提 occupancy（384thr×168regs ≈ 寄存器堆容量 ⇒ 1 CTA/SM 硬约束）·
减 `LDG` 条数（同批 +30MB 只值 +6.2µs）·
减译码迭代数（≈40µs/迭代但改变输出 ⇒ 逐位约束下不可取）· ALGO203（band 与 p=4 无交集）·
`deRM↔ldpc2` APP 融合 / 同-CTA 交接（见下，已实测定价）·
合并 launch（见下）· 配额"个数"与"位置"两个维度（见下）。

### 5.1 装载段"再加预取"的**边界**（12-21 修正，别把它当成全封）

封的是**装载段内部**再加批量/预取：上游 `algo103_llr_loader_narrow::load_sync()` 已把两条 LLR 流各 6 条
`LDG.64` 一次性批量发射，定律 5 里"同批 unroll 内叠一条流的读 ≈0.2µs/MB"就是它的价格。
⚠ **未封**：把**下一个 token（下一波）**的 staging 用 `cp.async` 提前发进 BP 计算段（BP 迭代只碰 smem ⇒
计算段 HBM 近乎空转）。那是"消灭一整趟串行往返"（定律 1/5），不是"装载段内部再堆指令"，
量级对应 §7.18 表 53 的 55~90µs ⇒ **截至 12-21 尚未实测，是本分支唯一剩下的可及杠杆**。

### 5.2 两个 het LDPC config 合成一次 launch（`opt1222-MERGE`）= 净亏 ≈8µs（§7.19，定律 7）

上行两个 het config（`n0=1216` + `n1=646`）在 92-SM 池上 `ceil(1216/92)+ceil(646/92)=14+7=21` 波，
合成一次是 `ceil(1862/92)=21` 波 ⇒ **一波都没省**，省的只是两段之间的调度间隙；而合并核为背两份 desc
付出 ptxas **168 regs / 8B stack / 4B spill**（交付核 168 regs / **0** spill）与 `cmem[0]` 3224B → **12532B**。
同一个 bench、同一套库、只差 `LDPC_MERGE` 的 C/M 交替 4 组（两臂 golden 均 PASS）：
C 臂均值 1217.9（≈ B0 的 1216.7 ⇒ bench 改造本身零成本）、M 臂 **1226.2 = 净亏 +8.3µs**、max 2/4 轮破 1250 ⇒ 判死。
（此前"两臂齐慢 ≈140~155µs"是共同上游丢了 ET 宏，12-21 已按 14 号提交配方在 ET 态重做，结论不变。）

### 5.3 同-CTA 交接（用 `S2_CAP` 把融合软解调压到 1 CTA/小区）= 净亏 ≈280~410µs（§7.21，定律 8）

把融合软解调 `eqMmseSoftDemapKernel` 的 PRB 维改成 grid-stride、`gridDim.x = min(S2_CAP, nPrb)`，
`S2_CAP=1` 正是同-CTA 交接要求的粒度（实测 `nPrb=273` ⇒ 273→1，比 §7.18 估的 76× 更狠），且是**乐观下界**。
与**同一个二进制**的关档交替夹逼（两套独立批次）：`PUSCH1` med **+370.9 ~ +373.3µs**、
max **+463.1 ~ +468.3µs**，同时 `PDSCH` max 抬到 410.6~412.7（破线 ≈36µs）；而这笔融合的收益上界
（表 53 APP-HOT 探针）只有 **55~90µs** ⇒ 净亏 5~8 倍。15 档定价曲线**无一档**同时满足
`PUSCH1 ≤1250` 与 `PDSCH ≤375`；逐位五档（48 小区关/1/2、49 小区关/1）全部 `[ref_check N cells] PASS`
⇒ 时间差是纯并行度代价，不是"输出变简单了"。母本 `airan/patches1226/`（生成器 + 111 行 diff + armA..armI）。

### 5.4 green-context SM 配额：个数与**位置**两个维度都已扫尽（§7.15 表 47 + §7.20）

交付档 `PDSCH=[36,56]`（20 SM）。位置维度 10 个可行窗口 / 30 轮：可用窗口 `PUSCH1` max 最好一次 **1236.9**，
**无一 ≤1235**；`[30,50)` 的 `PUSCH1` max 1231.3/1224.7 满足上行口径但 `PDSCH` max **407.5/401.4 破 375**
⇒ 下挪 6 SM 是"上行 −16µs 赔下行 +33µs"，而下行余量只有 3.3~9.4µs。两条硬界：
**`PDSCH` 窗上界 hi ≤ 56**（hi=57/58/60 起得来但零 slot）；PRACH 绿区收窗**无收益**（`[0,24)`/`[0,32)` 全落在同一条摆动带内，`[0,48)` 一轮 1250.9 反成本批唯一败轮，
而 PRACH 自己 max 从 88 抬到 116）⇒ PRACH 不是上行尾部的干扰源。**挪窗口最多换 2~4µs，够不到 K=50 缺的 ≈16µs。**

## 6 未交付项

* **K=50 不交付**。交付件同环境重采 10 轮 = **9/10**（bench `5d2008c8` + 交付两库 +
  `pp54_a103_pool92_x_q56s36K50`），最好一轮 `PUSCH1` max **1250.8**（超 CMCC 线 1250 仅 0.8µs，
  但离交付口径"≤1235 且余量 ≥15µs"还差 ≈16µs）；`[ref_check 50 cells] PASS` ⇒ **不是精度问题**，
  纯粹是上行尾部的时间。配额位置（§5.4）与 kernel 侧（§5.2/§5.3/§7）都已实测封线，
  剩下两条路不由工程自封：
  **(a) 帧相位（`PUSCH1 start_delay=1796`）验收口径的用户裁定**（旧 `sd900` 档曾 K=50 4/4 PASS，属口径变更，
  不得自封）；(c) 换 GPU / 双卡（已被否，硬件只允许 1×L20）。
  **⇒ 当前交付档 = K=49**（10/10，`PUSCH1` max 1229.8~1239.9，余 10.1~20.2µs）。
* `opt1222-MERGE` **不进本分支**：已按 5.2 实测定价判死（不再是"待重编"项）。
* `S2_CAP` 属实验臂**不进交付**：关态本身就倒贴 ≈70µs（见 7 的定律 8）。

## 7 定价方法学（动手改 kernel 前必读；全部是实测汇率，µs/MB 按每 slot 计）

| 货币 | 实测价 | 出处 |
|---|---|---|
| 写（fire-and-forget，被 L2 写回吸收） | ≈**0.04µs/MB**（+66MB → +2.8µs）⇒ "删写"类杠杆一律判死 | §7.17 |
| 同一批 unroll 内叠一条流的读 | ≈0.2µs/MB（+30MB → +6.2µs，延迟互相重叠） | §7.17 |
| **多一整趟串行依赖读** | ≈**3µs/MB**（+44~60MB → +131~177µs，与预算余量无关） | §7.17 |
| LDPC 一次 BP 迭代 | ≈**40µs**（逐位约束下不可减） | §7.18 表 52 |
| `ldpc2` APP 装载那趟 gmem→reg 往返 | **55~90µs**（APP-HOT 探针，逐位 PASS ⇒ 纯搬运代价） | §7.18 表 53 |
| 省一次 kernel launch | ≈0（只省调度间隙；一波都没省时为**负**） | §7.19 定律 7 |
| deRM 侧真带宽汇率（带宽受限核） | ≈2.5µs/MB | §7.6 |

四条硬判据（都是踩出来的）：

1. **差分只在同一个 obj 内进行**，跨 obj 只用于定位污染。"把开关关掉"的价格不是 0：
   `S2_CAP` 源在**运行时关态**仍比锚点源重建慢 **med +75.6 / max +69.7µs**，`cuobjdump -sass` 逐符号给出机因
   （339 符号里变胖的 54 个全是软解调变体，交付几何 2856 → 2960 条 ≈+3.6%）⇒ **定律 8**。
2. **两臂同时变差 ⇒ 先查共同上游**（编译配方 / 公共基线源 / 环境），不要在两臂各自身上找原因。
3. obj 级复现**只能用 SASS 指令数**：`.cu` 的 obj 内嵌 nvcc 每次调用的 `tmpxft_<id>`，md5 必然不同。
   ALGO103 交付核的判据是 **2112** 条（1824 = 非 ET 慢核，K=49 慢 ≈155µs 且零告警）。
4. 有效轮硬判据 = 轮日志出现 `slots run`（bench 空跑仍返回 `rc=0` ⇒ 打分脚本会给假 PASS）；
   `cap`/计时模式**不带** `--enable_ref_check`，逐位门槛必须单独跑 `golden` 模式。
