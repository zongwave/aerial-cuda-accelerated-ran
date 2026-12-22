# 从本仓库重建 = 交付库：复现验收门

CMCC L20 调优的**交付判据**是"四通道全在预算内且最差余量 ≥15µs，且 `[ref_check 50 cells] PASS`
（与 CMCC 参考逐位一致）"。要能持续交付，前提是**从本仓库重建必须能对上交付库**。

12-21~12-22 连着三次踩同一类坑，症状都一样：文本没丢，**丢的是编译参数** —— 优化只活在一条
手写在 `/tmp` 里的 `nvcc` 命令行上，从未进 CMake，于是任何"从仓库重建"静默退回未优化形态，
而源码看起来一模一样。三次分别是：

| 定义 | 语义 | 影响的核 | 不带的后果（实测） |
|---|---|---|---|
| `CRC_FOLD_PREPARE=1` | 把 `prepare_crc_buffers` 的整段搬运折进两个 DL CRC 核就地算 | `crcDownlinkPdschCodeBlocksKernel` 928→**1120** 条指令<br>`crcDownlinkPdschTransportBlockKernel` 592→**848** | 与下一枚合计：**UL +85.6µs / PDSCH +23.5µs**（同窗交错 A/B） |
| `CRC_PREP_MIN=1` | 折叠后剩下的空转 `prepare_crc_buffers` 网格 625×50 收成 1×1（省掉 26,875 个纯派发 block） | `prepare_crc_buffers` 200→**184** 条指令 + 网格 | 同上；每个 DL slot 8~22.6µs 纯派发顺带拖住 UL 链 |
| `OPT1221_T0PREFIX=1` | 上行两核的 per-TB 前缀递推由 0 号线程算一遍再共享内存广播，而不是每线程各拉一条相关全局加载链 | `crcUplinkPuschCodeBlocksKernel` 944→**952** 条指令 | **PUSCH1 med 慢 ~12µs** |

三者现在都已**烤进 `cuPHY/src/cuphy/crc/crc.cu` 的源码默认值**（比塞进 CMake 更防呆：换构建系统
也不会再丢），并各自留了回退口子 `-D<NAME>=0`。

还有两枚**运行期**开关不是宏，别混淆：`S2_FOLD` / `S2_THIN_GX1` 由 `getenv` 读取。12-22 起它们的
**缺省分支就是交付态**（`S2_FOLD` 缺省 1、`S2_THIN_GX1` 缺省开），跑分**不要再注入**；只有做负对照
时才显式设 `S2_FOLD=0` / `S2_THIN_GX1=0`，并写明那是负对照。

## 必跑的验收门

1. **逐核 SASS 指令数普查**（先跑这个再谈"环境/掉频/漂移"）：
   ```bash
   python3 opt/tools/sassmulti.py <delivered>/libcuphy_ldpc.so <rebuilt>/libcuphy_ldpc.so
   ```
   判据：**差异必须能逐条归因到上面表里的某枚开关，或某笔明确晚于该交付库的优化**（例如
   `CUPHY_DL_CRC_CB_SEG` 只让 `crcDownlinkPdschCodeBlocksKernel` 变化）。归不了因的差异 = 版本问题。
   参考：交付库 vs 打完三枚默认值之前的纯 CMake 重建 = 361 个核里差 1 个（UL CB 952/944）；
   打完之后应为 0 个（除分段那一个核）。
2. **对象真实源路径**：`strings -a <lib>.so | grep -oE "/.*\.(cu|cpp)$"` —— 交付对象的绝对路径暴露了
   它真正的源在哪个目录，先确认手上那份文本是不是同一份。
3. **位级门**：板上 `[ref_check 50 cells] PASS`（PDSCH/PUSCH/PRACH 全 PASS）是唯一有效的 bit-exact 判据；
   CRC 类改动在上板前先过离线穷尽门 `crcseg_hostcheck.py`（ADV32 穷尽 2^24 状态 + 端到端 16,960 例逐位）。

## 口径备忘

* 同一窗口交替跑（交错 A/B）才算数：绝对值会被热/调度污染，先前"fork 比交付慢 109µs"其实全是缺 -D。
* 交付库与重建库的 md5 前 8 位口径：交付 `libcuphy.so 5320b3a7` / `libcuphy_ldpc.so 90b64846`；
  交付期 crc 对象 = `crc_u_t0.o`（md5 前 8 位 `6a78f0af`，T0 前缀那支）。
* **绝不重链交付 `libcuphy.so`**：做影子库时直接拷交付那份，只替换要归因的单个对象。

## 后面又挖出来四处：坑不在编译参数里

前三次都是 `-D`。但"仓库 ≠ 交付"这个形状还有另外四种藏法，任何一种都足以让复现失败，而且
**逐核 SASS 普查看不见它们**：

| # | 藏在哪 | 症状 | 修法（已进仓库） |
|---|---|---|---|
| 4 | `libcuphy_channels.a` 里的 `pusch_rx.cpp`（静态进 bench，不在两颗 `.so` 里） | 交付态那份 = tip + S2 fuse delta，而 tip 缺这枚 delta ⇒ bench 侧跨库调 `cuphySetRmFuseDelta` | `76d319e`：交付态文本进分支 |
| 5 | 链接期导出白名单 `cuPHY/src/cuphy/cuphy.map`（尾部 `local: *`） | 重建的 bench 链接期 undefined reference，极易误判成"交付删了调用点" | `fd28d2e`：四枚 fuse 旋钮进 `global:`。改前改后 `libcuphy.so` 的 SASS md5 相同 ⇒ 只动 `.dynsym` |
| 6 | `testBenches/perf/measure/**/configure.py` 走 MPS 的那条分支 | `--gpu` **只喂 nvidia-smi**；bench 落在哪张物理卡只由 `CUDA_VISIBLE_DEVICES` 决定 ⇒ 多卡机上无论 `--gpu` 写几都跑成 device 0，**数字看着正常但测的是别人的卡** | `6c5adf6`：TDD+FDD 两条 MPS 分支都补 CVD。跑分壳另有运行期硬断言（见下） |
| 7 | bench 自己的 stderr：`pusch_rx.cpp` 的 `[PDBG]` 每-launch 打印 | 我们自己的调试日志留在 PUSCH worker 关键路径上 ⇒ **所有延迟数字自带测量工装开销**（.12 的历史数字同样带着它） | `1677e65`：宏默认关（用宏而非 `if(0)`，否则格式串留在 `.rodata`，`strings` 门失效） |
| 8 | toolchain：**交付 ldpc 的真实 ptxas 是 12.6，不是 12.8** | 同一份文本 12.8 会把 `allreg` 家族 8 颗核编少若干条指令（`8944/7768/9040/9040/8944/7768` → `8928/7752/...`） | 未定版：等 C 臂（同文本 + 12.6 重编那两颗对象）与 B 臂同窗比价的结论；结论为"有效"则把"重建钉 ptxas 12.6"变成脚本硬约束 |

（host 编译器版本**无关**：`allreg_base.o`(g++-12) 与 `allreg_gcc11.o` 逐核指令数完全相同，对象差 144B 只在
`.comment`/符号表。别再往 gcc 版本上找。）

## 一条命令的复现路径

```bash
git clone -b opt/cmcc-l20 https://github.com/zongwave/aerial-cuda-accelerated-ran.git && cd aerial-cuda-accelerated-ran
bash opt/scripts/build_repro.sh bench                 # configure→build→三道验收门（含 md5）
VECTORS=<测试向量目录> GPU=0 bash opt/scripts/run_cmcc_bench.sh golden 50   # 位级门
VECTORS=<测试向量目录> GPU=0 bash opt/scripts/run_cmcc_bench.sh cap    50   # 容量门
```

* `opt/scripts/configure_repro.sh` 是**逐条对齐两棵实测树 `CMakeCache.txt`** 烤出来的配方
  （`89-real`、`AERIAL_SDK_VERSION=26-2-cubb96`、`-lz -lsz`、两串 isystem、bench 树那枚
  `-Wl,--allow-shlib-undefined`、sbsa 上 CUPTI 的真路径 `targets/sbsa-linux/lib` 等）。
  它**拒绝**接收 `-DCRC_FOLD_PREPARE/-DCRC_PREP_MIN/-DOPT1221_*/-DCUPHY_DL_CRC_CB_SEG`：
  这些已进源码默认值，命令行再传一次就是凭空造第二个真值。
* `opt/configs/cmcc_tdd_k50.yaml` 是**冻结的 CMCC 配置**（`latency_budget` PDSCH 375µs /
  PUSCH1·2 1250µs / PRACH 1196µs、`tdd_pattern dddsuudddd`、`green_context_sm_alloc`、
  `override_test_vectors.PUSCH.ldpc_algorithm_index: 103`），只留四个机器相关占位由脚本渲染。
  换小区数只用 `--start/--cap`，**不许改这份 yaml 的任何字段**。
* `run_cmcc_bench.sh` 有两道防作弊门：① 环境里出现 `S2_*`/`CRC_PREP_MIN`/`CUPHY_PUSCH_RX_PDBG`
  直接拒绝跑分；② 每 5s 采 `nvidia-smi --query-compute-apps` 比对目标卡 uuid，对不上就标
  `GPU_GUARD_FAIL 本轮作废`（就是为堵第 6 格而生的）。

## 两条**必须知道**的环境坑

1. **稀疏检出会让 CMake 直接废掉**：本仓库的 cone 若只留 `cuPHY`/`cuPHY-CP`/`opt`/`testBenches`，
   缺 `cmake/`、`aerial_common`、`pyaerial` ⇒ 任何触发 re-configure 的动作（包括 `cmake --build`
   的 `cmake_check_build_system`）报 `include could not find requested file: cmake/cubb-utils.cmake`
   然后 `Configuring incomplete`。复现请**全树检出**（或至少补上这三个锥）。另外 `testBenches/**`
   可能带 `skip-worktree` 位（`git ls-files -v` 是小写 `h`），那样 `git commit -- <path>` 会"提交为空"。
   拉取/LFS 一律 `GIT_LFS_SKIP_SMUDGE=1`（离线环境拉不到 LFS 对象，否则 checkout 会卡死）。
2. **CMake 不把 `.map` 当链接依赖**：改过 `cuphy.map` 后 `cmake --build` 只会打印 `Built target cuphy`
   而**不重链**，验收门 b 读到的是旧 `.dynsym`（假绿/假红都可能）。动过 map 必须手跑一次
   `$BUILD/cuPHY/src/cuphy/CMakeFiles/cuphy.dir/link.txt` 再判。

## 实测：从 clone 重建 vs 交付库的对账（12-22，aarch64 + CUDA 12.8）

从本分支文本（不加任何 `-D`、不加任何环境变量）整树重建，产物：
`libcuphy_ldpc.so ff80bf65` / `libcuphy.so b16ba241` / `cubb_gpu_test_bench 6cc0b4ac`。三道门：

| 门 | 结果 | 判读 |
|---|---|---|
| a `strings bench \| grep -c "PDBG]"` | **0** | 干净 harness 是**默认构建**的产物，不再需要外部脚本换对象 |
| b `nm -D libcuphy.so \| grep -cE 'cuphySetRmFuseDelta\|cuphyGetRmScatDbg'` | **2** | `cuphy.map` 那格生效，bench 链接 RC=0（以前必须手补 `.map` 才链得动） |
| c `sassmulti.py 交付 重建` | **kernels_total=361 differing=7** | 见下，**7 颗全部可归因** |

`differing=7` 的逐条归因（这就是"归因门"的样子，多一条都算版本问题）：

* `crcDownlinkPdschCodeBlocksKernel` 1120 → **1472** = 有意优化 sp4（DL CB-CRC 分段化，板测
  PDSCH max 359.4 / −13.3µs，bit-exact 已过），**这颗本来就该不同**。
* `ldpc2_BG1_index_fp_x2_allreg_{tb,highp_tb,regapp_tb,regapp_highp_tb}(+_no_accessories)` 共 6 颗，
  每条只差 16~24 条指令（`8944/7768/9040/9040/8944/7768` → `8928/7752/9016/9024/8928/7752`）
  = **第 8 格 ptxas**：交付那两颗 `allreg` 对象是 ptxas **12.6** 编的，仓库默认构建用 12.8。
  同文本用 12.6 编能精确复现交付（且 19 颗 allreg 核 SASS 逐条机器码全同）。
* 其余 **354 颗核指令数完全一致**。

⇒ 结论：**除"有意的 sp4"+"ptxas 版本"这两格，clone+编译与交付是同一份设备码。**
ptxas 那格还没定版（等 C 臂 = 把这两颗对象换成 12.6 产物 与 B 臂同窗比价）：若 12.6 更快，
就把"重建必须用 12.6 编这两颗"做成脚本硬约束；若 12.8 更快，则改交付口径并重新坐实 golden。

⚠ `libcuphy.so`（DL 侧）**没有对账基线**：交付那份 `5320b3a7` 只在已下线的 .12 上，
所以现在只能证明"它能从仓库文本建出来且 bit-exact 过"，不能证明"与交付逐核一致"。

## `VECTORS` 是什么：CMCC 提供的输入，**不在本仓库里**

`run_cmcc_bench.sh` 必须给 `VECTORS=<目录>`。那三个文件不是我们能生成的产物，而是 **CMCC 给的
测试输入 + 参考输出**（`--enable_ref_check` 的"参考"就在这些 `.h5` 里，所以 bit-exact 门完全依赖
它们的同一性）：

| 文件 | 字节 | sha256 前 16 |
|---|---|---|
| `PEAK54_REF_DL_PDSCH_gNB_CUPHY_s0p0.h5` | 18,228,525 | `e7354c06e55a9ffe` |
| `PEAK54_REF_UL_PUSCH_gNB_CUPHY_s0p0.h5` | 32,385,248 | `75a47541c71ec0fd` |
| `TVnr_ULMIX_4417_PRACH_gNB_CUPHY_s0p0.h5` | 141,688 | `1969aa20496b3343` |

不入库的理由：客户提供的测试数据 + 单文件 32MB。⇒ **"clone 即可复现"的边界要说清楚**：
代码、编译配方、CMCC 配置、跑分工装全在分支里；测试数据包要另行取，取到后**先对上面三个
sha256**，指纹不符就不要拿自己的数字和本文的结论比。


## 还没结的账（写在这里，别当成已完成）

* ~~`[PDBG]` 关掉之后死锁~~ —— **已否证，是我误判**（12-22 更正，别照着错误的东西去改代码）：
  `.31/GPU#4` 上出现过"结果打完了但进程 30 分钟不退出"，gdb 抓到 PUSCH worker 停在
  `cuMemFreeHost` 的 `ioctl`（`EvalDataset`→`cuphyHDF5ReadDataset`→`cudaFreeHost`）、其余 worker 在
  `cuPHYTestWorker::run` 的 barrier 上等 —— 形状极像 12-19 那次"加打印就好了"的 `cuGraphUpload` 事故，
  当时我写成了"去打印触发的锁反转"。**错**。用**带**打印的旧 harness 复现出**同一处**停顿，
  随后三点证据说明它根本不是死锁：`VmRSS` 在稳定增长（463→488→528MB）、CPU 累计时间在走、
  `dmesg` 无本卡 Xid、`/proc/loadavg` 已经是 **59~75**（这台 `.31` 是共享机，别人在跑训练/推理）。
  ⇒ 真实机理是**共享机被打满时 setup 慢到像挂死**（bench 只拿到 ~9% 的单核）。
  教训入册：判"挂死"之前先看 `loadavg` + `VmRSS` 两点斜率 + 进程 CPU 时间，再决定要不要下 `timeout`；
  `timeout` 值必须来自一次真实耗时测量，否则会把"慢"当成"死"，还会留下占着 GPU 的孤儿进程。
  **`[PDBG]` 无罪**，默认关闭这步照旧成立（它省的是 PUSCH 关键路径上的真实开销）。
* **`K=50` 还没拿到板上 cap 判定**：`.31` 上此前那轮 `--gpu 4` 的数全部作废（第 6 格），已过的
  `[ref_check 50 cells] PASS` 也是 GPU#0 上跑的（数值口径有效，但不是目标卡）。**现交付档 = 单卡 K=49。**
