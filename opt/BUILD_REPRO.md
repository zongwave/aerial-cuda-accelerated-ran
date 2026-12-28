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
   CRC 类改动在上板前先过离线穷尽门（纯 CPU，约 3 秒，不占板卡）：
   ```bash
   python3 opt/tools/crcseg_hostcheck.py     # 期望最后一行 HOSTCHECK PASS，退出码 0
   ```
   被测体 `cbCrcSeg24` **直接从 `cuPHY/src/cuphy/crc/crc.cu` 里原样抠出**（默认值，不抄第二份），
   跑四件事：ADV32 表穷尽 2^24 状态、单项式表 `P[k]==ADV32(P[k+1])` 全项递推、
   `mulModCRCPolyLUT == RingMul∘MulLut`、端到端 16,960 例逐位（size 0..264 × {24A,24B} × SEG{4,8} × rev{0,1} × 4 图样）。
   ⚠ 唯一的外部前提：三张 `G_CRC_24_*_P_LUT.h` **不在版本库里**，是构建期 `genLUT` 现生成的
   （`cuPHY/src/cuphy/CMakeLists.txt` 的 `CRCLUTGEN`）⇒ 全新 clone 要先编过一次，
   或 `--luts <build>/cuPHY/src/cuphy/LUTS` 指过去；找不到会以**退出码 3** 停下并打印生成命令，
   绝不静默换表。退出码口径：0 PASS / 1 有 FAIL / 2 编不过 / 3 缺表。

4. **文档自指自检**（离线 1 秒，不占板卡）：
   ```bash
   python3 opt/scripts/check_doc_refs.py      # 期望 check_doc_refs: PASS，退出码 0
   ```
   覆盖范围 = `opt/**/*.md` **+ 分支根 `README.md`**（12-22 起）：横幅是新人第一眼看到的一屏，
   它引用 `opt/scripts/*.sh` 与 `opt/configs/*.yaml`，所以必须在门里。实测 38 处引用；
   往横幅里临时加一句 `opt/scripts/__bogus_missing__<X>__.sh`（去掉 `<X>` 占位才生效，见门 4 末尾）⇒ `MISS README.md:…` 且退出码 1。
   它把 `opt/**/*.md` 里所有**看起来像仓库内路径**的引用（行内反引号 + 代码块）逐个验存在性。
   为什么要这么一道看着多余的门：12-22 一天之内抓到两次同一个形状 ——
   `crcseg_hostcheck.py`（文档让跑它，可脚本从没进过版本库，`7d7acb0` 才补进来）与
   以及 `cuPHY/cmake/toolchains/native`（`OPTIMIZATIONS.md` 第 0 行当时漏了 `cuPHY/` 前缀，照着找不到文件）。
   这类文本**自身完全自洽**，只有拿文件系统对一遍才露出来，而且伤的永远是"照着复现"的下一个人。
   构建期/运行期才存在的东西（`cuPHY/src/cuphy/LUTS` 由 genLUT 生成、
   `testBenches/perf/vectors-50.yaml` 由 measure.py 现生成）在脚本的 `GEN` 表里**逐条豁免并写明理由**，
   不许整类放宽。怎么验它有牙：往任一 `opt/*.md` 末尾临时加一行引用 `opt/scripts/__bogus_missing__<X>__.sh`
   去掉 `<X>` 占位（占位写法本身会被当模板跳过）⇒ 必须打印 MISS 且退出码 1，删掉后回到 PASS（12-22 实测）。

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
| 8 | toolchain：**交付的两颗 `allreg` TU 出自 ptxas 12.6，其余出自 12.8（混合工具链）** | 同一份文本 12.8 会把 `ldpc2_BG1_index_fp_x2_allreg_*` 里 6 颗核各编少 16~24 条（`8944/7768/9040/9040/8944/7768` → `8928/7752/...`） | **已结**（12-22）：默认构建**留在 12.8**（整树降 12.6 反而多 8 处差异且 host 侧编不动）；要与交付逐核对齐跑 `opt/scripts/mk_allreg126.sh`。详见下面『第 8 格已结』 |
| 9 | configure 配方里 **CUPTI 的 targets triplet**：sbsa 版 CUDA 只有 `targets/sbsa-linux`，而配方里的 `ARCH=aarch64-linux-gnu` | 拿 `$ARCH` 拼 CUPTI 路径必然 miss ⇒ 旧写法回退到 sbsa 上根本不存在的 `extras/CUPTI/lib64` 且**不验存在性**：configure 全绿，一直到链接 `cuphy` 才报 `没有规则可制作目标 …/libcupti.so`。更阴的是那时 `cuphy_ldpc` 已编完 ⇒ 只编 ldpc 的实验看得见"成功"，只有 `TARGET=bench` 暴露（12-22 从 fork 全新克隆整树编译时踩中） | `configure_repro.sh` 改为按候选表解析且**全找不到就停**（显式给的 `CUPTI_LIB` 不存在也直接停，拒绝静默换路径）；`check_env.sh` 新增 `libcupti.so` 硬门 |
| 10 | `testBenches/perf/measure.py` 进门就 `sudo nvidia-smi -lgc <freq>`，且 `_nvsmi` 是 `check=True` | **没有 root 的机器上裸 clone 照本文跑，bench 根本不会启动**：yaml 里 `freq: 1980` ⇒ 第一次 nvidia-smi 配置调用就抛 `CalledProcessError` 整轮死掉。而我们的交付口径恰恰是**不锁频**（共享机不给 root），能锁频的机器又会测出**比交付更好**的数 ⇒ 两种都不是复现 | measure.py 新增 `--no_gpu_config`：跳过 `-lgc/-pl/-pm` **及其 restore**，并打印 `[gpu-config] apply=False requested_freq=… clocks_at_start=…`；`run_cmcc_bench.sh` 默认传它（`LOCK_CLOCKS=1` 才走上游严格路径），`summary.txt` 另存 `clocks_sm before/after` |
| 11 | `run_cmcc_bench.sh` 自己的 GPU 守卫图案 | 守卫认 `-i $VECTORS`，可 bench 的 `-i` 参数**不是向量目录**而是 measure.py 现生成在 cwd 的 `<PERM>/vectors-<K>.yaml` ⇒ 图案命中 **0** 个进程 ⇒ `SEEN` 恒 0 ⇒ **每一轮**被自己盖成 `GPU_GUARD_FAIL 本轮作废`。照文档复现的人第一眼看到的是假的失败 | 认**绝对 exe 路径 + `-i`**（`MINE="$BEXE -i"`）。12-22 拿 `.31` 上活着的 bench 实测：旧图案 0 命中 / 新图案 2 命中（包装 + 真身）|

| 12 | **`CUDA_DEVICE_MAX_CONNECTIONS` 到底谁定的**：`configure.py` 的公式，不是 launcher 的 `export` | 自研计时壳里那句 `export CUDA_DEVICE_MAX_CONNECTIONS=8` 看着像交付口径的一部分，实际**被 `configure.py` 的命令前缀覆盖**（`CUDA_DEVICE_MAX_CONNECTIONS={connections}` 是**行内赋值**，优先于继承的环境）⇒ 板上 bench 自证的是 `originally 16 / is 16`。两个方向都会出事：① 有人以为"仓库路径少了这枚开关"于是往 `run_cmcc_bench.sh` 补 8 ⇒ 凭空造出**第二个流并发口径**（8 vs 16），而数字看着都正常；② 有人拿我们旧壳的 8 去解释历史数字 ⇒ 解释错了 | **已实测钉死**：公式 `min(32, 2^floor(log2(96/(len(target)+1))))`（`measure/TDD/execute.py`），我们 `target=[8,42,42]` ⇒ **16**；仓库路径与自研壳**同值** ⇒ 复现无缺口。`run_cmcc_bench.sh` 现把 bench 自证的 `… is 16` + 三通道 `split_start / SM count` + 过订倍率一起抓进 `summary.txt`，口径由 bench 自证，不由谁的环境变量说了算 |
| 15 | **yaml 里的 `gpu` / `numa` / `testbench_folder` 是"CLI 没给才生效"的默认值**（`testBenches/perf/measure/cli.py`：yaml 展开成 argv，但 `if flag in remaining_argv: continue`；别名 `testbench_folder→--cuphy`、`testvectors_folder→--vectors`） | 板上那份 K=50 计时 yaml 实测写着 **`gpu: 7`、`numa: 5`、`testbench_folder: <airan>/build-cp/testBenches`（这目录在计时机上根本不存在）**，而 E 轮真实跑的是 **GPU#4 / NUMA 4 / `bench_clone`** —— 全靠跑分壳显式传 `--gpu/--numa/--cuphy` 把它压掉。⇒ 两个方向都会出事：① 有人拿 yaml 去解释板上数字（"原来测的是 7 号卡？"）解释错了；② 有人写一支忘了传 `--numa` 的新壳 ⇒ yaml 的 5 被**静默注入**，换了一次 CPU/内存绑定而数字看着完全正常（`numactl` 绑定不进结果文件，事后无从发现） | 新增第五道门 **`opt/scripts/check_yaml_equiv.py`**：不靠肉眼 diff，直接**用 `measure.py` 自己那套 argparse** 把"板上 yaml"与"仓库冻结配置"各解析一遍，判据 = **解析后的 namespace 逐字段相同 + argparse 不收而下游直读的 YAML-only 段（`latency_budget`/`green_context_sm_alloc`/`override_test_vectors`/`start_delay`…）逐字相同**；原文差异另列并逐条 WARN"今天无害仅因壳显式传了 X"。两档实测 `EQUIV rc=0`，拿 k49 档去比 k50 现场 ⇒ `FAIL rc=1`（有牙） |
| 14 | **跑分那颗 python 的运行期依赖**：`measure.py` 顶层 `import h5py/yaml/numpy`、`measure/nomig.py` 顶层 `from cuda.bindings import runtime` | configure 与编译**全绿**，一路到 MPS 配好、bench 起来之后才在 traceback 里死 ⇒ 几十分钟的板窗白等，而且形状看着像"板卡/环境问题"。（12-22 在 `.30` 拿裸 clone 构建树实测撞上：`ModuleNotFoundError: No module named 'cuda'`。注意跑分用的是 `PYTHON`，**不是**构建那颗 `PYBIN`(pybind11)） | `run_cmcc_bench.sh` 加 1 秒 preflight：缺 ⇒ **退出码 9** 并打印该装什么（`pip install pyyaml numpy h5py cuda-python`）；`check_env.sh` 新增 `跑分 python 运行期依赖` 一项，构建机用不着 ⇒ 记 **WARN** 不记 FAIL（编译机/计时机各管一段是本项目的常规，见上面第 3 条前提） |
| 13 | **provenance 档案里的工具链版本是从 `PATH` 抄的**（我们自己那份 `build_stamp.E.txt` 就写成了 `nvcc=V13.0.88`） | 本文 ② 的 md5 指纹**前提是 nvcc/ptxas V12.8.93**，而档案说这堆 md5 出自 13.0 ⇒ 后来的人据此判定"文档钉 12.8 是错的"，于是拿 13.0 重编 ⇒ 设备码变、**指纹全废**（第 8 格那 6 颗 allreg 就是这么被牵出来的）。真相：那棵树的 `CMakeCache.txt` 里 `CMAKE_CUDA_COMPILER=/usr/local/cuda-12.8/bin/nvcc`，`build.make` 用的也是它，13.0 只是构建机 PATH 上的默认值 | `f6eff53`：`build_repro.sh` 在打 md5 **之前**先打三件真值（`CMakeCache` 的 `CMAKE_CUDA_COMPILER` + `$CUDA/bin/nvcc` + `$CUDA/bin/ptxas`），PATH 上版本不同就额外 WARN。纪律：**provenance 只记本次构建真正引用的那个 `$CUDA/bin`，PATH 版本单独标注为"非本次所用"** |
| 16 | **`opt/tools/sassmulti.py` 按符号名比对，而匿名 namespace 的内部符号名里嵌了源文件路径哈希** | 换了构建目录的裸 clone 拿它和打指纹那份对拍 `libcuphy.so` ⇒ 假报 `kernels_total=1152 differing=140`（70 只在前 / 70 只在后），形状完全像"少编或多编了一批核"，很容易被误判成 configure 少了某个 `find_package` 而回头折腾依赖树（第 9 格那种） | **加 `--norm`**（12-22 实测）：`nvcc` 给 `_GLOBAL__N__<8hex>_<len>_<file>_cu_<8hex>…` 加的**第一枚**哈希取自源文件路径 —— 换目录只变它，`_cu_` 后那枚不变 ⇒ 归一后同一对产物 **1082 颗核 differing=0**。牙齿：同一支带 `--norm` 去和交付 ldpc 对拍照样报 `differing=7`（1 有意 sp4 + 6 allreg ptxas 差）⇒ 它不是把差异一律抹平。`libcuphy_ldpc.so` 不受影响（361 颗全是 extern 名）—— 这格只在比 `libcuphy.so`/bench 时咬人 |
| 17 | **同一张卡上两条测试链能同时起跑：`pgrep` 守卫有时间窗** | 12-23 08:19 诊断轮 `prof_k50_r1` 与锁频容量轮 `zE50lk_r1` 在 GPU#4 **并跑 23 分钟**，两边全废：诊断轮本来就只作诊断，容量轮的逐 slot 尾巴被争用污染 ⇒ 恰好污染了「中段三根为什么贵」正要用它区分的那个变量。机理：prof 链先 `pgrep -f cubb_gpu_test_bench` 再过 gate，而容量轮的 bench 比 gate 判定**晚起 15 秒** ⇒ 两道检查「当时都是空的」。**修法是原子占卡，不是再加一次检查**：两条链进门都 `exec 8>"/tmp/gpu${GPU_ID}.flock"; flock -n 8 || (等/退出)`（容量轮拿不到 ⇒ `rc=4` 不起跑；诊断轮拿不到 ⇒ 继续等它收摊），已实测 `guard_test rc=4`。**作废要落在档案里**：两目录各写 `CONTAMINATED_DO_NOT_SCORE.txt`（含原因与处置），不能只在会话里说一句 |

（host 编译器版本**无关**：`allreg_base.o`(g++-12) 与 `allreg_gcc11.o` 逐核指令数完全相同，对象差 144B 只在
`.comment`/符号表。别再往 gcc 版本上找。）

## 第 8 格已结：交付是**混合工具链**（ptxas 12.6 只碰了两颗 TU）

12-22 把三种构建口径全部与交付 `libcuphy_ldpc.so(90b64846)` 做了逐核普查（`opt/tools/sassmulti.py`，
`kernels_total=361`）：

| 构建方式 | 与交付差几颗核 | 差的到底是什么 |
|---|---|---|
| **默认**：整树 CUDA 12.8（= `opt/scripts/build_repro.sh` 不传任何参数） | **7** | 1 颗 = 有意的 sp4（`crcDownlinkPdschCodeBlocksKernel` 1120→1472）<br>6 颗 = `ldpc2_BG1_index_fp_x2_allreg_*`，12.8 各少 16~24 条（8944/7768/9040/9040/8944/7768 → 8928/7752/9016/9024/8928/7752） |
| 整树改用 CUDA 12.6 | **13，而且编不完** | allreg 那 6 颗**对上了**，但反过来多出 8 颗：`fused_post_rm_scrambling{,_fast}`/`fused_dl_rm_and_modulation{,_fast}` 6 颗（47k~49k 条的 DL 主路径融合核，各差 36~48 条）、`ldpc2_BG2_reg_index_fp_desc_dyn_small{,_fp32}_tb` 与 `ldpc2_BG2_shm_index_fp_desc_dyn{,_tb}` 4 颗（差 16~120 条）、`crcDownlinkPdschTransportBlockKernel`/`crcUplinkPuschTransportBlockKernel` 各差 8 条。<br>host 侧更直接：**`cupti_helper.cpp` 用的 `CUpti_ActivityDeviceGraphTrace` 是 12.8 CUPTI 头里才有的类型** ⇒ `cuphy` 目标编译失败（`cuphy_ldpc` 能出，所以这条实验做得成） |
| **默认 + 只把两颗 allreg TU 换成 12.6 产物**（`error_correction/ldpc2_index_fp_x2_allreg{,_regapp}.cu`） | **1** | 唯一那条就是上面那颗有意的 sp4 ⇒ **设备码与交付同一份**；另有 19 颗 allreg 核做过**逐条机器码**对拍，全同 |

⇒ 三条纪律：

1. **默认构建必须留在 CUDA 12.8**。"交付是 12.6 编的所以复现要整树钉 12.6"这个猜测是**错的**，
   代价是把 6 颗 47k~49k 指令的 DL 融合核带偏。当时的命令留档在这里，别再重做：
   `BUILD=... CUDA=/usr/local/cuda-12.6 CUPTI_LIB=/usr/local/cuda-12.8/targets/sbsa-linux/lib/libcupti.so
   DELIVERED_LDPC=... bash opt/scripts/build_repro.sh lib`
   （12.6 在 sbsa 上没有 `targets/*/lib/libcupti.so`，但有 `extras/CUPTI/lib64/libcupti.so`，
   `configure_repro.sh` 的自动回退够用；真要硬上 12.6 整树，只给 CXX 追加 12.8 的 CUPTI `-isystem`，
   别动 CUDA 编译器本身。）
2. 要跟交付**逐字对齐设备码**：`BUILD=<构建树> DELIVERED_LDPC=<交付目录>/libcuphy_ldpc.so
   bash opt/scripts/mk_allreg126.sh` —— 它从 build.make 里 `make -n` 抠出真实编译命令只换 nvcc 路径，
   再用同一棵树的 `link.txt` 只替换那两枚 `.o` **+ `-o` 输出名（共 3 处，脚本会打印这 3 个
   token 让你复核）**重链，产物只写 `$BUILD/allreg126/`，绝不覆盖构建树里那份。
   12-22 脚本实测跑通：`kernels_total=361 differing=1`，唯一差异就是上表那对有意的 sp4。
   （坑：`link.txt` 里**没有** `cd <dir> && ` 前缀——CMake 只对编译 recipe 把 `cd` 写进命令文本，
   链接的工作目录是在 `cmake_link_script.cmake` 里用 `execute_process(WORKING_DIRECTORY …)` 给的。
   所以工作目录取 target 的 bin 目录，别去 parse `link.txt`。）
3. **还没结的是性能不是口径**：这 6 颗 allreg 在 12.8 下少 16~24 条指令，不等于更快
   （这几颗是寄存器/延迟绑定）。判据只有一个：同一安静窗口与默认 12.8 构建交错比价 + 板上
   `[ref_check 50 cells] PASS`。C 臂(`a2354089`) vs B 臂(`442f698a`) 的同窗比价在 `.31` 排队中
   （共享机 load 60~75，高负载数一律不采信）。**在此之前交付档仍是单卡 K=49，别拿 12.6 产物替交付。**

## 依赖三棵树 + 一个 python：仓库外的东西到底有哪些（12-22 补齐）

"clone 下来就能编"这句话**只在代码层成立**。这条构建链真正的外部输入有 5 件，全部不在仓库里，
而且它们不是"缺了会报错"这么温和——有的缺了是**静默换口径**：

| 外部输入 | 缺了会怎样 | 怎么取 |
|---|---|---|
| `~/acar-prefix` | 一半的 `find_package` 用 `QUIET`（见 inject.cmake）⇒ 缺包**不报错**，编译期才炸或干脆链出另一套语义 | root-free deb：`~/acar-prefix/rdeb.sh <pkg>`（从 ubuntu-ports jammy-updates arm64 拉 deb 再 `dpkg-deb -x` 进前缀，无需 root）。新机**最快是整树 rsync** |
| `~/acar-prefix-trt` | `NVINFER`/`NVONNXPARSER` 指空 ⇒ configure 直接失败（这一件是响的） | TensorRT 的 deb 解到 `usr/lib/aarch64-linux-gnu` |
| `~/acar-src/fmtlog-2.0.0` | `cuPHY/nvlog` 要 link `fmtlog-shared/-static`；12-22 起 inject.cmake **直接 fatal**（以前是难看的中间态失败） | GitHub `fmtlib/fmtlog` tag v2.0.0 解出即可；`FMTLOG=<dir>` 可指过去 |
| `~/acar-prefix-szip` | `acar-prefix/lib/libsz.so` 是**指向它的绝对软链** ⇒ 单独 rsync acar-prefix 就得到断链，`-lsz` 找不到（历史上是靠 `/tmp/linklibs` 临时绕的，那是第 9 格那种坑） | 一起 rsync，或在自有 `-L` 目录放一个 `libsz.so → libsz.so.2` |
| 提供 pybind11 的 python（`PYBIN`） | `pybind11_DIR` 解析不出来 ⇒ configure 失败 | `python3 -m venv ~/wzong/venvs/oran && .../pip install pybind11` |

（`CUTLASS` 那枚 `-isystem` 是**历史遗留**：全仓 grep 不到任何 `cutlass` 引用，缺了不影响
`cuphy`/`cuphy_ldpc`/bench 三个 target。留着只为与原命令行逐字对齐，`check_env.sh` 记 INFO 不记 FAIL。）

`.30`（本机，编译机）实测清单指纹，供"我拷的这三棵树对不对"对账：

| 目录 | 条目数 | 字节 | 文件清单指纹（`find <d> -printf '%P %s\n' \| sort \| sha256sum` 前 16） |
|---|---|---|---|
| `~/acar-prefix` | 6401 | 317,443,839 | `6f5bc80dae612d8e` |
| `~/acar-prefix-trt` | 49 | 1,678,789,495 | `3725d2d6f5f8dce2` |
| `~/acar-src` | 7420 | 176,601,941 | `30cd1c476a0eb964` |
| `~/acar-prefix-szip` | 11 | 40,152 | `9e926d1d4d53cf30` |

```bash
# 新机取依赖（整树拷贝口径，最省事；注意 acar-prefix-szip 必须一起拷）
rsync -a --info=progress2 <src>:~/acar-prefix <src>:~/acar-prefix-trt <src>:~/acar-prefix-szip ~/
rsync -a <src>:~/acar-src/fmtlog-2.0.0 ~/acar-src/          # 只需要 fmtlog 这一支
# 计时机不需要这三棵树（.31 上就没有 acar-src）：它只跑编译机送过去的产物 + cuda12 运行库。
```

**别靠记忆体检**，跑这个（清单是从 `build-1222u/CMakeCache.txt` 与 inject.cmake 里实际生效的
绝对路径逐条抄的）：

```bash
bash opt/scripts/check_env.sh            # 只体检构建；GPU=4 附带看目标计时卡的显存/负载
```

它把每一项打成 `PASS/FAIL/WARN/INFO` 并在有 FAIL 时非 0 退出，专门堵三种"看着像环境好的假绿"：
doca/dpdk 的 `.pc` 不在（CMake 会**静默**落到 `$PREFIX/doca-stub`，报错点在很后面）、
`libsz.so` 断链、`skip-worktree`/脏工作区让"这棵树"其实不等价于分支内容。

### inject.cmake 已进仓库（12-22）

`-DCMAKE_PROJECT_INCLUDE` 原来指向 `~/acar-prefix/cmake/inject.cmake`——那是**仓库外的一份构建配方**，
里面定义着 `gsl_CONFIG_DEFAULTS_VERSION=1`（gsl-lite 语义开关）并把 fmtlog 做成
`fmtlog-shared/-static` 两个 target 供 `cuPHY/nvlog` 直接 link。它丢了不会有人告诉你，
二进制却已经换了一套语义 ⇒ 与"丢的是编译参数"那三次事故同形。现在：

* 仓库内 `opt/cmake/inject.cmake` 是**默认**（`configure_repro.sh` 的 `PROJECT_INCLUDE` 指它）；
* 与原件的唯一语义差异：fmtlog 源目录从写死 `/home/ft/acar-src/fmtlog-2.0.0` 改成读
  `-DACAR_FMTLOG_SRC`（由 `FMTLOG` 变量传入，缺省 `$HOME/acar-src/fmtlog-2.0.0`），
  目录不存在直接 `FATAL_ERROR`；同一台机器上解析结果相同 ⇒ 产物逐字节不变（见下面实测行）。
* 想比对可显式 `PROJECT_INCLUDE=$HOME/acar-prefix/cmake/inject.cmake` 指回历史原件。

## E 臂那 6 轮的 `measure.py` 到底是哪一份（12-23 06:2x UTC 钉死）

复核"第三方照仓库能不能复现"时扒出来的：**自研壳 `run31.sh` 的 cwd**（跑分 Python 就从这儿读）
`.31:~/wzong/workspace/airan/acar` 当时停在 commit **`d53300d`**，外加**三处未提交的手工编辑**
（内容见 `opt/patches/Earm-harness-d53300d-local.patch`）。⇒ 已归档那 6 枚 K=50 余量的
**测量驱动不是仓库 tip 那份**，而轮目录里的 `harness_provenance.txt` 只钉了壳脚本自己的 md5，
**说不清这件事**——这才是"开发者自己能解释结果"的最后一个藏身处。

好消息：这两类改动后来都**收进了分支**——`6c5adf6`（MPS 分支补 `CUDA_VISIBLE_DEVICES`，
缺它 bench 会静默跑到物理 GPU#0）、`57b68dd`（`--no_gpu_config`：没有 root 的机器不锁频也能跑）。
⇒ **复现口径没有缺口**，缺的只是可核对的身份。

已做（都可回退）：
* 手工编辑原样存档进仓库：`opt/patches/Earm-harness-d53300d-local.patch`
  （要复刻当时那台：`git checkout d53300d && git apply` 它）；
* `.31` 那棵树 **stash 掉手工编辑 + 快进到 `a9341d1`** ⇒ 与仓库自带壳那条路径**逐字节同**
  （`measure.py=a79bec98`、`measure/cli.py=e3a7caef`）；
* `run31.sh` 相应改为传 `--no_gpu_config` 并把 **harness 树的 git_head / 是否脏 / `measure.py` md5**
  一并写进 `harness_provenance.txt` ⇒ 之后每一轮都能自己回答"你当时跑的到底是哪一份代码"。
  ⚠ 壳身份因此换代：之后的 E 臂轮次**不许**与 12-22 那 6 枚（`md5:10c6e315`）凑同一组 `--need`。

### 12-25 下午的二次对账：CMCC 跑分壳三个文件 == fork tip 逐字节同（0 板窗）

问"patches* 那批 diff 还要不要"时顺手把这一维钉成机器可查的三条 md5（同一 ref 两侧各算一遍）：

```bash
# 板侧（跑分壳真实所在的那棵树）
md5sum ~/wzong/workspace/airan/acar/testBenches/perf/measure.py \
       ~/wzong/workspace/airan/acar/testBenches/perf/measure/TDD/DDDSU/parser/standard.py \
       ~/wzong/workspace/airan/acar/testBenches/perf/measure/TDD/configure.py
# 仓侧
for f in testBenches/perf/measure.py testBenches/perf/measure/TDD/DDDSU/parser/standard.py \
         testBenches/perf/measure/TDD/configure.py; do git show opt/cmcc-l20:$f | md5sum; done
```

| 文件 | 两侧同一个 md5 | 说明 |
|---|---|---|
| `testBenches/perf/measure.py` | `a79bec98…` | 与上面 12-23 那节的读数一致（那节记的是 `measure.py=a79bec98`） |
| `testBenches/perf/measure/TDD/DDDSU/parser/standard.py` | `00663708…` | **是上游原文**（第 77 行仍是 `ssb = 0`）⇒ 板上从来没打过"SSB 缺失"那枚补丁 |
| `testBenches/perf/measure/TDD/configure.py` | `cedb2a96…` | 含 6c5adf6 那句 `CUDA_VISIBLE_DEVICES={args.gpu}` 与它的注释 |

⇒ 两个结论：① **板上跑分壳 = 本仓库这份**，K=50 那些数字不是"另一套脚本"跑出来的；
② 当年 `.12`（非 root + PDSCH-only TV）就地打的两枚绕行件 `measure-nvsmi-tolerant.patch`（nvsmi 容错 + SSB 守卫）
在 `.31` 上**根本没被应用**，也**不需要**：nvsmi 那一半被 `57b68dd` 的 `--no_gpu_config` 正规取代（这条已做成机器判据：
`airan/tools/patch_supersede_check_1225.py` 的 `LEGACY_WORKAROUND` 角色会在 fork 里查 `--no_gpu_config` 这个 marker），
SSB 那一半只在"喂不含 SSB 的 TV"时才有意义，当前 CMCC 口径的 TV 含 SSB。
⇒ 台账 `airan/evidence/patches_INDEX.md` 第 2.5 节据此把这两枚从"构建输入"改判为**历史证据**。

> 档案根的位置（12-25）：文档仓那 13 个 `patches*` 目录已并入 **`airan/evidence/`** 一个文件夹，
> 本文与 `OPTIMIZATIONS.md` 里的 `airan/patchesXXXX/…` 已统一改成 `airan/evidence/patchesXXXX/…`。
> 只有一处**故意没改**：`opt/scripts/check_ship31.sh` 第 3 行注释里的 `airan/patches/check_chain`。
> 理由 = 这个脚本与档案里的 `patches_mig31/check_ship31.sh` **逐字节相同**，那条一致性是台账拿
> `same_with_fork` 当锚点在审的（改了注释 ⇒ 锚点从 8 掉到 7、点名行跟着作废）。
> 为一行注释换掉一条审计事实不值。要动它，得连台账锚点一起改，别单点改。
（对账工装与逐枚结论：`airan/tools/patch_supersede_check_1225.py`，50 枚 diff 按 patch-id / 行落点分六种角色，rc=0。）

## 一条命令的复现路径

> 入口提示：分支根 `README.md` 顶部的横幅就是下面这几条的摘录（GitHub 切到本分支时落地页只显示
> 那一屏）。两处若有出入，**以本文为准**；`opt/scripts/check_doc_refs.py` 现在把根 `README.md`
> 一起扫，横幅里的 `opt/…` 引用悬空会以退出码 1 停下。

```bash
git clone -b opt/cmcc-l20 https://github.com/zongwave/aerial-cuda-accelerated-ran.git && cd aerial-cuda-accelerated-ran
bash opt/scripts/check_env.sh                         # 先体检仓库外那 5 件外部输入（有 FAIL 就别往下走）
bash opt/scripts/build_repro.sh bench                 # configure→build→三道验收门（含 md5）
VECTORS=<测试向量目录> GPU=0 bash opt/scripts/run_cmcc_bench.sh golden 50   # 位级门
VECTORS=<测试向量目录> GPU=0 bash opt/scripts/run_cmcc_bench.sh cap    50   # 容量门（K=50 判据档）
python3 opt/scripts/score_run.py runs/<cap 那轮的 tag>                        # 事后重放/换机复算用
python3 opt/scripts/check_doc_refs.py                                         # 1 秒：文档引用的文件确实都在仓库里
python3 opt/scripts/check_yaml_equiv.py <板上 yaml> opt/configs/cmcc_tdd_k50.yaml \
    --cuphy <bench 目录> --vectors <向量目录> --gpu 0 --numa 0 --start 50 --cap 50 --render   # 配置等价门（离线 5 秒）
#   ^ cap 模式**跑完自动打分**（结论直接打在 stderr，不用你记住还有第二个命令）；golden 模式不判

# **复现已交付的那一档**（1 张 L20 ⇒ K=49，报告 §7.15 表 45：10/10、PUSCH1 max 1229.8~1239.9）
VECTORS=<测试向量目录> GPU=0 CONFIG=opt/configs/cmcc_tdd_k49.yaml \
  bash opt/scripts/run_cmcc_bench.sh golden 49    # 位级门（四通道逐位）
VECTORS=<测试向量目录> GPU=0 CONFIG=opt/configs/cmcc_tdd_k49.yaml \
  bash opt/scripts/run_cmcc_bench.sh cap    49    # 容量门，连跑 >=6 轮（每轮末尾自动出结论）
python3 opt/scripts/score_run.py --need 6 runs/<cap 那轮的 tag>*               # 同一指纹凑 6 轮才达标（退出码 0）
```

> ⚠ **跑过一次之后 `git status` 不会再是空的 —— 那不是"clone 不裸"，别据此判失败。**
> 跑 golden/cap 会在源树里留下 `testBenches/perf/vectors-<K>.yaml`（measure.py 现生成在 bench 的 cwd）
> 和一圈 `testBenches/perf/measure/**/__pycache__/`（12-22 实测：K=49 golden 跑完 = 7 条 `??`，
> 而 `git diff` 是空的 ⇒ 源码一个字没动）。
> 判"是不是裸 clone"要判**跟踪文件**：`git status --porcelain | grep -vc '^??'` 必须为 `0`
> （等价写法 `git diff --quiet HEAD`），`??` 的**条数**记进你的 provenance 而不是当失败。
> 自研工装 12-22 就是用自己那条 `status --porcelain | wc -l` 断言把自己锁在门外一次，改了才重放通。

* `opt/scripts/configure_repro.sh` 是**逐条对齐两棵实测树 `CMakeCache.txt`** 烤出来的配方
  （`89-real`、`AERIAL_SDK_VERSION=26-2-cubb96`、`-lz -lsz`、两串 isystem、bench 树那枚
  `-Wl,--allow-shlib-undefined`、sbsa 上 CUPTI 的真路径 `targets/sbsa-linux/lib` 等）。
  它**拒绝**接收 `-DCRC_FOLD_PREPARE/-DCRC_PREP_MIN/-DOPT1221_*/-DCUPHY_DL_CRC_CB_SEG`：
  这些已进源码默认值，命令行再传一次就是凭空造第二个真值。
* `opt/configs/cmcc_tdd_k50.yaml` 是**冻结的 CMCC 配置**（`latency_budget` PDSCH 375µs /
  PUSCH1·2 1250µs / PRACH 1196µs、`tdd_pattern dddsuudddd`、`green_context_sm_alloc`、
  `override_test_vectors.PUSCH.ldpc_algorithm_index: 103`），只留四个机器相关占位由脚本渲染。
  换小区数只用 `--start/--cap`，**不许改这份 yaml 的任何字段**。
* `opt/configs/cmcc_tdd_k49.yaml` = **交付档 K=49**，与上面那份**只差一个字段**：
  `green_context_sm_alloc.PDSCH` = `[32, 59]`（`[split_start, sm_count]` 语义 ⇒ 经 granularity=2
  实配 60 个 SM；bench 会打印 `split_start: 32  SM count: 59` 自证）。
  ⚠ **`[36,56]` 是冲 K=50 的判据档，不是交付档** —— 这两档在 12-22 之前被文档混写过一次。
  ⚠ 诚实声明：`.12` 训练机下线时把原始文件 `pp54_a103_pool92_x_q59s32r1K46.yaml` 带走了，
  这份是**按报告 §7.15 / §7.23.6 表 64 记录的配额重建**的，其余字段与冻结配置逐字相同。
* `run_cmcc_bench.sh` 有三道防作弊门：① 环境里出现 `S2_*`/`CRC_PREP_MIN`/`CUPHY_PUSCH_RX_PDBG`
  直接拒绝跑分；② 每 5s 采 `nvidia-smi --query-compute-apps` 比对目标卡 uuid，对不上就标
  `GPU_GUARD_FAIL 本轮作废`（就是为堵第 6 格而生的）；③ 频门口径写进 `summary.txt`
  （`clocks_sm before/after` + `lock_clocks=`），谁的轮锁了频一眼就能看出来。
  ⚠ 守卫认的是**绝对 exe 路径 + `-i`**，不是向量目录也不是光进程名（第 11 格）：目录那条
  永不命中，光进程名会把同机别人的 bench 算进 `other=[...]`。判定请看 `gpu_watch.txt` 的 PID→uuid。
* **频率口径 = 不锁频**（`LOCK_CLOCKS=0`，默认）。这条不是偷懒：交付档那 10 轮全部是在
  不锁频的共享卡上测的，`-lgc 1980` 在 L20 上也不是"锁到 1980"那么安静的事——它会改**别人**
  也在用的卡的状态并在退出时 restore。要复现"那 10 轮"就得连这个条件一起复现。
  要按上游口径锁频跑（需要 root）：`LOCK_CLOCKS=1 …`。
* 取数别再用 `cp sweep_*.json`：结果真名是 `<前缀>_sweep_graphs_<uc>_<pattern>.json`
  （`sweep` **不在词首**，见 `measure/TDD/run.py:747`），那个 glob **永远抓不到** ⇒ 轮跑完了产物被静默丢掉。
  脚本现按 mtime 认本轮新产物，写 `runs/<tag>/result.json` 并留 `buffer-<K>.txt`（原始 stdout，
  判定时四通道样本数应为 `Slot pattern 4 / PDSCH 28 / PUSCH1 4 / PUSCH2 4 / PRACH 4`）。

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

⚠ `libcuphy.so`（DL 侧）**没有"历史交付件"这条基线**：交付那份 `5320b3a7` 随 .12 一起下线，手上没有实体，
所以只能证明"它能从仓库文本建出来且 bit-exact 过"，不能证明"与那颗历史交付件逐核一致"。
**而板上被叫做"交付臂（A 臂）"的那套用的并不是它** —— 口径见下一节，先读那节再看 A/B 数字。

## A 臂那颗 `libcuphy.so` 到底是什么，以及它的 host 侧差异怎么归因（12-22 23:20 UTC）

先纠正一条**我们自己写错的口径**：板测的 A 臂 = 交付 `libcuphy_ldpc.so 90b64846` + 一颗**本地重建**的
`libcuphy.so b8526e8f`（构建机 12-22 08:09 从本分支工作树编出，**且早于 `470601b`**）。
所以 A/E 对比的准确说法是「**交付 ldpc + `470601b` 之前的 libcuphy**」vs「**整栈裸 clone**」，
**不是**「交付整栈」vs「clone」。

普查（`opt/tools/sassmulti.py --norm`，归一原因见坑表第 16 格）：

| 对 | 结果 | 读法 |
|---|---|---|
| A `libcuphy.so b8526e8f` vs clone `639ca66a` | **`kernels_total=1082 differing=0`** | 设备码逐核相同；md5 差只来自构建路径 |
| A `libcuphy_ldpc.so 90b64846` vs clone `e5db91ea` | `kernels_total=361 differing=7` | 上表那 7 颗，逐条已归因 |

⇒ 交付口径与裸 clone 之间**唯一的设备码差就是 ldpc 那 7 颗**，其中碰 PDSCH 的只有
sp4 的 `crcDownlinkPdschCodeBlocksKernel`（1120→1472）。

两边 `libcuphy.so` 的 md5 不同、设备码却相同 —— 差在哪？此前记为"未归因"，现在结掉，只花五分钟：

1. **31 个节里只有 4 个尺寸不同**：`.text` +46,368B、`.rodata` +9,072B、`.gcc_except_table` −20B、`.dynstr` −24B。
   关键的是 **`.nv_fatbin` 逐字节等长（39,514,616B）** —— 与"设备码 1082 differing=0"自洽。
   `.comment` 里三个 GCC 版本串逐字相同，两棵树 `CMakeCache.txt` 的 `CMAKE_{CXX,C}_FLAGS` 也逐字相同
   ⇒ **既不是主机编译器不同，也不是编译参数不同**。
2. **`.rodata` 精确对账**：两边各有 **471 条** `__FILE__:__LINE__` 形状的串，嵌的是各自**源码树的绝对路径**
   （A 的前缀 61 字符 / clone 的 42 字符）⇒ `471 × 19 = 8,949B` ≈ 实测 `9,072B`（差额是对齐填充）。
3. **把前缀归一后，两个字符串集只剩 134 条差异，全是 `channel_eq.cu` 的行号差 5**
   ⇒ 逐条对上 `470601b` 对该文件的净 +5 行（+6/−1）。这就是"A 那颗早于 `470601b`"的**物证**，比翻构建日志硬。
4. `.text` 那 45KB 的来源就是上面两件事（471 处串变长引起的立即数/对齐布局 + 那一处主机侧分支改动）。
   ⚠ **诚实标注：来源清楚，但没做逐条反汇编核对**（3.8MB 的 `.text`，性价比不成立）。

**为什么这条影响读 A/B 数字**：`470601b` 改的是 `S2_FOLD` / `S2_THIN_GX1` 两枚 `getenv` 开关的**缺省分支**。
板测壳（自研 `run31.sh`，不在仓库内）一直显式注入 `S2_FOLD=1 S2_THIN_GX1=1 CUDA_DEVICE_MAX_CONNECTIONS=8`
——③ 那节已逐枚判过它对 clone 源码是空转 ⇒ **A/E 两臂的运行期几何完全一致**，
E 臂 PDSCH 比 A 臂快的那 ~10µs **不能**记在开关头上，只能记在设备码差上（方向与 sp4 CRC 那颗一致）。
反过来：A 那颗对**仓库外的其它调用方**（cuPHY-CP / FH 栈）缺的正是"缺省即交付态"
⇒ **别拿 A 臂那颗 libcuphy 当交付件的参考实现**，要参考就按本文从 tip 重建。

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

**这句话 12-22 起由脚本自己执行，不再靠人自觉**：`run_cmcc_bench.sh` 进门就算三份 `.h5` 的
sha256（约 0.5 秒），缺文件或指纹不符 ⇒ **退出码 8**，在碰 GPU 之前就停下。理由和坑表同形：
以前指纹不符的现场是"跑了 40 分钟 ⇒ `ref_check` FAIL ⇒ 花半天去猜是代码变了还是数据换了"。
本轮实测的三份指纹同时写进 `runs/<tag>/vectors.sha256` 和 `summary.txt` 的
`vectors sha256/16: … (check=1)` 那行 ⇒ 档案自带数据来源身份。
确实要拿自己的数据包测（那结论就不许再和本文对表）：`VECTORS_CHECK=0`，脚本会打
`WARN: 向量指纹与本文不同…不许与 BUILD_REPRO.md 对表` 并继续。
上表三条期望值 12-22 用 `.31` 上**正在参与跑分**的那三份重新 `sha256sum` 复核过，逐字节吻合。
四条形为实测：缺目录 rc=8 / 单份被换 rc=8（打印 实测 vs 期望）/ 真指纹放行且 `summary.txt` 留痕 /
`VECTORS_CHECK=0` 放行但留 WARN。


## 「clone→编译→复现」拆成三条硬等式（12-22 逐条核过：①② 已钉死，③ 还差轮次）

"从分支 clone 再编译就能复现优化结果"这句话太大，容易在**没定义的那一环**上翻车。它其实是三条
互相独立的等式，逐条给判据、逐条给档案：

| 等式 | 说什么 | 判据（怎么算成立） | 实测结论 |
|---|---|---|---|
| **① 源等式** | 我编的就是分支上那份文本，没带本地改动 | `git rev-parse HEAD == fork tip` 且 `git status --porcelain \| grep -vc '^??'` == 0 | `.30` 上 GitHub 全新 clone（`repro-clone1222-2`）`git fetch origin` 直接取 GitHub tip、checkout 后 `dirty=0` ⇒ 成立（12-22 **19:38 UTC 重放到 tip `7d7acb0`**：`dirty=0`；此后每一笔只动 `opt/` 的提交用下面那条 `diff --name-only … \| grep -vE '^opt/'` 自检继续覆盖，不必逐笔重编）；12-22 **21:33 UTC 再重放到 tip `1c4151f`**，这次不是在同一棵树上 `checkout`，而是 `git clone -b opt/cmcc-l20 git@github.com:zongwave/aerial-cuda-accelerated-ran.git` **落到新目录** `repro-clone1223-2132`：`dirty=0`、**全量**重编，三门全绿（`PDBG]=0` / `.dynsym=2` / `kernels_total=361`）+ 离线门 `HOSTCHECK PASS`、`check_doc_refs PASS(45)`、两档 `check_yaml_equiv EQUIV rc=0` ⇒ 成立） |
| **② 产物等式** | 我编出来的二进制就是板上在跑的那颗 | 六件产物 md5 逐字节等于下表 | 12-22 18:54 对齐 `0322db2` 重编 md5 **一字不差**；**19:38 再对齐 tip `7d7acb0` 增量重编仍是 `82f41c66 / e5db91ea`**（六件全同。<br>⚠ 这条等式**绑构建路径**：21:33 那次换到新目录全量重编，六件里 5 件 md5 变了（`readelf -d` 实测 `RUNPATH` 印着构建树绝对路径），只有 `libfmtlog-shared.so` 逐字节不变 ⇒ 换目录时判据换成**逐核设备码**：ldpc `361 differing=0`、`libcuphy.so` 加 `--norm` 后 `1082 differing=0`、bench 6 颗 `differing=0`（下面前提 2 有全部数字）⇒ 仍成立，但要按换路径那条判 |
| **③ 行为等式** | 拿这颗二进制跑 CMCC，位级与时序都对得上结果 | 位级：`[ref_check K cells] PASS` 且 `other=[]`；容量：`score_run.py` 判 PASS（最差余量 ≥15µs，同臂 ≥6 轮） | **位级两档都已自洽**：K=49（12-22）与 **K=50（12-23 00:32，`[ref_check 50 cells] PASS` 且 `other=[]`，仓库自带壳零注入）**；容量按**臂**分开计：**裸 clone 自产的 E 臂 K=50 = 6 枚 PASS / 7 轮（分组口径 6/6 已够格）**（最差余量 +16.6×4 / +17.6×2µs，散度 ≤1.0µs，每轮自带 `loadprofile.txt`；唯一那枚不够的是 `zE_r6` +5.3µs，单点离群），**交付臂（混合工具链那颗 ldpc `90b64846`）同期 0/6**（最好只有 +6.4µs，卡在 PDSCH）⇒ **K=50 若要交付，交付件必须是 E 栈**；仍欠的只有**跨壳确认轮**（见"还没结的账"） |

③ 是这三条里唯一需要 GPU 窗口的，也是唯一**还没结清**的：位级已经落地，容量轮次在计时机排队。
别把 ①② 成立说成"复现完成"。
反过来，**只动 `opt/**` 或分支根 `README.md` 的提交不破坏 ②**（两者都不在任何 target 的编译输入里）——
自检命令：`git diff --name-only <打产物时那个 tip> HEAD | grep -vE '^(opt/|README\.md$)'` **必须为空**，
跑一次这个再宣称指纹有效。
`README.md` 这条豁免 12-22 是**实测**出来的而不是推定：tip `cf432b3`（GitHub 侧 `git fetch origin`
直接取到、checkout 后 `dirty=0`）在裸 clone 上增量重跑 `BUILD=… bash opt/scripts/build_repro.sh bench`
⇒ 三门全绿（`PDBG]=0` / `.dynsym=2` / `kernels_total=361`）、六件 md5 与下表一字不差，
而且**六件产物的 mtime 一个都没变**（仍是上一次全量构建的 12:36~12:52，本轮 20:25 UTC）
⇒ "零编译动作"是拿 mtime 证的，不是看 `Built target` 那几行猜的。
跑分侧 python（`testBenches/perf/measure.py`、`testBenches/perf/measure/cli.py`）**也不破坏 ②**，
但这不是推定而是 12-22 实测：① 全仓 `CMakeLists.txt`/`*.cmake` grep 不到 `measure` 这个 target 输入
（只有 cuMAC 里两句无关的 option 说明）⇒ 它不进任何编译输入；② 从打指纹那次用的 `b6987df` 到 tip
`1c4151f`，`diff --name-only` 除了 `opt/**`+`README.md` 恰好只多出这两支 python，拿 tip 全新 clone
**全量**重编后逐核普查与打指纹那份**全同**（`361` / `1082` / `6` 三条 differing 全 0）。
⚠ 但它是 **③ 的一部分**：跑分壳行为变了就得重跑仓库壳那轮（`opt/scripts/run_cmcc_bench.sh`），
不许只引用旧墙钟。
除这三类（`opt/**`、分支根 `README.md`、跑分侧 python）之外的任何文件（哪怕 `cuPHY/` 里一个 `.h`）
动了都必须重编重打 md5，不许引用本节。

### ② 的期望产物指纹（E 臂 = 裸 clone 自产整栈，当前 tip）

| 件 | md5 | 备注 |
|---|---|---|
| `libcuphy_ldpc.so` | `e5db91eab85ac1d8b2eba0466a3213e4` | 与交付那颗 `90b64846…` 的差别 = **一颗有意的 sp4**（DL CB-CRC 分段化）+ 6 颗 allreg 的 ptxas 版本差 |
| `libcuphy.so` | `639ca66aebf24881471e54f963adeb96` | DL 侧 |
| `libnvlog.so` | `f979922005c10a973c72c5eea6706870` | |
| `libaerial_utils.so` | `a263e87133cf7349d4960751216284f9` | |
| `libfmtlog-shared.so` | `10032ee8ae2a0397221d916344cc3387` | fmtlog v2.0.0，由 inject.cmake 现编 |
| `cubb_gpu_test_bench` | `82f41c6675dbca7e998f856817c9b5da` | harness 干净（`PDBG]` 计数 0） |

⚠ **md5 等式的适用前提**，不满足就别拿 md5 对表，改用逐核 SASS 普查：

1. 工具链必须是 **nvcc/ptxas V12.8.93**（`CUDA=/usr/local/cuda-12.8`）。12.6/13.0 都会改变设备码
   （第 8 格），`.30` 的**默认** `nvcc` 是 **V13.0.88** —— 所以 `configure_repro.sh` 里 CUDA 路径是
   **钉死缺省**而不是 `which nvcc`，`check_env.sh` 会先把它打出来。
2. 构建**绝对路径**要一致：RUNPATH/调试串里嵌了绝对路径 ⇒ 换目录重编必然换 md5。12-22 **21:33~22:35 UTC**
   拿 GitHub tip `1c4151f` 全新 clone 到**新目录**（`repro-clone1223-2132`）**全量**重编实测：六件里
   **5 件 md5 变，只有 `libfmtlog-shared.so` 逐字节不变**（它不嵌路径），且 `readelf -d` 直接印出
   `RUNPATH=<构建树绝对路径>/…` ⇒ **md5 等式只在打指纹那棵树的路径上成立**，别拿它要求别人。
   换路径改判**逐核设备码**（这才是"同一份码"的定义）：`libcuphy_ldpc.so` 与打指纹那份
   **`kernels_total=361 differing=0`**；`libcuphy.so` 必须加 `--norm`（第 16 格）后 **`1082  differing=0`**；
   bench 自身 **6 颗 differing=0** ⇒ 换目录的裸 clone 与板上那颗在设备码层同一份。
   与**交付**对拍的口径不变：`kernels_total=361 differing=1`（跑过 `mk_allreg126.sh`）/
   `differing=7`（默认 12.8，多出 6 颗 allreg 的 ptxas 版本差）。
3. **计时机上编不了**：`.31`（共享 GPU 节点）只有 `/usr/local/cuda-13.0`，没有 12.8/12.6
   ⇒ `check_env.sh` 在 nvcc 那一项直接 FAIL。这是**特性**（挡住"顺手在计时机上编一份第二个真值"），
   常规做法就是现在这套：一台有 12.8 的机器编 + scp 产物到计时机跑。
   `libsz.so`/HDF5/CUPTI 那几件运行库另按 `check_env.sh` 的清单补齐。

重放这三条的命令（第 15 分钟就能出结论，不需要 GPU）：

```bash
git fetch origin opt/cmcc-l20 && git checkout --detach "$(git rev-parse FETCH_HEAD)"
git status --porcelain | grep -vc '^??'          # 必须是 0  —— 这是 ①
BUILD=<构建树> bash opt/scripts/build_repro.sh bench   # ②：末尾那行 md5 必须等于上表
git diff --name-only <上次打产物的 tip> HEAD | grep -vE '^opt/' && echo "有编译文件变了，指纹作废"
```

顺带一条**能省一次全量重编**的事实：只动 `opt/*.md`、`opt/scripts/*`、`opt/configs/*` 的提交
（本文和打分脚本这两笔就是）碰不到任何编译输入 ⇒ 增量 `build_repro.sh` 什么都不做，产物 md5 不变。


### ①② 第三次重放：新目录全新 clone 到 tip `d3a009d`（12-23 00:24 UTC，全程离线 38 分钟）

**为什么还要重放一次**：前两次的证据分别钉在 `7d7acb0`（同树 checkout）和 `1c4151f`（新目录全量重编），
而分支后来又走了两笔。"clone 就能复现"这句话只对**当时那个 tip**成立 ⇒ 每挪 tip 就要重放一次，
否则下一个人拿到的 tip 从没被整体编译验证过。

命令（第 1 条起全程离线：不占 GPU、不占计时窗口；112 jobs 全量重编 18 分钟，普查 15 分钟）：

```bash
git clone -b opt/cmcc-l20 git@github.com:zongwave/aerial-cuda-accelerated-ran.git <新目录>
cd <新目录>
bash opt/scripts/check_env.sh                                    # PASS=31 WARN=2 FAIL=0
JOBS=112 DELIVERED_LDPC=<交付目录>/libcuphy_ldpc.so \
  bash opt/scripts/build_repro.sh bench                          # 三门 + 对交付普查
python3 opt/tools/sassmulti.py --norm <打指纹的 libcuphy.so> build-repro/cuPHY/src/cuphy/libcuphy.so
```

本次实测（`repro-clone1222-2346`，工具链 nvcc/ptxas V12.8.93）：

| 项 | 结果 | 判读 |
|---|---|---|
| ① 源等式 | `HEAD=d3a009d6…` == `remote_tip=d3a009d6…`，`dirty_tracked=0` | 成立 |
| 环境体检 | `check_env: PASS=31 WARN=2 FAIL=0` | 两条 WARN 都是"没给 GPU="，构建期无关 |
| ② 构建三门 | `PDBG]=0` / `.dynsym` 两枚 fuse 旋钮 = 2 / `kernels_total=361` | 全绿 |
| 离线的两道位级门 | `HOSTCHECK PASS`（现生成的 LUTS 穷尽）/ `check_doc_refs PASS` | 全绿 |
| 换路径后的设备码等式 | ldpc vs 打指纹 **`361 differing=0`**；`libcuphy.so --norm` **`1082 differing=0`**；bench 自身 **`6 differing=0`** | 三条全 0 ⇒ 与板上那套在设备码层同一份 |
| 牙齿（防普查失明） | 与**交付**那颗 `--norm` 对拍 = **`361 differing=7`** | 若这里也报 0，说明工具在漏看，上面三条不可信 |
| 与**板上 A 臂**那颗 `libcuphy.so` | `--norm` **`1082 differing=0`**，`.nv_fatbin` 两侧同为 **39,514,616 B** | ⇒ 交付口径与裸 clone 之间**唯一**的设备码差就是 ldpc 那 7 颗 |

新路径下的三件产物 md5（**只对本树路径成立**，别拿去对上面的六件表；用途是"同路径复跑应当复现"）：

```
6abfee082dc43bd1580b9ace1c658f13  build-repro/cuPHY/src/cuphy/libcuphy_ldpc.so
117695cb75987175fffbb43c2c2fc04a  build-repro/cuPHY/src/cuphy/libcuphy.so
0e81901a3f6b6e801ae75cf7da0d987c  build-repro/testBenches/cubb_gpu_test_bench/cubb_gpu_test_bench
```

> 最后一行那格是本轮新增的**关键等式**：A 臂那颗 `libcuphy.so` 与裸 clone 逐核相同，但它自己的
> host 段比 clone 那棵大 34,064 B —— 那是构建路径里的 `__FILE__` 串和"它早于 `470601b`"两件事，
> 与 GPU 上跑什么无关（上面那节有归因）。**判据只看 `.nv_fatbin` 等长 + `differing=0`**，
> 拿 host 段尺寸当复现判据会假失败。

### ③ 位级那一次的原样档案（12-22，`.31`/GPU#4，仓库自带脚本，env 里一个优化开关都没注入）

```
rc=0 mode=golden K=49 gpu=4(GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648) numa=4 bench=82f41c66
clocks_sm: before=2520MHz after=2475MHz  lock_clocks=0 (0=交付口径不锁频)
gpu_guard on_target=63 other=[]
[ref_check 49 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)
```

`other=[]` 是必要条件之一：同一轮里同机别人的 bench 会把墙钟污染（`.12`/`.31` 各踩过一次），
`run_cmcc_bench.sh` 因此每 5s 采 `--query-compute-apps` 比对目标卡 uuid。**只看 `PASS` 不看守卫 = 作废轮**。

### ③ 的期望数字（复现"到什么程度"才算复现）

* **K=49 交付档**（`opt/configs/cmcc_tdd_k49.yaml`，`green_context_sm_alloc.PDSCH=[32,59]`）：
  交付基准 = 报告 §7.15 表 45 那 **10/10 全过**，`PUSCH1` max 1229.8~1239.9µs（预算 1250 ⇒ 余量 10~20µs 档）。
* **K=50 判据档**（`opt/configs/cmcc_tdd_k50.yaml`，`PDSCH=[36,56]`）：`.31`/GPU#4 裸 clone 自产栈
  12-22 23:xx~12-23 01:09 UTC 连打 7 轮 ⇒ **6 枚 PASS**：`zE_r1` **+16.6** / `zE_r2` **+17.6** / `zE_r3` **+16.6** /
  `zE_r4` **+16.6** / `zE_r5` **+16.6** / `zE_r7` **+17.6µs**（散度 ≤1.0µs；`zE_r6` **+5.3µs** 是单点离群——
  那一轮只有 PDSCH #10 一根跳到 369.7，其余 27 根与 PASS 轮同档，PUSCH/PRACH 全正常）；
  同一台机器同一晚**交付那颗 ldpc**（`90b64846`）7 轮里最好只有 **+6.4µs**（0/6）
  ⇒ clone 自产栈不比交付慢（差的就是那颗 sp4）。**容量门的"同臂 ≥6 轮"已满足。**
* **K=50 位级**（12-23 00:32 UTC）：`[ref_check 50 cells] PASS (PDSCH/PUSCH/PRACH)` + `gpu_guard other=[]`，
  runner = **仓库自带** `opt/scripts/run_cmcc_bench.sh`（零优化开关注入、`lock_clocks=0`）。
  同一份档案里的 `[OPTS2MIRROR] rmFuseOn 0 -> 1` / `[OPTS2GX1] main gridDim.x 2 -> 1` 就是
  "仓库缺省即交付态"的自证（下面那节逐枚对过源码缺省）。
* 判据本身在 `opt/scripts/score_run.py` 里（与本文一致，别在文档外面维护第二份）：
  四通道齐 `PDSCH 28 / PUSCH1 4 / PUSCH2 4 / PRACH 4` + 逐 slot max + **最差余量 ≥15µs**。
  它还会替你挡三种把结论算反的坑：多 `UC+YY` 键漏样本、SDK 把空通道 `v>=0` 丢掉后那句假
  "100% on time"、以及 `constraints` 悄悄退回 SDK 默认 1500µs 的松口径。
  ⚠ 12-23 复审之后，**"样本数 = 28/4/4/4"和"GPU 守卫"从提示升级成硬门**，`--need` 也改成按指纹分组
  （旧版只数 PASS 总个数）⇒ 判 PASS 的门槛比这一小节字面上更严，逐条见下一小节。

### 带只能在同一台机器上比（12-23 新增：带是三维的，缺"机器"就会把噪声读成回退）

上面 K=49 那条 `PUSCH1` max **1229.8~1239.9µs** 的交付带是**训练机 `.12`** 测的；`.12` 于 12-22 06:2x UTC
下线，原始档案（含那张卡的 uuid）随机器一起没了。计时机此后换成 `.31`/GPU#4，目标卡 uuid
`GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648`。⇒ **带比较必须同机**，机器键 = 每轮 `summary.txt` 首行
`gpu=<index>(GPU-…)` 里的 uuid（这枚 uuid 由 GPU 守卫逐 PID 归因写出来，与 `gpu_watch.txt` 同源，可信）。

为什么现在把它写死——不是文字洁癖，是**已经误判过一次**：12-23 的 K=49 仓库壳复现轮
`cloneRepo_k49_r1`（`.31`/GPU#4）`PUSCH1` max **1209.2µs**，拿 `.12` 的带一比就报"离带 20.6µs ⇒ 先查工具链"。
可那是**偏快**方向的离带，而同一台 `.31` 上 K 更大的仓库壳轮 `cloneRepo_k50_r1`（K=50）
`PUSCH1` max **1222.5µs** 反而比它**慢** 13.3µs——K 更大更慢才是正常形状。⇒ 那 20.6µs 在**机器**那一维，
不在代码那一维：它**不是回退证据**，也不许反过来当成"仓库路径更快"的证据。

**现状（如实记账）**：`.31` 上 K=49 目前只有两枚档案——`cloneE2_golden_k49`（位级 golden，`score_run.py`
判 NA，**不证容量**）与 `cloneRepo_k49_r1`（仓库壳容量轮，硬门 PASS：最差余量 **+40.8µs**、
`gpu_guard on_target=35 other=[]`、样本 28/4/4/4、`harness=git:a9341d1`）。
**`.31` 至今没有 E 臂 K=49 容量轮** ⇒ 这台机上不存在 K=49 的同机带。所以"K=49 复现"这句话目前只成立到
**硬门 PASS** 那一层，**不含**任何跨机带结论；要把带这一维也在 `.31` 结清，需补 **≥3 轮 E 臂 K=49**
（同 so/bench/cfg/卡，与 `zE_r*` 同一支壳），补出来之前**不许**引用 `.12` 的带判 `.31` 的轮。

### 打分器自身的硬门槛（12-23 复审：PASS 必须是门咬出来的，不是"没抓到反例"）

复审指出三处"文档里写了、脚本里其实没设门"，12-23 全部落成硬门（都在 `opt/scripts/score_run.py`）：

| 硬门 | 原来的行为 | 现在的行为 |
|---|---|---|
| **A 样本数** | `n≠28/4/4/4` 只 `notes.append("…不符合预期")` ⇒ **`n=27` 照样能 PASS** | 判 **NA**（n 不符说明帧数/pattern/UC 混了，测的就不是这一档） |
| **B GPU 守卫** | 只在 `summary.txt` 里搜 `GPU_GUARD_FAIL` 字样 ⇒ **守卫记录整条缺失的轮也能 PASS**；而且自研壳把守卫写在 `so_attr` 里，老脚本根本没读那份文件 | 必须同时满足 ① `summary.txt` 存在 ② 能抓到 `gpu_guard … on_target=N other=[…]` ③ `N>=1` ④ `other` 为空 ⑤ 无 `GPU_GUARD_FAIL`；任一不满足判 **NA** |
| **C `--need` 的口径** | 只数 PASS 的**总个数**，"同一批轮必须同一组 `.so` + 同一颗 bench + 同一份 yaml"写在注释里靠人核对 | **按指纹分组** `(so md5 集合, bench md5, K, 配置 md5, GPU uuid, 跑分壳身份)`，只有**同一组**的轮数进分子；出现多组时打「多个指纹 ⇒ 不许合并计数」；指纹任一项没归档 ⇒ 该轮 NA（C-1 so/bench/K、C-2 配置、C-3 跑分壳） |
| **D 时钟实测 vs 自述**（12-23 下午补） | 只看档案**自述**的 `clock=` ⇒ 一枚**实际跑在 boost** 的轮可以自称 `lgc1980` 并进同一臂（`zE50lk_r8` 实测均值 2385MHz，偏 20.5%） | 拿 15s 一采的时钟流水量本轮窗口：**自述锁频 + 实测对不上 ⇒ FAIL**；自述 boost 下沉只 NOTE；流水没覆盖 ⇒ NOTE（`--require-clock-audit` 才升 NA）。**12-27 再补**：`clock=` 没自述（`UNKNOWN`）在 require 下同样升 NA；而**要求了 require 却没有可用流水**（缺表头／路径不存在／解析出 0 行）⇒ 不再静默关门，改为**拒绝评分 `rc=2`** |

**指纹的每一项都得从档案里真读到**，而两种壳的落盘位置不一样，脚本两处都认（只认一种就会把自家硬门砸到仓库壳的轮上）：

* `.so` md5：自研壳 `tools/run31.sh` 写 `so_attr`；仓库自带 `opt/scripts/run_cmcc_bench.sh` 写
  `provenance.txt` / `repo_provenance.txt`（实测 K=50 golden 那轮 `summary.txt` 里根本没有 `.so` 行）。
  同名 `.so` 在两处记的 md5 **对不上 ⇒ 判 NA 并把两边（md5@来源文件）都打出来**——**没有放宽开关**。
  （早先的写法是"以某一份为准"，12-23 复审指出那其实等于让**读取顺序**决定结论：顺序一改结论就变，
  而且把"档案自相矛盾必须人去核对"变成了脚本替你挑。现在冲突就是不让过。）
* GPU uuid：自研壳在 `gpu_guard uuid=GPU-…` 里；仓库壳的 uuid 在 `rc=0 … gpu=4(GPU-…)` 那行 ——
  而且**只认这种行锚定形状**：`run.log` 里 watcher 扫到的邻卡 uuid、错误信息里引用的卡都不算"本轮跑在哪张卡"。
  认不出来会退化成常量 `未记uuid` ⇒ "同一张卡"这一维等于白设，所以要显式打出来让人看见。
* **跑分壳身份（硬门 C-3）**：同一组二进制 + 同一份 yaml 还不够——壳决定 env / 开门 / 守卫怎么落 /
  buffer 怎么取这些看不见的口径，壳换了上面五维看不出来。按优先级取
  ① `harness_md5=<32位md5> <壳脚本路径> <mtime> <依据>`（自研壳 `tools/run31.sh`；回溯归档同样要求
  "壳脚本 mtime 早于本组**全部**轮次起跑"这种可核对关系）；② 仓库壳那侧用 `provenance.txt` 里的
  `e2_head=<git sha>`（配 `e2_tracked_dirty=0`，钉到 commit，比 md5 更强）；③ 都没有 ⇒ NA。
  K=50 那组的实测值：`harness=md5:10c6e315`（板上 `tools/run31.sh` 与 silicraft 里被评审的副本逐字节同，
  mtime `2026-12-22T14:12:23Z` 早于该组最早一轮起跑 `15:59:08Z`）。

顺带补的两条：golden / `--enable_ref_check` 轮以前靠"剔掉 `>1e5µs` 样本后缺通道"间接兜，现在直接判 NA
（**位级轮不证容量**）；有 FAIL 轮时退出码仍是 1，但**分组表照打**，不至于"6 PASS + 1 FAIL"时看不见是哪一轮拖的。

**五枚放宽开关**（默认全严）：`--allow-any-n` / `--allow-missing-guard` / `--allow-incomplete-identity` /
`--allow-unrecorded-cfg` / `--allow-unrecorded-harness`。每一枚对应放弃一条硬门，用了就在 stderr 打 `⚠ 用了放宽开关：…`
⇒ **那批数字不再是交付口径，结论里必须照实写明放宽了哪条**。

**配置指纹从哪来**（硬门 C 里最容易缺的一项）：
① 轮目录里的 `cmcc_k<K>.yaml`（`run_cmcc_bench.sh` 归档的**渲染后**实物）⇒ 直接取 md5；
② 早期轮次的跑分壳没往 OUT 里拷 yaml ⇒ 用 `cfg_provenance.txt` 的**回溯归档**行，格式：

```
cfg_md5=<32位md5> <配置文件绝对路径> <该文件mtime> <依据>
```

② 的"依据"必须是**可核对的时间关系**（该 yaml 的 mtime 早于这一组**全部**轮次的起跑时刻），
不是"我记得没改过"。两样都没有 ⇒ 判 NA（只有 `--allow-unrecorded-cfg` 才放行）。

>
### 硬门 D：时钟**实测**必须对得上档案自述的口径（12-23 下午复审后补，起因是一枚假锁频轮）

复审那句"守卫/同臂约束没被强制验证"往下追，暴露出更硬的一条：**同臂的实质是同一物理条件**，
而 `clock=` 只是档案**自述**。`zE50lk_r8` 自述 `clock=lgc1980` 且早先被判过 PASS，但 15s 一采的时钟流水
在它窗口内 112 个采样的均值是 **2385MHz（偏 20.5%）**——它其实是 **boost 口径**的一轮
（`clocks.sm` 锁前 1980 / 收摊 2520；当时 v1 老链 `lkqueue` 还在跑，收尾做了 `-rgc` 把锁还原了）。
⇒ 只看自述，"同一物理条件凑 N 轮"这张门可以被一张假自述糊过去。

* 判据的**单一事实源** = `opt/scripts/clock_window_1223.py:verdict()`；`clock_audit_1223.py`（离线核账）
  和 `score_run.py`（验收硬门）**都调它**。两处各写一份迟早互相矛盾，而"两个官方工具给出相反结论"比没有门更糟。
* 后果换算：自述 `lgc*` + `MISMATCH` ⇒ **FAIL**（锁频口径下时钟本该钉死，偏出去是自相矛盾，不是噪声）；
  自述 `boost` + 实测下沉 ⇒ **只 NOTE**（boost 口径本来就允许 DVFS 下沉，拿它当门会把共享机上正常的轮全杀了
  ——那是把判据改紧成**另一种错**）；流水没覆盖 ⇒ NOTE，要升硬门用 `--require-clock-audit`。
  > **12-27 更正（原文只到这里，留下过一个洞）**：老实现里 `--require-clock-audit` **不管流水本身在不在** ——
  > 切片缺表头会让 `rows_from_csv()` 解析出 0 行 ⇒ 门 D 关闭，而 `rc` 仍是 0（要求了门却没执行门）。
  > 现在这种情形**拒绝评分 `rc=2`**，`UNKNOWN`（档案没自述口径）也升 NA；
  > 不带该 flag 的缺省行为一字未改。见 `opt/OPTIMIZATIONS.md` §5.5.82。
> **锁频口径有两条腿，缺一条就漏（12-23 一天之内两条各有实证）**：
> ① **均值**贴在 N（抓整轮口径不对，`zE50lk_r8` 均值 2385）；② 窗口内**每一个采样**都得在 N±tol
> （抓**短暂逃逸**）。真锁频轮 `zE50lk_r3/r5/r6` 的实测是 `min=max=1980` 三个采样集全平；
> `zE50lk_r7` 有 5 个采样窜到 2520（我当天误 `-rgc` 造成，流水记得很清楚：14:21:07~14:22:26），
> 均值 2003.9 偏 **1.2%**——刚好越过 1% 才被均值判据抓到。同样形状**只要 3 次逃逸**（111 个采样，
> 均值 1994.3 偏 **0.74%**）均值判据就放过了，而那一枚里有一根 slot 翘到 **3118.9µs**。
> ⇒ **锁住的卡物理上不可能读出高于锁值的采样**，边界是**定义**不是容差：出现即"锁没保持住"。
> 自检里两例一起钉：逃逸例必须 FAIL，另附一条旁证算出"该形状均值只偏 0.74%"证明第二条腿不是装饰。

* **为什么判 FAIL 而不记 NA**：NA 既不进分子也不进分母，等于把一次真实越界掩掉
  （NA 掩盖低余量这个坑 12-23 已经栽过一次，注释里写明了）。
* 新增 CLI：`--clocks-csv` / `--no-clock-audit` / `--clock-tol` / `--clock-boost-floor` / `--require-clock-audit`。
  缺省自动找档案旁 `clocks/gpu4.csv`，再退到 `runs31/clocks/gpu4.csv`；**找不到流水 = 门 D 关闭**
  ⇒ 复算历史档案的行为不变（12-23 之前的轮没有实测列，属**缺仪器**，不追溯杀轮）。
  > 但**带着 `--require-clock-audit` 复算时请检查输出里有没有「硬门 D 已启用」那一行**：
  > 12-27 之前它缺失也照样 `rc=0`。自己造的切片**必须带表头**
  > （首行 `ts_utc,gpu,sm_clock_MHz,mem_clock_MHz,util_pct,power_W,temp_C,persistence`），
  > 否则 `csv.DictReader` 按列名取值会整档读成 0 行。现在这种情况直接 `rc=2`。
* **当天就抓到东西（如实记账）**：锁频臂 K=50 复算
  `zE50lk_r3` FAIL −281.7 / `r5` FAIL −290.6 / `r6` FAIL −450.0 / `r8` **FAIL（门 D）** ⇒ **PASS=0**。
  ⇒ 此前"lgc1980 臂有一枚 PASS"的说法**作废**；**`lgc1980` 口径下 K=50 至今没有任何一枚过硬门**，
  卡点通道是 `PUSCH1`（缺 282~450µs）。boost 臂那批的判定不受影响（门 D 对 boost 只 NOTE）。
> **口径解析也只许有一处**（12-23 抓到并已修的**真事故**，不是假想）：`clock_audit_1223.py`
> 原来自带一份 `claim()`，里面那条 `re.search(r"-lgc .*failed", txt)` 要求 `-lgc` 后面紧跟空格，
> 而 bench 日志的真实形状是 `['-i', '4', '-lgc', '1980'] failed; continuing…`（后面是引号）
> ⇒ 它把 `zE_r1..r9` 那批 boost 轮**全读成"未记"**，而 `score_run.clock_identity` 读成 **boost**：
> 同一枚档案、两个官方工具、两种口径。修法不是改正则，而是**删掉副本**改转调 `score_run.clock_identity`
> ⇒ 现在"**口径**只认 `clock_identity()` 一处，**判据**只认 `clock_window.verdict()` 一处"。
> 这类漂移静默无害（两边各自都能自圆其说），只有拿真档案把两个工具对跑才会露出来——
> 所以"两个工具交叉核账"本身要留成常规动作。

* 自检：`selftest_score_run.py` 为门 D 加了 8 例（合计 48 例），其中专门钉
  "自述 lgc1980 实测 2430 ⇒ 必须 FAIL 且不许记 NA"、"boost 下沉只 NOTE"、"串口径的轮不许和真锁频轮凑同臂轮数"。
  **这 48 例是合成档案自检，不是 48 次 GPU 实测。**

**"门真的会咬人"的证据**：`python3 opt/scripts/selftest_score_run.py`
（合成反例自检 **48 项**（12-23 从 21 项一路加到 48：硬门 C 的壳/uuid/冲突案 + 频率口径 + 生效亲和性 + 硬门 D 的 8 例）：基准轮 PASS / `n=27` NA / 放宽开关把 A 降回 NOTE / 守卫缺失·`other` 非空·
`on_target=0`·缺 `summary.txt` 各 NA / 缺 `.so` 指纹 NA / 配置未归档 NA / 回溯 provenance 可当指纹 /
**仓库壳的 `so` 指纹在 `provenance.txt` 里也算数** / **`so` 两处 md5 冲突必须 NA 且两边都打出来**
（`so_attr` vs `provenance.txt`、`summary.txt` vs `so_attr` 两对都测）/ **日志里的诱饵 GPU uuid 不算跑分卡** /
**仓库壳的 uuid 从 `gpu=4(GPU-…)` 取** / 跑分壳未归档 NA / 放宽 harness 门会照实告知 /
**换了跑分壳不许凑同臂轮数** / 混臂不许合并凑轮数 / golden 轮不证容量 / 超预算 FAIL，
12-23 实测 `48/48 通过`。）

硬门落地后对 K=50 容量档案的实测（**离线重放**，不是板上重跑）：

```
$ python3 opt/scripts/score_run.py --need 6 <K=50 容量档案 zE_r1..r7>
-- 判读：PASS=6 FAIL=1 不计入(NA)=0 / 共 7 份档案
   按指纹分组（这才是 --need 的口径）：
     so=libcuphy.so=639ca66a+libcuphy_ldpc.so=e5db91ea bench=82f41c66 K=50 cfg=109695bd \
gpu=GPU-98ff209b-… harness=md5:10c6e315 ⇒ PASS 6/6：zE_r1 zE_r2 zE_r3 zE_r4 zE_r5 zE_r7
```

⇒ 这 6 枚 PASS 在严格口径下**同指纹成组**（六轮的 `.so` 集合 / bench / K / 配置 md5 / GPU uuid / 跑分壳 md5 完全一致），
退出码 1 是因为 `zE_r6` 真余量不足（+5.3µs），不是门没咬。

### 硬门 E：位级（`--enable_ref_check`）轮的判定也只许有一处事实源（12-23 晚补）

门 A~D 管的是**容量**；`score_run.py` 对 golden 轮只做一件事——把它从容量口径里**剔除**
（disq "golden/--enable_ref_check 轮（只证位级，不证容量）"），**不判 PASS/FAIL**。
于是"与 CMCC 配置位级一致"这句话长期只由 `tools/chain_golden50_1223.sh` 里一条 grep 守着：

```bash
has_pat() { ( set +o pipefail; cat "$D/summary.txt" "$D/so_attr" 2>/dev/null | grep -q "$1" ); }
if has_pat "ref_check $K cells] PASS" && has_pat "other=\[\]"; then ...
```

它已经在 12-23 00:32 **真的把自己骗过一次**：golden 走仓库自带壳 ⇒ 目录里没有 `so_attr`
⇒ `cat 缺失文件` 退 1 ⇒ `pipefail` 让整条管道为 1 ⇒ **grep 命中也被吞**，一枚好档案被报成
"没拿到 PASS"（更正记录就写在那枚档案的 `GOLDEN_VERDICT.txt` 里）。一条 grep 同时漏掉了
"cells 数不等于档位"、"外层 PASS 但子通道 FAIL"、"开关根本没开"这三种形状。

* 判据的**单一事实源** = `opt/scripts/check_golden_run.py`（G1~G5），起轮链
  `opt/scripts/goldlk_1223.sh` 只等窗 + 叫轮 + 转调它，**不在壳里复制任何门**：
  * **G1 开关证据**：`--enable_ref_check is enabled` / `mode=golden` 必须出现在
    **被验程序自己的输出**里（`summary.txt`/`run.log`/`provenance*.txt`）。
    `CLOCK_LOCK_NOTE.txt` 里那句 `mode=golden` 是**跑分壳对"我叫了什么模式"的自述**，
    壳写对了而二进制没开校验它盖不住 ⇒ **不进 G1 证据集**（自检 case 2 专门钉这条）。
  * **G2 结论行**：必须有 `[ref_check <N> cells] PASS`；任一 `] FAIL` ⇒ FAIL；
    开了校验却**没有结论行**（跑挂/日志没落盘）⇒ NA，不是"没抓到反例就算过"。
  * **G3 规模**：`N` 必须等于本档 K（防"跑了 49 个小区、按 50 交"）；
    括号里子通道任一 FAIL ⇒ FAIL。⚠ SDK 那行写的是裸 `PUSCH`（不是 `PUSCH1`/`PUSCH2`）
    —— 子通道正则第一版就漏了它，被自检 case 6 当场抓住。
  * **G4 守卫**：直接复用 `score_run.guard_verdict`（`summary.txt` 在 + `on_target>=1` + `other=[]`）
    ⇒ 位级轮同样不许同窗混卡，且**不重新发明**判据。
  * **G5 口径**：自述 `lgc*` 必须过硬门 D（两条腿都在）；给了 `--expect-clock lgc1980`
    而本轮口径不是它 ⇒ **NA 不是 FAIL**——那可能是**另一个口径**下合法的位级证据，
    只是不许冒充主口径。
* 自检 `selftest_check_golden_run.py` **14/14**（合成档案，**不是 14 次 GPU 实测**）：
  正常 PASS / 没开校验 NA / 结论行 FAIL / 无结论行 NA / cells≠K FAIL / 子通道 FAIL /
  守卫缺失 FAIL / 自述锁频实测 2385 FAIL / 采样逃逸 FAIL / boost 冒充主口径 NA /
  流水未覆盖 NA / 未挂流水 NA / tag 兜底认 K / K 取不到 NA。
* **真档案交叉核账**（只读复跑，`.31`，判分器 md5 与仓库一致）：
  ```
  $ python3 tools/check_golden_run.py runs31/cloneE2_golden_k50 runs31/cloneE2_golden_k49 runs31/cloneE_k50_rc
  cloneE2_golden_k50  PASS 50 cells PASS(子通道 PDSCH,PUSCH,PRACH) | 守卫 on_target=36 other=[] | boost
  cloneE2_golden_k49  PASS 49 cells PASS(子通道 PDSCH,PUSCH,PRACH) | 守卫 on_target=63 other=[] | boost
  cloneE_k50_rc       FAIL G4 GPU 守卫不合格：缺 summary.txt … | boost
  $ python3 tools/check_golden_run.py --expect-clock lgc1980 …（同三枚）
  -- 位级判读：PASS=0 FAIL=1 不计入(NA)=2 / 共 3 份
  ```
  ⇒ 判分器与历史人工结论一致（两枚好档案照旧 PASS，那枚 `GPU_GUARD_FAIL` 的照旧不放过），
  同时把**真正的缺口**摊开了：**盘上现有 golden 全部是 `lock_clocks=0` 的 boost 口径**
  ⇒ 主口径切到 `lgc1980` 之后，`--expect-clock lgc1980` 下**位级证据为零**。
  补这一枚是 12-23 晚排在 ncu 之后的第一件事（`goldlk_1223.sh` 等窗自动接，K 取探针实测最高 PASS 档，
  没有 PASS 锚点就不起 —— 拿已知跑不过的档做位级验收只是白烧 70~100min 板窗）。

### 探针过了一枚 ≠ 交付：`lgc1980` 口径的交付臂链 `dlarm1980_1223.sh`（12-23 晚）

`probe1980_1223.sh` 回答的只是"这个 K 过不过"。交付口径一直是
**`cap` 模式 + 四通道齐 + 逐 slot max + 最差余量 ≥15µs + 同一指纹 ≥6 轮**（boost 那批就是这么记的），
所以主口径换成 `lgc1980` 之后，K\* 那一档必须重新凑够 6 轮，否则报告里只能写
"探针单枚通过"，不能写"交付 K\* 小区"。

* 档位取探针**实测最高 PASS**（`probe1980_1223.tsv` 里 PASS 的最大 K）；一个 PASS 锚点都没有 ⇒ `exit 6`
  不起臂（白烧 6×37min 板窗的事不做）。人工覆盖用 `DAK=`。
* 起轮不自己写：转调 `lkqueue2_1223.sh`（内部走 `lockrun_1223.sh` ⇒ 锁频 + bench 身份守卫 +
  亲和性取证 + `rc=4` 退避重试）；判分不自己写：转调 `score_run.py --need 6`（硬门 C 的"同一指纹分组"）。
* **等窗条件与前两棒同一套**，但"别人"的集合必须**用进程匹配**而不是靠记得传 env：
  `PATT_BUSY="$PATT|goldlk_122[3]\.sh"`（字面量与正则不同形 ⇒ 自己的 pgrep 不自匹配）。
  ⚠ 这里踩过的是"只等 pid"：忘了传 `GOLD_PID=` 就会和 golden 同窗并跑，**两枚档案一起作废**。
  三个 watcher（`ncu_watch` / `goldlk` / `dlarm`）现在互相都认得对方的脚本名。

### ③ 的"同一份配置"怎么证：让 bench 自己认罪

yaml 对不上不等于跑错，**bench 打印的实跑口径**才是证据。`run_cmcc_bench.sh` 现在把这三件抓进
`summary.txt`（K=50 判据档 / K=49 交付档 实测原样）：

```
[TESTBENCH] CUDA_DEVICE_MAX_CONNECTIONS is 16                    # configure.py 现算，不是 launcher 导出的 8
PDSCH     ctx[1]  PdschTxTestWorker     split_start: 36  SM count: 56   # K=50 判据档 [36,56]
PDSCH     ctx[1]  PdschTxTestWorker     split_start: 32  SM count: 59   # K=49 交付档 [32,59]
green_context_sm_alloc: GPU has 92 SMs, total SMs allocated across 3 enabled channels = 240 (2.6x oversubscription)
```

* `green_context_sm_alloc` 的语义是 **`[split_start, sm_count]`**（不是 SM-ID 区间，`split_start` 要按
  granularity=2 取整）⇒ 判"配额对不对"只能看这三行，不能看 yaml 里的两个数字（第 6 条纪律同形）。
* 板上那份 yaml 与仓库冻结配置**等价**这件事现在有机器判据了（12-22 换成 `opt/scripts/check_yaml_equiv.py`，
  在此之前本文写的是"肉眼 `diff` 只差四处占位"—— 那句话**不够**，因为 yaml 原文相同/不同都不等于口径相同，
  真正的口径由 `cli.py` 的"CLI 覆盖 yaml"规则决定，见坑表第 15 格）。实测原样（`.31`，`oran31` 那颗 python）：
  ```
  # 板上 pp54_..._qH.yaml（K=50 计时档） vs opt/configs/cmcc_tdd_k50.yaml
  --- yaml 原文差异（3 处）---  /gpu 板上=7|仓库=4   /numa 板上=5|仓库=4
                               /testbench_folder 板上=…/build-cp/testBenches | 仓库=…/bench_clone
  --- 解析后的 namespace 差异（0 处）---
  cfld=…/bench_clone  vfld=…/cmcc  gpu=4  numa=4  start=50  cap=50  is_ref_check=False   （两边相同）
  EQUIV: 解析后 namespace 逐字段相同，且 YAML-only 段无差异          rc=0
  ```
  K=49 交付档（`…_qH_k49.yaml` vs `opt/configs/cmcc_tdd_k49.yaml`）同一条命令同样 `EQUIV rc=0`。
  ⇒ **产出这些数字的配置 = 仓库里冻结的那份**，这是"clone 即复现"里配置那一半的证据。
  ⚠ 那 3 处原文差异不是笔误，是历史 yaml 带着的旧机器字段（`gpu: 7` 是这台共享机最初的卡号），
  今天全靠 CLI 显式参数压住 —— **别删那三行去"对齐"，也别信它们**：判口径只认脚本的解析结果。
  重放（不需要 GPU，5 秒）：
  ```bash
  python3 opt/scripts/check_yaml_equiv.py <板上 yaml> opt/configs/cmcc_tdd_k50.yaml \
      --cuphy <bench_clone 目录> --vectors <CMCC 向量目录> --gpu 4 --numa 4 --start 50 --cap 50 --render
  ```
* **运行时库解析也对过拍**（跨机跑分的必查项：编译在 A 机、计时在 B 机，`ldd` 一旦蹭到别的树，
  数字就是另一套语义）：同一颗 `bench_clone` 二进制，分别用两条跑分壳各自的 `LD_LIBRARY_PATH`
  跑 `ldd -r` ⇒ **53 条解析逐条相同，`not found` 均为 0**
  （五件自研库全部落在 `libs/E`；CUDA 12 运行库由 `.31:.../cuda128/lib` 供，那台主机只有 13.0）。
  复算：`ldd -r <bench> | awk '{print $1, $3}' | sort` 两份 `diff` 为空即可。

### ③ 的"同一个跑分壳"怎么证：自研壳注入的三枚开关**逐枚判空转**（12-22）

上面那节证的是**配置**这半，还剩**跑分壳**这半：K=50 的容量轮全部出自自研壳 `tools/run31.sh`，
它显式注入三枚开关 —— `S2_FOLD=1 S2_THIN_GX1=1 CUDA_DEVICE_MAX_CONNECTIONS=8`；而照本文复现的人
走仓库自带壳 `opt/scripts/run_cmcc_bench.sh`，那支**见到 `S2_*` 在环境里就 `exit 6`**。
两条路必须同值，否则"clone 即复现"只对我自己成立。逐枚对着**源码缺省**判（不是对着记忆判）：

| 注入值 | 源码里的缺省 | 判定 |
|---|---|---|
| `S2_FOLD=1` | `cuPHY/src/cuphy/channel_eq/channel_eq.cu` `s2FoldHostOn()`：`getenv` 为空 ⇒ `1`（第 3511-3512 行） | **空转** |
| `S2_THIN_GX1=1` | `cuPHY/src/cuphy/rate_matching/rate_matching.cu`：`getenv` 为空 ⇒ `true`，非空时只认 `0` 为关（第 1324-1325 行） | **空转** |
| `CUDA_DEVICE_MAX_CONNECTIONS=8` | measure **在 bench 命令前缀里现算并覆盖**：`FDD/execute.py:34` `connections=min(32, 2^floor(log2(96/(subs+1))))`，再由 `configure*.py` 拼成 `CUDA_DEVICE_MAX_CONNECTIONS={connections}`（`configure.py:27` 等三处） | **根本到不了 bench 进程** |

第三枚最容易被当成"肯定有影响"的那枚，所以留了 bench 自己的认罪行（自研壳那几轮的 `run.log` 原样）：

```
cubb_gpu_test_bench.cpp:1461 CUDA_DEVICE_MAX_CONNECTIONS originally 16
cubb_gpu_test_bench.cpp:1492 CUDA_DEVICE_MAX_CONNECTIONS is 16
```

—— launcher 导出的 8 没进去，进去的是 measure 现算的 16。两个附带结论：
① 只有 `--device_max_connections` **不给**时才走这条计算（给了就改成往命令行加 `--C`，
`configure*.py` 尾部那三处）；两档配置经 `check_yaml_equiv.py` 判 `EQUIV` ⇒ 两边都不给，同一条计算。
② bench 自己那条"env 未设且无 `--C` ⇒ 硬编 20"的兜底（`cubb_gpu_test_bench.cpp:1470`）在这两条路上
**都不可达**，因为前缀已经把 env 写成非 0 —— 别按"没设就是 20"去推断。

⚠ **边界：这一节只证"启动环境相同"，不替代一次真数。** 静态分析判不了"两台机器的墙钟是否重合"，
所以确认轮仍在排队：队列收摊 + 那次干净的 K=50 golden 之后，用**仓库自带壳零注入**再跑一轮 `cap 50`，
与自研壳 `zE_r*` 各轮的"最差余量"中位数比，`|差| ≤ 3µs` 且过 15µs 线才算**跨壳一致**；
差得多说明上面某枚开关其实不是空转（那就要回去查源码，而不是改判据）。

## 「clone tip 编译 == 交付库」这条等式的**锚点**在哪一枚 commit（12-25，两秒能自己核）

这条等式**不是每个 commit 重测一次**，而是在一枚锚点上逐指令测过、之后**按继承**成立。
把锚点写死、把继承条件做成脚本，是为了让"还在成立"这四个字随时可判，而不是靠某个人的记忆。

* **锚点 = `4333d24`**（F1+F3 并入交付支那一次）。§5.5.25 记录 `so_sass_equal_1224.py` **RC=0**：
  `libcuphy.so` 1082 核 / `libcuphy_ldpc.so` 361 核逐指令全等，对的是板上**正在跑分**的那份
  `libs/F13` = `81814e3a` + `fb83ddf9`。
* **继承条件** = 影响构建树的路径一个字没动。机械核法已入库（两秒，0 板窗）：
  ```bash
  bash opt/scripts/repro_anchor_check_1225.sh        # rc=0 ⇒ 还可以引用"clone 即复现"这句话
  ```
  比对路径写死在脚本里：`cuPHY cuPHY-CP testBenches aerial_common cmake opt/cmake`
  **外加两份构建配方** `opt/scripts/build_repro.sh` / `opt/scripts/configure_repro.sh`
  —— 源码一个字不动、只改配置配方，产物照样变（上面「坑不在编译参数里」一整节都是这个教训），
  所以配方脚本必须算进比对集合，漏了它就是给自己开假绿灯。
* **负例口径**（防止脚本永远是绿的）：`bash opt/scripts/repro_anchor_check_1225.sh d3a009d`
  ⇒ rc=1 并列出 `4 files changed, 129 insertions(+), 2 deletions(-)`，正是 F1+F3 那两刀。
* **规则**：谁往上述路径提交一个字，这条等式当场降级为"待重放"，必须重跑 §5.5.25 那次逐指令比对，
  并把新锚点写回脚本缺省值 + 本节。只改 `opt/` 工装与文档不降级 —— 但那是**脚本判出来的**，不是人自证的。

> **12-28 按语（append-only，上面各条一字未动）：从今天起这里有「两个锚点」，各管各的，不许混。**
>
> | 名字 | 落在哪 | 现在的值 | 它回答的问题 |
> |---|---|---|---|
> | **登记表锚点** | `opt/notes/arm_registry_1228.tsv` 的 `anchor` 列（`arm_registry_check_1228.sh` 读它） | F13：`4333d24` → **`39b09ca`**（12-28 前移） | **最新一枚"当场真编出来并逐指令核过"的 commit 是哪枚** |
> | **脚本缺省比对基线** | `opt/scripts/repro_anchor_check_1225.sh` 的 `ANCHOR` 缺省值（**故意不改**） | 仍是 `4333d24` | **自哪一枚起影响构建树的路径 0 改动**（继承链最长的那一段） |
>
> * 登记表锚点前移的理由：12-28 在 tip `39b09ca` 上真编了一次并与板上正在跑分的那枚逐指令比过
>   （`libcuphy.so` 1082/1082、`libcuphy_ldpc.so` 361/361，**不同 0**）—— 全过程与口径钉子见 `opt/OPTIMIZATIONS.md` §5.5.113。
>   本节上面那句"锚点 = `4333d24`"按 append-only 原样留着，它记录的是 12-25 那次的事实。
> * **脚本缺省值为什么不跟着前移**：前移之后那维比对就变成 tip 与 tip 自己比，恒真，等于把
>   "自 `4333d24` 起 205 支提交里影响产物的路径一个字没动"这格**更强**的证据主动扔掉。留着旧基线，
>   这道门才有牙齿。
> * 两处数字**故意不同**，所以读的时候分开问：登记表=最新真编的那枚；脚本缺省=继承链的起点。
>   只有当 `bash opt/scripts/repro_anchor_check_1225.sh` 报 **rc=1**（构建树真的动了）时，才按上面那条
>   规则同时前移两处并重放逐指令比对 —— 那时登记表锚点应当等于新基线。
> * 本文其它地方（如 §5.5.36）出现的"锚点 `4333d24`"，指的都是**脚本缺省比对基线**那一枚，不是登记表锚点。

## 自研跑分壳本体入库：档案里的 `harness_md5=23eb6347…` 就是仓库 `opt/scripts/run31.sh`（12-25）

K=50 的容量轮（F13 交付六轮、候选 6 六轮、以及此前 E 臂各轮）**全部**出自板上
`~/wzong/workspace/airan/tools/run31.sh`，而这枚文件以前**从没进过 git**。后果不是"数字不可信"，
而是**复现路径缺一半**：第三方照本文重建只能走仓库自带壳 `opt/scripts/run_cmcc_bench.sh`，
对档案里 `harness=md5:23eb6347@harness_md5@run31.sh` 的那批轮，他既读不到壳的源码，也无法机械判断
"这枚壳替我做了什么、没做什么"（它注入过什么 env、守卫怎么认进程、产物按什么规则收）。
现在原样补齐，**零行为改动**：

| 项 | 值 |
|---|---|
| 仓库路径 | `opt/scripts/run31.sh`（113 行） |
| 文件 md5 | `23eb63477b1ab9e03ffbf28b1c0d297e` |
| git blob | `89caa773b366a2060aa1c7ff7bdff9970ab6156b` |
| 用它跑出的档案 | `runs31/zE50f13_b1..6`（F13 交付六轮）、`runs31/zE50c6_b1..6`（候选 6）、`zG50*`（golden）等，**共 45 轮** |

离线一行核验（0 秒，不需要板子）：

```bash
md5sum opt/scripts/run31.sh            # 23eb63477b1ab9e03ffbf28b1c0d297e
git hash-object opt/scripts/run31.sh   # 89caa773b366a2060aa1c7ff7bdff9970ab6156b
```

用法与外部前提（细节都在脚本头部注释里）：

```bash
# 用法: run31.sh <golden|cap> <yaml 绝对路径> <K> <tag> [libdir(缺 $P/libs/B)]
#   env: BENCHDIR=干净 harness 目录（缺省带 [PDBG] 打印那棵）/ GPU_ID=4 / NUMA_ID=4
bash opt/scripts/run31.sh cap "$P/cmcc/cmcc_k50.yaml" 50 mytag "$P/libs/F13"
```

* **改壳必换 md5 —— 这是硬门 C-3 的机制，不是脚本坏了**：壳每轮把**自己的** md5 写进
  `$OUT/harness_provenance.txt` 的 `harness_md5=`，`score_run.py` 的 `harness_identity()` 拿它做指纹分组
  ⇒ 你改一个字，之后的轮**自动与旧轮分成两组**，永远凑不进同一枚 `--need 6`。
  已归档的两版：`10c6e315`（不写 provenance 的旧版 ⇒ 那 7 轮永远 NA，见上节）→ 现版 `23eb6347`（45 轮）。
* 壳里有三处**机器差异适配**，都不是改 CMCC 测试配置：`--gpu 7→4`、`--numa 5→4`（GPU#4 的本地 NUMA 节点）、
  `--no_gpu_config`（无 sudo 的板子上上游严格路径会在 bench 起跑前 abort；走 fork `57b68dd` 的 committed 路径）。
* 壳承担的三件验收活，仓库自带壳用另一套等价做法：① 起跑即写 `cfg_provenance.txt`（本轮实读 yaml 的
  逐字节 md5 + 原样拷一份进轮目录）与 `harness_provenance.txt`（壳 md5 + harness 树 `git_head`/跟踪脏文件 +
  `measure.py`/`measure/cli.py` 的 md5）；② `CUDA_VISIBLE_DEVICES` 双保险 + 每 5s 采
  `nvidia-smi --query-compute-apps` 的 GPU 守卫（认 `cubb_gpu_test_bench -i <PERM>/vectors`，
  没有进程在目标卡上、或有进程在**别的**卡上，都写 `GPU_GUARD_FAIL`）；③ 按 **mtime** 认本轮 json
  （`sweep` 不在词首那个坑）并把 bench 原始 stdout `buffer-<K>.txt` 一起收进轮目录。
* ⚠ **已归档的那 45 轮不写生效亲和性档案 ⇒ `aff=未记`**（评分器记 NOTE 不判 FAIL，但这是取证缺口，
  别把它读成"绑核已验证"）。缺口的原因很朴素：**没有任何一方写过那份档案**——`affinity_identity()`
  只认轮目录里的 `effective_affinity.txt`，而 yaml 里的 `numa:` 不算证据（CLI 一给就覆盖 yaml）。
  补法已入库（分支 `run31-aff-1225`，未合交付支）：`opt/scripts/aff_capture_1225.sh` 从 bench 的
  **父进程** cmdline 里抄 measure 现拼的 `numactl --cpunodebind=N --membind=N`（numactl 会 exec 掉自己，
  前缀只在父层），另带 `/proc` 内核侧读数；壳侧只加了 21 行钩子（`AFF-HOOK` 成对标记，自检按标记抠原字节跑）。
  * 版本对应：交付支这份 `23eb6347…` = **无 aff 取证**（45 轮的口径，别去改它）；
    分支那份 `35c1b051…` = **带 aff 取证**。改壳必换 md5 ⇒ 上线后**自成一组**，与旧轮天然分开。
  * 上线顺序有讲究：**必须等正在归档的六轮收口**再把分支那份放到板上
    `~/wzong/workspace/airan/tools/run31.sh`（同时 scp `tools/aff_capture_1225.sh`），
    否则会把正在凑 `--need 6` 的那一组劈成两半。
  * 工装不在 = **静默退回旧行为**（不建档案、不改判定）：取证是附加物，不是新的硬门，
    这条由 `selftest_run31_aff_1225.sh` 的 c 例钉着（连同 a/b/d 共 9 例，0 板窗）。

### 壳换代：`23eb6347` → `35c1b051`（AFF-HOOK 上线，12-25 02:02 UTC 部署到 `.31:tools/run31.sh`）

* **变了什么**：壳多了 21 行 `AFF-HOOK` —— 每轮从 bench 本体的 `/proc/<pid>/…` 往上取 measure 现拼的
  `numactl --cpunodebind=N --membind=N`（`numactl` exec 掉自己 ⇒ 前缀只在**父层** cmdline 留痕），
  落到轮目录 `$OUT/effective_affinity.txt`，于是 `score_run.py` 能写 `aff=numa4/4` 而不是 `aff=未记`。
  **零跑分行为改动**：只多读 `/proc`，不碰 bench 命令行、不碰 yaml、不碰锁频、不碰 GPU。
  认 bench 靠 `/proc/<pid>/exe` 而不是 cmdline（`sh -c` 那层含同样字样，认 cmdline 会把父层数成一次采样）。
* **身份后果（这才是要单独立一节的原因）**：`harness_md5` 换代 ⇒ **此后每一轮自成一组**，
  与档案里 `harness=md5:23eb6347` 的那批轮**永远凑不进同一枚 `--need 6`**。
  已经凑齐的组（F13 六轮、C6 六轮）不受影响，仍按原指纹记账。
* **部署与回退**：板上 `~/wzong/workspace/airan/tools/run31.sh` md5 = `35c1b051696c947bdd95ff5812230eaa`
  （= 仓库 tip `opt/scripts/run31.sh`，cherry-pick 自臂支 `run31-aff-1225@8d51235`）；
  旧版原样留在同目录 `run31.sh.bak_md5_23eb6347_1225`。
  工装 `opt/scripts/aff_capture_1225.sh`（md5 `7f026746325c8e5b119125ec54b7b1d6`）同步到 `tools/`；
  **钩子找不到工装就静默退回旧行为**（少一份证据，绝不编一份）；`rc=3`（这轮真没绑核）也是有效结论，
  按**尝试**计数最多 3 次，`rc=4`（进程刚走）不烧预算。
* **自检**：`bash opt/scripts/selftest_run31_aff_1225.sh` **9/9**、`bash opt/scripts/selftest_aff_1225.sh` **22/22**
  （假 `/proc` + gcc 现编的真 ELF 假 bench；每次调用必须显式带 `PROC_ROOT=`，漏一次就读到宿主机真进程）。
* **还没闭合的一条（别当成已完成）**：换代之后的第一组六轮**还没跑** ⇒ "新壳也能复现 K=50"目前**没有**直接证据，
  手上只有"旧壳六轮 6/6 PASS + 仓库壳跨壳一致"。要拿新壳再凑一组才算把这条闭合（≈38min/轮，排同一条 FIFO）。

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
* ~~**裸 clone 的位级证据还差一次上板**~~ —— **已结**（12-22 17:40 UTC，`.31`/GPU#4）：
  用**仓库自带** `opt/scripts/run_cmcc_bench.sh`（env 里一个优化开关都没注入，`LOCK_CLOCKS=0`）
  跑 K=49 golden ⇒ `[ref_check 49 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)`，
  `gpu_guard on_target=63 other=[]`。第 10、11 格那两条拦路坑（无 root 进门就 `sudo -lgc` 死、
  GPU 守卫图案永不命中）修完才跑得通；原始 `summary.txt`/`run.log`/`gpu_watch.txt` 随调优报告档案入库
  （本分支不放，因为里面有客户测试向量的绝对路径与卡号）。
  ⚠ golden 轮**只证位级**：它带着 `--enable_ref_check`，时序数字不可用（`score_run.py` 会把这种轮判成 NA）。
* **`K=50`：两道门都已达标，只欠跨壳确认**（12-23 01:09 UTC 结的账）：
  早先那轮 `--gpu 4` 的数全部作废（第 6 格）；那次写着 PASS 的 K=50 golden 又带着 `other=[两个 uuid]`
  （逐 PID 归因过是自己的探针，但"作废"两个字留在档案里对评审没用）⇒ **12-23 00:32 重跑了一次干净的**：
  仓库自带壳 + 裸 clone 整栈 ⇒ `[ref_check 50 cells] PASS` 且 `other=[]`。
  容量门：E 臂 **6 枚 PASS**（`zE_r1..r5` + `zE_r7`，+16.6~+17.6µs），交付那颗 ldpc 同期 **0/6**。
  ⚠ **"6 枚"的分母审计（12-23 08:35 用硬化评分器逐枚复算：别把 NA 读成"跑过了"）**：
  E 臂总共只跑过 `zE_r1..r9` 九枚 ⇒ 评分器判 **PASS 6（r1..r5+r7）/ FAIL 1（r6 +5.3）/ NA 2（r8、r9）**。
  两枚 NA 的理由是评分器逐轮行尾**具体**写出来的，不是"数字难看"：`配置指纹未归档`
  （轮目录里既没有 `cmcc_k*.yaml` 也没有 `cfg_provenance.txt`）**加** `跑分壳身份未归档`
  （既没有 `harness_md5=` 也没有 `e2_head=`）。它们用**旧版 `run31.sh`** 跑的——那版还没开始写 provenance：
  `pre_prov_1223`=10c6e315（不写 provenance 的那版）→ 05:00 原子换版写 provenance → 现版=23eb6347；
  r8 跑在 04:09→04:45、r9 跑在 04:48→05:23，**正卡在换版前后，无法追认是哪一版壳** ⇒ 身份补不了，永远 NA
  （"回头把档案编齐"等于放宽判据，不做）。两枚自己的数字：r8 最差余量 **+10.5µs**（归档齐了也不过 15µs 门，
  本来就是 FAIL 相）、r9 **+20.7µs**（齐了会算 PASS，但追认不了就不是 PASS）。
  ⇒ **"同臂 6 枚"的分母仍是 r1..r7 那 7 枚，既没变大也没变小**；下面位次表把 r8/r9 的 per-slot 数当
  **形状样本**用（so/bench/卡/K 有 `so_attr` 可查），**不参与任何轮数记账**。
  **12-23 白天的进展（跨壳轮开始出数，但门还没过）**：
  ① **K=49 仓库壳复现轮 `cloneRepo_k49_r1` 硬门 PASS**（最差余量 +40.8µs、`other=[]`、28/4/4/4）——
     但它带的那条"离带 20.6µs"是**跨机比带**造成的，不作回退证据（见上一小节）。
  ② **K=50 第 1 枚仓库壳轮 `cloneRepo_k50_r1`：容量维度复现成功**（最差余量 **+18.7µs**，比自研壳那 6 枚的
     +5.3~+17.6µs 还好），`other=[]`、28/4/4/4 全齐；**但 `PRACH` med 345.1µs 比自研壳同臂带
     [355.8,373.8] 低 23.5µs，超出出数前预登记的 18.0µs 容差** ⇒ **跨壳等价性未成立**。
     逐 slot 复核（`opt/scripts/slot_dist.py`）：该轮 4 个 PRACH slot **全在**自研壳的逐 slot 包络
     [337.9,388.1] 内、max Δ 只有 −15.4µs ⇒ 形状像"抽样落在快的 slot"，不像整条分布平移，
     但 −3.64σ 需要第 2 枚才能定性。**判据一字未改。**
  ③ **第 2 枚 K=50 仓库壳轮 `cloneRepo_k50b_r1` 已出数（12-23 07:25 UTC）⇒ 跨壳一致成立**：
     硬门 PASS（最差余量 **+18.6µs**、`gpu_guard on_target=38 other=[]`、28/4/4/4、`harness=git:a9341d1`），
     `cross_shell_check.py`（md5 3060e86a，**一字未改**）判 `rc=0`：逐通道 Δmed PUSCH1 −3.1 / PUSCH2 +1.4 /
     **PRACH −9.7** / PDSCH −0.5µs，全部落在"同臂自身散布"内；`slot_dist.py` 进一步定性——
     该轮 4 个 PRACH slot 全在基线包络内、med Δ = **−1.50σ**（上一枚 `cloneRepo_k50_r1` 是 −3.64σ）
     ⇒ 上一枚那条"PRACH med 离带"是**单轮抽样**，不是 UL 系统性偏置；
     `clock_window_1223.py` 亦排除 DVFS（忙时 SM 2475~2520MHz，110 个采样里只有 1 个低于峰值）。
     ⇒ **K=50 的四道门（位级 golden / 同臂 ≥6 轮 / 跨壳一致 / K=49 复现）到此全部有档可查。**
  ⑤ **但"能不能把交付档从 K=49 提到 K=50"仍是一个要人拍板的决定**，理由如实摆在这里：
     K=50 目前 9 枚里 **2 枚**（`zE_r6` +5.3、`zE_r8` +10.5）低于 ≥15µs 余量门限，
     且两枚都不是"整轮变慢"而是 **PDSCH 某一根 slot 的孤立尖刺**（E 臂轮均耗时 9 轮只差 2.0µs，
     轮内 max 却差 15.4µs）。作为对照，本文自己记载的 K=49 交付轮余量是 **10.1~20.2µs**，
     同样覆盖 15µs 线以下 ⇒ 两档余量是**同一档**，"提到 K=50 就更不稳"这个直觉不成立，
     但"K=50 已经比 K=49 稳"同样没有证据。要把尾部治掉，见下面"下行 PDSCH 尾部"那条。
  ④ 三枚优化开关的"空转"结论到 ①② 这两轮才算有墙钟级旁证（仓库壳零注入仍跑得出同档余量）。
  **现交付档仍是单卡 K=49**（换档决定未拍，见上一条 ⑤）；拍板之后要同时改调优报告的 **md 与其 pdf 版**。
* **频率口径 = 新的分臂维（12-23 08:30 查出：历史 10 轮容量数全部是「不锁频」跑出来的）**：
  CMCC 与上游的 perf yaml 自己写着 `freq: 1980`，上游 `measure.py` 进门就该 `sudo nvidia-smi -i N -lgc 1980`。
  **档案自证**（不用我口述）：`zE_r1..r9` 每份 `run.log` 里都有两行
  `[opt1222LOCAL] nvidia-smi ['-i','4','-lgc','1980'] failed; continuing with GPU in its current state`
  上面还压着 `sudo: a password is required`（这套栈是从没有 sudo 的 `.12` 迁来的，锁频一直静默失败）；
  `zE_r10` 走 fork 加的 `--no_gpu_config` ⇒ `[gpu-config] apply=False requested_freq=1980MHz clocks_at_start=2475MHz`。
  另一头 `summary.txt` 里出现过 `clocks_sm: before=2475MHz after=1530MHz`（**−945MHz，比规定的 1980 还低 23%**），
  而 `zE_r9` 那轮 38/38 采样又全程钉在 2520MHz ⇒ 下沉**逐轮随机**，量级正好能推动单根 slot 的尾巴。
  ⇒ 结论：**位次表里的逐 slot 差里混着功率下沉**，不能整笔当 kernel 差读（这不是判据，是解读边界）。
  **口径已固定**：`score_run.py` 把 `clock=` 加进指纹（`lgc1980` / `boost` / `未记` / `lgc?`），
  锁频轮与不锁频轮**不同组、不许凑 `--need`**。`boost` 接受**两种实证**：新壳的
  `[gpu-config] apply=False`，以及老壳那批 measure.py 自己写的 `-lgc … failed; continuing with
  GPU in its current state`（想锁没锁成 = 同一个物理口径）；没实证的一律 `未记`，不猜。
  ⇒ 离线重放 13 份档案（`zE_r1..r10` + 三枚仓库壳轮 `cloneRepo_k49_r1/k50_r1/k50b_r1`）**全部落
  `clock=boost`**：E 臂同组 **6/6 未被追溯拆散**，且**跨壳比对的两侧本来就是同一口径**
  （这条要紧——否则我新加的维度会反过来把自己的跨壳结论判成"混口径"）。
  用户 12-23 批准"可以按照 cmcc 测试配置里锁定频率" ⇒ 锁频自 `zE50lk_r1` 起单独成臂。壳就是仓库里的
  **`opt/scripts/lockrun_freq_locked.sh`**（板上 `.31:tools/lockrun_1223.sh` 的逐字副本，第三方照抄即可复现）：
  频率**读 yaml 的 `freq` 字段**不是我另配的数；**不改 `run31.sh`** 以保持 harness md5 可比；
  口径落 `CLOCK_LOCK_NOTE.txt`；跑完 `-rgc` 还原；sudo 口令只走 stdin；进门先 `flock` 原子占卡（坑 #17）；
  并趁 bench 活着把它自己那条 `numactl --cpunodebind=N --membind=N` 抄进 `effective_affinity.txt`
  ⇒ **生效 NUMA 由实测取证，不信 yaml**（归档 yaml 写 `numa: 5`，实测生效 `4/4`）。
  `zE50lk_r1` 已因同卡并发作废（坑 #17），**锁频臂的有效 6 枚 = `zE50lk_r3..r8`**
  （**12-23 下午更正**：其中 `r8` 已被新加的硬门 D 判为**假锁频轮**（自述 `lgc1980`、实测均值 2385MHz） ⇒ 该臂目前**没有一枚**过硬门，详见下面「硬门 D」小节）；
  `zE50lk_r2` 早于取证改造 ⇒ `aff=未记`，只作口径/形状参考，**不计进那 6 枚**。
  **待办**：这 6 枚要全部过硬门才谈交付；换档拍板时必须同时决定"交付口径是否改成锁频"——
  若改，K=49 那 10 轮 boost 记录也需同口径重验，**这条先问用户，不擅自换口径**。
* **下行 PDSCH 的"单槽孤立尖刺" = 新账（12-23 算出来的，K=50 稳定性真正的靶子在这里）**：
  E 臂 9 轮 K=50（同 so/bench/cfg/卡）**轮均耗时只差 2.0µs（sd 0.68）**，但**轮内 max 差 15.4µs**；
  掉到 15µs 门限以下的两枚（`zE_r6` +5.3 / `zE_r8` +10.5）都是**某一根 slot 单独翘起 +11~+13µs**，
  不是整轮变慢（对照：A 臂轮均慢 ~10µs 而 max 稳在 366~370 ⇒ 那才是"结构性不足"的样子）。
  环境负载解释力弱（轮均耗时 vs 该轮 load5 均值 `r=+0.27`，n=9）⇒ 不能整笔推给共享机。
  **证据缺口**：全部容量档案只有 28 个 per-slot 数，**没有 per-kernel**（`op_k*.sqlite` 随 `.12` 下线，
  跑分壳也没开 `export_sqlite`）⇒ 已备好诊断轮（`.31:tools/prof_k50_1223.sh`：同一颗 bench、同一套库、
  argv 从真轮子 `/proc/<pid>/cmdline` 原样抄，只缩 `-w`，走 `/usr/local/cuda-13.0/bin/nsys`
  `--cuda-graph-trace=node --export=sqlite`；目录里落 `DIAGNOSTIC_DO_NOT_SCORE.txt`，**带 nsys 的墙钟不参与任何记账**）
  与摊账工具（`.31:tools/kprof_top_1223.py`，已用合成档案自检）。
  **尾巴有位置（12-23 07:35 追加；07:45 勘误——位次标签原先写错，见下面两条 ⚠）**：把 E 臂 9 轮的
  28 根 PDSCH 样本按**帧内位次**对齐（样本号 = 帧×7 + 帧内第 j 根 DL），**翘的是帧内第 4 根 DL（j3 = slot5）**：

  | 帧内第 j 根 DL | min | med | max | span | 余量@max |
  |---|---|---|---|---|---|
  | j0（slot2，UL 段后第 1 根） | 333.8 | 335.9 | 343.0 | 9.2 | +32.0 |
  | j1（slot3） | 331.8 | 333.8 | 342.0 | 10.2 | +33.0 |
  | j2（slot4） | 344.1 | 348.7 | 358.4 | 14.3 | +16.6 |
  | **j3（slot5）** | **346.1** | **351.7** | **369.7** | **23.5** | **+5.3** |
  | j4（slot6） | 336.9 | 343.0 | 353.3 | 16.4 | +21.7 |
  | j5（slot7） | 348.2 | 350.2 | 358.4 | 10.2 | +16.6 |
  | j6（slot8，DL 段末） | 327.7 | 329.2 | 341.0 | 13.3 | +34.0 |

  **9 轮里 6 轮的"全轮最惨"落在 j3**（j2 两次、j5 一次），两枚掉到 15µs 线以下的轮（+5.3 / +10.5）
  **翘的都是 j3**；帧间漂移查过（4 帧 med 342.0/343.0/344.1/345.1）⇒ 不是"某一帧整体被拖慢"，是**位置**。
  ⚠ **勘误一：位次标签与"UL 交接税"假设作废**。上一版按 CMCC 图案 `DDDSUUDDDD` 想当然，把最贵的位次标成
  "UL 之后第一根 DL"。实读跑分真正加载的 `vectors-50.yaml`，`slots:` 是
  **slot0=PUSCH+PRACH / slot1=PUSCH / slot2..8=PDSCH（7 根）/ slot9=空**（即 `UUDDDDDDDS`，
  与 CMCC 图案只差一个**循环移位**，不改变被测内容）⇒ **j3 是 DL 连续段的中段，不是 UL 后第一根；
  j0 才是 UL 后第一根，而它恰是最便宜的三根之一（med 335.9）**。"UL→DL 交接税"被自己的数据推翻，
  **不要再照它开刀**。
  ⚠ **勘误二：上一版"该位置 TBS/RB 本来就大（结构性配置）"这条退路也已排除**。实读 `vectors-50.yaml`：
  **7 根 DL 槽加载的是同一个向量文件** `PEAK54_REF_DL_PDSCH_gNB_CUPHY_s0p0.h5`（各 50 小区；UL 槽同理）
  ⇒ **每根 DL 槽的 workload 逐字节相同** ⇒ 位次之间 med 差 **22.5µs**、max 差 **28.7µs**
  **不可能来自配置或算力，只能来自调度 / 资源争用 / 流水线相位**。
  ⇒ 靶子从"全线提速 20µs/槽"**收窄为"消除 j3 上那 ~22µs 的排程差"**——同一份 workload，
  把最贵位次拉到最便宜位次的水平，就是白捡的结构性余量。
  待验证线索：PUSCH 的 med ≈1200µs **大于 1ms 槽宽** ⇒ UL 工作必然跨槽溢出进 DL 段；这与
  "j2/j3/j5 贵、j0/j1/j6 便宜"的形状相符，但**尚未证实**。
  ⇒ **诊断轮的窗口要覆盖整段 DL 连续段 j0..j6**（不是只盯交接那根）：workload 相同 ⇒
  j3 与 j0/j6 的 per-kernel 差值**逐字就是争用**，无需再猜配置。工具 `opt/scripts/pdsch_slot_position.py`
  （同步一份 `.31:tools/`；`--runs` 选轮次，`--budget` 是 CMCC 配置里的预算，**不要为了出数去改它**；
  已在 `.31` 用 9 轮档案复现上表，空档案目录会 rc=1 拒绝出空表）。
  **靶子（12-23 08:00 用 11 轮 44 样本/位次 收窄）**：贵的**不是"某一根"**，而是 **DL 连续段中间三根
  {j2,j3,j5}** 系统性贵过两端 {j0,j1,j6}：med **349.2 / 350.2 / 351.7** vs **335.9 / 333.8 / 328.7**
  （j4 居中 343.0）⇒ **组间差 ~15~18µs**。这个形状**跨两种跑分壳都复现**（E 臂 9 轮 + 仓库壳 2 轮同表），
  所以它不是壳的产物；但"三根里哪根最惨"**随轮漂移**（E 臂 6 轮点 j3，仓库壳 r1 点 j5、b 枚点 j3）
  ⇒ 别把刀法绑死在某一个 slot 号上。j3 额外的一件事是**尾部最肥**（max 369.7，比次高的 358.4 还高 11µs）。
  ⇒ 要买的就是这 **~15~18µs**（对齐 358→≤338 那个目标）：把中间三根拉平到两端水平即达标，不必全线提速。
  ⚠ **上面这张 11 轮合并表的成立条件（08:05 现查，别当"同一 cfg"糊过去）**：
  两臂的 `.so` 与 bench **确实同枚**（`639ca66a`/`e5db91ea`/bench `82f41c66`，档案里逐条核过），
  但两份 yaml **不等价**：`check_yaml_equiv` rc=1，差 3 项，全是**环境字段**
  （`gpu` 板上=7/仓库=4、`numa` 板上=5/仓库=4、`testbench_folder` 各指一处）；
  **用例表本体相同**（`inline_config_obj`/`inline_uc_obj` 一致 ⇒ 信道/TBS/RB/槽图案逐字段同）。
  实测那几轮跑在同一卡同一 NUMA 是**靠壳显式传 `--gpu 4 --numa 4 --cuphy bench_clone`** 兜住的
  （卡这一维另有 `gpu_guard` 实测 uuid 兜底），**不是 yaml 保证的** ⇒ 本表只作"位次形状"对照，
  不作跨臂余量互引（跨臂余量互引仍走 `cross_shell_check.py` 那套）。
  **隐患记一笔**：板上那份 yaml 自带 `gpu: 7`、`numa: 5`——任何忘了传 `--gpu/--numa` 的壳会**静默换口径**
  而 `gpu_guard` 只兜得住卡、兜不住 NUMA。后续加硬门：从档案里核**实际生效**的 gpu/numa，别信 yaml 默认值。
  **诊断工具已校准（12-23 07:55）**：`opt/scripts/kprof_slot_position.py`——吃 nsys sqlite，用
  **pacing kernel 当槽时钟**切槽（`delay_ns_wait_until` 每槽恰好一次；按绝对时间切会被 pacing 漂移糊掉，
  这是在 K=12 稳态轨迹上踩出来的），再按帧内位次摊 `wall / own / foreign / ov(被外来链压住) / late(首 kernel 迟到)`。
  **阴性对照**（K=12 稳态 20 帧，12-17 采的旧轨迹；档案 131MB **未入库**，跑法见本 commit message）：7 个 DL 位次 wall 125.4~136.7µs
  ⇒ 位次差只有 **11.3µs**，per-kernel 位次差 **≤1.7µs**，`ov`≈0（只有 1 个位次 13.9µs）——
  即**低负载下这张表本来就该是平的**。所以 K=50 轨迹里若 j3 的 per-kernel 时长翘起 ⇒ 是真争用；
  若时长平、只有 `late`/`ov` 涨 ⇒ 是排队/抢占，刀要下在调度不在 kernel。
  ⚠ 修掉本工具自身一个 bug：`wall` 曾把 `(start,end)` 解包反了（`for e, _ in own` 里的 `e` 是 start），
  算成"首末起跑点之差"⇒ 出现过 `own > wall` 的假账。**未污染任何已入库数字**（容量数来自 `result.json`，
  `kprof_top_1223.py` 不算跨度）。自查口诀：**并集必 ≤ 跨度**，见到 `own > wall` 就是这段坏了。
  ⚠ 已判死不开二价：green-context 分区（UL −220µs 但 DL ×2.6）、`cp.async` 预取（UL −26~−66µs 但 PDSCH 破线）、
  opt1222-MERGE。任何改动仍须过**位级 golden（bit-exact）→ 同臂 ≥6 轮 → 跨壳**。
* **`K=51` = 上限探针，不是交付档**（12-23 01:14 排到链尾，`zK51_r1..r2`）：同一份 K=50 冻结 yaml、
  同一支壳、同一道开门，只把 `--start/--cap` 推到 51。要证的是报告里那句**外推**——
  每小区斜率 PUSCH1 最陡（约 +49µs/小区）而 K=50 时它只剩 +26~+35µs ⇒ **K=51 应先断 PUSCH1**（不是 PDSCH）。
  跑不出来（SDK 造不出 51 小区的 sweep）也算答案，但要如实写成"造不出"而不是"超预算"。
* **`per-kernel` 轨迹在 `.31` 上取不到（12-23 连撞四枚，四种组合全空 ⇒ 别再盲试 nsys）**：
  为了把"下行 PDSCH 尾部那 ~16µs"落到 kernel 头上，今天用 `opt/scripts/prof_priv_1223.sh`
  （板上逐字原件 `.31:tools/prof_priv_1223.sh`；诊断轮，目录里 `DIAGNOSTIC_DO_NOT_SCORE.txt`，不进任何记账）
  连采四枚，**全部拿不到 CUPTI 的 kernel activity**：

  | 诊断轮 | 组合 | 结果 |
  |---|---|---|
  | `prof_k50_r2` | 普通用户，`-K 1 --G`（交付口径），30min | `CUPTI_ACTIVITY_KIND_KERNEL` 只有 **552 条**、时长中位 **51ms**（整图折叠）；`kprof_slot_position.py` 直接"没切出任何 DL 槽" |
  | `profng_r1` | 普通用户，`-K 0 --G`（关图） | **整张 KERNEL 表不存在**，只剩 23 条 RUNTIME（全是 init） |
  | `profpriv_r1` | **`sudo -E`**，`-K 1 --G` | 同样只有 23 条 RUNTIME ⇒ **不是权限** |
  | `profsig_r1` | 普通用户，交付 argv，`timeout -s INT`（nsys 优雅收尾） | 还是 23 条 RUNTIME ⇒ **不是被 SIGTERM 打断丢缓冲** |
  | `profnogc_r1` | 普通用户，**删掉 `--G`** | 23 条 RUNTIME，且 bench 自己塌成 `nTBs=1`（日志 `prepare_crc_buffers … was 157x1`）⇒ **`--G` 不能凭删**：删了它连"50 小区"这个负载都不成立 |

  **两条排除性证据**（免得下次又走回头路）：
  ① `/proc/driver/nvidia/params` 里 `RmProfilingAdminOnly: 1`，但普通上下文的 trivial kernel
  在**普通用户和 sudo 下都收到 50/50 条** ⇒ 权限不是拦路石；
  ② `.12` 时代留下的 `cmcc_k12_streams.sqlite` / `op_k24.sqlite` 里
  `TARGET_INFO_CUDA_CONTEXT_INFO.isGreenContext = 1` 的上下文**照样有 kernel 记录**（2255 / 819 条），
  而且 kernel 挂在**子进程** pid 上（父 4142177 / 子 4142287）⇒ 绿上下文本身也不是拦路石。
  ⇒ 剩下两个候选根因**未定**：`nsys 2025.3.2 + 驱动 580.65.06` 对"绿上下文/子进程注入"的回归
  （老轨迹出自 `.12` 上另一版 nsys，取样脚本 `cmcc_nsys.sh` 已随 `.12` 下线，配方没带回来），
  或 `.31` 上 bench 的 worker 起法与 `.12` 不同。**要换路子，别再换 nsys 参数。**
  ⇒ **不依赖 CUPTI 的归因方案**（下一步走这条）：用 `measure.py` 自带的通道开关做**通道隔离对拍**
  （`--no_pusch` / `--prach_isolate` 一类），量"邻居在场时 DL 尾部贵多少"，用 28 根 per-slot 墙钟就够；
  这类轮同样是**诊断口径**（配置不等于 CMCC 冻结 yaml），**不进 `--need` 记账**。
* **顺带把两台机器的频率取证工具收进仓库**（之前只在板上，第三方 clone 不到）：
  `opt/scripts/clocklog31.sh`（15s 一采的 SM 时钟流水 → `runs31/clocks/gpuN.csv`，只读查询、单实例 flock）+
  `opt/scripts/clock_window_1223.py`（把某一轮的起跑~收摊窗口对到时钟流水上，算那一轮**实测跑在什么频率**）。
  ⚠ `gpu_watch.txt` **只有 `pid, GPU-uuid, 显存MiB`，不含频率**，别拿它自证锁频。
  12-23 用它俩钉死了口径：锁频臂 `zE50lk_r2`/`zE50lk_r3` **min=avg=max=1980MHz、0/113 与 0/114 采样下沉**，
  boost 臂同一份流水上 `zE_r9`/`zE_r10`/`cloneRepo_k50b_r1` 都是 **avg 2520、仅 1/107~1/110 采样下沉**
  ⇒ **时钟比按 2520/1980 = 1.2727 算**（这条比值是"劣化 100% 来自频率"结论的分母，两臂现在都是**测量值**）。
  ⚠ 同一份 csv 只有今天 04:00 之后的区间，`cloneRepo_k49_r1` 那种跑在昨天窗口里的轮
  今天**无从复测**（旧文档里 `avg 2510 / min 1455` 出自当天的实时读数，不是这份流水）——
  别把"这轮没被复测"说成"这轮口径有问题"。
* **自述 ≠ 实测：核账工具**（12-23 补）。`score_run.py` 的 `clock=` 标签读的是档案**自述**
  （锁频壳写的 `CLOCK_LOCK_NOTE.txt`，或 run.log 的 `[gpu-config] apply=…`），而"同一指纹凑 N 轮"
  这条硬门的实质是**同一物理条件凑 N 轮**——自述一致而实测被还原/被降频时，评分器照样会并组。
  ⇒ `opt/scripts/clock_audit_1223.py`：拿 `clocklog31.sh` 的实测流水逐枚核
  （自述 `lgcN` 要求实测均值贴在 N，容差默认 1%；自述 `boost` 要求实测均值 ≥ 峰值 97%），
  判定分 `OK / MISMATCH / NOCOVER / UNKNOWN`：
  - `MISMATCH` 计失败（退出码 1）；`NOCOVER` 默认**不**计失败（时钟流水 12-23 才起，
    更早的 33 枚档案没有实测列属于**缺仪器**，不是档案造假；要按硬门算就加 `--require-cover`）；
  - `UNKNOWN` = 档案压根没自述口径 ⇒ 只报实测值，**不参与同臂主张**。
  自检 `opt/scripts/selftest_clock_audit.py` 8/8（合成时钟流水 + 合成档案，**非 GPU 实测**）；
  其中 `t_boost_dropped` 专门钉"自述 boost、实测落在 1980 段"这个最坏方向。
  `clock_window_1223.py` 的窗口来源顺序同步修正：`CLOCK_LOCK_NOTE.txt` →
  `repo_provenance.txt` → `.stamp` mtime → 目录最旧 mtime（拷过的档案 mtime 全变拷贝时刻，
  会落回 `NOCOVER`，宁可承认取不到也不拿假窗口去量时钟）。
* **`utilization.gpu` / `power.draw` 在这台机器上不能当"有没有在算"的判据**（12-23 实测）：
  `clocklog31.sh` 在 K=50 容量轮**满载运行期间**采到 `util=0%`（整小时峰值也只有 72%）、
  `power≈69~88W`（上限 350W），boost 臂与锁频臂一样低，锁频臂甚至与空载读数无法区分
  （aarch64 + 580.65.06 驱动上这俩对这种短核/图回放负载不敏感）。
  ⇒ 判断"这一枚到底在不在算"，用 **`ps` 里 bench 命令行 + `run.log` 是否在推进 + `nvidia-smi` 的显存占用**
  （容量轮 ~18GB），不要拿 util/power 说事；时钟列（`clocks.sm`）是唯一可信的那一维。
* **板上 `tools/` 不是 `opt/scripts/` 的镜像 —— 只有"判分/取证链"必须两处一字不差**（12-23 全量核过）：
  逐枚 md5 对账后，板上 `tools/` 与仓库 `opt/scripts/` **一致**的是
  `score_run.py` / `cross_shell_check.py` / `selftest_score_run.py` / `clock_audit_1223.py` /
  `clock_window_1223.py` / `clocklog31.sh` / `kprof_slot_position.py` / `pdsch_slot_position.py` /
  `check_yaml_equiv.py` / `prof_priv_1223.sh` / `probe1980_1223.sh`（`1e8237b5`）/
  `ncu_ul_1223.sh` / `ncu_both_1223.sh`（两棒：UL + **DL**）/ `ncu_sol_1223.py` / `selftest_ncu_sol.py` / `check_golden_run.py`（硬门 E 判分器）/ `selftest_check_golden_run.py` / `goldlk_1223.sh` / `dlarm1980_1223.sh`；
  **12-23 16:2x 新加长链依赖**：`clock_guard_1223.sh`（时钟守卫，六枚编排脚本 source 它 ⇒ **板上缺它整条链 `exit 7`**）
  + `selftest_clock_guard_1223.sh`；这一批**仓库已进、板上未更**（不覆盖运行中的脚本），收摊后补 scp。**仓库独有**（构建与仓库侧自检，板上用不到）：
  `build_repro.sh` / `configure_repro.sh` / `check_env.sh` / `check_doc_refs.py` / `rdeb.sh` / `mk_allreg126.sh` /
  `run_cmcc_bench.sh`（板上跑的是 `run31.sh`）；**改名对应**：仓库 `lockrun_freq_locked.sh` == 板上 `lockrun_1223.sh`
  （`f95a88e0`，故意保留两个名字：仓库里用语义名，板上历史脚本名不动以免打断正在跑的队列）。
  抓到并已修的一次真实漂移：板上 `selftest_score_run.py` 停在 12-23 06:15 的旧版（252 行 vs 仓库 316 行，
  少的是亲和性用例）⇒ 若照旧在板上跑，得到的"N/N 通过"**不是仓库那一版的自检**。
  同步后板上同样通过（12-23 下午判分器又长了一次，两处现均为 **48/48**）。⇒ **以后引用"N/N 自检通过"必须写明是在哪份文件上跑的**；
  判分器本体两处一致，所以既有记账（含锁频臂 `clock=lgc1980 aff=numa4/4` 的识别）不受那次漂移影响。

## 同卡互斥锁的 fd 继承泄漏：真实丢掉两枚跑次与修法（12-23 12:45 UTC）

**现象**：锁频容量臂 `zE50lk_r6`、`zE50lk_r7` 在 12:44:52~58 以 `rc=4` 秒退，只留下空目录（`rc=4` 的含义正是
"抢不到 flock ⇒ 宁等不测脏数"）。r8 侥幸抢到。前两枚不是性能失败，是**编排自相残杀**。

**根因**：`lockrun_freq_locked.sh`（板上名 `lockrun_1223.sh`）用
`exec 8>/tmp/gpu$ID.flock; flock -n 8` 占卡，之后 fork 了一个亲和性采样器 `( for …; do sleep 20; done ) &`。
采样器**继承 fd 8**，而 fd 8 就是锁本身。收尾时 `kill "$AFF_SAMPLER"` 只杀得到子壳，
杀不到正在 `sleep` 的孙进程 ⇒ 上一枚已经"退出"，锁仍被孙进程握着 ~20s ⇒ 下一枚 `flock -n` 必然拿不到。

**修法**（已入 `opt/scripts/lockrun_freq_locked.sh`）：采样器 fork 后第一件事 `exec 8>&- 9>&-`，
再加 `pkill -P` 收孙进程。对照自检 `opt/scripts/selftest_lock_fd.sh`（本地 bash，不占板）**3/3 PASS**，
其中用例 1 用旧写法**能复现**"退出后立刻抢锁失败"，用例 2/3 证明新写法立刻可抢。

**三条运维口径（这次换来的）**：
1. **判锁唯一可信口径**是独立进程 `flock -n /tmp/gpu4.flock -c true`；**不要看 `pgrep`**——
   握着锁的可以是任何一个继承了 fd 的无关常驻进程，pgrep 看不见。
2. 持锁期间启动的任何后台/监视/探针脚本**必须** `setsid … < /dev/null >log 2>&1 8>&- 9>&-`；
   否则它把锁一起带走几小时（本次差点把整条链锁死）。
   顺带：ssh 里用 `nohup … &` 起后台会让 ssh 挂住（管道被子进程持有），也是同一个 fd 问题。
3. `lkqueue2_1223.sh`（v2）的两条兜底保留：起跑前 `wait_lock 90` 等锁**真的**沉降，`rc=4` 退避重试 3 次。

## 越权改时钟：把别人那一枚的**频率口径**悄悄换掉（12-23 16:2x UTC，守卫已前置）

**现象**：锁频容量臂 `zE50lk_r8`（12:45:23→13:21:34）自述 `clock=lgc1980`，但它的数一看就是 boost 档
（`PUSCH1` med 1192.9 / max 1210.4、`PDSCH` med 343.0 —— 与 boost 十轮的 1188~1213 / 342~346 同带，
而同期四枚真锁频轮是 1523~1534 / 426.0）。用判分器复核：

```
$ python3 tools/score_run.py runs31/zE50lk_r8
zE50lk_r8  FAIL …  ⇒ 时钟自述与实测不符 ⇒ 这一枚不属于它自述的那个口径：
                      实测 SM 1980~2520 均值 2385MHz（112 采样）vs 自述 lgc1980 — 偏 20.5%
```

**根因**（与上一节的 fd 泄漏是**同源不同病**）：`lockrun_1223.sh` 握 `flock` 只保证"同一时刻只有一枚在跑"，
**没有任何人保护时钟不被场外的第三方改**。而编排脚本（`probe1980` / `lkqueue` / `lkqueue2` / `lkfinal*` / `ncu_ul`）
习惯在**开局**和**退出 trap** 里无条件 `nvidia-smi -rgc`——`probe1980` 那一条还特意放在 `wait_lock` **之前**。
只要有一条链在另一条链的**轮中间**启动/退出，就把对方那一枚从 `lgc1980` 打成 boost：
档案里的自述字段不变、`CLOCK_LOCK_NOTE.txt` 照写"锁频生效"，只有事后对流水才看得出来。

**铁证（谁在 12:54 动的手）**：`runs31/k43probe_1223.log` 第二行就是
`12:54:43 trap 还原 clocks.sm=2520MHz` —— 那颗"K=43 探针监视器"12:30:24 起跑、12:54:43 退出，
退出 trap 无条件 `-rgc`；而 r8 的时间窗是 **12:45:23 → 13:21:34**。
把 r8 的 `gpu_watch` 按分钟切开正对得上：12:45~12:54 是 1980，之后一路 2520 ⇒ 整轮均值 2385MHz。
（同一条 trap 的形状在 `lkfinal_1223.sh:12`、`lkqueue_1223.sh:13`、`probe1980_1223.sh:26` 里各有一份，
所以这次不是"某个脚本写错了"，是**这一类动作缺一道门**。）

**已经起的作用与没起的作用**：硬门 D 把它判成 FAIL（没混进交付臂，也没人能拿它当 K=50 过的证据）——
但那是**事后**，36 分钟板窗已经烧掉。

**修法（前置守卫）**：新增 `opt/scripts/clock_guard_1223.sh`，定义 `nv_clock()`：
**先用独立进程 `flock -n $LOCKF -c true` 探卡，探不到空闲就拒绝改时钟**（`rc=9`）并打印
`[clock-guard] GPU#N 正被别的测试链占着 ⇒ 本次不动时钟`；调用方没定义 `nv()` ⇒ `rc=8`；
守卫文件缺失 ⇒ 六枚编排脚本一律 **`exit 7`**（宁停不脏，绝不静默退回裸调用）。
六枚脚本里所有 `nv -i "$GPU_ID" -rgc` / `-lgc` 已换成 `nv_clock …`（含 trap 里那条）。
**`lockrun_1223.sh` 故意不套守卫**：它自己就握着 flock，改时钟天然独占。

自检 `opt/scripts/selftest_clock_guard_1223.sh`（纯本地 bash，不占板）**5/5 PASS**：
①空闲态逐字放行；②被占态一次 `nv()` 都不调（复现并封死该机理）；③缺 `nv()` 明确 rc=8；
④**静态扫六枚脚本**：必须 source 守卫 + 不留裸 `nv -i … -rgc/-lgc` + 带 `exit 7` 兜底（防以后有人改回去）；
⑤把六枚脚本的**本体**截到 source 行去跑（守卫文件不在位）⇒ 六枚都 `rc=7`。

⚠ **本轮未上板**：板上探针与三棒 watcher 正在跑，按纪律不许覆盖运行中的脚本本体
（`scp` 是 `O_TRUNC` 原地写，bash 分块读）。⇒ 板上 `tools/` 这一版仍是旧的，
**等本轮链收摊后**把 `clock_guard_1223.sh` + 六枚脚本 + 自检一起 scp 并核 md5，再跑一次自检。

**同源但故意不改的一处**：`run31.sh` 里那颗 `gpu_watch` 采样器（`( for i in $(seq 1 1440); do sleep 5; … ) &`）
有完全相同的 fd 继承。**本轮不动它**：`run31.sh` 的 md5 是 `harness_provenance.txt` 里"同臂"的分组依据，
改了会把已经跑完的轮次和后补的轮次拆成两组，直接毁掉 `--need 6` 的可比性——比它造成的 5s 锁余温严重得多。
5s 余温已由 v2 的 `wait_lock 90` 吸收。**等这一臂归档之后再改**（届时要同时重跑分组对账）。

**顺带修掉的两处会静默出假数的地方**（都在补跑链上，之前没被任何自检覆盖）：
- `lkqueue2_1223.sh` 从 tag 猜 K 的正则是 `.*K([0-9]{2}).*`，而 `zE50lk_r6` 这类 tag 里**没有大写 K** ⇒ 永远走
  `K=50` 缺省，且调用处把 K 硬编码成 `50`。今天补的都是 `zE50lk_*`（结果碰巧正确），但一旦把 K43 探针交给 v2
  就会**静默跑成 K50**。已改成从 `^zE<NN>` 解析，解析不出直接拒跑，调用处传 `"$K"`。
- `lkfinal_1223.sh` 的探针收摊行写的是 `rc=$@`（脚本参数，此处为空）⇒ 档案里永远看不到探针退出码。已改为 `RC43=$?`。

## 独立重算核对：把 boost 口径 K=50 的 12 枚档案一次判完（12-23 13:3x UTC）

**做法**（第三方可原样复算）：把 `runs31/` 里 boost 口径 K=50 的**全部 12 枚**档案拷到干净目录，
用**仓库里的**判分器一次判：`python3 opt/scripts/score_run.py --need 6 <12 个目录>`
（不是板上 `tools/` 那份——两处已核 md5 一致，但引用时必须写明用的哪一份）。

**结果与本文档已登记的账逐条吻合**，没有出现新的 PASS，也没有翻案：
| 指纹组（只差 harness 壳） | 判定 | 最差余量 |
|---|---|---|
| 自研壳 `harness=md5:10c6e315`，`cfg=raw:109695bd` | **6 PASS / 9 枚** | +16.6×4、+17.6×2 |
| 同上组内的 `zE_r6` | FAIL | **+5.3µs**（过线但余量不足） |
| 同上组内的 `zE_r8`、`zE_r9` | **NA**（`cfg_provenance.txt`/`harness_md5=` 没归档） | r8 实测 +10.5、r9 +20.7 |
| **裸 clone + 仓库壳 `harness=git:a9341d1`** | **2 PASS**（`cloneRepo_k50_r1`、`cloneRepo_k50b_r1`） | +18.7、+18.6µs |
| 新自研壳 `harness=md5:23eb6347` | 1 PASS（`zE_r10`） | +17.6µs |

**这次重算真正值得记的一条口径细节**：`zE_r8` 的实测最差余量是 **+10.5µs，低于 15µs 交付门**，
但它同时缺配置/壳身份归档 ⇒ 判分器按**硬门 C-2/C-3 先判 NA**，于是它**不进 FAIL 的分子也不进分母**。
这不是 bug（身份不明的轮本来不许参与计数），但**读表的人容易把"6 PASS / 7 轮"读成"这一组没有低于门的轮"**——
实际上这一组低于 15µs 的是**两枚**（`zE_r6` +5.3、`zE_r8` +10.5），另一枚只是被 NA 规则挡住了。
⇒ 对外说"K=50 有 2 枚低于余量门"是对的；说"6/7 所以只有一枚不够"是**读表读丢了**。

**顺带确认的两件事**：① 裸 clone 自产二进制的 K=50 容量**确实过门**（两枚分别 +18.7/+18.6µs，
守卫 `on_target=35 other=[]`），与 `zE_r10` 自研壳轮 `|差| ≤ 3µs` ⇒ 跨壳一致成立；
② 同 lineage 的 K=49 容量档 `cloneRepo_k49_r1` 判 **PASS（最差余量 +40.8µs）**，
即"从 fork 的 `opt/cmcc-l20` clone→编译→复现"这条在 K=49 和 K=50 两档都有容量级档案可查。
**注意**：仓库壳那组只有 **2 枚**，`--need 6` 在该组不成立——跨壳组的意义是"两组结果一致"，
不是把两组并成一组凑 6；比的是两组的 `so/bench/K/cfg` 是否一致（此处一致）。

## 跑分工装的正本在哪：板 `.31:~/wzong/workspace/airan/tools/` ↔ 仓 `opt/scripts|opt/tools/`（12-25 逐件 md5 对账）

**为什么单独写这一节**：判分器（`score_run.py`）和跑分壳（`run31.sh`）早就在仓里了，但**起轮、锁频、
出货件自检、诊断轮**那一层一直只有两处副本 —— 板端 `tools/` 和 gitlab 的 `airan/evidence/patches_mig31/` 归档。
于是"从 `opt/cmcc-l20` clone 下来就能复现"这句话在工装层是断的：拿到 repo 的人看得见门，看不见门前面的东西。
`6c2aad1` 把 15 件补齐后，需要一份**逐件对过 md5** 的映射，否则下一个接手的人不知道哪一份算数。

**对账命令**（第三方可原样复算，只读，不占 GPU）：

```bash
ssh -o BatchMode=yes ft@10.9.11.31 'cd ~/wzong/workspace/airan/tools && md5sum *' | sort > /tmp/board.md5
cd <repo> && for f in $(git ls-files opt/scripts opt/tools); do printf "%s  %s\n" "$(md5sum "$f"|cut -d" " -f1)" "$(basename $f)"; done | sort > /tmp/repo.md5
join -j 1 <(sort -k2 /tmp/repo.md5) <(sort -k2 /tmp/board.md5) | awk '$2!=$3{print "DIFF", $1}'   # 空 = 两边完全一致
```

**12-25 08:5x UTC 实测（本轮同步之后）**：板上 163 件 / 仓内 125 件 ⇒ 逐字节同 **80**、
两边都有但版本不同 **1**（`ncu_gate_1224.py`，见下面第 2 条）、仅仓内有 **44**
（离线等价证明、SASS 统计、各候选的 micro 件、各类 `selftest_*`）、仅板上有 **82**
（20 件换代快照 + 62 件一次性脚本，见第 3 条）。
同步之前是：板 159 / 同 73 / 不一致 8 ⇒ 本轮把其中 7 件对齐了仓内（见第 2 条末），留 1 件**故意不对齐**。

**口径三条**：

1. **判分与出货链以仓内为准**，板上副本必须与仓内 md5 一致：`score_run.py`、`run31.sh`、
   `check_golden_run.py`、`lockrun_1223.sh`、`lkqueue2_1223.sh`、`capgate_1223.sh`、`report31.py`、
   `check_ship31.sh` + `ship_manifest_k50E.txt`。每次换代都要 scp 下去再核 md5（`23eb6347`→`35c1b051` 那次就是这么做的），
   并且要预登记"新壳的轮自成一档"，不许与旧壳轮凑 `--need 6`。
2. **对账抓出 8 件"两边都有但不一致"，全是板上落后**（行数 仓内/板上：`crcseg_hostcheck.py` 322/251、
   `ncu_gate_1224.py` 629/543、`sassmulti.py` 71/33、`selftest_score_run.py` 405/316、
   `selftest_pdsch_gain_1224.sh` 82/52 是仓内为超集；`prof39lk_1223.sh` 122/122、
   `prof50lk_1224.sh` 132/132、`ncu_both_1223.sh` 111/111 等长但内容不同）。
   其中两件的差异**不是无害措辞**：`prof39lk_1223.sh` / `prof50lk_1224.sh` 会往诊断档案的
   `CLOCK_LOCK_NOTE.txt` 里写 `freq_source=…（CMCC 测试配置自身要求）`，而 1980 只是上游参考模板的继承值
   （`10f6d03` 已把这套错误溯源从文档里删干净）⇒ 板上不同步，新出的诊断档案就会继续生产这句错话。
   **处置**：7 件已 scp 对齐（上述两件 + `ncu_both_1223.sh` 的 `SKIP` 透传 +
   `crcseg_hostcheck.py`/`sassmulti.py`/`selftest_pdsch_gain_1224.sh`/`selftest_score_run.py`，
   后四件同步前先落 `*.pre_forksync_1225` 快照），md5 已逐件核过与仓内一致。
   当时场上只有 `k51chain`/`run31.sh` 在跑，这些件没有被任何进程持有 ⇒ 不碰在跑轮次。
   **唯独 `ncu_gate_1224.py` 故意留在板上的旧版**（板 `075cbd3a` / 仓 `52a17266`）：板那份的 md5 已被
   `runs31/ncu_dl_c4onf13`、`ncu_tb_c12s8`、`ncu_tb_c12s16` 三份 `GATE_VERDICT` 点名 ⇒ 它是那些判死结论的
   **身份件**，和跑分壳同一性质，原地覆盖会让"当时用哪一版门判的"这条链断掉。
   要换代请另存新文件名 + 在档案里预登记，别覆盖已被 verdict 引用的那一版；
   下次跑 NCU 归因时若被旧门的 G3 卡住（候选本意就是改分块的情形），先按 `ed5234c` 的口径看是不是版本问题。
3. **板上多出来的 82 件故意不入库**，分两类，各有理由：
   - **20 件换代快照**（`run31.sh.bak_md5_23eb6347_1225`、`run31.sh.pre_prov_1223`、`score_run.py.pre_cfgeff_1223`、
     `lkqueue2_1223.sh.pre_libdir_1223`、`prof39lk_1223.sh.pre_w_1223` 等）：它们是"壳换代/门换代"的**证据链**本身，
     档案里那句 `harness_md5=…` 要靠它们解释当时改了什么。留在板上，别删；但它们是快照不是可执行正本，不入库。
   - **62 件一次性起轮与取证脚本**（`kick{,2..5}_1224.sh`、`capq1222{,e,f,g}.sh`、`e6_start_1223.sh`、
     `k43probe_1223.sh`、`mk_prio*.py`、`pdsch_tail*_1223.py`、`probe1222.sh` 等）：绑死当天的 pid / tag / 目录，
     重放价值低于噪声。要重跑请读同族的仓内脚本（`lkqueue2`+`lockrun`+`capgate` 这一组能覆盖绝大部分），
     别照抄快照。其中 `capq*` / `measure_nolock.py` / `prio_report.py` 等已在 gitlab `airan/evidence/patches_mig31/` 有档案副本，
     见该仓 `airan/evidence/patches_INDEX.md`。

**一个会误导人的退出码**：`opt/tools/crcasm_equiv_1224.py` 在本分支上跑**必 rc=6**，这不是失败——
tip 没做 OPT1224-C9 的改动，被测体就是参考实现本身，穷举必然"全等"，那种 PASS 不构成对候选的证明 ⇒ 工具当场拦下。
候选体在 `opt/cmcc-l20-c9crcasm`（叠加臂 `opt/cmcc-l20-c69`），要重跑这项位级证明先 checkout 那一支。

## 独立重算核对（二）：K=50 交付证据在仓 tip 上过一遍**全强度**四道硬门（12-25 08:5x UTC，0 板窗）

12-23 那次重算用的是**当时**的判分器（硬门 A/B 之后才上线，硬门 D 更没有）。这次是把 F13 交付臂的
K=50 全部档案拿到 `.30`、用 tip `1cab925` 的判分器、**四道硬门全开**重判一遍。

**取档案的坑（这条决定了结论强度）**：必须 **`scp -p`**（保留 mtime）。
`clock_window_1223.window()` 的老档案兜底是"目录最旧 mtime ≈ 开跑时刻、`summary.txt` mtime ≈ 收摊时刻"，
不带 `-p` 拷 ⇒ 所有 mtime 变成拷贝时刻 ⇒ `st==en` ⇒ 报 `取不到窗口`，硬门 D **静默退化成 NOCOVER**
（只是 NOTE，不判 FAIL ⇒ 很容易在"6/6 PASS"里没发现自己其实没审时钟）。
正确取法与判法：

```bash
mkdir -p ~/wzong/workspace/airan/optwork/offline_1225c && cd $_
for d in zE50f13_b{1..6} zG50f13_g1 cloneRepo_f13_k50_r1; do
  scp -p -r ft@10.9.11.31:~/wzong/workspace/airan/runs31/$d .; done
scp -p ft@10.9.11.31:~/wzong/workspace/airan/runs31/clocks/gpu4.csv .     # 独立时钟采样流水
R=~/wzong/workspace/upstream/aerial-cuda-accelerated-ran/opt/scripts
python3 $R/score_run.py        --need 6 --clocks-csv gpu4.csv zE50f13_b{1..6}
python3 $R/check_golden_run.py         --clocks-csv gpu4.csv zG50f13_g1
python3 $R/score_run.py        --need 1 --clocks-csv gpu4.csv cloneRepo_f13_k50_r1
python3 $R/cross_shell_check.py --root . --target cloneRepo_f13_k50_r1 [--strict-loo]
```

**12-26 第三次改：硬门 ⑦ 补名单 + `--local` 也审 ⑦**（教训 ㊳）。原先 ⑦ 只对账 `ROUNDS + GOLDEN`，
且 `--local` 整维放弃 ⇒ 最需要它的跨壳那几发（手工 `scp -p` 回来再 `--local` 复算）反而没人守。现在：
名单 = `ROUNDS + GOLDEN + XSHELL + CTRL`；`--local` 在够得着板子时逐轮对账（要显式 `--no-board-check` 才降级），
够不着板子（第三方 clone 的档案 mtime 本来就塌）写"⑦未审"而不是报坏档；总判的 `✗` 分支也一并打印未审清单。
自检 `bash opt/scripts/selftest_replay_pguard_1225.sh` 从 3 例加到 6 例（全离线，含"只有跨壳轮丢 mtime 必须 rc=9"）。

**一条命令版**（12-25 已入库，别再手敲上面那串）：
`bash opt/scripts/replay_k50_audit_1225.sh`（从 .31 用 `scp -p` 取档案）或 `... --local DIR`（档案已在本地）。
它把上面四步 + 构建侧继承检查（`repro_anchor_check_1225.sh`）串起来，并且**把"时钟到底审没审"单独摘出来判**：
实测两例都在本机跑过 —— 带 `-p` 取的档案 ⇒ 五步全过、`6/6 轮的 boost 有独立采样背书`；
同一批档案不带 `-p` 再取一遍 ⇒ 第①步照样打 `PASS 6/6`，但第②步报 `只有 0/6 轮的时钟被实测审到`、整体 **rc=1**。
也就是说这个坑从此会被脚本咬住，而不是靠人逐行读输出。

**12-25 第二次改：参数化 + 两条新门 + 总判不许替跳过的那维撒谎**（tip `5d1be86`）。
新批次（棒4 F13@K=50 当前壳、棒5 叠加臂 C69@K=50）不必再手敲四道门，也不必为了跑一遍脚本去改脚本：

```bash
bash opt/scripts/replay_k50_audit_1225.sh --rounds zK50f13s_r1,...,zK50f13s_r6 --golden zG50f13_g1
bash opt/scripts/replay_k50_audit_1225.sh --rounds zK50c69_r1,...  --golden zG50c69_g1 --xshell none
```

不带参数 = 上面那批 `zE50f13_b1..b6`，行为与旧版一致（已实测无回归）。
新增两条**原来根本没审**的门，都是"位级先于性能"的机器化：

* **⑥ golden 与容量轮必须同一枚 `.so`**：比 `so_attr` 里两枚 `libcuphy*.so` 的 md5 集合。
  叠臂换的就是这两枚库，不做这条，"golden 过了"可能是在替**另一枚**库背书。
* **⑦ 档案到底带没带 `-p`**：本地 `summary.txt` mtime 与板上对账（±2s），不等直接 **rc=9**。
  原先"必须 -p"只是脚本头一句口头纪律；它失手的形状恰恰是**继续印 PASS**（见上）。

**总判改为三态**：`✗ 有步骤没过` / `△ 已审的维度全过，但未审：④跨壳 ⑤构建继承…` / `✓ 全过`。
改这条的理由：第一版参数化之后，跳过 ④⑤ 时末行仍印"✓ 全过（…跨壳留一法 + 构建继承…）"——
那正是本脚本立誓要消灭的形状。**缺维度不等于通过**，引用输出的人必须能一眼看出哪几维没碰。

**新门配了负例自检**（`opt/scripts/selftest_replay_pguard_1225.sh`，0 板窗、不碰真卡，3/3）：
一条从没 fired 过的硬门和没有硬门长得一模一样，所以⑥⑦各造一次"应该拦住"的合成档案去咬它。
写自检时立刻抓到自检自己是假的：合成档案两边 mtime 都"刚刚"，被 ±2s 容差吃掉 ⇒ **板上文件必须造旧 mtime**
（真实复算总在跑完几分钟以后，容差本身没问题）。

实测两例（都在本机、0 板窗）：**A** 参数化路径（C69@K=51 两轮 + `zG50c69_g1`，`--xshell none --build-check off`）
⇒ rc=0，⑥同库 `89e1ff7c+7206838a`、⑦一致，总判如实写"△ 未审 ④跨壳 ⑤构建继承"；
**B** 默认老批次 ⇒ 六维全审全过（6/6、时钟 6/6、golden、跨壳留一法带 [+25.8,+27.9]、构建继承、⑥`81814e3a+fb83ddf9`、⑦一致）。

> **12-28 按语（append-only，原文一字未动）**：这两例末尾那句"⑦一致"当时只审到名单第一轮——循环里的 `ssh` 没带 `-n`，
> 把喂给 `while read` 的 stdin（剩下的那份名单）整口吃掉了。12-28 用 `opt/scripts/reaudit_mtime_1228.sh` 逐轮补审过：
> **B 例的原件 8/8 全 Δ=0s**（`optwork/audit_1225_1157`：`zE50f13_b1..b6` + `zG50f13_g1` + `cloneRepo_f13_k50_r1`，
> 名单取自 `opt/scripts/replay_k50_audit_1225.sh` 的三个缺省量，逐项输出见 `patches1226/mtimeloop_1228/reaudit_default_roster.txt`）；
> **A 例同臂同 golden 的 K=51 批 7/7 全 Δ=0s**（`patches1226/c69k51_1226`）。
> 结论没变，但当时那一步的过程证据只有 1/N。机理、修法与自检见 `opt/OPTIMIZATIONS.md` §5.5.86 与 `opt/notes/lessons_1225.md` ㊴。

### 5.5.36 ⑤ 构建侧继承：12-25 从"按继承成立"升级成"在 tip 上真编一次"（0 板窗）

`repro_anchor_check_1225.sh` 审的是**代码面**（影响构建树的路径自锚点 `4333d24` 起一个字没动）。
它有三样东西看不见：**编译器版本变了 / 第三方依赖变了 / 有人改了 cmake 配方但那份 PATHS 清单没写全**。
这三种 `git diff` 一个都抓不到，却都会改变产物。所以 12-25 在 `.30` 上真编了一遍：

```bash
bash opt/scripts/repro_build_sass_1225.sh                    # clone → 编译 → 与板上 libs/F13 逐指令比 SASS
# 叠臂同理：--branch opt/cmcc-l20-c69 --ref-dir <libs_arm/C69onf13 的本地副本>
```

| 项 | 结果 |
|---|---|
| 源码 | `opt/cmcc-l20` tip `3961ad2`，`--depth 1` pristine clone（不是工作树 ⇒ 未提交改动混不进来） |
| 编译 | `CUDA=/usr/local/cuda-12.8 JOBS=48 build_repro.sh lib` ⇒ `BUILD_RC=0` |
| `libcuphy.so` | 共有核 **1082**、**逐指令不同 = 0** ⇒ `rc=0`（核数与锚点 §5.5.25 的 1082 对得上） |
| `libcuphy_ldpc.so` | **逐指令不同 = 0** ⇒ `rc=0` |
| md5 | 新编 `bd8216f9`/`3441a4f4` vs 板上 `81814e3a`/`fb83ddf9` ⇒ **不同，且这里就该不同** |

**md5 不参与判定**：`.so` 里嵌构建目录绝对路径（RPATH + 上百条 `/home/...` 串），换目录必变（§「md5 在这里是假证据」）。
md5 只打印供人对账，等式只看 device 代码。
⇒ ⑤ 对 `3961ad2` 是**实测成立**；继承推定往后只用于"改的都是不进构建树的路径"（`opt/*.md`、`opt/scripts/*`）。

**tip 之后的每一笔都按这条推定复核，不靠记忆**（12-25 14:1x UTC 实测）：tip 从 `3961ad2` 走到 `63cd691`
（`74e2f7e` / `11d703a` / `63cd691` 三笔），`git diff --name-only 3961ad2 HEAD | grep -vE '^(opt/|README\.md$)'`
**输出为空** ⇒ 没有任何编译输入被动过 ⇒ 上面那两枚逐指令等式对当前 tip **继续成立（按继承，不是重新实测）**。
下次谁动了 `cuPHY/` 下面的东西，这条 grep 会先替他难受。

**叠臂同样实测过**（同一条命令，`--branch opt/cmcc-l20-c69 --ref-dir <libs_arm/C69onf13 本地副本>`）：
`opt/cmcc-l20-c69` = `89bb2cd` ⇒ `BUILD_RC=0`，`libcuphy.so` 共有核 **1082** 逐指令不同 **0**、
`libcuphy_ldpc.so` 不同 **0** ⇒ `rc=0/0`（板上那枚是 `89e1ff7c`/`7206838a`，md5 同样因构建路径不同而不同）。
**为什么现在就替叠臂做这件事**：交付臂要不要从 F13 换成 C69 是用户的裁定，而"换臂之后 clone 这个分支还编不编得出
同一枚库"必须在裁定**当场**就能回答，不能等裁定完再花 40 分钟现编——现在两臂都有独立实测，换臂的构建侧风险是零。

**12-27 两笔后续（同一件事的两条尾巴，见 §5.5.84 与 `opt/notes/offline_ci_gates_1227.md`）**：
① 上面那两条逐指令等式**仍然成立**，臂支 `opt/cmcc-l20-c69` 自 `89bb2cd` 起一个字没动；
但**这一句原来给出的那条 grep 已经过期**（原文写"自 `3961ad2` 到当前 tip 共 103 笔提交，
`git diff --name-only 3961ad2 HEAD | grep -vE '^(opt/|README\.md$)'` 输出为空"）：
tip 走到 `dee804d` 之后，同一条命令的输出**不再是空**，多出来的是
`.github/workflows/offline-gates.yml`（CI 描述件，**不是编译输入**：CMake 不读它，`build_repro.sh` 不读它）。
⇒ **以后别拿这条手搓 grep 当门**，它是白名单的反面：新增任何一个非编译输入目录都会让它"假报警"，
新增一个真正进构建树的路径反而可能因为它太宽而漏掉。机器门是
`bash opt/scripts/repro_anchor_check_1225.sh`（**白名单**：`cuPHY cuPHY-CP testBenches aerial_common cmake
opt/cmake` + 那三支配方脚本），12-27 22:0x UTC 在 tip `dee804d` 实跑 **rc=0（构建树差异：无）**；② 但**照本文件配方做的 pristine clone 当场撞了红门**：
`git clone --depth 1 -b opt/cmcc-l20` 之后 `check_doc_refs.py` 报 9 处"悬空引用"，全是臂支名
（判定依赖读者本地有哪些 ref）。已改成"已 push 分支清单进仓库"（`opt/BRANCHES.txt`），
并把仓内离线门挂成 `offline-gates` CI（首次绿 run `52164998826` @ `010599b`，
**只跑离线门，不证明性能**）。⇒ 现在复现路径第一步是绿的，且有一条可查证的 CI 兜着。

### 5.5.85 补档：F13 那两枚逐指令等式其实**测过两次**，第二次（tip `fa9b30c`）一直只活在本地日志里（12-27 22:0x UTC，`.30` 离线，0 板窗）

`airan/optwork/tiprepro_f13_1225.log`（12-25 19:29→19:48 UTC）是 §5.5.36 那条命令在**更晚的 tip** 上的第二次实测，
本文件之前只写了 `3961ad2` 那一次，第三方照本文件复算会以为 F13 只测过一次。原件读数（逐字抄本地日志，不是复算）：

| 项 | 值 |
|---|---|
| 源码 tip | `fa9b30cc5e44296f2cba3686ebc34f846827c8d0`（= `3961ad2` 之后 **22 笔**） |
| 构建树 | `upstream/repro_b_sass_opt_cmcc-l20_1225_192905`（pristine clone，`build.log` 同目录，脚本不删目录） |
| `libcuphy.so` | 新编 `7adaf4bd…` vs 板上 `81814e3a…` ⇒ md5 不同（**这里就该不同**）；共有核 **1082**、**逐指令不同 = 0** ⇒ `rc=0` |
| `libcuphy_ldpc.so` | 新编 `3167b818…` vs 板上 `fb83ddf9…`；共有核 **361**、**逐指令不同 = 0** ⇒ `rc=0` |
| 叠臂那一次 | `airan/optwork/c69repro_1225.log`（12-25 12:50→13:11 UTC）：`opt/cmcc-l20-c69` = `89bb2cd`，**1082 / 361 核逐指令不同都是 0**，对的是板上 `89e1ff7c`/`7206838a` |

**为什么要专门补这一节（触发它的是交接笔记里一条重新点名的旧疑点）**：
`git log -- . ':(exclude)opt'` 会让人看见候选 1（下行扰码 nibble 表，`7df4b57`，commit message 自陈"**未上板**"）
被加回过交付支，而 `841bacf` 曾以"先保住 clone tip 即复现交付件"为理由把它撤掉 ⇒ 看起来像 tip 里混了未验收实验。
**这条疑点关闭，四条依据**：
1. commit message 里的"未上板"是**那枚 commit 当时的状态**，不是现在的状态。撤掉（`841bacf`，12-23 21:10）
   之后又以同一份改动重新加回（`7df4b57`，committer date 12-24 01:37，**author date 保留成 12-23 20:03**，
   所以按 author date 排序会读反顺序），而两臂的构建都发生在它之后；
2. 表**在缺省路径上，没有任何开关**：`dl_rate_matching.cu:2072` 无条件 `gold_nibble_build(...)`、
   `:2076` 无条件 `gold32_tab(...)`（12-27 在 tip `dee804d` 重新 `grep` 过）⇒ 编进去就一定生效；
3. 所以**交付件里就有它**，而两臂的 pristine clone 逐指令等式（上表两次）当场证明了"clone 出来的 = 板上跑分的"
   ⇒ "clone 即复现"这条等式**没有被打断**，反而是它把候选 1 一起验了；
4. 文档侧其实**早就定过案**：§5.5.54 ③「候选 1 不是判死，它就是交付臂 F13 的组成部分」、§5.5.55 ②
   「那张表此刻就在交付件源码里」⇒ 本次是**交接笔记**（会话内、非仓库）与仓库文档口径不一致，不是仓库里有矛盾。

**因此本次不改任何源码、不 revert**（revert 反而会打断已实测的等式）。真正的缺陷只有两处，都已修：
① 上面那条手搓 grep 过期（已改成指向白名单机器门）；② 第二次真编只活在本地日志（本节补档）。
**留下的唯一真缺口没变**：F13/C69 自己的**源码级 ncu 归因**已在 `patches1226/f13attr_1226/`（建表 3.37% vs 查表 3.38%），
但候选 1 的**占用率上板复核**（静态 smem 1024B→1664B 那一维）按 §5.5.15 记的仍是"待复核"——
它不影响位级（板级 golden 在册 PASS）也不影响复现等式，只影响"这张表在真实占用下值不值"这句话的置信度。

**两个环境事实（下次别再当新发现）**：
1. **GitHub 直连实测 21~28 KB/s**（`git` 协议与 `codeload` tarball 一样，125MB 源码 ⇒ 等不起），
   所以脚本缺省 `SRC=file://$REPO`。这不削弱结论：**"GitHub 上那枚 commit 与我编译的树相同"由 commit SHA 保证**
   （`git ls-remote fork opt/cmcc-l20` == 本地 HEAD == `3961ad2`，commit 里含树哈希），慢只是传输问题不是内容问题。
   真要走 GitHub 通道：`SRC=git@github.com:zongwave/aerial-cuda-accelerated-ran.git`。
2. **被打断的 `git clone` 失败退出时会递归删除目标目录**（12-25 真踩：一枚被 SIGTERM 打断的孤儿 clone
   把我后来用同名路径重建的 pristine clone 连 `build-check` 一起删了，编译跑到一半才发现）。
   ⇒ 脚本形状定死：**目录名带时间戳、只由本次创建、绝不复用、绝不 rmtree**；
   `selftest_repro_build_sass_1225.sh`（4/4）里专门有一例咬"拒绝复用且不许删"。

### 5.5.85 附（12-28 04:43→05:00 UTC 第三次真编：tip `c314a33`，`.30` 离线，0 板窗）

**为什么要编第三次**：交接笔记把「全新 clone 重建能不能对上交付臂」当成没做过的事重新点名
（`.30` 工作树里那五棵 build-* 树全是 12-24 的候选件，md5 与在册两臂都对不上 ⇒ 那五棵确实都不是交付件），
而本节上面两张表已经证明这件事做过两次。两边都缺一件东西：**当前 tip**。
§5.5.36 编的是 `3961ad2`，§5.5.85 补档的是 `fa9b30c`，其后到 `c314a33` 之间靠
`repro_anchor_check_1225.sh` 的白名单**推定**继承（12-28 04:43 实跑 rc=0，构建树差异：无）。
推定不等于实测 ⇒ 真编一次，把「按继承」换回「实测」。

| 项 | 结果 |
|---|---|
| 源码 | pristine clone（`--depth 1 --single-branch --branch opt/cmcc-l20`），tip = `c314a33a997822dd6dac7554ceb448e5bff0210d`；起编前先核 `git ls-remote --heads fork opt/cmcc-l20` == 本地 HEAD == 该 SHA ⇒ **GitHub 上那枚 commit 就是本次编的这棵树**（仍走 `file://`，理由见上面「环境事实 1」：SHA 保证内容，慢只是传输） |
| 构建树 | upstream/repro_b_sass_opt_cmcc-l20_1228_044413（`--keep`，脚本不删目录） |
| 编译 | `CUDA=/usr/local/cuda-12.8 JOBS=64 build_repro.sh lib` ⇒ rc=0；门 b（`cuphy.map` 导出白名单）`.dynsym` 命中 **2/2** |
| `libcuphy.so` | 新编 `a68b3da3…` vs 交付 `81814e3a…` ⇒ md5 不同（**这里就该不同**）；共有核 **1082**、**逐指令不同 = 0** ⇒ rc=0 |
| `libcuphy_ldpc.so` | 新编 `ec1dcf89…` vs 交付 `fb83ddf9…`；共有核 **361**、**逐指令不同 = 0** ⇒ rc=0 |
| 原件 | airan/optwork/repro_tip_c314a33_1228.log（逐字抄，不是复算） |

⇒ **「从 fork `opt/cmcc-l20` clone 编译 = 板上正在跑分的那枚 F13 交付库」在当前 tip 上是实测**，不再是继承推定。
本次**0 GPU 实测、0 板窗**：编译全程在 `.30`（`.31` 从不编译），板上 `c69k49_1228` 那批与此事无关。

**没做的事写清楚**：C69 叠臂这一支本轮**没有**重编。它的实测锚点仍是 `89bb2cd`（§5.5.85 表最后一行），
而 `repro_anchor_check_1225.sh` 审的是交付支的路径集合，**不覆盖臂支** ⇒ 真要把交付档换成 C69，
先照本节命令加 `--branch opt/cmcc-l20-c69 --ref-dir <libs_arm/C69onf13 的本地副本>` 再编一次，别拿 F13 这次的结论替它说话。

**12-28 07:4x UTC 追加：那句"再编一次"已经做了，而且从此不用靠人记得做**（`.30` 真编，**0 板窗**；正文 = fork §5.5.101）：

```bash
# 1) 臂支重放（锚点仍是 89bb2cd；起编前核 ls-remote == 本地 tip）
bash opt/scripts/repro_build_sass_1225.sh --branch opt/cmcc-l20-c69 \
     --ref-dir <libs_arm/C69onf13 本地副本> --jobs 48
# 2) 从此这支门的常态：谁把臂支的血统弄断，这条会自己响（0 GPU，2 秒）
bash opt/scripts/arm_registry_check_1228.sh [--ref-root <镜像了 libs/F13 与 libs_arm/C69onf13 的目录>]
```

| 项 | 结果 |
|---|---|
| 血统前置 | `git ls-remote fork refs/heads/opt/cmcc-l20-c69` == 本地 tip == `89bb2cd…`；`4333d24` 是 `89bb2cd` 的祖先 ⇒ 与板上 `PROVENANCE.txt` 自述（C69 叠在 F13 上）一致 |
| 编译 | pristine `--depth 1 --single-branch` clone ⇒ `BUILD_RC=0`（CUDA 12.8 / JOBS=48） |
| `libcuphy.so` | 共有核 **1082**、**逐指令不同 = 0** ⇒ rc=0（md5 新编 `cbae94f3` vs 板上 `89e1ff7c`，**这里就该不同**） |
| `libcuphy_ldpc.so` | 共有核 **361**、**逐指令不同 = 0** ⇒ rc=0（`e55d8d2a` vs `7206838a`） |
| 构建树 | `upstream/repro_b_sass_opt_cmcc-l20-c69_1228_074055`（`--keep` 语义，脚本不删目录） |
| 新门实跑 | `arm_registry_check_1228.sh --ref-root <镜像了 libs/F13 与 libs_arm/C69onf13 的目录>` 对 F13 / C69 **①血统 ②构建树继承 ③实档 md5 全通**；自检 **24/24** |
| CI 形状 | 同一条命令在 `--depth 1 --single-branch` 的 clone 里两支臂全印**未审**、rc=0（CI 那一步已挂上，但 runner 是浅克隆 ⇒ 那里的绿只代表表自身形状自洽） |

⇒ 上面那段"本轮没有重编"在**当天**就被这条追加取代：两臂各自都有**真编 + 逐指令**证据，且臂支的血统/实档从此由
`opt/notes/arm_registry_1228.tsv` + 这道门守着（臂支后续只要动 `cuPHY/**`，②会把「clone 即复现」当场降级为**待重放**）。
仍然**不**做的事：这一格不改任何性能或位级结论，也不构成换臂理由。


| 判什么 | 结果 | 关键读数 |
|---|---|---|
| F13@K=50 容量六轮 `zE50f13_b1..b6` | **PASS 6/6**（同一指纹分组 6/6） | 最差余量 +25.8/+26.8/+27.9/+26.8/+27.9/+27.9µs；瓶颈恒 PDSCH **347.1~349.2 / 375**；样本 28/4/4/4 全对；守卫 `on_target=31~37 other=[]` |
| ↑ 的**时钟**这一维（硬门 D） | **实测对得上自述** | 逐轮实测 SM **均值 2515~2520MHz、峰值 2520**（112~117 采样，独立采样器 `clocks/gpu4.csv`）vs 档案自述 boost ⇒ 六轮的 boost 口径不再是"自己声明" |
| F13@K=50 **位级** golden `zG50f13_g1` | **PASS** | `50 cells PASS`（子通道 PDSCH/PUSCH/PRACH 两轮全列）；守卫 `on_target=41 other=[]`；G1~G5 全过 |
| 跨壳轮 `cloneRepo_f13_k50_r1`（仓库自带壳 `run_cmcc_bench.sh`，tip `a9341d1`） | **PASS 单轮** | 最差余量 **+27.9µs**，与壳自报差 0.0（余量一律复算）；时钟实测均值 2510MHz vs 自述 boost |
| ↑ 与六轮是否**同一把尺** | **✓ 跨壳一致**（`cross_shell_check` v2026-12-24c，基线组 n=6 已机械剔除位级轮） | 八个通道 med/max 的 Δ 全部落在**同臂自身散布**内（PDSCH max Δ −0.5µs，散布 2.1µs）；**留一法带 [+26.8,+27.9] 也仍在带内** ⇒ 下一棒起把 `--strict-loo` 升成硬门，这枚已归档的跨壳轮照样站得住 |

**这轮重算新增的两条限制（写清楚，别让"6/6"读成"每一维都有证据"）**：
1. **生效亲和性无档案证据**（六轮全是 `aff=未记`，只在 AFF-HOOK 之前）⇒ 那六轮能主张"同一张卡、同一份配置、
   同一颗二进制"，**不能**主张"当时 numa 绑定实际生效"。这正是棒4（`k50_f13s`，当前壳 `35c1b051` 六轮）要补的东西之一。
2. **硬门 D 依赖采样流水存在**：`clocks/gpu4.csv` 是 `tools/clocklog31.sh` 常驻采样器写的，覆盖 12-23 04:56 起。
   再往前的档案、或采样器停过的窗口，D 只能 NOCOVER（NOTE）；**别把"D 没报错"读成"D 过了"**，
   判分器只在窗口真被覆盖时才打"实测对得上自述"。

**与既有记录的对照**：数字与《调优报告》§9 及本文档 12-23 那次重算逐条吻合，**没有出现新的 PASS，也没有翻案**；
新增的是强度 —— 同一批档案第一次在**四道硬门全开 + 独立时钟流水**下重新判过，且跨壳那枚通过了更严的留一法带。
