# 邻居取样器怎么用（`neighbor_watch_1228.py` / `neighbor_report_1228.py`）

## 0 它买的是什么
12-28 之前，"这一窗有没有别人"只有两份档案可引，而它们**都只覆盖我们那张卡**：
`gpu_guard … other=[]`（只 `pgrep` 自家 bench）与 1s 探针的 `foreign`（挂在**目标卡**上非 self）。
⇒ 另外七张卡从来没有档案（`opt/notes/gpu_identity_1228.md`）。
本工装每 5s 抄一次**整机** `--query-compute-apps`，连"这一拍到底查成没查成"一起落档，
让"跨窗绝对余量不可比"这类判断**有数据可引**，而不是靠事后 `ps` 撞运气。

## 1 接线（照抄探针那套，**不碰 `run31.sh`**）
`tools/run31.sh` 的 md5 `35c1b051` 是身份门的一部分 ⇒ 取样器只能是**批次壳的旁挂**：

```bash
# 起轮之前（duration 给到整批预算，或每轮各起一份）
setsid nohup taskset -c 0,1 python3 tools/neighbor_watch_1228.py \
    --out runs31/<批名>_nbr --duration <批预算秒> --interval 5 \
    </dev/null >>runs31/<批名>_nbr/watch.stderr 2>&1 &
sleep 1; pgrep -af neighbor_watch_1228.py | head -1     # 另起一条验活（nohup 不带 setsid 会被连带杀掉）
# 收摊后
pkill -f "neighbor_watch_1228.py --out runs31/<批名>_nbr" || true
python3 tools/neighbor_report_1228.py runs31/<批名>_nbr/neighbor.txt --json-out runs31/<批名>_nbr/report.json
```
`taskset -c 0,1` 是硬要求：跑分轮占着 node4 的 64-79，取样器不许去抢那 16 个核（同 §5.5.69 的探针）。

## 2 读法（三条口径，写报告时照抄）
| 看到的 | 只能写成 | 不许写成 |
|---|---|---|
| 某卡 `有邻居进程（见 foreign_procs）` | "该卡第 N~M 拍有 pid=… 的进程，显存峰值 …MiB" | "邻居把我拖慢了"（要归因得对齐到轮内时刻与槽位） |
| 某卡 `取样期间未见计算进程（≠ 确认无人：只覆盖 apps_ok=1 的 N 拍）` | 原样引用，带 coverage | "干净/无邻居/整机安静" |
| `coverage < 1.0` | "有 K 拍 `nvidia-smi` 查询失败 ⇒ 那 K 拍既不算有也不算没有" | 把失败拍当"没有" |
| `beats_body` < `beats` | 引用**body**（去掉轮尾 3 拍） | 把我们自己收摊的竞态读成邻居扰动 |

## 3 用之前必须做的事（口径纪律）
1. **批次预登记先行**：本文件只是说明，不是任何批次的预登记。哪一批要用它，
   就得在该批预登记里写死：取样窗口（整批 or 逐轮）、引用栏（`foreign_beats_body` 同族的 body）、
   coverage 下限（低于多少 ⇒ 这一轮的邻居读数**不作数**），以及"邻居读数只作解释、不进判据"。
   **先 push 预登记，再起批**（与所有新口径同一条纪律）。
2. **只收紧不放宽**：本工装产生的读数**不参与** PASS/FAIL；不得拿它给已判轮次翻案，
   也不得据此把某轮从 FAIL 改判 PASS（反向也不许：单凭"邻居在场"作废一轮，要有轮内时刻对齐）。
3. **不给历史批次补造档案**：12-25 起那 40 多轮在这一点上**永久是盲区**，只能在文档里注明"未取证"。

## 4 自检
`opt/scripts/selftest_neighbor_watch_1228.py` **19/19**（合成档案 + 合成 `nvidia-smi`，**不是 GPU 实测**）：
取样器三格（邻居可见 / `offcard` 会亮 / `rc≠0` 记 `apps_ok=0`）、读数器四格
（`apps_ok=0` 不算有也不算没有、coverage 分母、轮尾 body 单算、措辞不许外推）、
外加两格负控：同一幕喂给旧形状（只记自家 pid 的 `gpu_watch.txt`）**必然**看不到邻居，
且仓库里的 `run31.sh` 到今天仍是那个形状 ⇒ 洞是真的、补的是真层。
开发时踩到的两个坑记在文件头注释里：卡表要当 `printf` 的多个参数写（换行拼进 shell 会被当新命令）；
"自家进程"的桩必须是真实存在的 pid，且**认亲要用整条 cmdline**（真 bench 的 vectors 路径常在 48 字之后）。

## 5 启用清单（**下一批上板前照勾，缺一条就不许起批**）

工装在仓库里躺着 ≠ 它在板上生效。12-28 04:2x 实测：`.31:~/wzong/workspace/airan/tools/` 里
`ls | grep -c neighbor` = **0** ⇒ 那两支 py 从来没上过板，`c69k49_1228` 整批在这一点上仍是盲区。

1. **先 push 该批预登记**，里面逐条写死：取样窗口（整批 / 逐轮）、`beats_body` 口径（去轮尾 3 拍）、
   coverage 下限（低于它只能写"取样不足"，不许写"无邻居"）、以及**"只作解释不进判据"**那句话。
2. **再 rsync 两支 py 上板并验 md5**（缺一份就 `exit 2`，不许"这轮先不管"）：
   `neighbor_watch_1228.py` = `1a00a5f9…`、`neighbor_report_1228.py` = `52181ef7…`（正本 = 仓库 `opt/scripts/` 下同名件）；
   同步后 `md5sum` 逐字对上再往批次壳里接线，并把这两枚 md5 抄进该批的 `provenance` 段。
3. **接线只许旁挂**：`taskset -c 0,1`、`setsid nohup … </dev/null &`、**另起一条验活**；
   `tools/run31.sh` 仍 `35c1b051` 一字不改。
4. 收摊时 `neighbor.txt` + `report.json` + `watch.stderr` 三件一起入档，
   并在结果笔记里按 §2 的三条口径措辞写，**不许**写成"已证明无邻居 / 宿主安静"。
5. 起批前若发现 `run31.sh` 或取样器的 `taskset` 绑定有任一变动 ⇒ 先停下来对账，别用"应该没影响"过。
