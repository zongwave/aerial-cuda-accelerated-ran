> ## ⚠ 这个分支是 **26-3 迁移基线**，不是交付档
>
> 本分支 = `opt/cmcc-l20`（26-2 基）rebase 到上游 `1e1dc27` "Release 26-3" 的结果。
> **交付档仍在 `opt/cmcc-l20`**：下面 README/OPTIMIZATIONS/BUILD_REPRO 里所有 K 档位数、
> 产物 md5 锚点、逐核 SASS 期望值、`S2_*` 旋钮，说的都是 **26-2 那一支**。
> 26-3 上部分优化被上游用另一套设计取代（DL CRC 分段/aligned+consumeSegments、per-UE 偏移预计算），
> S2 融合簇整簇回退 ⇒ 本分支**未在板上跑过任何一轮 golden / 容量**。
> 逐枚处置、口径作废清单、构建配方变更、下一步验收顺序：见 **`opt/BASE_BUMP_26R3.md`**。

> ## 本分支不是上游：`opt/cmcc-l20` = CMCC L20 单卡调优分支
>
> 这一支在 [NVIDIA 上游](https://github.com/NVIDIA/aerial-cuda-accelerated-ran) 之上做了
> 面向 CMCC 测试规范的 cuPHY 算子优化与跑分修复，改动集中在 `cuPHY/`、`cuPHY-CP/`、`testBenches/`
> 与仓库自带的复现工装 `opt/`。
>
> * **改了什么 / 为什么 / 各自赚了多少** → `opt/OPTIMIZATIONS.md`
> * **从本分支重建并对上交付库（验收门 + 坑表 + 产物 md5 指纹）** → `opt/BUILD_REPRO.md`
> * **已交付档**：**单张 L20**、不锁频、不改精度、与 CMCC 参考逐位一致 ⇒ **K=49 小区 10/10 通过**
>   （`PUSCH1` max 1229.8~1239.9µs，预算 1250µs）。K=50 是更紧的判据档：**容量门已按"同臂 ≥6 轮"结清**
>   （裸 clone 自产整栈 6 枚 PASS，最差余量 +16.6~+17.6µs），**跨壳确认也已成立**（12-23 07:25 UTC 第 2 枚
>   仓库壳轮逐通道偏差全在同臂自身散布内，判据一字未改）⇒ 换档只差一次**人来拍板**的决定与报告改口径；
>   两档余量其实同档（K=50 有 2/9 枚被 PDSCH 单槽尖刺打到 15µs 线下，K=49 记载的余量也覆盖 10.1µs），
>   逐条账目写在 `opt/BUILD_REPRO.md`。
> * ⚠ **带（band）自带"机器"这一维**：上面 K=49 那 10 轮测在训练机 `.12`，该机 12-22 06:2x UTC 下线、
>   原始档案连同那张卡的 uuid 一起消失。**换机之后只许与同机的带比**——机器键取每轮 `summary.txt`
>   首行 `gpu=<index>(GPU-…)` 里的目标卡 uuid；跨机带差**既不算回退也不算改进**，只作参照
>   （已经踩到一次：见 `opt/BUILD_REPRO.md`「带只能在同一台机器上比」）。
>
> 复现路径（编译机需 CUDA **12.8**；三个 `.h5` 测试向量由 CMCC 提供、不在仓库里，
> 取到后**先对 `opt/BUILD_REPRO.md` 里的 sha256**，跑分脚本现在也会自己验）：
>
> ```bash
> git clone -b opt/cmcc-l20 https://github.com/zongwave/aerial-cuda-accelerated-ran.git
> cd aerial-cuda-accelerated-ran
> bash opt/scripts/check_env.sh                      # 先体检仓库外的 5 件外部输入
> bash opt/scripts/build_repro.sh bench              # configure→编译→验收门→产物 md5
> VECTORS=<CMCC向量目录> GPU=0 CONFIG=opt/configs/cmcc_tdd_k49.yaml \
>   bash opt/scripts/run_cmcc_bench.sh golden 49     # 位级门：期望 [ref_check 49 cells] PASS
> VECTORS=<CMCC向量目录> GPU=0 CONFIG=opt/configs/cmcc_tdd_k49.yaml \
>   bash opt/scripts/run_cmcc_bench.sh cap 49        # 容量门：同臂连跑 >=6 轮
> ```
>
> 一句话口径：**代码、编译配方、CMCC 冻结配置、跑分与判据脚本全在这一支里；缺的只有 CMCC 的测试数据包。**

# NVIDIA Aerial™ CUDA-Accelerated RAN

## Overview
NVIDIA Aerial™ CUDA-Accelerated RAN is a part of [NVIDIA AI Aerial™](https://developer.nvidia.com/industries/telecommunications/ai-aerial), a portfolio of accelerated computing platforms, software and tools to build, train, simulate, and deploy AI-native wireless networks.

Documentation for AI Aerial™ can be found [here](https://docs.nvidia.com/aerial/index.html).

The following AI Aerial™ software is available as open source:
- NVIDIA Aerial™ CUDA-Accelerated RAN (this repository)
- [NVIDIA Aerial™ Framework](https://github.com/NVIDIA/aerial-framework)
- [NVIDIA Aerial™ Omniverse Digital Twin (client)](https://github.com/NVIDIA/aerial-omniverse-digital-twin)
- [NVIDIA AI Aerial™ Sample Applications](https://github.com/NVIDIA/aerial-sample-apps)
- [NVIDIA Agentic System Level Optimizer (ASLO)](https://github.com/NVIDIA/aslo)

Updates on new software releases, NVIDIA 6G events and technical training for AI Aerial™ are available via the [NVIDIA 6G Developer Program](https://developer.nvidia.com/6g-program).

The **Aerial CUDA-Accelerated RAN** SDK includes:

- **GPU-Accelerated 5G PHY (cuPHY)**: CUDA-based physical layer processing for 5G NR including channel coding (LDPC, Polar), modulation/demodulation, MIMO processing, and channel estimation
- **GPU-Accelerated MAC Scheduler (cuMAC)**: High-performance L2 scheduler acceleration for resource allocation and scheduling
- **Python API (pyAerial)**: Python bindings for AI/ML research and integration with frameworks like TensorFlow and Sionna
- **5G Reference Models (5GModel)**: MATLAB-based 5G waveform generation and test vector creation based on 3GPP specifications
- **Containerized Environment**: Docker-based development and deployment; the container image is built from this repository

### Repository Structure

```
aerial-cuda-accelerated-ran/
├── cuPHY/              # CUDA-accelerated Physical Layer (L1)
├── cuPHY-CP/           # Control Plane and integration components
│   ├── aerial-fh-driver/    # Fronthaul driver for O-RAN interfaces
│   ├── cuphycontroller/     # PHY controller
│   ├── cuphydriver/         # PHY driver
│   ├── cuphyl2adapter/      # L2 adapter
│   ├── ru-emulator/         # Radio Unit emulator
│   ├── testMAC/            # Test MAC implementation
│   ├── container/          # Container build scripts and recipes
│   ├── data_lake/          # data lake and E3 agent
│   └── e3agent-standalone/ # E3 Agent standalone
├── cuMAC/              # CUDA-accelerated L2 Layer
├── cuMAC-CP/           # MAC Control Plane components
├── pyaerial/           # Python API and ML/AI tools
├── 5GModel/            # TV generation for cuPHY and cuBB verification
├── testBenches/        # Test benches and performance measurement tools
├── testVectors/        # Test vectors for validation
├── agentic_workflows/  # Agentic optimization tasks (ASLO)
└── cubb_scripts/       # Build and automation scripts
```

## Getting Started

### Third-party software and materials

This project will download and install additional third-party open source software projects. Review the license terms of these open source projects before use.

The container build recipes also retrieve separately licensed NVIDIA software. See the notice and disclaimer in [LICENSE](LICENSE).

### Building and Using the Container

```bash
# Clone repository
git clone --recurse-submodules https://github.com/NVIDIA/aerial-cuda-accelerated-ran.git
cd aerial-cuda-accelerated-ran

# Enable git LFS and pull files
sudo apt install git-lfs && git lfs pull

# Build the container image once, on the machine that will run it (about 10 minutes).
# See cuPHY-CP/container/README.md for the prerequisites.
(cd cuPHY-CP/container && ./build_base.sh && ./build_devel.sh)

# Start interactive development container
./cuPHY-CP/container/run_aerial.sh

# Inside container: Build SDK
./testBenches/phase4_test_scripts/build_aerial_sdk.sh
```

### Running the Control-Plane Unit Tests

The control-plane (cuPHY-CP) unit and integration tests run with CTest inside the container, on a server with an
NVIDIA GPU. For the presets, filters, test vectors and side effects, see
[Running the control-plane tests](cmake/README.md#running-the-control-plane-tests-ctest).

The [Quickstart Guide](https://docs.nvidia.com/aerial/) in the documentation covers the same steps for a provisioned server.

- For a persistent/detached container and attach workflow, see `AGENTS.md` -> Container -> Detached mode.

### Further Information

Visit the full documentation at [NVIDIA Docs Hub](https://docs.nvidia.com/aerial/)

## Contribution Guidelines
- This project is currently not accepting contributions.

## Security
- Vulnerability disclosure: [SECURITY.md](SECURITY.md)
- **Do not file public issues for security reports.**

## Support
- **Level**: Maintained
- **How to get help**:
  - File issues on GitHub for bugs and feature requests
  - Join discussions for questions and community support

## License
This project is licensed under the Apache License 2.0 - see the [LICENSE](LICENSE) file for details.

The agent skill in `skills/aerial-sdk-troubleshooting/` is dual-licensed under
CC-BY-4.0 AND Apache-2.0. See [the skill LICENSE](skills/aerial-sdk-troubleshooting/LICENSE)
for the copyright notice, scope, and full license texts. All other repository
content remains licensed under Apache 2.0 as described in [LICENSE](LICENSE).

**Note**: Some dependencies may have different licenses. See [ATTRIBUTION.rst](ATTRIBUTION.rst) for third-party attributions in the source repository.

## Citation

If you use NVIDIA Aerial™ CUDA-Accelerated RAN in your research, please cite:

```bibtex
@software{nvidia_aerial_cuda_accelerated_ran,
  title = {NVIDIA Aerial™ CUDA-Accelerated RAN},
  author = {NVIDIA Corporation},
  year = {2025-2026},
  url = {https://github.com/NVIDIA/aerial-cuda-accelerated-ran}
}
```
