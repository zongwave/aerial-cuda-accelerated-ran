# 12-25 静态 SASS 成本画像：C69 那 10~18µs 到底改了哪几颗核（0 板窗）

- 工具：`opt/scripts/sass_cost_1225.py`（合成档案自检 28/28；`--smoke` 走真库把 profile 的真路径跑通）
- 两臂（本地臂库，md5 与板上指纹一致）：
  - `F13` = 交付臂 `libcuphy.so=81814e3a` + `libcuphy_ldpc.so=fb83ddf9`
  - `C69` = 叠臂 `libcuphy.so=89e1ff7c` + `libcuphy_ldpc.so=7206838a`
- 命令：`--arm F13=<目录> --arm C69=<目录> --diff --class-delta`（给**目录**才会把一对 .so 收齐，见 §0①）
- 原始输出：`.30:~/wzong/workspace/airan/optwork/sass_diff_pair_1225.txt` / `sass_hot_pair_1225.txt`

## 0 先交代这工具自己踩的四枚坑（不然下面的数字读不得）

1. **只比一枚 `.so` 会得出"两臂设备码完全一致"这种假结论。** 交付臂是 **libcuphy.so + libcuphy_ldpc.so
   一对**（指纹本来就是两枚 md5），而 C69 真正改的核**全在 ldpc 那枚**里。第一趟只喂 libcuphy.so，
   差分打出"同名核 0 颗有差异"——文本自洽、看着像结论，实际比错了产物。
2. **匿名 namespace 名字里的路径哈希必须归一**（口径同 `opt/tools/sassmulti.py` 的 `--norm`，那支 12-22
   就踩过）：不归一时 70 颗 `rng/tensor_*` 内部名换了哈希被当成"只在一边存在"，真变过的核反而对不上。
   归一 + 带上 lib 前缀后：**只在 F13 0 颗、只在 C69 0 颗**——两臂核集合完全同构，这才是能谈差分的前提。
3. **指令分类不能用前缀正则**：`访存` 里的 `LD` 同时是 `LDC/LDL/LDG/LDS` 的前缀，spill 会被静默吞掉；
   改成基名精确查表后另发现 `DFMA/DMUL/DADD/DSETP` **整类漏**（本库 6.9 万条 ≈2.7%，而 L20 的
   FP64 是 FP32 的 1/64）。现在未知 opcode 归"其它"并打印直方图——本臂"其它 = 0"。
4. **"LOCAL=0" ≠ 没有 spill**：这套 CUDA 12.8/sm_89 把本地内存报在 **STACK**（core 全库 LOCAL 恒 0，
   却有 17877 条 LDL/STL、511 颗 STACK>0）。spill 一律以 **SASS 里 LDL+STL 条数**为准。

## 1 差分事实（F13 → C69，同名核 1443 颗）

| 核（前缀=哪枚 .so） | F13 指令 | C69 指令 | Δ | REG | STACK | LDL+STL |
|---|---|---|---|---|---|---|
| `ldpc:fused_dl_rm_and_modulation<0>` | 49005 | 47069 | **−1936** | 54→54 | 160→160 | 448→448 |
| `ldpc:fused_post_rm_scrambling<0>` | 47621 | 45725 | **−1896** | 51→51 | 160→160 | 448→448 |
| `ldpc:fused_dl_rm_and_modulation<1>` | 49621 | 47789 | **−1832** | 54→54 | 160→**288** | 448→448 |
| `ldpc:fused_post_rm_scrambling<1>` | 47685 | 46461 | **−1224** | 51→51 | 176→**288** | 448→448 |
| `ldpc:crcDownlinkPdschCodeBlocksKernel` | 1472 | 1568 | **+96** | 40→40 | 0→0 | 0→0 |

* **自洽校验**：ldpc 全库静态指令 1211495 → 1204703，差 **−6792** == 上表五颗 Δ 之和 ⇒ 差分没有漏项。
* **交叉校验**：与叠臂支上 `89bb2cd` 那笔 evidence(c69) 的逐核普查（文件名 `c69_sass_census_1225.txt`，
  只在那条叠臂支上，**不在本支** ⇒ 这里不写成路径；用的是另一支工具 `opt/tools/sassmulti.py`）
  指的是同一批 5 颗；单颗绝对值差 ±3 条（NOP/伪指令计数口径不同），不影响结论。
* ⇒ **C69 的全部机制就是这 5 颗**：4 颗 PDSCH 融合 RM/调制/扰码核变便宜，1 颗 CRC 核变贵一点。
  `libcuphy.so`（core，1082 颗 / 2581831 条）**逐核相同**——两臂 core 的 md5 差异只来自构建树，不是设备码。

## 2 省下来的到底是什么：整数取模链

`fused_dl_rm_and_modulation<0>` 的 opcode 变动 top（F13→C69）：

```
IABS −423(426→3)   I2F.RP −141(142→1)   MUFU.RCP −109(155→46)   F2I.FTZ.U32.TRUNC.NTZ −109(150→41)
LOP3.LUT −250      IADD3 −186            IMAD.MOV.U32 −167        IMAD.IADD −109
ISETP.GT/GT/NE 合计 −391                 访存类仅 +32             同步/控制 0
```

`I2F.RP → MUFU.RCP → F2I.TRUNC → IMAD 修正` 正是**整数除法/取模**在 SASS 里的标准展开。
⇒ **省的是"用浮点倒数做整数取模"这条链**（每核约 140 次），加上一批 `IABS`/比较选择；
换来的代价只有**访存 +32~+86 条**（查表替代计算），半精/调制部分一条没动。

三条要记住的读法：

1. **REG 完全没变**（54→54 / 51→51）⇒ 占用率没动 ⇒ 这枚优化的收益是**纯发射工作量下降**，
   不是occupancy 红利。以后判断"值不值得再叠一枚"，先看静态指令数，不必先动 occupancy。
2. **STACK 160/176 → 288**（只发生在模板参数 `<1>` 那两支）= 本地暂存 +112~128 B/线程，
   但 **LDL+STL 条数不变**（448→448）⇒ 多圈了地方，没多敲本地内存。板测上是净收益（−10~−18µs），
   不过这是这枚优化唯一挂着的账：**下一轮若再往这两颗核塞表，先看 STACK 再看收益**。
3. `crcDownlinkPdschCodeBlocksKernel` 静态 **+96**（分支/同步 +28：BRA +16、BSSY/BSYNC 各 +6，REG 不变）
   而整帧更快 ⇒ **又一例"静态指令数不是门"**（老规矩，这里只是把它量化出来）。

## 3 热核地图（静态，两臂各 367 颗入选，取前 30）

| 家族 | 颗数（前30里） | 静态指令/颗 | 构成 | REG | spill |
|---|---|---|---|---|---|
| `ldpc:fused_dl_rm_and_modulation` / `fused_post_rm_scrambling` | 4 | 45.7k~49.6k | 整型 71~72% / 分支同步 16~17% / 访存 6~7% / 半精 2% | 51~54 | 448 条 |
| `core:channel_eq::eqMmseSoftDemapKernel` | **22** | 18 颗 35.4k~37.3k + 4 颗 3.2k | 整型 72~75% / 分支同步 13~14% / 访存 5~6% | 48~78 | 0 |
| `core:channel_eq::eqMmseCoefCompMassiveMimo`、`bluestein_Idft` | 4 | 3.1k~4.7k | （`bluestein_Idft` REG 128） | 40~128 | 0 |

* 两臂入选集合合计 1408187 → 1401395 条，构成 57%→56% 整型，**"其它" = 0**（分类全覆盖，百分比可用）。
* `eqMmseSoftDemap` 是静态口径上最大的一族，且方向与 §5.5.35 的斜率一致（PUSCH2 边际最陡 +77.6µs/小区）；
  但它在 core 那枚、**两臂逐指令相同**（所以 C69 的收益与它无关），且静态 ≠ 运行时间——只能当线索。
* **别把上行收益读成"上行核被改过"**：这 5 颗全是下行侧（`pdsch_tx.cpp` / `dl_rate_matching.cu`）。
  §5.5.35 量到的 PUSCH2 −82.3µs 只能是**间接**的（同一张卡上的排队/争用随下行变短而松动）。
  这条因果还没分离，需要 nsys 逐核窗口才能定，别在文档里传成机制。

## 4 下一轮候选（**只是静态排序**，逐条都要过 nsys/ncu + 板上 golden）

1. **取模链没消干净**：C69 之后 `fused_dl_rm_and_modulation<0>` 仍留 `MUFU.RCP 46` / `F2I 41` / `IABS 3`。
   先用 `opt/tools/sass_loop_bodies.py` 分清这 46 条在**循环体**里还是在冷分支里——在循环体里才值得再打，
   在冷分支里只是占 code footprint，不影响时间。**静态数本身回答不了这个问题**，别再凭静态数提改动。
2. **`eqMmseSoftDemap` 的 72% 整型**：与 PUSCH2 斜率方向一致。先要 nsys 确认它在 PUSCH 窗口里占多少时间，
   再谈改哪段（这一步的门槛是"实测占比"，不是"静态最大"）。
3. **分支/同步占 16~17%**（`fused_*` 每颗 8200 条 BRA/BSSY/BSYNC）：这是 divergent 保护，
   静态看不出哪些是死分支；`sass_line_attr_1224.py` + 源码行映射是现成的下一步工具。

## 5 与"已判死清单"对表（避免重复提案）

green-context 分区/SM 配额、`cp.async` 预取、opt1222-MERGE、合并 launch、降上行优先级、
`ldpc2_BG1_algo103_tb` 占用率与减迭代、候选 4/6(不换臂)/7/10(clmul)/11~15、`ldpc_encode_in_bit`、
`windowedChEstPre`、UL 帧 0 冷启动 —— **本笔记第 4 节没有提出与这些重叠的提案**；
第 4.1/4.2 两条的**共同前置**都是"先实测占比"，不是再写一版 kernel。

## 6 这套东西不能证明什么（写死，免得被人拿去当门）

* 静态指令数 **≠** 运行时间：没有 occupancy、没有延迟掩盖、没有访存命中、没有循环次数。
  第 4 节全部是**候选清单**，不是结论；本笔记**不设门槛、不判任何人生死**。
* "静态普查两臂一致" ≠ "两臂等价"：它只覆盖设备码，不覆盖 host 侧启动参数/graph 结构。
* 容量与位级的裁判仍然只有一个：`.31` GPU#4 板测 + `opt/scripts/score_run.py` / `check_golden_run.py`。
