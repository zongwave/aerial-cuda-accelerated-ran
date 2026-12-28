# golden 位级判据的第二批（裸 clone 那条路径）—— 出数前写死的判据与边界（12-28 05:3x–06:0x UTC，`.30`）

## 0 为什么要动这两只壳
GitHub issue #1 那条 review 的一般原则是：**「人工复核过的结果」不等于「修好的门」**。
`golden_verdict_1228.sh`（§5.5.91）把自研壳那条路变成了机械判据，但同一件事在**裸 clone 那条路**上还剩两处没做，
本仓 §1 在册待办里挂了两天：

| 位置 | 改造前原样 | 洞 |
|---|---|---|
| `clone_repro_golden.sh:106` | `grep -q "ref_check $K cells] PASS" "$OUT/summary.txt"` | 前缀匹配 ⇒ `(PDSCH: PASS, PUSCH: PASS, PRACH: FAIL)` 也算过；**从不读 `provenance.txt`** ⇒ 「裸 clone 复现」可以其实是别的二进制跑出来的 |
| `chain_golden50_1223.sh:60` | `has_pat "ref_check $K cells] PASS" && has_pat "other=\[\]"` | 同上两条；子通道与运行时 `.so` 一个字没核 |

## 1 判据（`golden_verdict_repo_1228.sh`，出数前写死，读不出来 = 不过）
| 件 | 内容 | 不过的码 |
|---|---|---|
| R0 | `summary.txt` 与 `provenance.txt` 都在；若只看到自研壳的 `so_attr` ⇒ 直接**指路另一支**判据 | 2 |
| R1 | `^rc=0 mode=golden K=<K>`；该行若带 `tag=` 必须等于目录名 | 3 |
| R2 | 有一行**恰好** `[ref_check <K> cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)`；`summary.txt`/`run.log` 里出现任何 `ref_check … FAIL` 一律不过 | 3 |
| R3 | `provenance.txt` 的两颗 `.so` == 在册那臂（**前缀比**：给 8 位在册记法或整串 md5 都行）；可选核 `e2_head`、bench | 3 |
| R4 | `gpu_guard on_target=N other=[]`：`N>=1`、`other` 空、全档无 `GPU_GUARD_FAIL` | 3 |
| R5 | `lock_clocks=0`（0 = 交付口径 boost 不锁频） | 3 |
| R6 | 跑分卡 uuid == 在册那张（缺省 `GPU-98ff209b-feda-e5d4-2a06-fe29f5ae3648`，即 `.31` 的 index 4 / 口语 GPU5；确属换卡要**显式**给 `WANT_GPU`，不许改档案） | 3 |
| — | **没给在册臂 ⇒ 停在 rc=6「位级跑通但身份未定」**，脚本不替人说「复现成功」 | 6 |

两条**结构决定**，先写死再动手：
1. **另写一支，不套用 `golden_verdict_1228.sh`**：仓库自带壳 `run_cmcc_bench.sh` **根本不写 `so_attr`**
   （那是自研壳 `run31.sh` 的记法）⇒ 硬套会把 12-22/12-23 那两发合法 golden 一律判成「缺档案」。那是**换尺**，不是收紧。
2. **身份期望值不写死在脚本里**：clone 树每次重建，`.so` 就换值。在册指纹由调用方从环境给
   （`WANT_CLONE_SO` / `WANT_CLONE_HEAD` / `WANT_CLONE_BENCH`），缺 ⇒ rc=6。
   理由：宁可得不出结论，也不要拿「跑通了」当「是哪颗二进制的位级」。

## 2 收紧了什么（方向只有这一个）
- 两只壳**缺工装直接 `exit 2`**（在碰 GPU 之前），不再"有工装就用、没有就用一句 grep"。
- `clone_repro_golden.sh` / `chain_golden50_1223.sh` 的**退出码**：bench 自己 rc=0 但位级门不过 ⇒ 对外报 **8**。
  原来这种档案会让调用链拿到 0 —— 与 §5.5.89 那条时钟门同型的 fail-open。
- 判定同时落到轮目录的 `verdict_golden.txt`（档案自带结论，不必回头翻日志）。
- **没有任何一处放宽**：不动 `run31.sh`（仍 `35c1b051`）、不动 `score_run.py` 的判分门、不改 CMCC 配置、不新增 `--allow-*`。

## 3 历史档案怎么处置（离线重放，**不是新 GPU 实测**）
| 档案 | 新门判定 | 说明 |
|---|---|---|
| `patches_mig31/cloneE2_golden_k49`（12-22） | **rc=0** | R1~R6 全过，E 臂 `639ca66a+e5db91ea`、`e2_head=a9341d12`、bench `82f41c66` |
| `patches_mig31/k50E_1223/cloneE2_golden_k50`（12-23） | **rc=0** | 同一臂；拿 F13 那臂冒充 ⇒ rc=3（已进自检） |
| `patches_mig31/cloneE_k50_golden`（12-22，`other=[两张邻居卡]`） | 该走另一支：`golden_verdict_1228.sh` 判 **rc=3（C4 守卫不过）** | 与该档案自己印的「本轮作废」一致；`attribution.txt` 那份逐 PID 归因是**人工**结论，机械门**不覆盖**它也不被它覆盖 |

⇒ 这三格的作用是证明**新门与当年的结论方向一致**，不是给历史补数据。

## 4 部署边界（这条最容易忘）
板上 `.31:~/wzong/workspace/airan/tools/` 是 `opt/scripts/` 的**部署副本**。本次三只文件
（`golden_verdict_repo_1228.sh` + 两只改过的壳）**只在 `.30` 的仓库里**，**板上还是旧壳**。
`c69k49_1228` 收摊之后才允许 rsync，同步后必须逐件验 md5，并在下一批的预登记里写清"本批起用的是哪一版壳"。
在同步之前，板上跑 `clone_repro_golden.sh` 走的仍是旧判据 ⇒ **那期间出的 golden 不许写"机械门已过"**。

## 5 自检（全部是**合成档案自检 + 历史档案离线重放**，0 GPU）
- `selftest_golden_verdict_repo_1228.sh` **30/30**：22 枚破坏桩 + 三格真档案重放 + 三格**旧判据负控**
  （同一枚桩喂当年那两处旧写法确实放行 ⇒ 洞是实测出来的，不是想象出来的）。
- `selftest_golden_gate2_1228.sh` **14/14**：装载点在、旧写法已从**代码**里摘除（注释里留档不算）、
  行为负控用 `HOME=<空目录>` 让工装必然缺失 ⇒ 两只壳必须**起跑前** `rc=2`；
  再把工装门删掉，同一枚桩不再 `rc=2` ⇒ 证明那个 2 确实是这道门给的。
- 两枚桩都在开发过程中**先失败过一次**才修对（一处在册臂指纹校验把正品判成坏参数，一处在同一份档案里同时写了正品行和破坏行）
  ⇒ 这两格的失败记录留在这里，别当成"一次写对"。

## 6 不做的事
不升 K=50 交付档、不换臂、不动 P5 灰色带、不给 `c69k49_1228` 追加轮、不重启任何判死方向。
本节只把「位级证据能不能被第三方复算」往前推一格；**容量口径一个字没动**。
