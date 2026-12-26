# C69 @K=51 跨跑分壳（仓库自带壳）——**预登记**（12-26 06:4x UTC 落盘，**在看到任何数之前**）

## 0 这一棒补的是哪一维

`c69_k51_slot_position_1226.md` §8 那份六轮（6/6 PASS，最差 +35.0µs）在六维复算里**④跨壳是"未审"**
（当时 `--xshell none`）。这一棒就把那一格补上：**同一枚 C69、同一档 K=51、同一张卡，改用仓库自带壳跑三轮**，
看第三方照 `BUILD_REPRO.md` 自己跑，能不能拿到与我自研壳同一个尺度的数。

**这一棒不改任何交付口径**，也不改变"K=51 不是交付档"。

## 1 口径（跑之前锁死）

| 项 | 值 |
|---|---|
| 壳 | 仓库自带 `E2/acar/opt/scripts/run_cmcc_bench.sh`（`repo_head=a9341d1`，与 K=50 那三发跨壳**同一个头**），显式 `env -u` 掉 `S2_FOLD S2_THIN_GX1 CRC_PREP_MIN S2_NO_FUSE CUPHY_PUSCH_RX_PDBG` |
| 配置 | `CONFIG=E2/acar/opt/configs/cmcc_tdd_k50.yaml`（**仓库里既有那份，一字未改**；与 K=50 三发跨壳同一个文件）。**cells 不在这份 yaml 里**（快照里只有 `hetero_ue_sel_cells: 0`，是另一件事），K 只由命令行给 ⇒ **拿 k50 命名的配置跑 K=51 不构成改配置**，与自研壳六轮用同一份冻结件 + 命令行 K 是同一做法 |
| 臂 | C69 = `libs_arm/C69onf13`（`libcuphy 89e1ff7c` + `libcuphy_ldpc 7206838a`），与自研壳六轮**同一枚**；helper 是硬链接 ⇒ **绝不把 `libs/F13` 排到 LD 前面** |
| 卡 / 口径 | `.31` GPU#4 单张 L20，**boost 不锁频**，numa 4 |
| bench | `82f41c66`（与六轮同一枚） |
| 轮数 | `RUNS=3`，逐轮开门（目标卡显存空 + 无他人 bench + `load5<QMAX`），`NOTLATER` 过点宁可空手 |
| 标签 | `cloneRepo_c69d_k51_r1..r3` |

## 2 预登记判据（出数后不许改字）

* **P1 每轮硬条件** = `opt/scripts/score_run.py` 内建门槛，一条不复制不放宽：四通道齐 + 样本 **28/4/4/4** +
  逐 slot max + 最差余量 **≥15µs** + GPU 守卫 `on_target≥1 且 other=[]` + 时钟实测对得上自述。
* **P2 同一把尺（缺省口径）** = 每一发仓库壳的**逐通道 max** 落在自研壳六轮的散布 `[min, max]` 之内
  （PDSCH 参考带 335.9~340.0；PUSCH1 1179.6~1187.9；PUSCH2 1130.2~1147.9；PRACH 329.7~347.1µs）⇒ 判"跨壳一致"。
* **P3 预言（写在看数之前）**：K=50 那三发跨壳量到**仓库壳系统性读得低 ~2µs**（方向已定，见 §5.5.58 与该批 README）。
  ⇒ 预言仓库壳 @K=51 的 **PDSCH max 落在 334~341µs**（自研壳六轮 max 335.9~340.0，向下放 2µs、向上不放）。
  **落在带外 ⇒ 判"两壳在 K=51 上不是同一把尺"**，按 §5.5.58 的写法两种口径都要印，**不许用"再补一轮"抹平**。
* **P4 作废条件**：任一轮 `GPU_GUARD_FAIL` / 缺 `result.json` / `load5` 高载（`envband=mid` 且 avg > 30）⇒
  该轮**点名作废**并说明原因，不进散布比较（12-26 00:28 那轮 C69@K50 跨壳就是臂目录不自足白烧一次空窗）。
* **P5 严口径也印**：`cross_shell_check.py --strict-loo`（留一法带）逐发都跑一遍并**原文入档**；
  两种口径结论不同就都写，只挑一句就是耍赖。
* **P6 同 `.so` 怎么核**：仓库壳**不写 `so_attr`**（已知）⇒ 用 `repo_provenance.txt` 里 bench 与两枚 `.so` 的
  `md5sum` 三行 + 臂目录路径核，且引用时必须带着"仓库壳缺 `so_attr`/`cfg_provenance`/`effective_affinity` 三件"这句。
* **P7 结论上限**：即使三发全过，也只说"**C69@K=51 跨壳 3/3 一致（n=3）**"，
  **不得**说成"K=51 可以交付"；升档/换臂仍归用户裁定（§5.5.61 第 5 条）。

## 3 跑完要做的固定动作（0 板窗）

1. `scp -p` 三发到本地，与 `audit_1226_0601/` 的六轮放同一 root；
2. 逐发 `cross_shell_check.py --root . --target <tag> [--strict-loo]`，两轮都跑、全文入档；
3. 再跑一遍 `replay_k50_audit_1225.sh --rounds zK51c69_r1..r6 --golden zG50c69_g1 --need 6 --xshell <一发>`
   ⇒ 只有这时 **④ 才不是"未审"**；
4. 数字与限制进 §8 之后的新按语（**正文不动**）+ 台账 §5.5.62 + `evidence/patches1226/c69k51xsh_1226/`。
