# 结果：K=50 **同窗位级 golden**（批次 `k50swg_1227`，12-27 13:16:34→16:46:37 UTC，`.31` GPU#4 单张 L20）

预登记 [`opt/notes/k50_samewindow_golden_prereg_1227.md`](k50_samewindow_golden_prereg_1227.md) 于起跑前 push（fork `e9cb8eb`，12-27 13:15:05Z），
其 §0~§6 一字未改，本文件只是追加的读数与判读。

## 1 逐轮档案（四发，顺序与预登记 §2 完全一致，未追加未重排未补发）
| 轮 | 模式 | 臂（`libcuphy + libcuphy_ldpc`） | 收档 UTC | dur | GPU 守卫 | harness rc |
|---|---|---|---|---|---|---|
| `zG50c69w_g1` | golden（`--enable_ref_check`） | C69 `89e1ff7c+7206838a` | 14:23:51 | 4034s | `on_target=37 other=[]` | 0 |
| `zE50c69w_a1` | 容量锚 | C69 `89e1ff7c+7206838a` | 15:00:31 | 2151s | `on_target=36 other=[]` | 0 |
| `zG50f13w_g1` | golden | F13 `81814e3a+fb83ddf9` | 16:08:59 | 4028s | `on_target=40 other=[]` | 0 |
| `zE50f13w_a1` | 容量锚 | F13 `81814e3a+fb83ddf9` | 16:46:28 | 2169s | `on_target=37 other=[]` | 0 |

整窗 `13:16:34Z`（第 1 发起跑）→ `16:46:37Z`（收摊 `-rgc`）= **3h30m**；起跑前 `load5=25~28`，四发各自 `-rgc` 走 boost。

## 2 G1 位级同窗 —— **两臂都成立**
两发 golden 的 `so_attr` 原文（三件齐）：

```
zG50c69w_g1: rc=0 mode=golden K=50 bench=82f41c66
             [ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)
             gpu_guard uuid=GPU-98ff209b-… on_target=37 other=[]      ldpc=7206838a
zG50f13w_g1: rc=0 mode=golden K=50 bench=82f41c66
             [ref_check 50 cells] PASS (PDSCH: PASS, PUSCH: PASS, PRACH: PASS)
             gpu_guard uuid=GPU-98ff209b-… on_target=40 other=[]      ldpc=fb83ddf9
```

⇒ **在册那条「K=50 位级 golden 与容量轮不同窗」的限制，两臂都关闭了**：
位级 PASS 与容量锚出自同一个 3.5h 的连续窗口（C69 位级 14:23:51 / 同臂锚 15:00:31；F13 位级 16:08:59 / 同臂锚 16:46:28），
两枚 so 与在册臂指纹逐字节相同，`tools/run31.sh` 仍是 `md5:35c1b051`。
这也把此前那句**推断**（「位级是二进制的属性，不随跑分窗口改变」，`c69_k50_power_prereg_1227.md` §6 第 4 条）换成了实测。

## 3 G2 窗可比锚 —— **两锚都落带内**，故 G1 的同窗证据可用
| 锚轮 | PDSCH（n=28） | PUSCH1（n=4） | PUSCH2（n=4） | PRACH（n=4） | 时钟实测 | 判定 |
|---|---|---|---|---|---|---|
| `zE50c69w_a1` | med 308.7 ／ **max 334.8** 余量 **+40.2** | max 1149.0（+101.0） | max 1124.2（+125.8） | max 322.6（+873.4） | SM 2235~2520，均值 2516MHz（111 采样）vs 自述 boost | `score_run --need 1 --clocks-csv --require-clock-audit` **rc=0 PASS** |
| `zE50f13w_a1` | med 326.1 ／ **max 350.2** 余量 **+24.8** | max 1171.2（+78.8） | max 1133.0（+117.0） | max 334.8（+861.2） | SM 1980~2520，均值 2515MHz（112 采样）vs 自述 boost | 同上 **rc=0 PASS** |

对照预登记写死的在册池带：
- C69 锚 **334.8µs** ∈ 18 轮带 `[330.8, 338.9]`，比该池中位 334.3 高 **0.5µs**；
- F13 锚 **350.2µs** ∈ 28 轮带 `[344.1, 388.1]`，比该池中位 348.2 高 **2.0µs**；
- 两锚最差余量 **+40.2 / +24.8µs ≥ +15.0µs**，样本数 28·4·4·4 全齐，守卫 `other=[]`，指纹与在册同组。

⇒ 记「**本窗与在册容量窗可比**」，G1 的同窗位级证据**不降级**。
（顺带一条与裁定期望方向一致的观测：锚轮比本臂中位**高** 0.5/2.0µs，落在预登记 §1 预期的那一侧——窗尾更热、锚更容易出带，这次没出。）

## 4 G3 取证（只记录不判分）
| 轮 | 探针拍数 | `foreign>0` 拍数 |
|---|---|---|
| `zG50c69w_g1` | 4031 | 2 |
| `zE50c69w_a1` | 2151 | 1 |
| `zG50f13w_g1` | 4027 | 5 |
| `zE50f13w_a1` | 2169 | 2 |

合计 12378 拍里 10 拍见外（0.08%），按预登记 §4 G3 **只记录不判分**：不据此作废任何一轮，也不据此给任何一轮归因。
时钟流水 `runs31/clocks/gpu4.csv` 全程连续（15s 步长），四发都吃到硬门 D。

## 5 G4 边界：golden 轮自身的容量数字**一律不引用**
两发 golden 的正常形状仍是 `ref_check` 轮那一类（PDSCH 无可用样本、PRACH 千 µs 级）：
`zG50c69w_g1` PUSCH1 max 821.3 ／ PUSCH2 max 795.1 ／ PRACH max 7581.7 ⇒ 最差 −6385.7µs；
`zG50f13w_g1` 同类。这是 ref_check 打开时的固有形状，**不得**引用为容量结论，也**不得**据此记 FAIL。

## 6 这批不能用来声明什么
1. **两锚各只有 1 发**（n=1）：它证的是「这个窗没坏」，不是「容量分布没变」。
2. 两发容量锚**只列不折**：不进任何通过率或率统计的分母，不改 `--need` 的分组，**不构成** F13「6/6」口径的第三批（一次性条款仍生效）。
3. 本批**不改变交付口径**：交付档仍是 **K=49 boost + 臂 F13**。升 K=50 / 换臂 C69 / 豁免 P5 = **用户裁定**。
4. K=50 剩下的反证一条没少：F13 自研壳 28 轮里**仍有 1 次真越线**（`zE50f13q_b2` −13.1µs）、
   耐受仍按轮 max 中位算（F13 +11.8µs ／ C69 +26.2µs）、**P5 灰色带**仍挡着 K=52 追加、K=51 跨壳**不一致**（§5.5.62）。
   本次那发 F13 锚 +24.8µs 与「耐受 +11.8µs」不矛盾：单发不改变分布读数。
5. **不声称 GitHub CI 通过**（Actions 与 combined status 查无可用记录）。
6. 本批 0 判分口径改动、0 `run31.sh` 改动（仍 `35c1b051`）、0 cuPHY 代码改动。

## 7 落档
原件在 `.31:~/wzong/workspace/airan/runs31/{zG50c69w_g1,zE50c69w_a1,zG50f13w_g1,zE50f13w_a1}` 与同名 `*_probe1s/`；
归档 `silicraft:airan/evidence/patches1226/k50swg_1227/`（`commands.sh` 指向 fork 的 `opt/scripts/k50swg_1227.sh`，不放脚本副本；`manifest.md5` 逐件校验）。
