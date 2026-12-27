# 离线验收门与 CI（12-27，0 板窗）：复现配方的克隆形状 + "CI 到底有没有"查成事实

## 0 一句话
把"第三方拿到仓库能不能自己判"往前提了两小步：**文档引用门不再依赖读者怎么 clone**（`opt/BRANCHES.txt`），
以及**给了它一个可查证的绿/红**（`offline-gates` workflow，首次绿 run = `010599b`）。
CI 只跑不碰 GPU 的那一半，**不证明性能，也不替代 `opt/scripts/score_run.py` 的判分权**。

## 1 起点：照文档自己做一次 pristine clone
`.30` 上按 `opt/BUILD_REPRO.md` 的复现配方做一次 `git clone --depth 1 -b opt/cmcc-l20`，
然后照着跑仓内离线门（commit `a3a4b56`）：

| 项目 | 结果 |
|---|---|
| `opt/scripts/selftest*` 全表（29 支） | **29/29 rc=0** |
| `opt/scripts/check_doc_refs.py` | **rc=1，9 处"悬空引用"** |

9 处全是**分支名**：`opt/cmcc-l20-c69`（×3）、`opt/cmcc-l20-cand13`（×2）、`-c4onf13`、`-c7onf13`、`-c9crcasm`、`-f13merge`。
逐枚对 `git ls-remote --heads fork` ⇒ **20 支全在 GitHub 上**，文档没写错，是门在咬假阳性，
而且咬的正是"照文档第一步来复现的人"。

## 2 根因：判定取决于读者本地有哪些 ref
本仓库分支一律叫 `opt/…`，而 `opt/` 同时是真实目录 ⇒ 分支名长得像路径。
门原来的豁免只问 git（`for-each-ref` + `rev-parse --verify`）：
全分支克隆看得见臂支 ⇒ 绿；`--depth 1 -b` 单支克隆看不见 ⇒ 同一份 commit 同一份文档 rc=1。
这条洞 12-25 记过一次（当时刻意把远端跟踪分支算进来），但**没解决"判定依赖 clone 形状"本身**。

## 3 修法：把"已 push 分支清单"变成仓库内容
* 新增 `opt/BRANCHES.txt`：20 支已 push 分支（12-27 以 `git ls-remote --heads fork` 为准），
  文件头写死维护规则——**分支先 push、再加行、才准被文档引用**；删支/改名同步改行；
  重生成命令也写在文件里。
* `opt/scripts/check_doc_refs.py`：豁免的第一判据改成查这份清单，本地/远端 ref 降级为兜底；
  清单缺失时退回旧行为 ⇒ 老 commit 的检出不会被这份新文件本身卡住；
  PASS 与 MISS 两行都打"分支名已豁免 N 处"，红的时候看得出是谁在兜底。
* `opt/scripts/selftest_check_doc_refs_1225.sh` 5 例 → **8 例 / 12 项断言**，新增三例专门防"清单变成万能钥匙"：
  f 清单里有 + 本地无 ref ⇒ 放过（正是这次复现的浅克隆）；g 清单外且不存在 ⇒ **仍 rc=1**；
  h 清单存在时假文件引用 ⇒ **仍 rc=1**。
* 回归：工作树仍 **PASS 376 处**（受检引用一处没少，豁免 9 处）；
  那个失败过的浅克隆从 **rc=1 / 9 MISS** 变成 **rc=0**。
  提交 `74ceb74`。

## 4 "GitHub Actions 到底有没有" —— 查成事实（12-27 19:4x UTC，匿名可查）
| 端点 | 结果 |
|---|---|
| `GET /repos/zongwave/aerial-cuda-accelerated-ran/actions/workflows` | 200，`total_count=0` |
| `GET /repos/…/actions/runs` | 200，`total_count=0` |
| `GET /repos/…/commits/<tip>/status` | 200，`state=pending`，`statuses=[]` |
| `GET /repos/…/commits/<tip>/check-runs` | 200，`total_count=0` |
| 对照 `GET /repos/NVIDIA/aerial-cuda-accelerated-ran/actions/workflows` | 1 条：dynamic Copilot PR reviewer |

⇒ 此前台账里那句"Actions 查无记录 ⇒ 不得声称 CI 通过"的**真实原因**是：这个仓库从来没有 workflow 文件，
所以永远不会产生 run。台账口径因此改成一句更准的：**本交付链此前没有 CI；12-27 起有 `offline-gates`，
它只覆盖离线门那一半**（见下）。"不得据此声称性能被 CI 验证过"仍然成立。

## 5 三条 run 的账（红两次才拿到能读的诊断通道）
| run | commit | 结果 | 事实 |
|---|---|---|---|
| #1 `52162572401` | `8e28273` | 两个 job 都红 | 匿名读 `…/actions/runs/<id>/logs` 拿不到日志；公开可读的只有 `…/check-runs/<id>/annotations`，而它当时只有一句 `Process completed with exit code 1.` |
| #2 `52163498820` | `0046509` | 红 | annotation 说清了：唯一失败是 `selftest_repro_build_sass_1225.sh`，末 6 行 `没有 /usr/local/cuda-12.8/bin/nvcc` ⇒ **runner 不是构建机**，那一格要求先过 nvcc 前置门；另一个 job 的 `git clone --depth 1 file://<workspace>`（从浅仓库再克隆）`rc=128` |
| #3 `52164998826` | `010599b` | **completed success** | annotation：`runner 工具齐全` / `CUDA 12.8 nvcc 已装上 ⇒ 构建机前置门自检真跑` / `自检计数：真跑 28 支，显式跳过 1 支` / `克隆形状模拟：远端跟踪 ref 从 1 条删到 0 条`（门仍 PASS） |

由此定死的三条 CI 写法（都是踩出来的）：
1. **一切诊断走 annotation**（`::error::` / `::warning::` / `::notice::`），因为匿名读不到 log；
2. **前置缺失 ≠ 代码坏了**：缺板卡的 `selftest_replay_pguard_1225.sh` 显式 SKIP 并打 warning，
   `selftest_repro_build_sass_1225.sh` 只有在装上 CUDA 12.8 nvcc 时才计入"真跑"；
   汇总里"真跑 N / 跳过 M"分开打——**没真跑过的自检不许冒充 PASS**；
3. 不用 clone-from-shallow。要"读者看不到别的分支"那个形状，直接 `git update-ref -d` 删掉 `refs/remotes/*`
   再跑门（本地实测 `before=2 → after=0 ⇒ 门仍 rc=0`）。

## 6 边界（写在这里，别让绿 run 被读多）
* 绿 run 只说明：**文档引用门 + 28 支离线自检 + 少 ref 形状下的文档门**在当前 tip 上都过。
* 它不含 GPU、不含编译（只装了 nvcc 给前置门自检用）、不含容量轮、不含位级 golden；
  容量与位级的判定权仍在 `opt/scripts/score_run.py` + `airan/evidence/` 里的档案原件那一侧。
* 交付口径不受本文件影响：**K=49 boost + 臂 F13**；升 K=50 / 换臂 C69 / 豁免 P5 = 用户裁定。
* 判分口径、`tools/run31.sh`（仍 `35c1b051`）、CMCC 冻结配置零改动。

## 7 第三方怎么自己重放（不联网、不碰卡，约 5 分钟）
```bash
git clone --depth 1 -b opt/cmcc-l20 <本仓库> /tmp/repro && cd /tmp/repro
python3 opt/scripts/check_doc_refs.py          # 期望 rc=0；计数 = 当前 tip 的全部文档内路径引用（本文件也计进去），分支名一律走豁免
for f in opt/scripts/selftest*; do
  case "$f" in *.py) python3 "$f";; *) bash "$f";; esac   # 期望逐支 rc=0
done
# CI 那一侧的等价证据（匿名可读）：
#   GET /repos/zongwave/aerial-cuda-accelerated-ran/actions/runs?per_page=1
#   GET /repos/…/actions/runs/<id>/jobs
#   GET /repos/…/check-runs/<check_run_id>/annotations
```
