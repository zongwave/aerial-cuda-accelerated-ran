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
**一切"删写"类杠杆**（写侧定价 ≈0.04µs/MB）· `ldpc2` 装载段再加预取（上游 `load_sync` 已做）·
`ldpc2` 提 occupancy（384thr×168regs ≈ 寄存器堆容量 ⇒ 1 CTA/SM 硬约束）·
减 `LDG` 条数（同批 +30MB 只值 +6.2µs）· `deRM↔ldpc2` APP 融合（上界 55~90µs 但 CTA 粒度不匹配，够不着）·
减译码迭代数（≈40µs/迭代但改变输出 ⇒ 逐位约束下不可取）· ALGO203（band 与 p=4 无交集）。

## 6 未交付项

* **K=50 = 7/10**（败 3 轮：`PUSCH1` max 超线 1.9 / 3.3 / 10.3µs）。在
  「单卡 + 不改精度 + 帧相位原值 + 现有 kernel 粒度」四条约束下判为不可达；
  剩余两条路（帧相位口径裁定 / 以 K=49 收口）都不由工程决定。**当前交付档 = K=49。**
* 两个 het LDPC config 合并成一次 launch（`opt1222-MERGE`）**未进本分支**：
  它需要先按 14 号提交的配方重编才有意义（此前两臂齐慢 ≈140~155µs 正是丢了 ET 宏）。
