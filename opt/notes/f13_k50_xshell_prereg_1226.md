# 交付臂 F13 @K=50 跨跑分壳补第 2、3 发 —— **预登记**（12-26 07:3x UTC 落盘，**在看到任何新数之前**）

## 0 这一棒补的是哪一维

用户口径"补 50 然后继续"。先把 K=50 这一档**在册档案里最薄的那一格**找出来，再决定烧多少板窗。
现跑账（`score_run.py` 直接读仓内/RUN_ARCHIVE 档案，0 板窗）：

| K=50 交付臂 F13 的证据 | 现状 |
|---|---|
| 容量六轮（同指纹 `81814e3a+fb83ddf9` / bench `82f41c66` / `cfg=109695bd`→有效 `d50a4ff0` / `GPU-98ff209b…` / harness `35c1b051` / boost / **`aff=numa4/4` 有档案**） | **6/6 PASS**，最差余量 +25.8 ~ +28.9µs |
| 位级 | `zG50f13_g1` 对**同一枚** `.so` 背书 ⇒ 已有 |
| ④跨跑分壳 | **只有 n=1**（`cloneRepo_f13s_k50_r1`，PDSCH max 347.1） |

⇒ 缺口是**跨壳样本量**：候选臂 C69@K=50 有跨壳 **n=3**，交付臂 F13 只有 **n=1**；
"第三方照 `BUILD_REPRO.md` 自己跑也能拿到同一个数"这句话，在交付臂 + 交付档之上一层都没盖。
（更正一条旧口径：HANDOFF 上写着 F13@K=50 六轮 `aff=未记` —— 那是**更早那批 E 栈** `zE50f13_b*` 的账，
现在这批 `zK50f13s_r1..r6` 六轮都有 `effective_affinity.txt` 且 `score_run` 读出 `aff=numa4/4`。）

**这一棒不改任何交付口径**：交付档仍是 K=49 + F13；升 K=50 仍归用户裁定。

## 1 口径（跑之前锁死）

| 项 | 值 |
|---|---|
| 壳 | 仓库自带 `E2/acar/opt/scripts/run_cmcc_bench.sh`（`repo_head=a9341d1`，与 C69@K=50 那三发**同一个头**），显式 `env -u` 掉 `S2_FOLD S2_THIN_GX1 CRC_PREP_MIN S2_NO_FUSE CUPHY_PUSCH_RX_PDBG` |
| 配置 | `E2/acar/opt/configs/cmcc_tdd_k50.yaml`（**仓库里既有那份，一字未改**）。cells 不在这份 yaml 里，K 由命令行给 ⇒ 与自研壳六轮同一做法，**不构成改 CMCC 测试配置**，也**不新建 k51/k52 配置** |
| 臂 | F13 = `libs/F13`（`libcuphy 81814e3a` + `libcuphy_ldpc fb83ddf9`），与自研壳六轮**同一枚**；起棒前实测 md5，串臂直接 `exit 2` |
| 卡 / 频率 | `.31` GPU#4 **单张 L20**，**boost 不锁频**（`freq:1980` 不是 CMCC 口径），numa 4 |
| bench | `82f41c66`（与六轮同一枚） |
| 轮数 / 标签 | `RUNS=2`，`cloneRepo_f13e_k50_r1..r2`；逐轮开门，`NOTLATER` 过点宁可空手 |

## 2 预登记判据（出数后不许改字）

* **P1 每轮硬条件** = `opt/scripts/score_run.py` 内建门槛，一条不复制不放宽：四通道齐 + 样本 **28/4/4/4** +
  逐 slot max + 最差余量 **≥15µs** + GPU 守卫 `on_target≥1 且 other=[]` + 指纹齐 + 时钟实测对得上自述。
* **P2 同一把尺（缺省口径）** = 每一发仓库壳的逐通道 max 落在自研壳六轮的散布之内：
  **PDSCH 346.1~349.2 / PUSCH1 1149.6~1170.6 / PUSCH2 1128.1~1145.0 / PRACH 323.6~339.0µs** ⇒ 判"跨壳一致"。
* **P3 预言（写在看数之前）**：C69@K=50 那三发量到**仓库壳系统性读得低 ~2µs**（§5.5.58，方向已定）
  ⇒ 预言 F13 仓库壳 **PDSCH max 落在 343.1~349.2**（自研壳散布向下放 3µs）。
  独立先验（不参与定带）：已有那一发 n=1 的 PDSCH max = 347.1，在带内。
  出带 ⇒ 判"两壳在 F13@K=50 上不是同一把尺"，按 §5.5.58 的写法**两种口径都印**，不许用"再补一轮"抹平。
* **P4 作废条件**：任一轮 `GPU_GUARD_FAIL` / 缺 `result.json` / 开门期间出现他人 bench ⇒ 点名作废并写原因。
  load 只入档并列、**不作单轮作废**（作废线 `avg load5 > 45`，理由与 K=51 那份预登记 P4 的改动说明同一条：
  同尺档案的 avg 实测 27~30，收紧会误杀），且必须同时印出本批与 C69@K=50 三发的 `envband/min/avg/max`。
* **P5 严口径也印**：`cross_shell_check.py --strict-loo` 逐发跑一遍并原文入档；两种口径结论不同就都写。
* **P6 同 `.so` 怎么核**：仓库壳**不写 `so_attr`**（已知）⇒ 用 `repo_provenance.txt` 的 bench + 两枚 `.so` 三行 md5
  + 臂目录路径核，引用时必须带着"仓库壳缺 `so_attr`/`cfg_provenance`/`effective_affinity` 三件"这句。
* **P7 结论上限**：即使两发全过，也只说"**F13@K=50 跨壳 n=1→n=3，三发都在带内**"，
  **不得**说成"K=50 已交付"；升档 / 换臂 / 为 K≥52 豁免 P5 三件事仍归用户裁定。

## 3 跑完要做的固定动作（0 板窗）

1. `scp -p` 两发到本地，与仓内六轮 + `zG50f13_g1` 放同一 root；
2. 逐发 `cross_shell_check.py --root . --target <tag>` 与 `--strict-loo`，全文入档；
3. `replay_k50_audit_1225.sh --local <root> --rounds zK50f13s_r1..r6 --golden zG50f13_g1 --need 6 --xshell <一发>`
   ⇒ 从 12-26 起 `--local` 也审 ⑦（mtime 对账），拿不到板子会点名"⑦未审"而不是静默跳过；
4. 结果进台账 §5.5.63 + `evidence/patches1226/f13k50xsh_1226/` + 报告 §12；作废轮一律留反例。
