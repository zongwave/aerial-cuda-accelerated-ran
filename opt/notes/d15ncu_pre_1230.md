# D15 三段式第②段（NCU 逐核归因）—— 预登记（12-30 11:3x UTC 写下，**出数前**；跑完本节一字不改，结果只许追加）

## 0 这段判什么
第①段（板上 golden）与第③段（容量 @K=50 十轮）已交。这一段的唯一问题：**新壳同窗量到的 F13−D15 = 19.5µs/槽
能不能归到 `fused_dl_rm_and_modulation<0>` 那一颗核上**。判的是**收益的单位与量级**，不判位级（位级另有 golden 硬门），
也不判档位/换臂（那是用户裁定）。设备 = `.31` GPU#6（`GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec`，见 §5.5.117；跑分卡缺省 #6）。

## 1 先把 A/B 方向钉死（这里真的有两份约定相反的档案）
`optwork/runs/abroot_d15_1229.txt` 头部只印 `A=libcuphy_ldpc.so / B=libcuphy_ldpc.so`（basename），**看不出谁是谁**；
而 12-24 那批 c6 档案写的是 `A=候选 / B=F13`。两份**相反**，读串方向 = 整段归因判反。
⇒ 12-30 用 `opt/tools/so_sass_equal_1224.py`（A = 第一个实参）在 `.30` 现场重跑一遍，命令与结果都在
`silicraft:airan/evidence/patches1229/newshell31_1230/ab_F13isA_vs_D15isB_ldpc.txt`：

```
python3 $R/opt/tools/so_sass_equal_1224.py optwork/f13_ref/libcuphy_ldpc.so optwork/libs_d15_ship/libcuphy_ldpc.so \
        'fused_(dl_rm_and_modulation|post_rm_scrambling)'
A=libcuphy_ldpc.so kernels=6   B=libcuphy_ldpc.so kernels=6   共有核=6  逐指令不同=3   RC=1
_Z26fused_dl_rm_and_modulationILb0EE…      A=49008  B=49240   (+232, +0.47 %)   ← A=F13 / B=D15
_Z26fused_dl_rm_and_modulationILb1EE…      A=49624  B=49272   (−352, −0.71 %)
_Z24fused_post_rm_scramblingILb1EE…        A=47688  B=47688   条数同，首差第 171 条（共享内存偏移 0x3e0→0x3c0）
```
⇒ 钉死：**A = 基线 F13（`81814e3a`+`fb83ddf9`），B = D15（`51e544ff`+`c47c8edd`）**，与 `d15ab_1229/README.md` §3 那张表同向；
`abroot_d15_1229.txt` 里 A 侧那个 49008 是 **F13 的条数**，不是候选的。剩下三颗（两颗 `*_fast` 与 `scrambling<0>`）逐指令全同。

## 2 这个工作点上三颗核到底谁在发射（先说清"量不到"是常态，不是躲）
`cuPHY/src/cuphy/dl_rate_matching/dl_rate_matching.cu:3255-3290` 的分派是**三选一**（`precoding==0` 走 `<false>`；
`precoding!=0` 且全 TB fast 走 `*_fast`；否则走 `<true>`），且 `fused_post_rm_scrambling<*>` 与
`fused_dl_rm_and_modulation<*>` 由 `post_fec_rm_scrambling_processing` **互斥**二选一。
历史每一次 ncu 采集（12-23 / 12-24，K=50，同一枚 bench `82f41c66`）在这颗核上采到的**只有 `<0>`**
⇒ 本工作点 `precoding==0` 且 `post_fec_rm_scrambling!=1` ⇒ `<1>` 与 `scrambling<1>` **不在发射序列里**。
12-23 还留了两枚空档（`runs31/ncu_dl_1223/fused_post_rm_scrambling/sol_raw.csv` 187 B、`restructure_rate_matching_output/` 195 B）
= 当时按名字去采，一核未中。
⇒ 本段的实测安排：**能测的测（`<0>`），测不到的用两条独立证据钉（源码分派 + 现场"按名去采采空"负探针 + 全run nsys 核名普查）**，
测不到就写"这一工作点不发射 ⇒ 它的静态差异不参与计时"，**不许**把它写成"已归因"，也**不许**拿它当"候选有问题"。

## 3 基线必须在 #6 重采（老机那枚只当量级参考，跨机时长比不许当 H3 用）
`ncu_dl_c6f13base`（老机老卡、锁 1980、K=50、6 枚 launch、grid `(152,50,1)`、block `(288,1,1)`）：

| 项 | 老机 F13 读数（12-24） |
|---|---|
| `gpu__time_duration.sum` | 244.992 / 245.216 / 245.248 / 245.28(med) / 245.312 / 245.600 / 245.760 µs（档案内离散 0.31 %） |
| `inst_executed` | 70 885 200（六枚全同） |
| `sm__inst_executed_pipe_lsu…` | 63.01 % |
| `launch__registers_per_thread` / spill / `occ_limit_registers` | 54 / 0 / 4 |
| `sm__throughput.avg` / `sm__warps_active.avg` / `waves_per_multiprocessor` | 65.65 % / 71.71 % / 33.93 |

换机换卡之后这组数的**绝对值不再可比**（§5.5.117 第 10 条那三条不可比维度同样适用于 ncu 档）⇒
两臂**在同一窗口背对背重采**，`REUSE_BASE_DIR` 那个逃生口子本段**禁用**。

## 4 判据（出数前写死；判定只走 `opt/scripts/ncu_gate_1224.py`，本文件不复制阈值）
两臂：基线 `libs/F13`，候选 `libs/d15`；同一 `VECTORS_K=50` ⇒ grid 必为 `(152,50,1)`；`LC=6`；
`--clock-control none` + 脚本按 yaml `freq: 1980` 自行锁频并在 trap 里 `-rgc`（**这段窗口不是 boost**，
不并进任何容量判读）；过滤词一律用精确串 `fused_dl_rm_and_modulation<0>`（`<0>`/`<1>` 同前缀，
门里 `--kernel` 是子串匹配，写宽了会 rc=2）。

### 4.1 靶心 `fused_dl_rm_and_modulation<0>` —— 七条，全过才算归因成立
| 编号 | 门 | 阈值 | 预测（写死） | 理由 |
|---|---|---|---|---|
| H1 | 同 grid | 门 `rc=4` 硬判，不许换算蒙混 | `(152,50,1)` 两侧同 | 同一 vectors 档 |
| H2 | 指令数比 | `--max-inst-ratio **1.03**` | **0.94 ± 0.05** | 静态整核 +0.47 %；谓词段占热核动态 28.15 %、新支把 83 条/批压到 44 条，但多了每 CB 一次 dense 镜像落 shared ⇒ 净收益应在个位数百分点内，**不指望它省**（这一门是不退化护栏，不是收益门） |
| H3 | **时长比** | `--max-dur-ratio **0.95**` | **0.90 ± 0.04** | ← **承重墙**。臂级观察 F13−D15 = 19.5µs/槽@boost；`<0>` 在 boost 折算 ≈ 245.28×1980/2520 = 192.5µs ⇒ 全额兑现就是 19.5/192.5 ≈ 0.90。放 0.95 = 至少买回 5 % ≈ **9.6µs/槽@boost**，与既有收益门"约束链单槽可回收 ≥10µs"同级（差 0.4µs 是折算取整）。到不了 0.95 就是抽取件高估，**判死**，不许用"指令数确实按预期变了"续命（§5.5.21 LATENT 的教训） |
| H4 | LSU 反噬 | `--max-lsu **85**` | 63 → **72 ± 6** | 新支把 8 枚全局读换成 8 枚 `LDS` 并每 CB 写 280 枚字进 shared ⇒ LSU 压力**本来就该涨**；这一门防的是"争用从 L2 挪进 shared 反而顶到 LSU 墙" |
| H5 | 局部溢出 | `--require-no-spill` | 0 | 寄存器 54→56 但 `__launch_bounds__(288,4)` 把上限钉在 56，压力只可能以 spill 形式付 |
| H6 | 样本 | `--min-launch **5**` | 6 | 老档 6 枚；不足 ⇒ `rc=5` **不可判定**，不是过 |
| H7 | 寄存器/占用 | `--max-regs 56 --min-occ-limit-blocks 4` | 56 / 4 | 静态门那条"占用率没有掉档这条路"要在板上复核（第④道门里点名要的两件） |

### 4.2 另外两颗 `fused_dl_rm_and_modulation<1>`、`fused_post_rm_scrambling<1>`
**预期结局 = 采不到（门 `rc=2`）**，按 §2 的三条证据读成"**本工作点不发射 ⇒ 静态差异不参与计时**"。
万一真采到（说明 §2 的分派判断错了，这比收益结论更重要），则**当场按同一套 H1/H2/H4/H5/H6/H7 判**，
阈值一字不改；**这两颗不设 H3**（改动本意不在它们，静态条数 −0.71 % / 同条数重排，时长门在它们身上没有定价意义），
它们若真在跑又变慢，会先被 H2/H4 抓住。

### 4.3 负探针（给"测不到"补一条现场证据）
D15 臂单独跑一臂 `KNAME=fused_post_rm_scrambling LC=1 SECSRC=0 WARM=40`：
`ncu_ul_1223.sh` 自带的采空硬门会把它改判 `rc=9` 且 `sol_raw.csv` 里没有目标核 ⇒ 这条 `rc=9 + 空档`
在本段的语义 = **"这一工作点不发射"**，与"候选退化"（`rc=1`）和"采集没起来"（`rc=8`）三件事**分开写**，不许互相顶。
`WARM=40`（母本 200）只用于这一支负探针：它问的是"存不存在一次发射"，不是计时，与迭代数无关；两臂计时档 `WARM` 保持母本 200。

## 5 出数后的读法（三种结局，事先都写在这里）
· **H1~H7 全过 + §2 那条"只有 `<0>` 在跑"钉住** ⇒ 归因成立：19.5µs 记在 D15 的 dense 落版这一刀上，
  抽取件口径（≈ −20.8µs/槽）与实测（19.5µs）对得上；**臂登记表仍不加 D15**（anchor 要求的
  `fcc8a33` 上 clone→编译→逐指令比对 `rc=0` 还没做），**升 K=50 / 换臂仍由用户裁定**。
· **H3 不过（时长比 > 0.95）** ⇒ D15 的收益**不能**记在这颗核上：要么在别处（那就还没找到），要么 19.5µs 里有别的成因。
  后果 = 不登记、不排 n=30 容量池、不换臂；但**板上 golden 与那十轮容量读数各自仍然成立**（证据三分类互不替）。
· **`rc=5`/`rc=8`** = 样本不足 / 没料 ⇒ 重采再判，**不写进任何判决**；`rc=9` 先查门与工装同步（⚠ 板上
  `tools/ncu_gate_1224.py` 本轮同步前是 12-24 的旧版 `075cbd3a`，比 fork 正本 `52a17266` 少 `--cells-axis/--decomp-changed`
  两项 ⇒ 已按在册先例备份旧件到 `.31:tools_prev_1230/` 后同步成正本，同步前后各跑一次 `--selftest`）。

## 6 复跑入口（正副本三处：fork `opt/scripts/` ↔ 板 `optwork/` ↔ 档案 `tools/`，逐字节相同）
```bash
# 板上（device #6，UUID 正查 preflight；两把锁 /tmp/dev6.lock + /tmp/gpu6.flock 都握）
( setsid nohup bash ~/wzong/workspace/airan/optwork/d15ncu_1230.sh \
    > ~/wzong/workspace/airan/runs31/d15ncu_1230.log 2>&1 </dev/null & )
# 判定：只认各目录 GATE_VERDICT_* 的 rc；阈值全在 ncu_gate_1224.py 一处
```
