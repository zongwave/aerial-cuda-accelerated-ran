# 棒 125 预登记（写于读数之前）：LSU 74.0 % 对 LSU 指令占比 13.6 % 的 5.4 倍缺口，**global 侧每次请求到底摊成多少扇区**？（一发 ncu 序列化，DIAGNOSTIC 不判分）

> **口径横幅**：单张 L20（GPU#6，只认 UUID `GPU-c1c62524-5cd8-24f0-78c7-1a0b7f8562ec`）｜不改精度｜不改 CMCC 冻结配置｜不动时钟／不动 SM 配额／不动流优先级｜
> **DIAGNOSTIC：ncu 序列化独占 ⇒ 墙钟与容量轮不可比；不判分、不写 `runs31/`、不产生轮形状 ⇒ 不进任何交付分母、不产交付 PASS、臂表与交付档一字未动**
> （判定权唯一 = 板上 `tools/score_run.py` = `31797b94`，本批一次都不调用；升 K／换臂 C69／登记 D15 = 用户裁定，清单 G11，本批不碰）。

## 0 立项依据（全部来自在册档案；**不是**本批读数）
- 棒 124（`opt/notes/atom_result_1231_b124.md`）两条算死的事实：shared 波前/指令 = 1.16（shared 侧无 bank 放大、原子动态 0.0 % 已判死）；而同一次采集 **LSU pipe 74.0 %** 对 **LSU 指令占比 13.6 %**（9,428,184 ÷ 69,342,048）= **5.4 倍缺口** ⇒ 缺口只可能在 global 侧"每次请求摊开的扇区/波前"。
- 棒 123（`opt/notes/dlatom_offline_1231_b123.md`）静态侧指认了嫌疑对象：`fused_dl_rm_and_modulation<0>` 的访存 **≤32 位窄访存占 96.7 %**（`LD.E.U8` 508 + `LD.E.U16` 418；LLR 写是 `ST.E.U16`，无 128 位合并）——逐位率匹配的散布读正是"一次请求拆很多扇区"的典型形态。
- 已排除的别的解释（关掉的五条线，一字不改）：DRAM 带宽（棒 116 `R_bw = 0.199`，这颗自身 dram 9.8 %）／UL 空隙（棒 118）／占用率并发（棒 121 `R = 0.955`）／指令条数（棒 122 延迟墙）／共享原子（棒 124 = 0.0 %）。
⇒ 唯一没量过的：**global 每次请求的扇区摊开倍数**。静态条数只证明"读得窄"，不证明交付路径真把请求摊成了多少扇区 —— 这一发就回答这一句。

## 1 靶单、采样窗与可满足性自证
| 项 | 值 |
| --- | --- |
| 靶 | **只一颗** `fused_dl_rm_and_modulation<0>`（全场最贵：1287.6 µs/图案 = own-work 34.4 %；`grid 152×54×1`，`block 288`） |
| 每图案匹配发射数 M | **7**（= 1287.6 ÷ 183.9，棒 116/121/122/124 同口径；一发 bench = 4 个 slot pattern） |
| 采样窗 | `--launch-count 21`（= `3M`）`--launch-skip 0` ⇒ 铺 pattern 0/1/2；丢 pattern 0（`ID < 7`）后剩 **14 发** ⇒ 与 C1 的"≥4 发"同时成立；预算 21 发 × ≈4 s ≈ 90~110 s |
| 指标（**27 条 = 8 条新名 + 19 条沿用**，名字先列死，SMOKE 验真） | 新：`l1tex__t_sectors_pipe_lsu_mem_global_op_ld.sum`、`l1tex__t_requests_pipe_lsu_mem_global_op_ld.sum`、`l1tex__t_sectors_pipe_lsu_mem_global_op_st.sum`、`l1tex__t_requests_pipe_lsu_mem_global_op_st.sum`、`smsp__sass_inst_executed_op_global_ld.sum`、`smsp__sass_inst_executed_op_global_st.sum`、`smsp__sass_inst_executed_op_global.sum`、`l1tex__t_sectors_pipe_lsu_mem_global_op_ld_lookup_hit.sum`；沿用（与棒 122/124 同口径串批）：`gpu__time_duration.sum`、`sm__sass_inst_executed.sum`、`sm__sass_thread_inst_executed_op_{integer,memory,control,bit,conversion,uniform,misc,fp32,inter_thread_communication}_pred_on.sum`、`sm__inst_executed_pipe_{alu,fma,lsu,uniform}.avg.pct_of_peak_sustained_active`、`smsp__inst_executed_pipe_lsu.sum`、`smsp__sass_inst_executed_op_shared.sum`、`sm__warps_active.avg.pct_of_peak_sustained_active`、`smsp__issue_active.avg.pct_of_peak_sustained_active` |
| 名字核对 | 八条新名逐条在板上 `ncu --query-metrics` 缓存（`/tmp/qm_b120.txt`）里查到（`grep -c "^<名> "` 各 = 1：ld/st 的 sectors 与 requests 四条、`smsp__sass_inst_executed_op_global{_ld,_st,}` 三条、`..._op_ld_lookup_hit` 一条）；**因 `ncu --metrics <假名> /bin/true` 不校验名字（棒 120 §3 实测），§3 的 SMOKE 必跑** |

**分母口径（不许混单位，先把话写死）**：`l1tex__t_{sectors,requests}` 是 **T-Stage 请求/扇区**口径（每 warp 访存指令产生的请求，每请求 32 B 扇区若干）；`smsp__sass_inst_executed_op_global*` 是 **warp 指令**口径；两者比值（扇区/请求、请求/指令）是本批仅有的两种派生量。**禁止拿扇区或请求去除 `sm__sass_thread_inst_executed_op_memory_pred_on.sum`（线程口径）**。理想上界的算术先写死：一个全合并 warp 请求最多摊 128 B ÷ 32 B = **4 个扇区**（32 位访问）；16 位全合并 ≤ 2；8 位全合并 ≤ 1；完全散布的极限 = 每线程独占一扇区 = **32**。

## 2 判据（阈值现在就写死，跑完不许改；C0／C5／C6 与棒 124 一字不改）
- **C0 身份门**：bench `82f41c66`｜臂 d15 `51e544ff`+`c47c8edd`｜vectors-54 正本 `be50b5b7`（只读）｜UUID 正查 index 6｜`numa_node=1`｜卡上无外来进程｜两把锁 `flock -n`（fd9 `/tmp/dev6.lock` + fd8 `/tmp/gpu6.flock`）｜`--clock-control none`（不锁频）｜硬门不过不起跑。
- **C1 采集门**：`--launch-skip` 之后**每颗 ≥ 4 发**（本批只一颗，预期 14）且 **27 列逐发非空**；形状自证对 `gridref_b116.txt`（`152b5773`）**越界 0**。
- **C2 时长可比门**：本批 `gpu__time_duration.sum` 中位 ÷ 棒 116 同颗中位（`183.94 µs`）∈ **[0.85, 1.15]**；出带 ⇒ 本批判废（只有一颗靶）。
- **C3 主判据**：记
  `sec_per_req_ld = l1tex__t_sectors_pipe_lsu_mem_global_op_ld.sum ÷ l1tex__t_requests_pipe_lsu_mem_global_op_ld.sum`（**读侧扇区/请求，主判据**——读侧是棒 123 指认的嫌疑对象），
  `sec_per_req_st = l1tex__t_sectors_pipe_lsu_mem_global_op_st.sum ÷ l1tex__t_requests_pipe_lsu_mem_global_op_st.sum`（写侧，单独印数，不做主判据），
  `req_per_inst_ld = l1tex__t_requests_pipe_lsu_mem_global_op_ld.sum ÷ smsp__sass_inst_executed_op_global_ld.sum`，
  `hit_share_ld = l1tex__t_sectors_pipe_lsu_mem_global_op_ld_lookup_hit.sum ÷ l1tex__t_sectors_pipe_lsu_mem_global_op_ld.sum`。中位取每发。
  1. `sec_per_req_ld ≥ 7` ⇒ 摊开倍数超过**任何 32 位全合并访问的理想上界 4** 的 1.75 倍 ⇒ 散布读坐实，**候选 18 可立项**（对象 = 读侧窄访存的宽度/布局改造；开工属 kernel 改动，须另立臂 + C++ wrapper 编译 + 板级最小测试 + 逐位/golden 对拍，且**本批不做任何时间折算**）；
  2. `sec_per_req_ld < 4.5` ⇒ 读侧已基本合并 ⇒ 5.4 倍缺口**不可能**来自扇区摊开 ⇒ **global 布局这条线当场判死，不许再为它买窗**；
  3. 落在 `[4.5, 7)` ⇒ 灰带：只分开报数不判，且**本线就此停止**（不为同一问题买第二发）。
- **C4 反向预言（命中就把话说死）**：
  (a) `req_per_inst_ld > 2` ⇒ 每指令的请求都不止一个 ⇒ 泄漏不止"扇区摊开"，还有地址分歧拆请求 ⇒ 措辞必须写成"拆请求 + 摊扇区两处漏"，C3.1 即便命中也不许把账只记在扇区头上；
  (b) `hit_share_ld ≥ 80 %` ⇒ 摊出来的扇区大头被 L1 吃掉 ⇒ 代价主要形态是 **LSU 前端波前占用**而不是 DRAM 往返，措辞按"工位"写，不许写成"DRAM 多取"（与棒 116 `R_bw = 0.199` 串得上）；
  (c) C1 没过 ⇒ 整批判废，且**这条线永久停止**，承诺不再为它买板窗；
  (d) C2 出带 ⇒ 本批判废（写在结果页最上面）。
- **C5 防孤儿**：`setsid` 独立进程组；看门狗 `GTIME=300` 到点写 `VOID_over_300s.txt` 并杀**整个进程组**；收尾 `pkill -P` + `pkill -f "sleep $GTIME$"`；组间等 GPU#6 无残留计算进程。
- **C6 边界**：不锁频、不动配额／优先级、不碰冻结件与 vectors 正本、不写 `runs31/`、不停两支只读监测、`score_run.py` 零调用。

## 3 工装自检（0 判据，先于判读组）
`SMOKE=1` 先打试机发到 `smoke/`（核对器只扫 `gNN/` ⇒ 结构上进不了判据）。**本批必须先跑**：引入 8 条新指标名，而 `ncu --metrics <名字> /bin/true` 不校验名字（棒 120 §3 实测），只有真打才验得出；SMOKE 还须验**八条新列逐发非空且分母列（requests）有数**才准去掉 SMOKE 起 g01。

## 4 停止规则
本批之后这条线只有三种收法：C3.1 命中 ⇒ 登记候选 18（编号接到 17 之后）与其立项前置清单，**开工不在本批授权内**；C3.2 命中 ⇒ 判死；C3.3 灰带或 C1 失败 ⇒ **永久停止**。读数之后不改阈值、不改 C1 发数、不为同一问题买第二发。

## 5 串批旁证（不是判据，写在结果页用）
沿用列中 `smsp__inst_executed_pipe_lsu.sum`、`smsp__sass_inst_executed_op_shared.sum`、`sm__sass_inst_executed.sum` 与棒 124 实测（9,428,184／4,495,176／69,342,048）同为序列化口径，预期相对偏差个位数百分点内；偏差量级本身只作"三批串得上"的旁证，不进任何判定。
