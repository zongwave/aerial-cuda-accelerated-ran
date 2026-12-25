# 候选 12（CRC 核"一块一次处理 SEG 枚 TB"）判死记录（12-25，0 额外板窗）

## 结论先说
**候选 12 不换臂。** 预登记的 ncu 归因门要求 **DL 臂 rc=0 且 UL 臂 rc=0**；离线重放已采档案的结果是
**DL 两臂 rc=1（时长门不过）**、UL 两臂 rc=0。指令数门是过的（省 24%~37%），**输在时长**。

## 为什么之前它"没结论"
板上 `c12ncu_1224.sh` 三臂跑完后 `GATE_VERDICT` 是

```
GATE-BLOCKED(rc=4): grid 不同：base=(79, 50, 1) cand=(20, 50, 1) ⇒ 小区数不同，绝对指令数**不可比**
verdict=口径或工具问题_rc=4_不是候选判死
```

`grid.y=50` 两侧相同 ⇒ 小区数相同 ⇒ **干的活相同**；变的是 `grid.x`，而这正是候选 12 的本意
（一个块一次处理 SEG 枚 TB ⇒ 块数按 1/SEG 缩）。旧 G3 只问"grid 是否逐维相等"，把
**档没对齐**（小区数不同 ⇒ 真的不可比）与**候选改了分解**（可比）混成一件事 ⇒ 这类候选永远出不了判据。
⇒ 门修好（commit `ed5234c`：`--cells-axis <轴>` + `--decomp-changed`，自检 34 例全过；
**阈值一个没动**），拿已采档案离线重放出数。

## 出数（base=libs/F13 同场次背对背，锁 1980；时长取中位）
| 臂 | 侧 | grid base→cand | 指令比（门 ≤0.85） | pipe_lsu（门 <90%） | 时长 base→cand µs（比，门 ≤0.90 / ≤1.02） | rc |
|---|---|---|---|---|---|---|
| s16 | DL | (79,50,1)→(20,50,1) | **0.6325 PASS** | 51.31→35.43 PASS | 31.392→33.568 = **1.0693 FAIL** | **1** |
| s16 | UL | (40,50,1)→(10,50,1) | UNREGISTERED（0.4721） | 39.23→26.20 PASS | 15.824→14.144 = 0.8938 PASS | 0 |
| s8  | DL | (79,50,1)→(40,50,1) | **0.7556 PASS** | 51.31→45.71 PASS | 31.392→29.120 = **0.9276 FAIL** | **1** |
| s8  | UL | (40,50,1)→(20,50,1) | UNREGISTERED（0.6480） | 39.23→33.23 PASS | 15.824→13.712 = 0.8665 PASS | 0 |

档案内时长离散 1.98%~6.07%（远小于要判的差异 ⇒ 不是噪声判的）。

## 机因与"s32 不必补采"的理由
- 三点的时长是 **U 形**：base(≈SEG4) 31.392 → SEG8 29.120 → SEG16 33.568 µs。
  块数 3950 → 2000 → 1000（128 线程/块，40 regs ⇒ 每 SM 常驻约 12 块 ⇒ 约 3.6 → 1.8 → 0.9 波），
  **省下的指令被"波数变少 + 尾波不满"吃回去**。SEG32 只有更少的块 ⇒ 时长只会更差，
  而它省的是指令（**失败的不是指令门**）⇒ **补采 SEG32 买不到任何判据上的收益，不补**。
- 折算到系统量（粗估，不当判据用）：DL 最好一档 s8 每次 launch 省 2.27µs；
  按 §11.2 归因表 CRC-CB 占 DL 的 18.8% 折算，整槽约 **−4µs**，
  既低于 PDSCH 尾部需要的 ≈−16µs，也低于候选 6 那条"收益 <10µs 不换臂"的汇率。

## 可复用的两件事
1. **以后任何"改每块工作量"的候选**（tile / SEG / 批大小 / grid-stride 步长）都能直接
   `--cells-axis <轴> --decomp-changed` 出判据，不会再被 rc=4 卡住；
   门仍硬查该轴两侧相等，声明不是万能钥匙（自检 22c）。
2. **本轮再次验证定律 2**："核时/指令数不能当收益指标"——省 24%~37% 指令可以换来 **变慢 7%**。
   判收益只认时长门（再加系统级容量轮），指令数只作机因证据。

## 复现命令（0 板窗，拿档案即可）
```bash
G=opt/scripts/ncu_gate_1224.py
# DL
python3 $G --base <f13base>/sol_raw.csv --cand <c12s8>/sol_raw.csv \
  --kernel crcDownlinkPdschTransportBlockKernel \
  --max-inst-ratio 0.85 --max-lsu 90 --max-dur-ratio 0.90 --require-no-spill --min-launch 5 \
  --cells-axis y --decomp-changed          # → rc=1（时长比 0.9276）
# UL
python3 $G --base ... --cand ... --kernel crcUplinkPuschTransportBlockKernel \
  --max-dur-ratio 1.02 --max-lsu 90 --require-no-spill --min-launch 5 --inst-not-registered \
  --cells-axis y --decomp-changed          # → rc=0
```
