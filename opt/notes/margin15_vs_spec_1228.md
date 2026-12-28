# 「15µs 余量门」的出处与两口径复算（12-28，离线，**0 板窗**）

## 0 一句话

CMCC 冻结件里**只有预算，没有任何余量键** ⇒ 交付口径里那个「最差余量 ≥15µs」是**我们自己加的**
guardband；它出自 `opt/OPTIMIZATIONS.md` §4 第 3 条那句「同一 build 的 `PUSCH1` max 自然摆动 ≈±13µs ⇒
余量 <15µs 的档不得称稳定达标」（进仓版本 `0322db2`，2026-12-22）。
把它换成 CMCC 字面预算（只判 `max < 375µs`）重算一遍在册档案：**在册两臂（C69/F13）没有任何一轮翻案**
⇒ 放宽这道自加门**买不到** K=50 的六连过。

## 1 工具

`opt/scripts/margin15_vs_spec_1228.py`（读数，不判分）。三道取数是**现场**做的，不引用记忆：

| 取什么 | 怎么取 | 现场读数 |
|---|---|---|
| 冻结件写了什么 | 读 `cmcc_k49.yaml`（md5 `109695bdc2cb…`），解析 `latency_budget`，再全文扫 `margin｜guard｜guardband｜headroom｜safety｜slack｜reserve` | 四路预算 375／1250／1250／1196，与评分器内嵌 `BUDGET` 逐通道相等；余量类键 **0 命中** |
| 门槛到底是多少 | 从 `opt/scripts/score_run.py` 源码解析 `--min-margin` 的**当前缺省** | 15.0µs（改了缺省这里立刻跟着变，脚本里没有第二个 15） |
| 谁定的 | 在 `opt/OPTIMIZATIONS.md` 里找那句 ±13µs 摆动带；句子被删 ⇒ 直接 rc=2 | 第 74 行；`git log -S min-margin` 最早一版 `0322db2`（2026-12-22） |

取池**不复制尺**：`import k50_tail_rate_1226.load_rounds`（28 样本硬门 / 剔 golden / 剔锁频前缀 /
臂按 ldpc 短 md5 / 逐轮与 `summary.txt` 对账，对账不过 ⇒ 拒绝出表）。
`--evidence` 那一维只把**已入库**（`git ls-files`）的档案轮用符号链接摊平成一层交给同一把尺；
同名不同内容 ⇒ 报冲突而不是挑一个。

## 2 两口径

* **A（CMCC 冻结预算）**：轮 `max < 375µs`（判定正文是严格小于）。
* **B（自加 guardband）**：`375 − max ≥ 15µs` ⇔ `max ≤ 360µs`（评分器的判据是 `worst >= min_margin`）。

B 严格严于 A ⇒「A 不过 ⇒ B 必不过」是恒等式，每次实跑都验（本轮 94＋11 轮 0 违例）。
有信息量的是**差集** = A 过而 B 不过，也就是灰色带 `360 < max < 375`。

## 3 读数（取数根 `runs31` + `logs/spike1226` + 档案仓摊平）

| 池 | n | A 越线 | B 越线 | 差集（灰色带） |
|---|---|---|---|---|
| K=50 全部臂 | 94 | 2 | 11 | **9** |
| K=50 在册臂 C69/F13 | 69 | 2 | 2 | **0** |
| K=49 全部臂 | 11 | 0 | 0 | 0 |
| K=49 在册臂 | 10 | 0 | 0 | 0 |

* 那 9 轮灰色带**全在退役臂**：`zA_r1／r3／r4／r5／r6`（臂 `90b64846` 混合工具链，366.6~369.7µs）、
  `zE50c16_b1／b2`（C16，361.5／362.5µs）、`zE_r6／r8`（E 栈 `e5db91ea`，369.7／364.5µs）
  —— 正是这道 guardband 当初被加上的那批观察。
* 在册两臂在两道口径下越的是**同两轮**：`zE50f13q_b2` 388.1µs、`cloneRepo_abB2_r1` 379.9µs
  ⇒ 两轮同时越 CMCC 预算本身，跟 15µs 无关。

## 4 一句更正

上一棒交接里预判「在册 K=50 读数里没有 `max ∈ (360,375]` 的轮」。**在全池上这句是错的**（9 轮在带内），
只在在册两臂上成立（0 轮）。⇒ 交接摘要里的预判在写进文档前必须实跑（同一课又踩一次）。

## 5 对裁定的意义（本工具不改判据）

* 把交付线从 360 放回 CMCC 字面的 375 ⇒ 在册读数**零翻案**，K=50 的六连过一格没多。
* 卡着 K=50 的仍是 C69 的通过率方差（0/30 ⇒ 越线率 CP 95% 上界 11.6%、P(连续 6 轮全过) 下界 47.8%）、
  跨壳确认与换臂授权，**不是**这道自加门。
* 反过来，这道门在在册读数上也没制造过"本来能过却被判掉"的成本；它现在唯一的作用是在
  退役臂那种 361~370µs 的档上拒绝"稳定达标"这个说法。

## 6 复现

```bash
F=~/wzong/workspace/upstream/aerial-cuda-accelerated-ran
python3 $F/opt/scripts/margin15_vs_spec_1228.py \
    --root ~/wzong/workspace/airan/runs31 --root ~/wzong/workspace/airan/logs/spike1226 \
    --evidence ~/wzong/workspace/silicraft --k 50
python3 $F/opt/scripts/margin15_vs_spec_1228.py \
    --root ~/wzong/workspace/airan/runs31 --root ~/wzong/workspace/airan/logs/spike1226 \
    --evidence ~/wzong/workspace/silicraft --k 49
python3 $F/opt/scripts/selftest_margin15_vs_spec_1228.py        # 18 条，合成档案桩
```

正本输出与逐行原文：`silicraft:airan/evidence/patches1226/margin15_1228/`。
⚠ 这是**离线读数**：不产生新的 PASS，不改 K=51 跨壳不一致，也不改交付档（**K=49 boost + 臂 F13**）。
