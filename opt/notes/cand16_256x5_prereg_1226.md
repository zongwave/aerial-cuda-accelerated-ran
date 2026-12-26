# 候选 16 = 下行融合核换 launch 形状 (288,4) → **(256,5)** —— **预登记（出数前落盘，12-26 ~15:4x UTC）**

> 本件在**任何板端数据存在之前**写死判据。之后不许照着数字改门槛、改目标、改"什么叫成功"。

## 0 一句话假设
`opt/notes/dl_own_coresidency_1226.md` §6 把 D#6 最坏位次（j4/槽 7，**+11.1µs**）的成因指到
**寄存器堆超额订阅**（下行融合核与上行软解调各自都要 4 块/SM，两份满配 > 65,536 regs ⇒ 并发时交替驻留、互抬时长）。
候选 16 就是去动这一族里**唯一零 spill 的形状**：融合核 `__launch_bounds__` 由 (288, 4) 改成 **(256, 5)**。
离线已定价（同一件 §8）：**(288,5) 要 142B/170B spill ⇒ 判死**；**(288,6) 非法**；**(256,5) 48 regs / 0 spill**。
⇒ 每块寄存器 16,128 → **12,288（−24%）**，线程槽 75% → **83%**，每 SM 可驻留 4 → 5 块（粒度更细）。

## 1 改动本体（只有这一处，不碰算术）
- 源树 `.30:~/wzong/workspace/upstream/acar-cand16-1226`，分支 `cand16-lb256x5` = 交付 tip `74a611c` + **一枚 commit**。
- `cuPHY/src/cuphy/dl_rate_matching/dl_rate_matching.cu`：**新增**两枚常量
  `NUM_FUSED_DL_RM_THREADS = 256` / `NUM_FUSED_DL_RM_THREAD_BLOCKS_PER_SM = 5`，
  只用在 (a) `fused_dl_rm_and_modulation` 的 `__launch_bounds__`、(b) **融合路径**的 `blockDimX`。
- **故意保留** `NUM_FUSED_DL_RM_GENERIC_THREADS = 288` 给**非融合路径**的 `dl_rate_matching` 当 blockDim
  （第 3343 行那条），`fused_post_rm_scrambling` 的 `__launch_bounds__(288, 4)` 是字面量，**一字未动**。
- ⇒ 只有 `libcuphy_ldpc.so` 会变；`libcuphy.so` 与三枚依赖**逐字节复用 F13**（这本身就是"改动不越界"的证据）。

## 2 门槛（顺序执行，前一道不过 ⇒ 后面不跑）
| 门 | 内容 | 通过条件 | 不过怎么办 |
|---|---|---|---|
| **G1 静态** | ① 用 cand16 构建目录里该 TU 的真实编译命令加 `-Xptxas -v` 复编一次（同 §定价那一套）；② `python3 opt/scripts/resdiff_1224.py <F13>/libcuphy_ldpc.so <cand16>/libcuphy_ldpc.so 'fused_dl_rm_and_modulation'`；③ `python3 opt/tools/sassmulti.py --norm` 数一遍 differing kernels | 两枚融合变体 **48 regs / 0 spill store / 0 spill load / LOCAL 0 / STACK 160（与基线同）**；`libcuphy_ldpc.so` 与 F13 相比 **differing kernels 恰好 = 2**（只有这两枚）；`libcuphy.so` md5 与 F13 **相同** | **当场放弃**，连板都不上（说明改动落点不对） |
| **G2 位级** | 板上 golden（boost 口径，**CMCC 冻结 YAML 一字不改**，K 只由 CLI 给） | `check_golden_run.py` rc=0 **且** `gpu_guard` 有记录、`on_target>0`、**`other=[]`** | **候选 16 判死，不许调参救**（这是本件唯一允许的一次位级机会） |
| **G3 容量** | K=50 boost，同臂连续 **6 轮**，`score_run.py --need 6`（逐 slot max + 最差余量 ≥15µs + 样本 28/4/4/4 + 同指纹） | **6/6 PASS** | 不升档；把负结果写进台账并**关闭家族 (i)** |
| **G4 跨壳** | 只有 G3 过了才跑：仓库自带壳 `cap_repoN_1223.sh` 补 **≥3 发** K=50（补的正是 F13 在册最薄那一格：5 发 4/5、越线那发 −4.9µs） | ≥3 发且**无一发跌破 15µs** | 保持 K=49 交付档，只把候选 16 记成"同壳有效、跨壳不稳" |
| **G5 机理核对** | 读 G3 各轮里**最坏槽（j4/槽 7 位置）的 PDSCH max** 与 F13 同壳 8 轮（+25.8 ~ +30.9µs）的分布对照 | 期望**最坏槽余量上移**（不是只有均值变好） | 若容量过了但最坏槽没动 ⇒ **机理未证实**，照实写"过但不知为何过" |

## 3 体量与红线（防自嗨）
- 瞄准的只是那 **+11.1µs**：目标是把 F13@K=50 在册 **5/6** 拉成 **6/6**、把仓库壳那发 **−4.9µs** 拉回门槛之上。
  **不构成 K=51/K=52 的空间**，也不复活已撤销的"买回 20µs"。
- 交付档在 G2~G4 全部落地并由**用户裁定**之前，仍是 **K=49 boost + 臂 F13**。本件**不自动升档**。
- 单张 L20（`.31` GPU#4）／不改精度／与 CMCC 配置 bit-exact／不改 CMCC 测试配置／板窗走 `enqueue_1224.sh` FIFO 不插队。
- 照旧**不得声称 CI 通过**（GitHub Actions 的 push run 与 combined status 至今查不到记录）。

## 4 板时预算（写死，超了就停）
G2 golden ≈ 70 min；G3 6 轮 × ~40 min ≈ 240 min；G4 3 发 ≈ 120 min ⇒ **合计 ≈ 7.2 h**（不含排队）。
若 G3 中途出现两发 <15µs ⇒ 直接收摊按"不过"处理，**不追轮数**。

---

## 5 G1 已执行（12-26 ~15:5x UTC，纯离线；**此刻板上还没有任何数据**）
**结论：G1 通过**。但 G1 表里有一条期望**写错了**，按事实纠正——改的是"怎么验"的前提，**门槛一条未动**。

1. **源级包含性（比 md5 更强）**：整树 `diff -rq`（排除 `build*`/`.git`/`opt`）
   `acar-cand3-1224`（F13 出生的那棵树）vs `acar-cand16-1226` = **只有 1 个文件不同**
   = `cuPHY/src/cuphy/dl_rate_matching/dl_rate_matching.cu`（候选 16 本体）。
2. **资源表**（`opt/scripts/resdiff_1224.py`，A=F13 `fb83ddf9` / B=cand16 `f6731185`）：
   全库有差异 = **2 / 361**，两枚都是 `REG 54->48`、`STACK 160->160`、`LOCAL 0->0`、`SHARED 1664->1664`；
   **相对 A 新增溢出核数 = 0**。
3. **ptxas 独立佐证**（用 cand16 构建目录里该 TU 的真实编译命令 + `-Xptxas -v` 复编）：
   两枚融合变体 **`Used 48 registers` / `0 bytes spill stores` / `0 bytes spill loads` / 160B stack frame**。
4. **写错的期望**：G1 里写的是"`libcuphy.so` md5 必须与 F13 相同"。两条都不成立——
   ① `dl_rate_matching.cu` 只进 `cuphy_ldpc`，`libcuphy.so` 里**根本没有** `fused_dl_rm_and_modulation`
   （`cuobjdump -res-usage` 对该符号计数 = 0）；
   ② nvcc 把**源文件路径哈希**编进匿名命名空间符号名（`_GLOBAL__N__<hash>_6_rng_cu_<hash>`），
      **换一棵构建树就必然不同** ⇒ "换路径重编还要求 md5 相同"对任何重编都不可能满足。
   实测：两枚 `libcuphy.so` 各 1,082 颗核，按原始符号名比对有 140 颗"差异"，
   全是同一批核被换了哈希名；**把哈希归一化后核集合 1082/1082 全同、REG/STACK/SHARED/LOCAL 0 颗有差异**。
   ⇒ G1 的等价替身 = ①整树 diff 只有 1 个文件 + ②归一化后 `libcuphy.so` 的核集合与资源表全同。
   （顺带修掉 `resdiff` 的一个真 bug：它拿 B 侧 `STACK/LOCAL` 的**绝对值**判"有溢出"，
   于是基线自己那 160B 栈帧也被标成溢出、末行"溢出核数>0 就别上板"**恒为真** —— commit `821a86b`。）
5. **臂已部署**：`.31:~/wzong/workspace/airan/libs/c16/`（`0c1ac0e3` + `f6731185`，三枚依赖 `cp -p` 自 F13），
   自带 `PROVENANCE.txt`。编排 `opt/scripts/c16k50_1226.sh`（已 `DRY=1` 验过臂指纹与 yaml 指纹
   `109695bd`，与 F13 在册 8 轮**同一份冻结件**）。
6. **板上状态（写在起跑前）**：G2 golden 已于 12-26 15:56 UTC 起跑，GPU#4 空窗、已 `-rgc`（boost）。
   **G2/G3/G4 的数出来之前，本件不构成任何升档证据；交付档仍是 K=49 boost + 臂 F13。**

## 6 G2 已执行（12-26 17:03:50 UTC 出数；**§0~§5 的判据原文一字未改**）
**结论：G2 位级 PASS**（这是候选 16 唯一一次位级机会，未调参、未补轮）。

1. **档案**：`.31:runs31/zG50c16_g1`；臂 = `libs/c16`（`libcuphy.so 0c1ac0e3` + `libcuphy_ldpc.so f6731185`）；
   K=50 由命令行给，配置 = 冻结件 `pp54_a103_pool92_x_q56s36K50_qH.yaml`（md5 `109695bd`，与 F13 在册 8 轮同一份）；
   口径 = boost（起跑前 `-rgc`，全程未锁频）。
2. **判定**：`python3 tools/check_golden_run.py runs31/zG50c16_g1` ⇒ **rc=0**
   `PASS 50 cells PASS(子通道 PDSCH,PUSCH,PRACH,PDSCH,PUSCH,PRACH) | 守卫 on_target=36 other=[]`
   ⇒ G1 校验开关有证据 / G2 结论行 PASS / G3 cells==K 且子通道全 PASS / G4 守卫合格 / G5 时钟实测与自述一致。
3. **含义**：候选 16 与 CMCC 参考**逐位一致**（`--enable_ref_check` 下 50 小区全过）⇒ 预登记的 G3 获准起跑
   （`runs31/zE50c16_b1..b6`，判据仍是 `score_run.py --need 6`，一字不改）。
4. **G5 的对照基线（出数前先把"要对照什么"钉死，纯离线取档，非板上数据）**：
   F13（`81814e3a+fb83ddf9`）@K=50 boost 自研壳 12 轮（`zE50f13_b1..b6` + `zK50f13s_r1..r6`）
   ⇒ PDSCH max 带 **[346.1, 349.2]µs**、中位 348.2，最差余量带 **[+25.8, +28.9]µs**。
   逐位次（`pdsch_slot_position.py`，六轮那批）：`j2` med 338.4 / max 349.2、`j4` med 339.5 / max 348.2 是两根热点，
   `j3` 343.0 / `j5` 338.9 次之，`j0/j1/j6` 余量 +51.4/+54.5/+57.6；形状侧 `j2` 独占 18/43 个尖峰（p=1.01e-05）。
   ⇒ **G5 的读法**：候选 16 若真压的是共驻导致的核时长膨胀（§5.5.67 预测 j2 +7.1 / j4 +11.1µs），
   应看到 **j2 与 j4 两列的 max 一起下移**；若只有 med 变好而 max 不动 ⇒ 按预登记记"过但机理未证实"。
5. **还没到的东西**：G3（6 轮容量）、G4（跨壳 ≥3 发）、G5（机理核对）。
   **在 G3 落地之前，本件仍不构成升档证据；交付档仍是 K=49 boost + 臂 F13，升档 = 用户裁定。**
