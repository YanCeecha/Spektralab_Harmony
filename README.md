# SpektraLab Harmony 2.0 (仓颉版)

HarmonyOS NEXT 原生胶片与暗房印相模拟应用，使用 **仓颉（Cangjie 1.2.0）** 实现 **100% 纯仓颉原生 UI、并发暗房调度与鸿蒙分布式能力**，并通过零开销 **C FFI（`foreign func` / `@C`）** 直接链接上游 [`JamesQiu2005/SpektraLab`](https://github.com/JamesQiu2005/SpektraLab) C++20/Vulkan 物理光谱引擎（81 波长 380–780 nm）。

> **真机实测基线（Huawei nova 14 Pro · `Maleoon 920C` · Vulkan 1.3.309 · HarmonyOS NEXT API 26）**
> - 交互预览延迟（12.6MP 实拍照片）：**402–624 ms**（相比初版 6432 ms 提速 **10×**）
> - 全分辨率相册导出实测：**3072 × 4096（4.74 MB）**，写入 Display P3 / sRGB ICC 并直接置顶华为图库
> - 16-bit 相机 RAW/DNG 解码：交叉编译 **LibRaw 0.22.2**，支持 ProPhoto RGB 线性 16-bit 解码、Bradford 色域分屏对比与全量 EXIF/日期后背自动读取
> - 引擎自检（81 波长 Vulkan Smoke Test）：`{"ok":true, "gpu":"Maleoon 920C", "vulkan":"1.3.309", "maxStorageMB":1024, "elapsedMs":158.94, "outputColorSpace":"Display P3", "rawDecoder":"LibRaw 0.22.2 (16-bit Linear ProPhoto)"}`
> - 全阶段联调验收（M1–M5）：16-bit 无损 TIFF 归档（`6,144,316` 字节 `1280×800`）、2 帧整卷批量入库、旁轴相机 `960×1280` 实拍直出、130 份胶片动态检索与星标收藏全部通过，详见 [docs/v2_integration_report.md](docs/v2_integration_report.md)

---

## 核心特性（V2.0）

### 1. 纯正上游物理光谱引擎与移动端加速
- **完整 81 波长物理管线**：交叉编译 `third_party/SpektraLab/engine` 全量 C++20 光谱数学核心、暗房管线与 **65 个 Vulkan 1.0 Compute Shader**，内置 130 份实测胶片/相纸配置文件（覆盖彩负 C-41、电影卷 ECN-2、反转片 E-6、经典黑白胶片及 Ilford / Kodak 放大机相纸）。
- **移动端 10× 交互提速**：
  - 后台 `spk_warm_up("kodak_portra_400", "kodak_portra_endura")` 预热管线与着色器；
  - 移动端交互态启用上游原生 `preview_long_edge = 1120` 加速实时渲染，点击「导出」自动走全分辨率 `full` 档并主动调用 `spk_trim_pool(0)` 回收 GPU 显存；
  - 接入无锁跨线程 `spk_cancel(session, NULL)`，新交互在 Vulkan 节点边界立即打断过期任务；
  - 切换相纸优先走 `spk_preview_stock_lut`（`LUT ⚡`），印相调参复用已显影负片走 `spk_reprint`；
  - 完整兼容 **E-6 反转片直扫保护**（自动禁用扫描仪黑白场校正）、**Overscan 齿孔片基边界保护**（自动禁用 `striped` 分条带并按原图坐标系自动匹配 135/120 片门比例）。

### 2. 深度融入鸿蒙生态与原生创新（100% 纯仓颉）
- **沉浸式广色域窗口与端到端 Display P3 色彩管理**：`setWindowLayoutFullScreen(true)` 全屏沉浸暗房 + 精确 `AvoidArea` 避让 + 端到端 Display P3 广色域链路（输入 ICC 自动识别 → 81 波长引擎 → `PixelMap.setColorSpace` → 导出 ICC 写入），支持顶栏实时 `P3 ↔ sRGB` 切换。
- **16-bit 线性相机 RAW / DNG 解码**：静态交叉编译官方 `LibRaw 0.22.2` 至 OHOS `arm64-v8a`，支持 DNG/ARW/NEF/CR2/CR3/RAF 16-bit 线性 ProPhoto RGB 解码与 `@ohos.file.picker.DocumentViewPicker` 选图。
- **「碰一碰」递胶卷与系统卡片分享（ShareKit）**：挂载 `harmonyShare.on('knockShare')` 与 `systemShare.ShareController`，一键递出带 Display P3 成片缩略图与完整物理配方的 `.spkfilm` 胶卷卡片，接收端一键自动装卷并入库。
- **纯仓颉原生「双轨物理胶片相机」**：`kit.CameraKit` + 零拷贝 NDK `OH_ImageReceiverNative` 实时胶片取景器（叠加 `ohos.sensor` Lux/EV 测光表，机械快门直出 81 波长 Vulkan 物理暗房），并行集成华为免权限 `@ohos.multimedia.cameraPicker` XMAGE 原画直拍通道。
- **无服务器跨端分布式配方同步**：基于纯仓颉 `ohos.data.distributed_kv_store`（`spektralab_recipes_kv`, `autoSync: true`），同一华为账号下手机/平板/PC 自动同步自定义胶片配方库。
- **完整 130 份实测胶片/相纸目录与星标收藏**：启动自动扫描 121 款实测胶片 + 9 款相纸，支持实时关键词搜索、`★ 收藏` 分类与持久化星标置顶。
- **全分辨率实时进度条、16-bit 无损归档与整卷导出**：接入 `spk_progress` 实时冲印阶段/进度浮层与一键 `spk_cancel` 中断；支持 **真 16-bit/通道未压缩 RGB TIFF 无损归档**（`DocumentViewPicker.save` 零权限保存至「文件管理」）及 **一卷多图整卷批量导出**。
- **机械线性马达触感**：原生桥接 `libohvibrator.z.so`（`OH_Vibrator_PlayVibration`），在切卷、分屏过中线、滑块落点与导出完成时提供克制微震动。

### 3. 沉浸式暗房 UI 与完整光学工具箱
- **手势与赏片交互**：1×–6× 双指捏合缩放、放大态单指平移、双击复位、单击全屏纯净赏片、分屏卷帘对比（Split Wipe）、按住原图对比（Before/After）、可切换 `LUMA / RGB 三通道 / 隐藏` 64-bin 实时直方图。
- **流畅滑动子菜单**：5 大暗房面板（`胶片 / 显影 / 印相 / 构图 / 配方/导出`）采用连续滑动琥珀胶囊指示条（`240ms FastOutSlowIn`）并与 `Swiper` 横向滑动视图（`260ms FastOutSlowIn`）双向联动；手机竖屏与平板/折叠屏宽屏自动切换布局。
- **专业光学与片基模拟**：
  - 几何无损暗房：经典比例与哈苏 `65:24 XPAN` 宽幅裁剪、-25°~+25° 水平拉直、90° 旋转、水平镜像；
  - 镜头光学滤镜：黑白物理 Wratten 滤镜（`W8/W15/W21/W25/W58`）+ 光学扩散柔光滤镜（`Black Pro-Mist / Pro-Mist / Glimmerglass / CineBloom`）；
  - 90 年代石英日期后背（自动读取 EXIF 拍摄日期，物理曝光至胶片红层）+ `135 / 135_xpan / 135_sprocket / 135_half / 120` 真实齿孔片基边框（自动映射系统 `/system/fonts/HarmonyOS_Sans.ttf`）+ 暗房漏光（`spk_leak_frame.comp`）；
  - RFC-023 场景宽容度物理压缩（`spk_scene_latitude`）、30 步 Undo/Redo、`Preferences` 进度持久化、6 套内置大师配方 + 自定义配方、一卷多图胶卷卷轴（Film Roll）。

---

## 工程目录结构

```text
Spektralab_Harmony/
├── entry/src/main/
│   ├── cangjie/
│   │   ├── index.cj                      # 主暗房 UI（画布手势、滑动 Swiper 面板、完整暗房工具）
│   │   ├── main_ability.cj               # 沉浸式窗口、Display P3 广色域、图库分享入口
│   │   ├── ui_helpers.cj                 # 暗房主题色板、格式化与辅助工具
│   │   ├── core/
│   │   │   ├── render_scheduler.cj       # spawn + Mutex + Latest-Wins + spk_cancel 并发调度器
│   │   │   ├── film_params.cj            # 55 项上游 Wire JSON 参数模型、片门比例与配方序列化
│   │   │   ├── stock_catalog.cj          # 彩负 / 电影卷 / 反转片 / 黑白胶片与相纸目录
│   │   │   ├── media_bridge.cj           # 华为安全图库/DocumentViewPicker/XMAGE 相机与免权限保存桥接
│   │   │   ├── film_share_bridge.cj      # ShareKit 碰一碰递胶卷、系统卡片分享与 .spkfilm 罐序列化
│   │   │   ├── film_camera.cj            # 纯仓颉 kit.CameraKit + NDK 零拷贝实时旁轴胶片相机
│   │   │   ├── darkroom_store.cj         # Preferences 持久化、30 步撤销栈、内置大师配方
│   │   │   ├── distributed_recipe_sync.cj# 鸿蒙 DistributedKVStore 跨端配方同步
│   │   │   ├── light_meter.cj            # 鸿蒙环境光传感器物理测光表与荐卷
│   │   │   └── resource_sync.cj          # rawfile -> filesDir 增量哈希同步
│   │   └── ffi/spk_ffi.cj                # 零 NAPI 仓颉 @C / foreign func 绑定层
│   └── cpp/
│       ├── CMakeLists.txt                # OHOS arm64-v8a 双动态库构建
│       └── src/spk_ohos_io.cpp           # NDK ImageKit/LibRaw 16-bit RAW、Display P3 ICC、零拷贝相机接收器、130 配置扫描、16-bit TIFF 写入
├── third_party/SpektraLab/               # 上游 C++20/Vulkan 引擎 Git Submodule（只读不改）
├── scripts/
│   ├── setup_libraw.ps1                  # 官方 LibRaw 0.22.2 SHA-256 校验拉取脚本（至 gitignored tools/deps/）
│   ├── compile_shaders.ps1               # 65 个 .comp -> Vulkan 1.0 .spv 与资源同步脚本
│   └── build_hap.ps1                     # DevEco + Cangjie SDK 一键签名构建脚本
└── docs/
    ├── plan.md                           # V2.x–V4.x 长期演进总纲（全场景补齐、UI 美学重塑与自研光学引擎）
    ├── v2_plan_list.md                   # V2.0 完整功能路线图与真机验收进度
    ├── v2_integration_report.md          # V2.0 M1–M5 全阶段真机联调验收报告
    └── implementation_plan.md            # V1 MVP 架构调研与实施方案归档
```

---

## 构建与真机部署步骤

### 1. 编译 65 个 Vulkan Compute Shader 并同步引擎资源
```powershell
.\scripts\compile_shaders.ps1
```
脚本会自动检测本地 `glslangValidator`（缺失时拉取 Khronos 官方 `glslang 16.7.0` 至 gitignored 的 `tools/glslang/`），将全部 65 个 `.comp` 编译为 `--target-env vulkan1.0` `.spv` 并连同 130 份胶片配置与许可文件同步到 `entry/src/main/resources/rawfile/engine_resources/`（严格保留 LF 换行符以匹配上游 SHA 校验）。

### 2. 编译打包并安装至真机
方式 A — 使用命令行脚本（自动设置 `DEVECO_SDK_HOME` 与鸿蒙仓颉 SDK `CANGJIE_HOME`）：
```powershell
.\scripts\build_hap.ps1
```
构建产物位于 `entry/build/default/outputs/default/entry-default-signed.hap`，可通过 `hdc install -r` 安装至已连接的 HarmonyOS NEXT 真机。

方式 B — 在 **DevEco Studio 26.0.1（已安装 Cangjie Plugin）** 中打开工程：
1. 配置真机签名：`File > Project Structure > Signing Configs` 登录华为开发者账号自动签名（注意：本地 `build-profile.json5` 中的签名配置与 `.sign/` 切勿提交至版本库）；
2. 连接 HarmonyOS NEXT 真机，点击 `Run` 安装并启动。

---

## 上游引用与开源协议声明（References & Attribution）

本项目在尊重并严格遵循各上游项目开源协议的前提下构建，引用的全部上游项目、数据资产及工具链明细如下：

| 组件 / 资产 | 上游项目 / 来源 | 版本 / 位置 | 开源协议 | 用途说明 |
|---|---|---|---|---|
| **物理光谱胶片与暗房渲染引擎** | [`JamesQiu2005/SpektraLab`](https://github.com/JamesQiu2005/SpektraLab) | Git Submodule `third_party/SpektraLab`（commit `7c3196a`） | **GPL-3.0-or-later** | 核心 C++20 光谱数学库（`spektralab_core`）、暗房管线（`spektralab_pipeline`）、Vulkan Compute 后端（`vulkan_gpu.cpp`）与 65 个 GLSL Compute Shader |
| **物理模型与实测胶片/相纸光谱数据** | [`andreavolpato/spektrafilm`](https://github.com/andreavolpato/spektrafilm)（经由 `SpektraLab/engine/resources` 引入） | `third_party/SpektraLab/engine/resources/` | **GPL-3.0-or-later**（代码） / **CC BY-SA 4.0**（光谱数据与配置文件） | 81 波长（380–780 nm）胶片乳剂、相纸、扫描仪与 minilab 实测物理参数 |
| **SpektraLab 扩展胶片配置** | [`JamesQiu2005/SpektraLab`](https://github.com/JamesQiu2005/SpektraLab) | `third_party/SpektraLab/engine/resources_product/` | **GPL-3.0-or-later** | 黑白胶片（Tri-X / T-Max / HP5 / Delta / Acros II）、CineStill 800T、Portra NC/VC、Fujifilm/Kodak 经典卷与 Ilford Multigrade IV RC 相纸数据 |
| **Vulkan 动态加载器** | [`zeux/volk`](https://github.com/zeux/volk)（上游内置） | `third_party/SpektraLab/engine/third_party/volk/` | **MIT** | 运行时动态 `dlopen("libvulkan.so")`，无静态 Vulkan loader 依赖 |
| **相机 RAW 16-bit 线性解码库** | [`LibRaw/LibRaw`](https://github.com/LibRaw/LibRaw) | `0.22.2`（`scripts/setup_libraw.ps1` 按 SHA-256 拉取至 `tools/deps/`） | **LGPL-2.1**（或 CDDL-1.0） | OHOS `arm64-v8a` 静态交叉编译，支持 DNG/ARW/NEF/CR2/CR3/RAF 16-bit 线性 ProPhoto RGB 解码 |
| **SPIR-V 着色器编译器（构建期）** | [`KhronosGroup/glslang`](https://github.com/KhronosGroup/glslang) | `16.7.0`（构建脚本自动拉取至 `tools/glslang/`） | **Apache-2.0 / BSD-3-Clause** | 构建期将 65 个 `.comp` 计算着色器编译为 `--target-env vulkan1.0` `.spv` |

### 许可合规说明
- 本仓库代码（仓颉应用层、鸿蒙 NDK I/O 封装、构建脚本）及链接的上游 SpektraLab 引擎遵循 **GNU General Public License v3.0 or later (GPL-3.0-or-later)**，完整协议文本见 [LICENSE](LICENSE)。
- 胶片与相纸光谱数据资产遵循 **CC BY-SA 4.0** 协议，完整文本与逐项数据来源说明见 [SPEKTRAFILM_LICENSE.txt](SPEKTRAFILM_LICENSE.txt) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- 商标声明：`Kodak`、`Portra`、`Tri-X`、`T-Max`、`Fujifilm`、`Velvia`、`Provia`、`Ilford`、`HP5`、`CineStill` 等均为其各自所有者的注册商标，此处仅用于标识对应公开技术手册拟合的光谱配置文件。
