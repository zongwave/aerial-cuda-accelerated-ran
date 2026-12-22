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

还有两枚**运行期**开关不是宏，别混淆：`S2_FOLD` / `S2_THIN_GX1` 由 `getenv` 读取，跑分环境必须带
`S2_FOLD=1 S2_THIN_GX1=1`。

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
