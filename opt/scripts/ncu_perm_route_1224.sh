#!/bin/bash
# ncu_perm_route_1224.sh —— "ncu 该走免 sudo 还是直接 sudo"这条判据**只写在这里一处**（12-24）
#
# 为什么值得单独一枚文件：`RmProfilingAdminOnly: 1` 的机器上，非 root 采计数器**必定**失败，
# 而 ncu 不当场报错——它先陪整轮 bench 跑完（K=50 一臂 ≈40 分钟）才在末尾吐 ERR_NVGPUCTRPERM。
# 12-24 每一臂都白烧这 40 分钟（c4 基线 16:32→17:22 里真正采集只有 ~9 分钟），
# 下行归因棒是"四颗核各一臂" ⇒ 不修就是再白烧近 3 小时。
# 判据原先只存在于"跑一枪看看"这个隐含假设里 ⇒ 抽出来，给它的真值表配一条 0 板窗自检。
#
# 测试缝：NVIDIA_PARAMS=<假 params 文件>、UID_OVERRIDE=<假 uid>（只在沙盒里用，真机一律不设）
# 输出：stdout 一行，`sudo` 或 `nosu`
ncu_perm_route() {
  local admin uid params=${NVIDIA_PARAMS:-/proc/driver/nvidia/params}
  admin=${ADMIN_ONLY_OVERRIDE:-$(awk '/RmProfilingAdminOnly/{print $2; exit}' "$params" 2>/dev/null)}
  uid=${UID_OVERRIDE:-$(id -u)}
  # 只有"驱动明确说只允许管理员" **且** "自己不是 root"才直接走 sudo；
  # 读不到 params（不同内核/驱动、容器里没挂 /proc/driver）⇒ 保守回退到老的"先试免 sudo"。
  if [ "$admin" = "1" ] && [ "$uid" != "0" ]; then echo sudo; else echo nosu; fi
}
