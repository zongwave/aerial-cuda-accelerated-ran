# 预登记（出数前落盘并 push）：K=54 撞墙时到底是"排队"还是"带宽"——ncu 序列化取 DRAM 字节台账（12-31 棒 116）

> 口径：单张 L20（GPU#6 `GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec`，只认 UUID）｜不改精度｜**不改 CMCC 冻结配置**（冻结件 `cmcc/pp54_a103_pool92_x_q56s36K50_qH.yaml = 109695bd`，一字不动；vectors 只读在册正本）｜
> **本批 DIAGNOSTIC：ncu 序列化 ⇒ 墙钟与容量轮不可比，不判分、不写 `runs31/`、不产生轮形状 ⇒ 不进任何交付分母、不产交付 PASS、臂表与交付档一字未动**
> （判定权唯一 = 板上 `tools/score_run.py` = `31797b94`，本批一次都不调用；升 K／换臂／登记 D15 = 用户裁定，清单 G11）。
> 臂 = `d15`（`51e544ff`+`c47c8edd`）｜bench `82f41c66`｜**时钟全程不动**（boost 口径，`--clock-control none`，不锁频不解锁）｜两把锁都握（`/tmp/dev6.lock` + `/tmp/gpu6.flock`）。
> 产物只在 `optwork/pusch_bw_1231_b116/`（板端与本机同名目录）。

## 0 这一发买什么、为什么
棒 115 把墙判到"并发排队"，但留下一条它自己承认分不开的口子（结果页 §3③ 与 §5.3）：
own-work 上界 ≈4113 µs = 窗口 5006 的 **0.82** 里，**DL 那 2307 µs 是含等待的读数**（没有 DL 独占腿），而并发下核自身也会因带宽／缓存争用变慢 ⇒ **0.82 可能其实逼近 1**。
"排队"与"带宽"这两句话给出的**下一步动作完全相反**：前者说减并发／改结构，后者说减 DRAM 字节（融合、降中间量、换数据布局）。
本批要买的就是把这两条分开的**唯一一条实测路**：ncu 序列化（独占 GPU、逐核重放）取三样在册缺的东西 ——
**每颗核的 `dram__bytes`**、**`lts__t_bytes`**、**`dram__throughput` 占峰值比**，配一份可信的**序列化时长**（并发等待被结构性排除）。

发射次数与每图案发射数**不新采**，直接用棒 115 在册普查（K=54 一发 = 4 个图案 ⇒ 每图案发射 = `Instances/4`，探针与空转类剔除），
靶单 = `optwork/pusch_step_1231_b115/census_tab_out_b116.txt`（24 颗核，`census_tab_b116.py` `bb73881c` 可复算）。

## 1 判据（出数之前写死，事后不许改口径）
1. **采集门（不过则本批只报"采不到"，不做任何归因）**：≥ 20 颗核拿到 `dram__bytes` **且** `gpu__time_duration`；
   且分组覆盖 —— DL 组 ≥3 颗（`fused_dl_rm_and_modulation`／`crcDownlinkPdschCodeBlocks`／`crcDownlinkPdschTransportBlock`／`ldpc_encode_in_bit`／`fused_dmrs` 里任三）、
   UL 组 ≥6 颗（`ldpc2_BG1_algo103_tb`／`eqMmseSoftDemap`／`chEstFilter`／`windowedChEstPre`／`noiseIntfEst`／`de_rate_matching_global2`／`crcUplinkPusch*` 里任六）、PRACH 组 ≥2 颗。
2. **口径自证门**：对每颗核用 `dram__bytes ÷ duration ÷ (dram__throughput_pct/100)` 反推峰值带宽 `P_emp`，取**中位**；
   须落在 **700~1050 GB/s**（L20 标称 864 GB/s）⇒ 说明 `pct_of_peak` 那列可信；
   偏出该带 ⇒ 该列判"不可信"，§3 只按标称 864 GB/s 单口径算，且**不许**再用 pct 列做任何反推。
3. **主判据（带宽需求比）**：`R_bw = Σ_k (每图案发射数_k × dram__bytes_k) ÷ 5006 µs ÷ 864 GB/s`（发射数用 §0 那一列，一字不改）。
   - **`R_bw ≥ 0.85` ⇒ 判"带宽主导"**（减 DRAM 字节是靶子）；
   - **`R_bw ≤ 0.60` ⇒ 判"排队主导"**（活不满窗口，SM 在等）；
   - 落在 `(0.60, 0.85)` ⇒ **两个机制都在**，分开报数，**不许合并成一句话**。
4. **own-work 复核（`T_ser = Σ_k 每图案发射数_k × 序列化时长_k`）**：这条是把棒 115 那个 0.82 界的 DL 折扣换成实测 ——
   - `T_ser ≤ 4113 µs` ⇒ own-work 界**成立且更硬**（"活没填满窗口"从乐观界升成读数）；
   - `4113 < T_ser ≤ 4606 µs`（= 0.92 × 5006）⇒ 窗口比 0.82 更满但**仍没满** ⇒ 排队仍是主因，只是余量比说的小；
   - `T_ser > 4606 µs` ⇒ **"活没填满窗口"降级**（并发把核自己压慢了，被证实）。
5. **减活靶子排序（只登记，不设为判据）**：每颗核印 每图案 µs／DRAM bytes 每图案／L2 bytes 每图案／`sm__throughput` pct／DRAM bytes per µs，按每图案 µs 降序；这张表是给"减 128~212 µs"那笔额度用的候选清单。
6. **停止规则**：单组超 **5 min** 或 rc≠0 ⇒ 该组作废并记"采不到"（不许重试成第二套口径）；整批超 **25 min** ⇒ 收摊；
   任一硬门（bench 身份／UUID／卡上有外来进程／任一锁被占）不过 ⇒ **不起跑**。
7. **不做什么**：不锁频（历史 ncu 工装按 yaml `freq: 1980` 锁频那套本批**不用**，因为要的是与容量轮同时钟的字节台账）；不动 `clocklog31.sh` 与 `pcie_dev6_watch` 两支只读监测；不写 `runs31/`；不改 vectors 正本（只读 `vectors-54.yaml` = `be50b5b7`）。

## 2 配方（写死）
- 分组：24 颗核按靶单量级并成 **6 组**，每组 ≤4 颗；每组一次 ncu 调用，`-k` 用正则交替，`--launch-count 8`，`--kill`（采够就掐 target —— 与 `tools/ncu_ul_1223.sh` 同一个理由：kernel replay 会把每次 launch 重放很多遍，按真实 launch 全采会吃掉整个板窗）。
- 指标（一次给全，五个）：`gpu__time_duration.sum`／`dram__bytes.sum`／`dram__throughput.avg.pct_of_peak_sustained_elapsed`／`lts__t_bytes.sum`／`sm__throughput.avg.pct_of_peak_sustained_elapsed`。
- 时钟：`--clock-control none`（ncu 缺省会自己锁到基频，那样取到的占比就不是交付口径）。
- bench 参数照抄在册轮 `launcher_cmdline`（`-r 1 -w 10000 -u 5 -d 0 -m 1 -B -K 1 --P --G --b --g --M 8,42,42 -L --R -n --U --D`，`numactl --cpunodebind=1 --membind=1`，`CUDA_VISIBLE_DEVICES=6`），档位 **K=54**（撞墙那一档；K=53 不买，因为本批判据全是单档比值口径）。
- 每组产物：`optwork/pusch_bw_1231_b116/gNN/metrics.csv`（`--csv --page raw`）+ `cmd.txt`（含 ncu 版本、正则、md5）+ `driver.log` 时间戳；
  汇总与判据核对器 `ncu_bw_verdict_b116.py`（**成文于开跑之前**，只读 CSV 与靶单，不碰板）。

## 3 反向预言（作废条件，写在开跑前）
- (a) 若 **`R_bw ≥ 0.85`** ⇒ 棒 115 结果页 §3③ 那句"被填满的是排队"要**降级**，下一发该问的是 DRAM 字节（融合／降中间量／布局），不是调度与并发 ⇒ 结果页须明写"带宽先行"。
- (b) 若 **`T_ser > 4606 µs`** ⇒ "活没填满窗口，被填满的是排队"**整句作废**，改判"并发下核自身变重"，减活额度那笔数要按序列化时长重算。
- (c) 若 §2 门反推的 `P_emp` 中位偏出 700~1050 GB/s **且** `R_bw` 落在 0.60~0.85 ⇒ 本批只算"取到了一份 bytes 台账"，**两个方向都不许判**，也不许写"带宽不是主因"。
任一条触发都在结果段照印，原文不删。

## 4 已知会混淆读者的三件事（先声明）
- **ncu 时长是"独占、序列化、逐核重放"下的时长**，不是容量轮里的墙钟，也不是通道时长（通道时长含排队）⇒ 三者不可互换；本批只拿它做 own-work 与字节台账。
- `prach_search_pdp` 在棒 115 的 nsys 里出现过 1360.8→772.8 µs 这种物理不可能值 ⇒ 那份普查的**时长**列不可信，本批的 `T_ser` 正是为了替掉它；但**发射次数**与 grid 两列可信，所以靶单照用。
- 探针/空转类（`convert_kernel`／`delay_*`／`get_sm_id_kernel`／`get_ptimer_kernel`／`graphs_empty_kernel`／`*Rssi`）**一律剔除**：它们量级上占 99.9 % 的 nsys 总时长（`convert_kernel` 864 次 × 51 ms），但那是等待本体，不是 GPU 活。

## 5 配方勘正（12-31 开跑之前追加；§1~§4 与 §7 的每一个数字一字未改）
写在**任何读数之前**。只动 §2 里两枚采集参数，因为那两枚照原文写就跑不到 §1 的采集门：

1. **`--launch-count` 由固定 8 改成按组算 `LC = 2M + 8`**（`M` = 该组靶单每图案匹配发射数之和：g01 28／g02 16／g03 8／g04 10／g05 3／g06 10）。
   理由：`-k` 命中的 launch 按流水线顺序出现，组内每图案发射数不等时 **`LC=8 < M` 的组结构上就采不全组内每颗核**
   （例：g02 的 M=16，其中 `block_fft_kernel` 每图案只有 1 发，落在该图案 16 发的尾部）；`LC = 2M+8` 保证采样窗口 ≥ 两个完整图案。
   **§3 引用的"每图案发射数"仍只认靶单那一列，一字不改** —— `LC` 只决定每颗核采到几发样本，不进任何求和。
2. **`--launch-skip` 由缺省 0 改成 `SKIP = 200M`**（≈ 第 200 个图案之后）。
   理由：`SKIP=0` 采到的是 warmup 头几发，头几发含首触／页表／缓存冷启动 ⇒ `dram__bytes` 系统性偏高，而 §3 恰恰拿它做分子；
   bench 侧 `-w 10000` 在册，200 个图案之后仍是**同一形状的稳态发**。这改的是"采哪几发"，不改阈值。
3. **试机发（不是读数）**：正式批之前先按同一配方打一发 `smoke/`，只验"指标名可解析／正则命中几颗核／grid 对不对得上靶单／出声要多久"。
   判据核对器 `ncu_bw_verdict_b116.py` 只扫 `gNN/` 目录 ⇒ 试机产物**结构上不可能**进任何判据；试机不改判据。
4. **两件与判据无关的工程修正**（v1 驱动从未上板、从未产出读数，原件留 `optwork/pusch_bw_1231_b116/run_ncu_bw_b116.sh.bak_v1_never_ran` = `35680ecf`）：
   ① 去掉 `launch__grid_size`／`launch__block_size` —— 这两枚在 ncu 2025.3.0 的 `--query-metrics` 里查不到（不是可采指标）
   ⇒ 形状自证改用 raw 页自带的 "Grid Size"／"Block Size" 两列，对拍基准 `optwork/pusch_bw_1231_b116/gridref_b116.txt` = `152b5773`
   （由棒 115 K=54 的 `census.sqlite` CUPTI 原表算出，脚本 `gridref_b116.py` = `d2c14cd2`）；
   ② 补 `numactl --cpunodebind=1 --membind=1` 与 `CUDA_MPS_PIPE_DIRECTORY=.`／`CUDA_LOG_DIRECTORY=.`，与在册轮 `launcher_cmdline` 对齐；
   ③ cwd 从只读的 vectors 目录挪到各组产物目录（bench 往 cwd 写 `buffer-54.txt` 与 CUDA_LOG）。
5. **发射数口径写细一句（不是换口径）**：靶单里有两颗核在一次采集里出现两种 grid
   （`ldpc2_BG1_algo103_tb` 836×8 + 1216×8；`de_rate_matching_global2` 4104×7 + 8208×1）
   ⇒ §3／§4 的"每图案发射数"**按形状拆开加权**，每颗核的形状权重之和仍等于 §3 引用的那一列（24 颗合计 **75.0 发/图案**，
   与靶单逐颗对拍由核对器自证）。采到的 grid 不在靶单形状里 ⇒ 记 ⚠ 且不计入求和，核对器印发射数覆盖率。
6. **一处分类说明**：`eqMmseCoefCompLowMimoKernel` 是均衡链上的核，但预登记 §1 的 UL 枚举没点名它
   ⇒ §1 的 UL≥6 门槛只按 §1 原文那八颗的名字数，这颗只进台账与 §5 靶子表，不帮着凑门槛。

## 6 第二次配方修正（12-31 13:4xZ，仍在任何判据读数之前；§1~§4 与 §7 的阈值一字未改）
§5 第 3 条那发试机（产物 `smoke/`、`probeA/`、`probeB/`，核对器结构上都扫不到）打出三件 §5 当时不知道的事实：

1. **`SKIP = 200M` 物理上做不到**：在册轮 `buffer-54.txt` 实测一共只有 `Slot pattern # 0..# 3` 四发
   （5015.55／4996.10／5004.29／5007.36 µs —— 顺带把 §3 的分母 5006 µs 从"在册假定"变成读数），
   一次 bench 的匹配发射总数就是靶单的 `4M` ⇒ 试机 `SKIP=112／1008／5600` 三发全部采空（ncu 报 `No kernels were profiled`）。
2. **`LC = 2M+8` 改 `LC = 4M+8`、`SKIP = 0`**：一发只有四个图案 ⇒ 四发全收（g01 112 发，六组合计 300 发），
   每颗核每形状都拿到多发样本，冷启动与发间散布都能量化。这仍只改"采哪几发"，§3 的发射数照旧只认靶单。
3. **冷启动改到判据侧（口径写死在这里，事后不改）**：一个图案的匹配发射数 = 该组 `M`，ncu raw 页 `ID` 即采集顺序 ⇒
   **`ID < M` 判为 pattern 0**；§3／§4／§5 的每形状时长与字节取 **`ID ≥ M`（pattern 1~3）的中位**；
   某形状只在 pattern 0 里出现过一发（`de_rate_matching_global2` 的 grid=8208 那一发每图案只合 0.25 发）⇒ 退回用那一发并标 `c`，
   不为"它可能冷"把 0.25 发的权重抹成 0。另印"pattern 0 混进来 vs 丢掉 pattern 0"的最大相对变化当冷启动证据。
4. **一处单位实测修正**：raw 页 `dram__bytes.sum`／`lts__t_bytes.sum` 的**单位行是 Mbyte 不是 byte**
   ⇒ 核对器按单位行换算（不硬编），并用 `dram__bytes.sum ÷ duration` 对 `dram__bytes.sum.per_second` 自证（试机 8 样本最大相对偏差 1.5e-07）。
   这只是防"把 Mbyte 当 byte 读"的工程护栏，不改 §3 的式子（§3 用的是 GB，换算本来就要做）。
5. **§2 那条带的可达性**（只算管道检查的副产品，不参与本批 §2 判定）：试机那四颗下行核反推的 `P_emp` 落 842~863 GB/s
   ⇒ 700~1050 这条带不是空门；正式批仍按 §2 原式原带判，一格不放宽。
