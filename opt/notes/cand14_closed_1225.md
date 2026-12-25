# 候选 14（网格取整 / 尾波对齐）——0 板窗判死（2026-12-25）

## 1 立项动因（来自候选 12 的副产物）

候选 12 把 CRC 核的分块从 1 码块/块改成 8/16/32 码块/块，实测出现**省指令不等于省时间**：

| 臂 | 指令比 | DL 时长比 | grid.x | 单波时长 |
|---|---|---|---|---|
| F13 基线 | 1.000 | 1.0000 | 79 | 5.23 µs/波 |
| s8 | 0.7556 | 0.9276（PASS，−7.2%） | 40 | 9.70 µs/波 |
| s16 | 0.6325 | 1.0693（**FAIL**，+6.9%） | 20 | 16.8 µs/波 |
| s32 | — | 未采到（ncu 驱动资源冲突） | 10 | — |

时长呈 U 形 31.392 → 29.120 → 33.568 µs，归因指向**波次量化**（grid 变瘦 ⇒ 尾波吃回收益）。
由此立项候选 14：“把网格按整波取整，把尾波浪费买回来”。

## 2 判据（先登记，出数后不改字）

沿用既有收益门：**约束链上单槽可回收 ≥10 µs** 才值得占板窗。K=50/K=51 的约束通道是 PDSCH 链。

## 3 核算（0 板窗，全部用已采 ncu 档案）

口径：K=50、锁 1980 MHz 的归因档（仅为去 DVFS 噪声，非 CMCC 口径）。
尾波浪费 = `gpu__time_duration.sum` × (ceil(waves) − waves) / ceil(waves)，waves 取 `launch__waves_per_multiprocessor`。

| 核 | 链 | dur µs | waves | 整波利用率 | 尾波浪费 µs/次 |
|---|---|---|---|---|---|
| `fused_dl_rm_and_modulation<0>` | DL/PDSCH | 245.3 | 33.930 | **99.8%** | **0.5** |
| `crcDownlinkPdschCodeBlocksKernel` | DL/PDSCH | 76.7 | 11.310 | 94.2% | **4.4** |
| `crcDownlinkPdschTransportBlockKernel` | DL/PDSCH | 31.4 | 5.880 | 98.0% | **0.6** |
| `ldpc_encode_in_bit_kernel` | DL/PDSCH | 42.1 | 5.650 | 94.2% | 2.5 |
| `eqMmseSoftDemapKernel` | UL/PUSCH | 269.2 | 37.090 | 97.6% | 6.4 |
| `windowedChEstPreNoDftSOfdmKernel` | UL/PUSCH | 51.9 | 10.710 | 97.4% | 1.4 |
| `crcUplinkPuschTransportBlockKernel` | UL/PUSCH | 15.7 | 1.810 | 90.5% | 1.5 |

**PDSCH 链三个主核合计 5.5 µs/槽**（DL 侧全部核合计 8.0 µs，UL 侧 9.3 µs）。

档案出处：`offline_1224/ncu/f13_sol_raw.csv`、`attr_crcDownlinkPdschCodeBlocksKernel.csv`、
`attr_ldpc_encode_in_bit_kernel.csv`、`attr_windowedChEstPreNoDftSOfdm.csv`、
`offline_1224/dl_p3/ncu_ul_f3.sol_raw.csv`、`offline_1225/c12csv/c12f13base.csv`。
（以上都是 **.30 本机路径**，非仓内路径。12-25 本机收档后：`offline_1224/` 原地未动；`offline_1225/` 已搬进 `~/wzong/workspace/airan/ARCHIVE/offline_1225/`，内容 mtime 不变。）

> **档案覆盖面的更正**（写给下一个接手的人）：这些 ncu 档案都是**按核定向采集**（每份 1~2 个核），
> `c12csv/c12f13base.csv` 只含 crcDL/crcUL 两个核，**不是全帧导出**。上表已覆盖 PDSCH 链上
> 占时长约 95% 的大核，结论不受影响；但若要逐槽核算全帧，需要重新定向采集。

## 4 结论：候选 14 判死，不占板窗

1. **上限不够门**：PDSCH 链尾波浪费总量 5.5 µs/槽 < 10 µs 收益门。即使一分不差全买回来也不达标。
2. **约束核本来就没有尾波**：`fused_dl_rm_and_modulation<0>` 在 K=50 grid=(152,50,1)×blk=(288,1,1) 下
   waves=33.930、整波利用率 99.8%——它的 245 µs 是真实工作量，不是排队浪费，取整网格无从下手。
3. **尾波较大的两个核都不在可“对齐”的位置**：
   - `crcDownlinkPdschCodeBlocksKernel`（4.4 µs，waves=11.310）：对齐要改每块工作量，而单波时长随工作量同步上升——
     正是候选 12 实测到的 U 形，买不回那 4.4 µs；
   - `eqMmseSoftDemapKernel`（6.4 µs）在 UL 链，K=51 时 PUSCH1/2 余量仍 +46.8/+83.2 µs，**省下来不转化为容量**；
   - 任何动 grid.y（=小区数维）的做法都会改变跑分配置指纹，破“同指纹凑 N 轮”的验收口径。
4. **波次量化模型被三臂数据同向验证**（waves×ceil 反推单波时长）：块变胖 2×/4× ⇒ 单波时长 1.85×/3.2×，
   省下的指令被更长的波吃掉。**在这里波次量化是约束，不是可回收资源。**

与《调优报告》“四面墙”第 3 面一致：满载时段 busy 82.8% 里剩下的 17% 是**碎片**，
不能靠取整网格取走。软件侧继续挖只剩微秒级；再上一档需要外部条件（第二张卡 / 重谈时限），
或等 K=51 探针实测（`runs31/k51chain_1225.log`）给出结论。
