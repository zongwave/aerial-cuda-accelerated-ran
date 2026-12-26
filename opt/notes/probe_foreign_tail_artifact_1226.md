# 窗内探针的 `foreign` 该怎么引用：轮尾残留 ≠ 外部扰动（12‑26 安静窗三轮实测）

## 0 一句话
F13@K=50 安静窗批次里，`foreign>0` 的拍**全部落在收摊前的最后 2~4 拍**，形态一律是 `pid:MEM:?`
（`?` = 那一拍 `/proc/<pid>` 已经没了）。这些是**自家 bench 与 measure.py 退场时 NVML 计算进程表里的残留**，
不是外部进程。⇒ 引用"窗里有没有别人"只能引用 **`foreign_beats_body`**（去掉窗尾 15s 的那一栏）。

## 1 实测（三轮，`runs31/zE50f13q_b{1,2,3}_probe1s/window_probe1s.txt`）
| 轮 | 总拍 | foreign 拍（行号） | 落在哪 | 条目 |
|---|---|---|---|---|
| b1 | 2139 | 2（2135、2136） | 窗尾（收摊前 ~4s） | `3760642:286:?` |
| b2 | 2172 | 2（2169、2170） | 窗尾（收摊前 ~3s） | `3977136:286:?` |
| b3 | 2197 | 3（2193~2195） | 窗尾（收摊前 ~4s） | `13135:484:?`、`10313:286:?` |

三枚 pid 与当轮 harness 的进程号只差几个号；12‑26 20:1x 抓现行时对过一次：`10313` 就是本轮的
`measure.py`（命令行 = `…/venvs/oran31/bin/python3 measure.py --yaml …/airan/cmcc/… --cuphy …/airan/bench_clone …`），
`13135` 就是本轮的 `cubb_gpu_test_bench`。等跟手脚本读到 `/proc` 时两者都已退出 ⇒ 名字读成 `?`。
量测中段（前 2100+ 拍）**foreign 恒为 0**、`apps_ok=1` 恒成立（没有"没查到"的拍）。

## 2 为什么探针会把自家算成 foreign（机理，不是猜测）
`inwindow_probe_1226.py:classify()` 的次序是：先看 pid 在不在 `self_pids_of(self_mark)` 里，
**不在**才去读 `cmdline` 取名。退场竞态下：`nvidia-smi` 的计算进程表还没摘掉这一行，
`/proc/<pid>` 已经没了 ⇒ ①`self_pids_of` 遍历 `/proc` 时抓不到它（**self 判据本身就依赖 /proc 存在**）；
②`cmdline()` 返回空串 ⇒ 名字落成 `?`。两个条件同时成立，形状就是 `pid:MEM:?`。
所以这不是"路径锚选错了"（锚 = `/home/ft/wzong/workspace/airan`，与 measure.py/bench 的命令行都对得上），
而是**退场瞬间的采样竞态**。

## 3 定了的规则（读数侧，不动判分）
`probe_round_window_1226.py` 从此把 foreign 拆成两栏，并把归属可疑的条目单独标注：
* `foreign_beats_body`：去掉窗尾 `--tail-s`（缺省 15s）之后的 foreign 拍 ⇒ **要论证"卡上没别人"只认这一栏**；
* `foreign_beats_tail`：窗尾那几拍，单列不混算；
* `foreign_procs[].in_tail_only` / `.cmdline_gone`：只在轮尾出现、且 `/proc` 已消失 ⇒ **归属未定**；
* 当 body=0 而 total>0 时，读数正文自动写一句"**不能**据此写『外因（有观测）』"。
自检：`selftest_probe_round_window_1226.py` **45/45**（新增 15 例钉这两栏与 `--tail-s` 旋钮方向；
同日夜里该支升到 **65/65**，见本 note §6）。

## 4 对本批判读的影响（预登记 `f13_k50_quiet_prereg_1226.md` §4 第二档）
第二档原文要求"恰 1 轮 FAIL ⇒ 必须在该轮探针档案里找 `foreign>0`：找到 ⇒ 记外因（有观测）"。
按本 note 的实测形状，**本批出现的 foreign 一条都不能算外部观测** ⇒ 若最终恰 1 轮 FAIL，
只能按"找不到证据"那一支写成 **`原因未定`**（预登记同时写明：两种写法都不作废该轮）。
本 note 只是把"找到"二字定义清楚（要有归属），**不放宽也不加严任何轮次**，预登记正文一字未改。

## 5 待办（等这批六轮跑完再做，不改在跑的探针）
* 探针本体：`cmdline` 读不到时做**二次确认**（同一拍内隔 50~100ms 重查 NVML + 记录 `ppid`/`etime`），
  把退场竞态从"foreign"里摘干净；
* 读数器：若能拿到 `etime`，可直接把"晚于本轮 bench 出生、早于收摊死掉"的条目自动归 self。
* 两件事都在**六轮跑完之后**做 —— 中途换探针 ⇒ 与 b1..bN 裂成两套读数。

## 6 §5 那两条待办已做完（12-26 23:0x UTC，fork §5.5.73；**第二批六轮跑完才同步到 `.31`**）
* 探针：`classify()` 多一个 `still` 入参 ⇒ 同一拍内隔 `--recheck-s`（缺省 80ms）**重查一次 NVML**，
  "在表里但 `/proc` 读不到"**且**二次确认已消失的条目记 `stale`（`stale=n sapps=[…]`）**不再记 foreign**；
  重查失败 ⇒ 不剔除（宁多报不漏报）；名字读得到的永远进 foreign。
* 归属：新栏 `fmeta=[pid:ppid:年龄s]`（`/proc/<pid>/stat`，注意 comm 带空格括号 ⇒ 从最后一个 `)` 之后切）
  ⇒ 读数器给每条 foreign 标 `born_after_probe_start`（窗内出生 vs 窗开前就在）。
* 顺带修掉一处误读：body=0 时旧读数一律写"退场残留"，但 `.30` 冒烟里一个 4s 短窗把**常驻** vLLM worker
  （年龄 5155236s、名字读得到）也写成了残留 ⇒ 现在只有全部条目 `cmdline_gone` 才那么写，否则明确写
  "body=0 只是短窗 + `--tail-s` 的口径后果，不能据此写窗内干净"。
* 自检：`selftest_inwindow_probe_1226.py` **14/14 → 25/25**；`selftest_probe_round_window_1226.py` **45/45 → 65/65**
  （都是**合成档案**自检，另有一次 `.30` 只读真 NVML 冒烟；**不是 GPU 判分实测**）。
