# E2 离线工时规模定价（棒 165；补 e2_cost_refresh_1231_b145.md §1 价签唯一空缺"工时 = 估计项"）

## 0 一句话
b145 §1 给 E2 贴价时唯一没定的是 **wuyi 离线结构重写的工时规模**（原话"无在册实测工时 ⇒ 本页不装精确"）。
本棒对施工树 d15 的 `channel_eq.cu` 做**全量触点普查**（只读，零新读数），把"工时规模"从未知降为**有触点清单、有机理档位**的估计带：**乐观 3~4 / 中位 5~7 / 长尾无上限人日**，长尾唯一来源 = 硬前置门 `REG≤48 ∧ STACK=0` 返工（两符号串行进循环体的寄存器复用，**无在册先例**）。
档位仍是**估计项**——本棒买的是"数量级未知"这一项，不是许诺。板窗 ≈10 min（b145 §1）与收益账（18.7/11.8 µs，口径注记照 b156）**一字不动**。

## 1 普查底账（今日实核）
- 施工树 = `/home/ft/wzong/workspace/upstream/repro_b_sass_opt_cmcc-l20-d15_1230_121708/src/cuPHY/src/cuphy/channel_eq/channel_eq.cu`，md5 `91a2a89b8b825144e57c79318b295eca`，8988 行。
- **勘正一处指针笔误**：HANDOFF/接力摘要把目录写成 `cuphy/ch_est/`，实际是 `cuphy/channel_eq/`（`ch_est.cu` 是 W3 那颗的宿主，在 ch_est/ 目录——两文件两目录勿混）。
- b127 §5.1/§9 全部行号钉**逐枚复验通过（7/7）**：`S2Tile` typedef :3494｜`rmFuseStage` k<8 无条件铺开 :3569~3574｜三元组 :3583~3589（:3589 守卫）｜`s2UseTile` 判据 :3914~3915｜`sS2H` 定义 :5426｜launch 形 `dim3(24,Nd)` :5816。

### 符号族全量计数（grep 实测，全文件）
| 符号 | 引用数 | 行号 |
| --- | --- | --- |
| `sS2H` | **2** | :5426 定义｜:5440 实参转递（仅此两处） |
| `s2UseTile` | 5 | :3914 定义｜:4162/:4187 fill 分支｜:4254 flush 分支｜:3516 注释 |
| `rmFuseStage` | 3 | :3559 定义｜:4164/:4189 调用（shadow 支 / pS2RmDesc 支） |
| `rmFuseWriteTile` | 2 | :3578 定义｜:4257 唯一调用 |
| `S2Tile` | 4 | :3494 typedef｜:3561/:3580 形参｜:3809 v4 核形参 |
| `S2_TONES_PER_BLK` | 6 | :3493/:3494/:3583/:3914/:5426/:5816 |

⇒ **爆炸半径比 b127 读感更小**：整个 S2 融合 tile 机制 = 5 个函数 + 1 处 launch 几何，触点封闭。

## 2 联动触点全清单（缺一即静默退化，缺一处=测到旧档）
1. `S2Tile` typedef :3494：`[8][14][24]`→`[8][7][24]`。
2. `sS2H` :5426（static smem 5376→2688 B ⇒ static 6096 ⇒ 实占 7168 ⇒ smem 档 9 块，寄存器档 7 块生效——b127 E2 算术的分界字节）。
3. `s2UseTile` :3914~3915：`blockDim.y == nDataSym` → 分段等价条件（nDataSym=13 ⇒ ⌈13/2⌉=7；保留 `nDmrsCdmGrpsNoData==0` 与 `≤OFDM_SYMBOLS_PER_SLOT` 两clause）。
4. `rmFuseStage` 两处实参 :4164/:4189：sym 下标改段内（tile 变段本地）。
5. `rmFuseWriteTile` :3578~3626：`lin=ty*24+tx` 三元组映射与 `sym>=ND` 守卫按段改；`j0` 的全局 sym = `seg*7+sym_in_seg`。**槽位算术**：现形 8×13×3=312 恰等线程数 312；分段形 8×7×3=168 槽 ≤ 新线程数 192（24×8）✓，flush 时 24 线程闲置（无害，flush 只读 smem 不依赖它们）。
6. launch 几何 `softDemapKernelLaunchGeo` :5816（fold+2 层支路 `dim3(24,Nd)`）。
7. **v4 核本体 :3803~4272（≈470 行）套 2 段循环**——见 §3.1，这是工时主体，b127 未展开。

## 3 结构性发现（b127 未在册的新事实，逐条带钉）
1. **`DATA_SYMB_ABS_IDX = threadIdx.y`（:3911）**：符号维 = y 线程维，**每线程每符号一次、核内无符号循环** ⇒ E2 的真实形状不是"改填充/冲刷两个函数"，而是**把整个每符号均衡体（含系数装载、均衡、软解调、fill）套进 2 段循环**——每线程从 1 符号变 2 符号串行。这是 §5 工时档位与寄存器长尾的共同根源。
2. **同步契约是显式的**：:4254 原话注释"barrier 由 blockDim.y==nDataSym 保证全员可达"。核内 `__syncthreads` 四枚 :3902/:3995/:4070/:4256，现状全员可达性靠"y 恰等 nDataSym ⇒ 无早退"。⇒ 换 `y=8` 后 **:3925 `if (DATA_SYMB_ABS_IDX >= nDataSym) return;` 必须谓词化**（段内跳过处理但照常走 barrier），否则 UB；段循环边界取块一致（seg∈{0,1} 全块同序）则四枚 barrier 合法性保持。
3. **nDataSym 有 dmrs 加项支路（:3824~3829）但 tile 路径恒定 13**：`nDataSym += nDmrsSyms` 仅当 `nDmrsCdmGrpsNoData==1`，而 `s2UseTile` 要求 `==0` ⇒ 分段 7+7 覆盖 13 恒成立，无第二配置。
4. **launchGeo :5816 唯一调用点 :6036，但覆盖面 = 该 launcher 选择宏下整个 soft-demapper 实例族**（同宏含 72e 核等，:6020 实证），不只 v4 tile 实例 ⇒ **wuyi 立项时的形制决策点**（本棒不代裁）：
   - 形甲：只在 fold 支路换 y=8 + 核内段循环**通用化**（fallback/非 tile 路径同形状跑）——scatter 路径逐线程独立写（`rmFuseScatter` 不经 tile），符号↔线程映射变化**构造性逐位不变**，代价=非 tile 实例也被迫进段循环；
   - 形乙：几何切换收敛到 pS2RmDesc 哨兵/配置谓词，非 tile 实例保旧几何——改动面更小，但 host 端谓词与核端 `s2UseTile` 必须**逐 clause 同形**（形似而不同形=b127 自误 5 的同族雷，b162 的"死块"教训在前）。
5. **兄弟核三枚勿连动**：:4297/:4509/:4929 处有同形 `DATA_SYMB_ABS_IDX >= nDataSym` 模式（非 tile 的 idft 变体），grep 全量确认不引用 `sS2H`/`s2UseTile`/`S2Tile` ⇒ 不在射程。
6. **k 维/精度两条死路复核原样成立**：:3569~3574 无条件铺开、:3589 守卫只挡 `k>=8`——与 b127 §10.5 一致，本棒复核无一字松动。

## 4 复用面（零新工装，逐件在册出处）
- 四门链 bake→`build_repro.sh`→普查→armcheck：b132 当日全链、b158 真臂再演（机器时半天级）。
- 静态探针 70 s/发（`REG`/`STACK` 直读 + `s2UseTile` 新形自证）：b127 §9 硬前置工装在位。
- golden 对拍 157 s/枚实测（b143 钉）；C++ wrapper + 板级最小测试 = AGENTS.md adaLayernorm 范式，分钟级板动作。
- E3 教训护栏：E3（regs≤40）已离线判死（STACK 8 两独立），E2 的门是 48/0 非 40——**勿把 E3 的探针配置顺手带进 E2 臂**。

## 5 工时规模档位（估计项登记，禁当许诺引用）
| 段 | 乐观 | 中位 | 依据/长尾 |
| --- | --- | --- | --- |
| 机理吃透（§1~§3 地图直接领取，免自行定位） | 0.5 | 1 | 触点封闭（§1 表），行号钉 7/7 已验 |
| 改动实施（§2 七触点 + §3.4 形制决策落地） | 1 | 1.5~2 | 形乙比形甲省 fallback 连带 |
| 离线门迭代（探针 70 s/发 × 轮次 + 全量构建 + 普查复查） | 0.5 | 1~2 | **一次过则到此为止** |
| 寄存器返工长尾（`REG>48` 或 `STACK>0` 触发） | —（乐观档假设一次过） | 0~2 | **无在册先例**：两符号串行体寄存器复用形态未测过；spill/拆段策略每轮=重跑构建+普查 |
| 逐位对拍 + wrapper/板级最小测试适配 | 0.5 | 1 | 工装在册，eq 输出形制首次适配 |
| **合计（人日，wuyi 离线，不含板窗）** | **≈3~4** | **≈5~7** | 悲观档 >10 **无上限**（唯一开放项 = 长尾行） |
- 对照锚诚实声明：在册唯一相近锚 W2 是**零代码改动**档（b153 操作卡当天走完），不能锚 E2 这类结构重写；b132/b158 锚的是**工装链机器时**（半天级，含在"离线门迭代"行内），不是人日。
- 裁决相关性注记（不重开 b160 结论）：口径 B 下 E2 已无 K54 意义、仅剩 K53 增厚；本档位表**不随口径变**，变的只是这笔工时是否值得付。

## 6 边界声明
本页纯裁决材料：不立项、不写施工代码、不买板窗、不改阈值/臂表/冻结件；`score_run.py` 零调用；`runs31/` 零写入；G11 不碰；编号停 17；**零新读数**（全部证据=只读普查）。§5 档位为估计项，引用时须带此标。

---
## 7 形制决策点事实表（棒 167 增补，只读零新读数；对 §2.6/§3.4 的收口与勘正）
**① 勘正 §3.4**："覆盖面=launcher 全实例族（含 72e）"**过量了**。72e 支路仅当 `split==PUSCH_7_2_E` 被选（:5987 起，选择宏 :5997/6009/6021），而 `softDemapKernelLaunchGeo` 的 fold 支路要求 `split!=PUSCH_7_2_E`（:5808）——**互斥，72e 恒走非 fold 几何，出射程**。
**② fold 几何可达集 = 两具 device 体**（非一具）：
- `eqMmseSoftDemapKernel_v4` :3803~4272（tile 用户，§2 七触点本体）——`kernelSelOption!=PUSCH_NO_SD_DERATE_MATCHING_FEC` 支路 :5929~5944 三 bitmask × debug 开关全走它（=**CMCC 交付档**，交付实例在册）。
- `eqMmseEqualizationKernel_v4` :4281~4469（**非 tile**，纯均衡）——仅 `kernelSelOption==PUSCH_NO_SD_DERATE_MATCHING_FEC` 支路 :5947~5978 选它。它 `layerIdx=blockIdx.y`（:4294）、`FREQ_IDX=threadIdx.x`（:4339）、`DATA_SYMB_ABS_IDX=threadIdx.y`（:4340）——**与 fold 几何（grid.y=1、x=24）语义不兼容**。
**③ 既有地雷登记（非 E2 引入，出射程只注不修）**：fold 开关是环境变量级全局 `S2_FOLD` **缺省 ON**（:3501~3520，"Delivered default = fold ON"），与 `kernelSelOption` **无互斥** ⇒ 今天 `NO_SD_DERATE + 2 层 + fold 缺省 ON` 组合已把 fold 几何喂给 eq-only 体（grid.y=1 ⇒ layerIdx 恒 0 只处理层 0；x=24 越 12 音元边界）=退化形。CMCC 交付档走 fused 选项不踩；本线从未实测该组合 ⇒ 只登记为"S2 v10 机制自带地雷，处置与否归用户/wuyi，不在本线射程"。
**④ 形甲/形乙射程重定（替代 §3.4 的等价并列）**：
- 形甲（段循环通用化）：段循环须**同时进两具体**（:3803 ≈470 行 + :4281 ≈188 行，eq-only 同受 `y=Nd→8` 几何变化）⇒ 实施行**上修 +0.5~1 人日**，长尾面 ×1.75 具体。
- 形乙（收敛谓词）：launchGeo fold 支路的新几何仅在 fused/derate-on 同源判定下切换 ⇒ eq-only 体**零改动**，射程回到单具体；且无需"另造同形谓词"——launcher 本就持有 `kernelSelOption` 与 deRM desc 哨兵的**同一批变量**（:5929 vs :5947 即现成分支），b165 记的"逐 clause 同形雷"在此形下消解大半（残余：host 端 `s2FoldHostOn()` 与核端 `g_s2Fold` 已是既成同步机制，非 E2 新增面）。
- **序的建议（非裁决，wuyi 立项终裁）**：形乙射程小且不触既有地雷面。
**⑤ 位不变前提逐行实证（升级 §3 与 commit 账里的"读感"为实证）**：`rmFuseScatter`（:3640~3672 全文读毕）写集=每线程 `f(tid0)` 的散列（`s2MapTid`→`derate_match_fast_calc_modulo`→`row[outIdx]`），无 smem/无原子/无跨线程归约；tid0 值集=(freq,sym,layer) 唯一元组，E2 只改"哪个线程何时算"不改值集 ⇒ **写集恒等、逐位不变**。:3653~3658 `threadIdx.x==0` 诊断写语义="至少一线程执行过"，y 映射变化不影响其触发。`tDataEqDft`(:4250)/`tDataEq`(:4264) 同理（按 (freq,sym) 张量独立写）。
**边界追加**：本节仍纯离线只读——不立项、不买窗、编号停 17、`score_run.py` 零调用、`runs31/` 零写入、G11 不碰、零新读数。

## 8 地雷可达性溯源与升级（棒 168 增补，只读零新读数）
对 §7.③ 只注未修的既有地雷补**可达性与危害定级**（有界溯源，不再扩面）：
1. **参数来源**：`kernelSelOption`=主机 API 参数（`cuphy_api.h:186`，缺省 0=PUSCH_ALL）；本仓唯一显式置 3 的点=测试台调试档 `datasets.cpp:1055`（`kernelSelMode==3`="pipeline without soft-demapper, de-rate match, and FEC" 剖析变体，且强制 UCI off `pusch_rx.cpp:1047~1051`；debug 缓冲仅 7_2_A `:1147`）。
2. **分支级可达=已证，全链端到端未测（纪律不测）**：`NO_SD_DERATE` 支路就在 `eqMmseSoftDemap` 同一 launcher 内（`channel_eq.cu:5947~5978`）且经 :6036 吃 `softDemapKernelLaunchGeo` ⇒ 组合 `kernelSelMode=3 + nLayers==2 + 非7_2E + S2_FOLD 缺省 ON` 无互斥门，直达 eq-only 体。
3. **危害定级升级（比 §7.③ 更重）**：fold 形（grid.y=1、x=24）喂给 eq-only 体=**①层 1 全丢**（`layerIdx=blockIdx.y` 恒 0）+ **②静默脏写**——:4281~4469 全文普查**无 x 边界守卫**（仅 PRB/layer/sym 三道早退），`FREQ_IDX=threadIdx.x`=12..23 越本块 12 音元、拿本块系数写**下一 PRB 真实音元**（`GMEM_ABS_WR_FREQ_IDX` 无界；smem 侧 `sC[..][..][FREQ_IDX]` 维 26 恰容 24 不 OOB）。非崩溃、非 NaN——**静默错值，比崩溃难查一档**。
4. **升级报口**：属上游 aerial-cuda 侧调试档正确性地雷（S2 v10 机制自带，交付 mode0/本线 W2/E2 均不踩）。**处置不归本线**（无板写权限、不碰交付码），本棒只把"理论注记"升级为"分支级已证可达+静默脏写级"供用户/wuyi 知悉。
5. **与形乙的顺带联动（登记非代裁）**：形乙谓词若同时 gate **既有** fold 形状（同一现成分支多一行），则 E2 形乙变体顺带封死本地雷——立项时 wuyi 可择。E2 价签不动（增量=一行谓词）。
**边界追加**：仍纯离线只读，不立项不买窗；编号停 17、`score_run.py` 零调用、`runs31/` 零写入、G11 不碰、零新读数。
