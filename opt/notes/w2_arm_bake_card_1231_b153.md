# W2 立臂操作卡（棒 153 成文，0 板动作）——wuyi 专用：从快照到 `new_arm.md5` 的照抄链
> 本页 = 把 w2 页 §12 正文③ + §9 b132 操作学 + §16 语义门**合成可照抄命令**，零新机制、零新读数；
> 判据正本仍 = w2 页 §1/§6。执行者 = wuyi（立臂归 kernel 职责）；本页是接口/流程件。
> **碰板边界**：第 1~5 步全在驱动机 .30 CPU，解闸前即可做完；第 6 步（上板部署+导出 md5）碰板，
> 仅在 `W2_USER_NOD=YES` 执行日做——板上零自造，臂 = 本地构建产物的原样搬运。

## 0 在册输入（先核 md5，任何一条红 = 停手汇报）
| 件 | 路径 | 钉 |
| --- | --- | --- |
| 干净补丁 overlay | `airan/optwork/w2_ab_prereg_1231_b128/ov_w2/ch_est.cu` | `395ad11b`（一字不改，改动只有头部 bake 4 行） |
| D15 快照（只读+普查基线） | `/home/ft/wzong/workspace/upstream/repro_b_sass_opt_cmcc-l20-d15_1230_121708` | 基线 .so = `$R/src/build-check/cuPHY/src/cuphy/libcuphy.so` |
| bake 形先例（实物在盘） | `…/build_rehearsal_1231_b132/src/cuPHY/src/cuphy/ch_est/ch_est.cu` | `aae13f86`（=overlay+首4行；`diff` 见 §2 原文） |
| 演练脚本模板 | `…/build_rehearsal_1231_b132/run_rehearsal2_b132.sh` | 全套构建+普查命令即此件 |
| 语义门脚本 | 仓内 `opt/scripts/armcheck_w2arm_b152.sh` | `414ec4c5`（§16；正控=12×48，基线形必 REJECT） |

## 1 拷贝快照 → 臂工作树
`rsync -a --exclude build-check $R/src/ <臂树>/`（b132 形；`build-check/` 系快照自带构建物，只留作普查基线，勿带进臂树）。

## 2 bake（宏进全量构建的唯一正路，b132 run1 硬教训）
臂树 `cuPHY/src/cuphy/ch_est/ch_est.cu` = `ov_w2/ch_est.cu` 原样 + **文件最前**追加 4 行（原文照抄）：
```c
#ifndef CH_EST_MN_PRE
// W2 arm bake (rehearsal b132): arm-style source default, CRC precedent pattern; -D on cmdline still overrides.
#define CH_EST_MN_PRE 48
#endif
```
**红线：`build_repro.sh` 尾参 `-DCH_EST_MN_PRE=48` 禁用**——只落 CMakeCache 不进 nvcc（`build_run1_reject.log`
实锤：rc=0 实为基线形）。configure 后保险一查：`grep -r CH_EST_MN_PRE <臂build>/**/flags.make` 应为空
（bake 形宏在源码不在 flags，本查专抓"想用尾参"的 run1 形）；终裁在第 4 步 armcheck，不在 grep。
保险查可照抄形（棒 154 修——原写的 `grep -r … **/flags.make` 依赖 globstar，非通用可粘贴）：
`find <臂build> -name flags.make -exec grep -l CH_EST_MN_PRE {} + ; echo rc=$?`　# 期望：无输出（rc=1）

## 3 全量构建（.30，CPU，≈8 min @JOBS=64 nice10）
`BUILD=<臂build> JOBS=64 nice -n 10 bash opt/scripts/build_repro.sh lib`（模板件同 §0 末行）。
产物两枚：`libcuphy.so` + `libcuphy_ldpc.so`。

## 4 三道语义门（全只读，秒~分钟级；任何一道红 = 臂不对，回 §2）
① gate b `.dynsym` S2 旋钮 2/2（build_repro 内建，看 log）；
② 普查对拍 `python3 opt/tools/sassmulti.py <基线so> <臂so>`：真差异**恰 12 枚**且全为
`windowedChEstPreNoDftSOfdm`（各 +136~288 条）；其余差异须为 70/70 对称 name-only 伪项（匿名命名空间
TU 哈希，b132 已归因）；ldpc 库 `differing=0`（361 核）；
③ **`bash opt/scripts/armcheck_w2arm_b152.sh <臂libcuphy.so>` ⇒ PASS(12×REG48)**。
（负形速记：基线形 = `6×71+3×77+3×78`，§16 在册实测；枚数同为 12，**只比枚数会漏，必看 REG**。）

## 5 证据落盘（随臂支提交）
`artifacts_md5.txt` / `res_usage_full.txt` / 两份 sassmulti 输出 / armcheck 打印，格式对齐
`build_rehearsal_1231_b132/` 在册件即可。

## 6 执行日段（解闸后；碰板）【棒 154 完整性回审改写】
两枚 .so 原样 scp 到板 `$P/libs/w2ab/` → `md5sum` **本地**产物（即第 3 步原始件）输出原样两行落驱动机
`optwork/w2_ab_prereg_1231_b128/board_run/new_arm.md5`（驱动 `read` 吃的就是 `md5sum` 原生格式）。
**机理（为何本地导出而非板端导出）**：驱动远程门验"板端 libs/w2ab md5 == new_arm.md5"——本地导出时
该门验的臂语义 = 第 4 步 armcheck PASS 的同一枚臂（语义传递闭包），且 scp 半路断/串树恰被该门 die rc=2
强制抓住；若从板端产物导出则门退化为自证（棒 152 §16 抓的正是这个形）。板端复跑 armcheck **降级为
可选第三层**：在册无板上必有 `cuobjdump` 的实证（b122 SASS 转储系本地半区口径），不得当前置。**红线：别拿 scratch 的 `d432b13c` 预填**——匿名命名空间 TU 路径哈希，
跨目录必不等（§9 原文）；语义真伪的终裁 = 第 4 步本地 armcheck（§16）；new_arm.md5 只做"门验对象 = 已验之臂"的绑定，不承担语义。
此后交回驱动线：T-0 预检（w2 页 §18 快照 v2，接替 §13）→ `--stage0` → `--stage0-pull` → `--stage1`，wuyi 不再介入。

## 7 红线汇总
不动正本树/G11；解闸前不碰板（含只读 ssh 之外的一切写）；零读数、零 `score_run`、候选编号停在 17；
臂 = ov_w2+bake4 行，任何其他改动（含"顺手修"）= 违约，C4 逐位门作废（§8 静态证明的前提是补丁一字未改）。
