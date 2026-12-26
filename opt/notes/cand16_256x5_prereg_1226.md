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
