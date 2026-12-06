# SpektraLab Harmony (仓颉版)

HarmonyOS NEXT 原生胶片与暗房印相模拟应用，使用 **仓颉（Cangjie 1.2.0）** 实现 100% 原生 UI 与并发暗房调度，并通过仓颉零开销 **C FFI（`foreign func` / `@C`）** 直接链接上游 [`JamesQiu2005/SpektraLab`](https://github.com/JamesQiu2005/SpektraLab) C++20/Vulkan 物理光谱引擎（81 波长 380–780 nm）。

## 核心特性（V1 MVP）

- **纯正上游物理光谱引擎**：交叉编译 `third_party/SpektraLab/engine` 全量 C++20 光谱数学核心、暗房管线与 65 个 Vulkan 1.0 Compute Shader，内置 130 份实测胶片/相纸配置文件（含 Kodak Portra/Gold/Ektar/Vision3/Tri-X/T-Max、Fujifilm Pro 400H/Velvia/Provia/Eterna/Acros II、CineStill 800T、Ilford HP5/FP4/Delta/Multigrade IV RC 等）。
- **100% 纯仓颉应用层**：
  - 零 NAPI 胶水层，直接 FFI 绑定 `spk_engine.h` C ABI 与 OHOS NDK ImageKit 编解码库；
  - `spawn` + `Mutex` + Latest-Wins 并发渲染调度器：拖动滑块实时响应 `live`（1600px），松手自动升级 `preview`（3400px），导出执行 `full` 全分辨率并主动调用 `spk_trim_pool(0)` 回收 GPU 显存池；
  - 移动端 Vulkan 自适应：自动探测真机 GPU `maxStorageBufferRange`，必要时自动开启上游 `striped` 分条带计算。
- **暗房精修与多端自适应**：
  - 手机竖屏 + 平板/折叠屏展开态自动断点分栏布局；
  - 缩放查看、按住对比原图（Before/After）、实时 64-bin 亮度直方图；
  - 免高危权限相册选图（`ohos.want.action.photoPicker`）与免权限系统保存弹窗（`showAssetsCreationDialog`）；
  - 内置真机 Vulkan 硬件诊断与端到端自检（Smoke Test）。

## 构建步骤

### 1. 编译 65 个 Vulkan Compute Shader 并同步引擎资源
```powershell
.\scripts\compile_shaders.ps1
```
脚本会自动检测本地 `glslangValidator`（缺失时拉取 Khronos 官方 `glslang 16.7.0` 至 gitignored 的 `tools/glslang/`），将所有 `.comp` 编译为 `--target-env vulkan1.0` `.spv` 并连同 130 份胶片配置与许可文件同步到 `entry/src/main/resources/rawfile/engine_resources/`。

### 2. 编译打包 HAP
方式 A — 使用命令行脚本（自动设置 `DEVECO_SDK_HOME` 与鸿蒙仓颉 SDK `CANGJIE_HOME`）：
```powershell
.\scripts\build_hap.ps1
```
方式 B — 在 **DevEco Studio 26.0.1（已安装 Cangjie Plugin）** 中打开工程：
1. 配置真机签名：`File > Project Structure > Signing Configs` 登录华为开发者账号自动签名；
2. 连接 HarmonyOS 真机，点击 `Run` 安装并启动。

## 上游引用与开源协议声明（References & Attribution）

本项目在尊重并严格遵循各上游项目开源协议的前提下构建，引用的全部上游项目、数据资产及工具链明细如下：

| 组件 / 资产 | 上游项目 / 来源 | 版本 / 位置 | 开源协议 | 用途说明 |
|---|---|---|---|---|
| **物理光谱胶片与暗房渲染引擎** | [`JamesQiu2005/SpektraLab`](https://github.com/JamesQiu2005/SpektraLab) | Git Submodule `third_party/SpektraLab`（commit `7c3196a`） | **GPL-3.0-or-later** | 核心 C++20 光谱数学库（`spektralab_core`）、暗房管线（`spektralab_pipeline`）、Vulkan Compute 后端（`vulkan_gpu.cpp`）与 65 个 GLSL Compute Shader |
| **物理模型与实测胶片/相纸光谱数据** | [`andreavolpato/spektrafilm`](https://github.com/andreavolpato/spektrafilm)（经由 `SpektraLab/engine/resources` 引入） | `third_party/SpektraLab/engine/resources/` | **GPL-3.0-or-later**（代码） / **CC BY-SA 4.0**（光谱数据与配置文件） | 81 波长（380–780 nm）胶片乳剂、相纸、扫描仪与 minilab 实测物理参数 |
| **SpektraLab 扩展胶片配置** | [`JamesQiu2005/SpektraLab`](https://github.com/JamesQiu2005/SpektraLab) | `third_party/SpektraLab/engine/resources_product/` | **GPL-3.0-or-later** | 黑白胶片（Tri-X / T-Max / HP5 / Delta / Acros II）、CineStill 800T、Portra NC/VC、Fujifilm/Kodak 经典卷与 Ilford Multigrade IV RC 相纸数据 |
| **Vulkan 动态加载器** | [`zeux/volk`](https://github.com/zeux/volk)（上游内置） | `third_party/SpektraLab/engine/third_party/volk/` | **MIT** | 运行时动态 `dlopen("libvulkan.so")`，无静态 Vulkan loader 依赖 |
| **SPIR-V 着色器编译器（构建期）** | [`KhronosGroup/glslang`](https://github.com/KhronosGroup/glslang) | `16.7.0`（构建脚本自动拉取至 `tools/glslang/`） | **Apache-2.0 / BSD-3-Clause** | 构建期将 65 个 `.comp` 计算着色器编译为 `--target-env vulkan1.0` `.spv` |

### 许可合规说明
- 本仓库代码（仓颉应用层、鸿蒙 NDK I/O 封装、构建脚本）及链接的上游 SpektraLab 引擎遵循 **GNU General Public License v3.0 or later (GPL-3.0-or-later)**，完整协议文本见 [LICENSE](LICENSE)。
- 胶片与相纸光谱数据资产遵循 **CC BY-SA 4.0** 协议，完整文本与逐项数据来源说明见 [SPEKTRAFILM_LICENSE.txt](SPEKTRAFILM_LICENSE.txt) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- 商标声明：`Kodak`、`Portra`、`Tri-X`、`T-Max`、`Fujifilm`、`Velvia`、`Provia`、`Ilford`、`HP5`、`CineStill` 等均为其各自所有者的注册商标，此处仅用于标识对应公开技术手册拟合的光谱配置文件。
