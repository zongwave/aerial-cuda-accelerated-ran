# F13 交付臂自己的**源码级**指令归因（0 板窗，离线）——"建表 vs 查表"这个悬了两天的问题现在有答案了

> **DIAGNOSTIC_DO_NOT_SCORE**：本文件是**归因**（钱花在源码哪一行），**不是判据**（不判过、不判死、不进 `--need` 计数）。
> 生成：2026-12-26 00:01 UTC，`.30`，板窗 **0 分钟**。原始产物 `.30:~/wzong/workspace/airan/offline_1225/ncu_f13base/`。

## 0 问题（谁欠的这个答案）
`opt/notes/cand6step2_closed_1225.md` §4 与 §5.5.54 ④ 都留了同一个问题：
F13 的扰码残留究竟落在**建表**（thread0 那条 31 步串行链 + 两次 `__syncthreads`）
还是落在**查表**（8 次 shared 读 + 7 次 XOR）。两种落点动作完全相反，之前一直没答案，
因为手里的逐行表是 **E 臂 × K=39 × 锁频**的（§5.5.22），不能平移——见 §5.5.55。

## 1 数据身份（这一步错了，后面全是噪声）
档案：`.31:runs31/ncu_dl_c6f13base/sol.ncu-rep`（12-24 19:09 UTC，44 MB）。
**目录名会骗人**：按生成它的那支 `opt/scripts/c6nf13ncu_1224.sh`，`BASE_LIB=$P/libs/F13`
⇒ **这就是 F13 基线本体**，`c6f13base` 的意思是"c6 那一棒的 F13 基线"，不是 c6 臂。
核 `fused_dl_rm_and_modulation<0>`，block (288,1,1)，grid (152,50,1)，CC 8.9，K=50。

三道门全过才敢用：
1. **采集完整性**：同一支 `ncu_run.log` 里第一次尝试（pid 1884993）栽在 `ERR_NVGPUCTRPERM`，
   成功的是第二次（pid 2102681，6 次 launch / 17 passes）⇒ 取档案要认有多次 launch 的那一份。
2. **可重复性**：导出的 source page 有 **12 个 range**，逐条比对 ⇒ **12/12 指令流与逐条计数完全相同**
   （49,008 条，`inst_executed` 合计 70,885,200，68,400 warps）⇒ 不是采到半程的档案。
3. **地址→源码**：用 `build-tipctrl` 的**原样 flags** 在本机重编 `-lineinfo` cubin，
   `opt/tools/sass_line_attr_1224.py` 自带的对齐门给出
   **条数 49,008 == 49,008 且逐条助记符全等** ⇒ "按序号对齐搬行号"成立（不是猜的）。

⚠ 时钟口径：`ncu_run.log` 自报 `Running with unmodified GPU clocks`。
**指令条数不依赖时钟** ⇒ 本文件的归因可用；**时长类比较（H3 那种）一律不许用这份档案**。

## 2 结果（同一把尺：warp 级动态指令，1036.3 instr/warp）
| 块 | 占比 | instr/warp | 是什么 |
|---|---|---|---|
| `bit_interleave`（`dl_rate_matching.cu:1251–1404`） | **32.75%** | 339.4 | 256QAM·rv0 位交织，逐 bit gather |
| `generic_body`（1923–2418） | 22.47% | 232.9 | 核本体，无单点 |
| `qam_family`（291–1250） | 15.05% | 156.0 | 内含 **`dl_rate_matching.cu:400` 运行期除法 9.65%**（100 instr/warp） |
| **`c1_build`（`descrambling.cuh:421–455`）** | **3.37%** | **34.9** | 候选 1 的建表：`xmulModPoly31` + thread0 的 31 步链 + 两次 barrier |
| **`c1_lookup`（`descrambling.cuh:456–468`）** | **3.38%** | **35.0** | 候选 1 的查表：8 次 LDS + 7 次 XOR + LFSR 推进 |
| `desc_lfsr_lut`（1–288） | 2.27% | 23.6 | 两张 LUT 取数与 LFSR helper |
| `legacy_gold32`（289–420） | **0.00%** | 0.0 | 老的 `mulModPoly31LUT`/`gold32` 整段在热路径上**一次都没执行** |

单行冠军（F13）：`:1377` 12.01% / `:400` 9.65% / `:1374` 9.01% / `:1378` 5.25% / `:1569` 2.70%。

## 3 四条结论
1. **"建表 vs 查表"的答案是：两边几乎一样大**（3.37% vs 3.38%，差 0.1 个百分点）。
   ⇒ 不存在"把表算子挪成每 slot 一次 prep 核就能收一大块"的那种落点，
   也不存在"查表把 LSU 顶住"的单点嫌疑；这条线整体只剩 **9.02%**（扰码族合计），
   单边最多争 ~3.4%（≈35 instr/warp）——**比候选 13/15/6 第 2 步这些已经判死的账还小**。
2. **候选 1 已经把老账收干净**：`legacy_gold32` 在热路径 **0.00%**。
   同尺对照 E 臂 1,205.8 instr/warp → F13 **1,036.3 instr/warp**（−14.1%），
   扰码族 21.73% → 9.02%。⚠ 两枚档案 K 与时钟不同档，**这个差只作方向，不作判据**。
3. **这颗核没有"再砍一刀指令"的位置了**：剩下的三块里，
   `bit_interleave` 32.75% 的两条腿（访问粒度=候选 13、数据布局=候选 15）都已板上判死；
   `:400` 那 9.65% 就是候选 6，已经在 **C69** 臂里（板上量过，不换 F13 的理由见 §5.5.50 一带）；
   `generic_body` 22.47% 没有 >2.7% 的单点。
   ⇒ **K=50 之上的余量不在指令数上**，这条与"减 IO / 争用与调度"那条主线一致，
   也给 §5.5.54 ③ 那句"下一刀不该还在这里"补上了 F13 自己的读数。
4. **不要再排那 15 分钟板窗**：`§5.5.54 ④` 说"要板窗才有答案"——**离线就有答案**，已答完（本节）。

## 4 复现（四条命令，全离线，不碰 GPU）
```bash
P=~/wzong/workspace/airan/offline_1225/ncu_f13base; mkdir -p $P
scp -p ft@10.9.11.31:~/wzong/workspace/airan/runs31/ncu_dl_c6f13base/sol.ncu-rep $P/
/usr/local/cuda-13.0/bin/ncu --import $P/sol.ncu-rep --csv --page source > $P/src.csv
python3 $P/export_rows.py $P/src.csv $P/rows_f13.json        # 逐 range 一致性自检，不一致就拒绝合并
cd ~/wzong/workspace/upstream/aerial-cuda-accelerated-ran
bash opt/scripts/rebuild_lineinfo_1224.sh build-tipctrl \
     cuPHY/src/cuphy/CMakeFiles/cuphy_ldpc.dir/flags.make \
     cuPHY/src/cuphy/dl_rate_matching/dl_rate_matching.cu $P/dlrm_f13.cubin
python3 opt/tools/sass_line_attr_1224.py $P/dlrm_f13.cubin $P/rows_f13.json \
     --fn fused_dl_rm_and_modulationILb0E --metric 70885200 --warps 68400 --top 20 \
     --bucket descrambling.cuh:1:288:desc_lfsr_lut   --bucket descrambling.cuh:289:420:legacy_gold32 \
     --bucket descrambling.cuh:421:455:c1_build       --bucket descrambling.cuh:456:468:c1_lookup \
     --bucket descrambling.cuh:469:9999:desc_tail     --bucket dl_rate_matching.cu:1251:1404:bit_interleave \
     --bucket dl_rate_matching.cu:291:1250:qam_family --bucket dl_rate_matching.cu:1923:2418:generic_body
```
桶边界按 `descrambling.cuh` 的**函数定义行**切的（`grep -n "^__device__\|^CUDA_BOTH"` 可复现）：
`xmulModPoly31` 421 / `gold_nibble_build` 427 / `gold32_tab` 456 / `gold32n` 469。
⚠ 桶必须按函数切，**别按"看起来像"切**：第一版把 `421:426` 划进 legacy，
`xmulModPoly31` 被内联进建表的那 125 条静态就记到了老账上，建表/查表立刻从 50:50 变成 66:34。

## 5 落盘清单
`$P/` 下：`sol.ncu-rep`（原件，`scp -p`，mtime 12-24 19:09）· `sol_raw.csv` · `src.csv`（187 MB，可重生成）·
`rows_f13.json`（2.7 MB，49,008 行）· `dlrm_f13.cubin`（16 MB，`-lineinfo` 证据件）·
`attr_f13.txt`（本文件数字的原件，首行是 DIAGNOSTIC 声明）· `export_rows.py`（导出器，含一致性自检）。
