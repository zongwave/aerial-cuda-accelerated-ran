# golden 位级判据机械化（12-28，来源 GitHub issue #1 §4 复核意见）

## 1 复核点到的是什么
`opt/scripts/k50swg_1227.sh` 里的 `golden_verdict()` 原来是这八行，判据实质只有两行 grep：

```bash
grep -qE '^rc=0 ' "$sa" && grep -qE '\[ref_check .* cells\] PASS' "$sa"
```

三个洞（原文见 `gh_issue1_comments_1228b.json` 最后一条 §4）：
① `[ref_check .* cells]` 是**通配** ⇒ `[ref_check 49 cells] PASS`（少一格）也算位级过；
② 只匹配 `[ref_check 50 cells] PASS` 这半句，**三个子通道一个字没核** ⇒ 缺 PRACH、或 `PRACH: FAIL` 都放行；
③ **从不核对运行时 `.so` 指纹** ⇒ 一臂跑出来的 golden 可以被记成另一臂的位级证据。

后果不是崩，是**证据悄悄降级**：档案里写着 G1 三件齐，实际只核了 rc。
复核意见那句"recorded result can be accepted after manual review, but the launcher itself cannot enforce
its full preregistered G1 contract"就是这个意思——**人工读档案得出的结论有效，不等于工装有力**。

## 2 新工装
`opt/scripts/golden_verdict_1228.sh`：`golden_verdict <rundir> <臂指纹对> [K=50]`，四件齐才 rc=0。

| 件 | 判据 | 不过的 rc |
|---|---|---|
| C0 | `so_attr` 读得到、期望臂指纹给的是十六进制对 | 2 |
| C1 | `rc=0 mode=golden K=<K> tag=<本轮目录名>`（tag 取目录名 ⇒ 拿错目录也算不过） | 3 |
| C2 | **恰好** `[ref_check <K> cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)`；同档出现 `ref_check … FAIL` 一律不过 | 3 |
| C3 | 运行时 `<md5> …/libcuphy.so` 与 `<md5> …/libcuphy_ldpc.so` 两行**等于指定那臂**的在册指纹 | 3 |
| C4 | 守卫 `on_target>=1` 且 `other=[]` 且无 `GPU_GUARD_FAIL`；**整条记录缺失也算不过** | 3 |

接线（同一个 commit）：`k50swg_1227.sh` 装载工装处加"缺工装 ⇒ `exit 2`"，旧内联函数删除，
轮序表加 `PAIRS=()`（每发按"该是哪臂"核 so），`DRY=1` 的口径行同步成四项。

## 3 自检：`selftest_golden_verdict_1228.sh` **24/24**
- 正向 1 条（正品）+ **三条负控**：把旧判据原样搬进自检，在同一批故障桩上跑 ⇒
  「49 格」「缺 PRACH」「错臂 so」三种旧判据**确实放行** ⇒ 洞是真的，不是想象出来的；
- 反向 15 条：rc≠0 / 少一格 / 缺子通道 / 子通道 FAIL / 一行 PASS 一行 FAIL / 错臂 / 缺 ldpc 行 /
  `other=[别的卡]` / `on_target=0` / `GPU_GUARD_FAIL` / 守卫整条缺失 / 缺 so_attr / 改 K 凑过 /
  臂指纹空串 / 臂指纹非十六进制 / tag 对不上；
- **真档案离线重放** 3 条：直接吃 12-27 归档的 `k50swg_1227/zG50c69w_g1`、`zG50f13w_g1` 的 `so_attr`
  ⇒ 两发各自对本臂 rc=0，**反向**拿 C69 那发冒充 F13 臂 rc=3。
  ⇒ 这一条把"12-27 那两发位级结果"从**人工复核过**升级成**机械判据可复核**：
  现在任何人拿到仓库和档案目录，`bash opt/scripts/golden_verdict_1228.sh <那两发目录> <臂指纹对> 50` 就能自己复算。
- 合成树上还验了两条接线：`DRY=1` 装载工装后 rc=0；把工装藏起来 ⇒ rc=2 且**没进到任何 GPU 动作**。

## 4 边界（别把这一节读大）
1. 真档案那三条是**离线重放已归档的 `so_attr`**，不是新跑的 GPU 轮；已印数字一字未改。
2. 真机起批次路径只验过 `DRY` 与"缺工装不起"两条；**真机 golden 轮走新判据的正向路径仍未跑过**
   （`c69k49_1228` 那批是容量轮，用 `score_run.py`，不经过本工装）。
3. 同类但较弱的两处**没有改**：`chain_golden50_1223.sh`、`clone_repro_golden.sh`
   （它们的 K 是钉死的、也要求 `other=[]`，但不核三子通道、不核本臂 so）。
   改它们等于给那两条既有路径换尺，要另开预登记；这里只把名字记下来，免得下一棒以为全仓都收紧了。
4. 比的是 `run31.sh` 记进 `so_attr` 的 **8 位 md5 前缀**（不是整串）；同 md5 诱饵目录由**起轮前的身份门**管，不在本判据职责内。
