# SpektraLab Harmony（仓颉版）— 技术调研与 V1 MVP 实施方案（历史归档）

> **文档状态**：本文为项目立项期的 V1 MVP 架构调研与实施方案，其中核心纯仓颉 + 零 NAPI C FFI + OHOS NDK C++20/Vulkan 引擎混编架构已 **100% 落地**（注：实际工程已演进至 **V2.0**，完整支持 65 个 Vulkan Compute Shader、零 ArkTS 壳纯仓颉相册选图/保存闭环、`preview_long_edge = 1120` 移动端加速、分布式配方同步与完整光学暗房）。
> 最新功能清单、实机验收基线与后续路线图请查阅 [README.md](../README.md) 与 [v2_plan_list.md](./v2_plan_list.md)。

## Goal Description

在 `D:\projects\Spektralab_Harmony` 构建 **SpektraLab Harmony（仓颉版）** —— 一款以 **仓颉（Cangjie）** 为主语言、直接基于上游 [`JamesQiu2005/SpektraLab`](https://github.com/JamesQiu2005/SpektraLab) C++20/Vulkan 光谱引擎的 **HarmonyOS NEXT 原生胶片与暗房印相应用**。

选择 **仓颉 + 上游 C ABI（`spk_engine.h`）** 具有显著的架构优势：
- **零 NAPI 胶水层**：仓颉原生具备 `@C` / `foreign func` 零开销 C FFI，可直接绑定上游 `libspektralab_engine.so` 暴露的 28 个 `spk_*` C ABI 函数，省去传统 ArkTS 方案中繁重的 NAPI 类型转换与跨引擎序列化；
- **原生轻量并发调度**：利用仓颉用户态轻量线程（`spawn`）+ 原子/锁原语，直接在仓颉层实现串行渲染队列与 Latest-Wins 滑块防抖折叠；
- **全链路 AOT 原生性能**：UI 状态机、JSON 参数增量构建、直方图统计、`rgba16 -> RGBA_8888` 像素转换全部编译为 ARM64 原生机器码；
- **统一模块混编**：在 `entry/build-profile.json5` 中同时启用 `externalNativeOptions`（CMake 编译上游 C++20/Vulkan 引擎）与 `cangjieOptions`（`cjpm` 编译仓颉应用），单 HAP 一键交付。

**V1（MVP）范围**：
- **纯正上游引擎**：基于 `JamesQiu2005/SpektraLab` 主干引擎（81 波长 380–780 nm 光谱追踪、63 个 Vulkan 1.0 Compute Shader、完整胶片/相纸/扫描仪实测配置），并补齐移动端 Vulkan 安全边界适配。
- **单图暗房精修闭环**：相册选图（**JPEG / PNG / HEIF**，V2 再集成交叉编译 LibRaw 支持相机 RAW）-> 实时三档暗房调色（`live` 1600px / `preview` 3400px / `full` 原图）-> 双指缩放与长按原图对比 -> 全分辨率导出至系统相册。
- **多端自适应布局**：手机竖屏优先，兼顾折叠屏展开态与平板横屏左右分栏暗房布局。

---

## User Review Required

> [!IMPORTANT]
> **前置环境确认：DevEco Studio 仓颉插件与鸿蒙仓颉 SDK**
> 本机已检测到 `Cangjie-1.2.0`（`D:\Program Files (x86)\Cangjie-1.2.0`），但其目标平台为 `x86_64-w64-mingw32`（Windows 桌面编译器）；同时 `DevEco Studio 26.0.1` 的默认 `sdk/default/` 目录中目前未见内置仓颉 SDK（沙箱无权读取用户目录 `AppData` 与 `.cangjie-sdk`）。
> **请确认你已在 DevEco Studio 26.0.1 中安装配套的 `DevEco Studio Cangjie Plugin` 及 HarmonyOS 仓颉 SDK**（能看到 `[Cangjie] Empty Ability` 模板并可拉取 `@ohos/cangjie-build-support`）。如尚未安装，需先通过 DevEco Studio 离线安装对应版本的仓颉插件包。

> [!WARNING]
> **纯仓颉 vs 极薄混合回退策略（`SaveButton` / `PhotoViewPicker` / API 兼容版本）**
> 本方案默认以 **100% 纯仓颉工程（`[Cangjie] Empty Ability`）** 为首选架构。由于鸿蒙仓颉 SDK 的系统组件与 Kit 覆盖度随 API 版本演进较快（API 12 覆盖较基础，API 17–22+ / HarmonyOS 6 逐步补齐）：
> - 在 Milestone 1 中会先核查你本机已装仓颉 SDK 的接口清单（`kit.ArkUI`、`kit.ImageKit`、`PhotoViewPicker`、`SaveButton`、`ResourceManager`）及支持的最低 `compatibleSdkVersion`；
> - 若某个系统安全控件（如 `SaveButton`）在当前已装仓颉 SDK 版本中暂未原生导出，则**仅对该系统控件采用极薄的 `ark_interop`（ArkTS 壳）桥接**，其余 95%+（暗房 UI、参数模型、并发调度器、像素处理与 C FFI 引擎调用）仍 100% 保持纯仓颉实现。

> [!IMPORTANT]
> **开源协议合规（GPL-3.0-or-later & CC BY-SA 4.0）**
> 上游 `JamesQiu2005/SpektraLab` 引擎源码采用 **GPL-3.0-or-later**，光谱数据与胶片/相纸配置文件采用 **CC BY-SA 4.0**。应用发布时需遵守 GPL-3.0 协议，并在工程根目录及应用内“关于/开源许可”界面保留完整 `LICENSE` 与 `SPEKTRAFILM_LICENSE.txt`。

> [!WARNING]
> **构建宿主 Shader 编译器 & 移动端 Vulkan 限制**
> 1. 本机 Windows 暂未检测到 `glslangValidator`，需由构建脚本自动拉取 Khronos 官方 `glslang` 二进制至 gitignored 的 `tools/glslang/`（或手动安装 Vulkan SDK）以在编译期将 63 个 `.comp` 着色器编译为 `.spv`；
> 2. 麒麟 Maleoon / 骁龙 Adreno 等移动 GPU 常存在 `maxStorageBufferRange`（128 MiB）、`maxComputeWorkGroupCount`（65,535）与统一内存压力限制，方案在 Milestone 2 专门安排了移动端 Vulkan 能力探针、条带/上限保护与显存池主动回收机制。

---

## Architecture Overview

```mermaid
flowchart TB
    subgraph CJ_UI["Cangjie ArkUI Layer (entry/src/main/cangjie/ui/)"]
        Page["DarkroomPage (Phone / Foldable / Tablet)"]
        Canvas["DarkroomCanvas (Zoom / Pan / Hold Before-After)"]
        Panel["ControlPanel (Film / Develop / Print & Scan / Border)"]
        Picker["PhotoViewPicker & SaveButton (Native CJ or Thin ark_interop Fallback)"]
    end

    subgraph CJ_Core["Cangjie Domain & Concurrency Layer (entry/src/main/cangjie/core/)"]
        ResSync["ResourceSync (rawfile -> filesDir + manifest hash)"]
        Model["FilmParamsModel & StockCatalog (JSON Wire)"]
        Sched["RenderScheduler (spawn worker + Latest-Wins Coalescing)"]
        Pixel["PixelConverter (rgba16 <-> PixelMap / Histogram)"]
    end

    subgraph CJ_FFI["Cangjie C FFI Layer (entry/src/main/cangjie/ffi/)"]
        FFI["spk_ffi.cj (foreign func / @C struct, Zero-NAPI)"]
    end

    subgraph Native["Native C++20 / Vulkan Layer (entry/src/main/cpp/ + third_party/SpektraLab)"]
        EngineSO["libspektralab_engine.so (spektralab_core + pipeline + spk_volk + vulkan_gpu.cpp)"]
        CodecSO["libspk_ohos_io.so (Thin C wrapper: OH_ImageSourceNative / OH_ImagePackerNative / Vulkan Probe)"]
        SPV["63 SPIR-V Shaders (.spv) + Spectral Profiles"]
    end

    subgraph OHOS["HarmonyOS NEXT Runtime"]
        Driver["/system/lib64/libvulkan.so (Maleoon / Adreno GPU)"]
        Media["ImageKit / MediaLibraryKit"]
    end

    Page --> Canvas
    Page --> Panel
    Page --> Picker
    Page --> Sched
    ResSync --> SPV
    Model --> Sched
    Sched --> FFI
    Sched --> Pixel
    FFI --> EngineSO
    FFI --> CodecSO
    CodecSO --> Media
    EngineSO --> SPV
    EngineSO --> Driver
```

### 为什么新增极薄的 `libspk_ohos_io.so`（仅 ~200 行 C）？
虽然仓颉本身可通过 `kit.ImageKit` 处理图片，但将 **文件描述符解码 -> EXIF 校正 -> 紧凑 `float32` RGB 内存缓冲** 以及 **导出时 `rgba16 -> JPEG/PNG` 落盘** 用一个极薄的纯 C helper（直接调 OHOS NDK 的 `OH_ImageSourceNative` / `OH_ImagePackerNative`）封装并由仓颉 C FFI 直接调用，有两个巨大收益：
1. **彻底规避跨 API 版本的仓颉 `ImageKit` 差异**（无论仓颉 SDK 是 API 12 还是 API 22+，OHOS NDK C 接口从 API 12 起完全稳定）；
2. **零 GC 压力与零中间拷贝**：50 MP 图像的 `float32` 缓冲（约 600 MB）完全留在原生堆上并立即释放，不冲击仓颉托管堆内存。

---

## Proposed Changes

按依赖顺序拆分为 4 个可执行里程碑（Milestones），每阶段均可独立编译与验证。

### Milestone 1: 仓颉鸿蒙工程初始化、上游子模块与 Shader 编译管线

建立兼容 DevEco Studio 仓颉插件的 Stage 模型工程（建议先由 DevEco Studio 模板校验或按标准结构生成），接入 `JamesQiu2005/SpektraLab` 子模块并跑通 63 个 Vulkan Compute Shader 的宿主机编译。

#### [NEW] [oh-package.json5](file:///D:/projects/Spektralab_Harmony/oh-package.json5)
#### [NEW] [build-profile.json5](file:///D:/projects/Spektralab_Harmony/build-profile.json5)
#### [NEW] [hvigorfile.ts](file:///D:/projects/Spektralab_Harmony/hvigorfile.ts)
#### [NEW] [hvigor/hvigor-config.json5](file:///D:/projects/Spektralab_Harmony/hvigor/hvigor-config.json5)
#### [NEW] [entry/build-profile.json5](file:///D:/projects/Spektralab_Harmony/entry/build-profile.json5)
- 配置模块级双工具链协同构建（`arm64-v8a` 对齐）：
```json5
{
  "apiType": "stageMode",
  "buildOption": {
    "externalNativeOptions": {
      "path": "./src/main/cpp/CMakeLists.txt",
      "arguments": ["-DSPEKTRALAB_OHOS=ON"],
      "abiFilters": ["arm64-v8a"],
      "cppFlags": "-std=c++20 -O3"
    },
    "cangjieOptions": {
      "path": "./src/main/cangjie/cjpm.toml",
      "abiFilters": ["arm64-v8a"]
    }
  }
}
```

#### [NEW] `third_party/SpektraLab/` (Git Submodule)
- 添加 `https://github.com/JamesQiu2005/SpektraLab.git` 为子模块并锁定 commit。
- 根目录保留 `LICENSE`（GPL-3.0-or-later）、`SPEKTRAFILM_LICENSE.txt`（CC BY-SA 4.0）和 `THIRD_PARTY_NOTICES.md`。

#### [NEW] [scripts/compile_shaders.ps1](file:///D:/projects/Spektralab_Harmony/scripts/compile_shaders.ps1)
- 检测 `$env:VULKAN_SDK` / `PATH` 中的 `glslangValidator.exe`，缺失时自动下载 Khronos 官方 release 至 `tools/glslang/`；
- 解析上游 `engine/CMakeLists.txt` 的 `SPEKTRALAB_VULKAN_KERNELS`（63 个 `.comp`），以 `-V --target-env vulkan1.0` 编译为 `.spv`；
- 将 `engine/resources/**` 与 `vulkan/*.spv` 同步到 `entry/src/main/resources/rawfile/engine_resources/` 并生成 `manifest.json`（含 SHA-256 校验和）。

---

### Milestone 2: OHOS NDK CMake 编译上游引擎 & 移动端 Vulkan 适配

将上游 C++20/Vulkan 引擎无侵入地编译为 OHOS `arm64-v8a` 动态库 `libspektralab_engine.so`，并补齐移动端 GPU 安全边界与 NDK I/O 封装。

#### [NEW] [entry/src/main/cpp/CMakeLists.txt](file:///D:/projects/Spektralab_Harmony/entry/src/main/cpp/CMakeLists.txt)
- 构建两个精简原生动态库（自动随 HAP 打包至 `libs/arm64-v8a/`，供仓颉 `cjpm.toml` FFI 链接）：
  1. **`libspektralab_engine.so`**：
     - 编译上游 `spektralab_core`（20 个 C++20 文件）+ `spektralab_pipeline`（11 个管线文件）+ `spk_volk` + `src/gpu/vulkan_gpu.cpp`；
     - 头文件指向 OHOS NDK `${OHOS_SDK_NATIVE}/sysroot/usr/include`（内置 `vulkan/vulkan_core.h`），链接 `dl` 与 `Threads`；
     - 显式导出全部 `spk_*` C ABI 符号（`-fvisibility=hidden` 仅保留 `SPK_API` 导出符号，减小 `.so` 体积）。
  2. **`libspk_ohos_io.so`**：
     - 轻量纯 C 接口封装：
       - `spk_ohos_decode_fd_to_f32(fd, max_long_edge, out_buf, out_w, out_h, out_colorspace)`（基于 `OH_ImageSourceNative` 自动处理 EXIF 方向）；
       - `spk_ohos_rgba16_to_rgba8(src_rgba16, w, h, row_stride_px, dst_rgba8)`（NEON 友好快速转换，用于喂给 `PixelMap`）；
       - `spk_ohos_pack_rgba16_to_fd(src_rgba16, w, h, row_stride_px, out_fd, mime_type, quality)`（基于 `OH_ImagePackerNative` 落盘 JPEG/PNG）；
       - `spk_ohos_probe_vulkan(out_json, buf_len)`（独立探测 `/system/lib64/libvulkan.so`、GPU 名称、`maxStorageBufferRange`、`maxComputeWorkGroupCount` 与内存堆信息）。

#### [NEW] [patches/ohos_mobile_vulkan.patch](file:///D:/projects/Spektralab_Harmony/patches/ohos_mobile_vulkan.patch)
- 按真实编译与真机探测结果维护最小化上游补丁：
  1. 适配 OHOS Clang 15.0.4 + musl libc（处理 `std::filesystem` / `volk.c` 在 `__OHOS__` 下的 loader 路径）；
  2. 针对移动 GPU 的 `maxStorageBufferRange`（如 128 MiB）和 `maxComputeWorkGroupCount`（65,535）补充条带/分块安全检查，避免全分辨率导出时驱动静默丢块或报错；
  3. 暴露/确认显存缓冲池清理接口，在 `"full"` 导出完成及会话释放后立即归还大块 `VkDeviceMemory`。

---

### Milestone 3: 仓颉 C FFI 绑定、并发渲染调度器与领域模型

所有引擎生命周期管理、参数模型、并发调度与资源引导均以 **纯仓颉** 实现。

#### [NEW] [entry/src/main/cangjie/cjpm.toml](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/cjpm.toml)
- 配置仓颉包元信息以及对 `libspektralab_engine.so` 与 `libspk_ohos_io.so` 的 FFI 链接配置（`ffi.c` 或 `link-option` 对齐 OHOS 仓颉插件规范）。

#### [NEW] [entry/src/main/cangjie/ffi/spk_ffi.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/ffi/spk_ffi.cj)
- 使用 `@C` 结构体与 `foreign func` 精确映射 `third_party/SpektraLab/engine/include/spektralab/spk_engine.h`：
```cangjie
package ohos_app_cangjie_entry.ffi

@C
public struct SpkImage {
    public var data: CPointer<Float32>
    public var width: UInt32
    public var height: UInt32
    public var channels: UInt32
}

@C
public struct SpkResult {
    public var rgba16: CPointer<UInt16>
    public var texture: CPointer<Unit>
    public var width: UInt32
    public var height: UInt32
    public var rowStridePx: UInt32
    // 严格按上游 spk_engine.h 字段顺序与对齐补全
}

foreign {
    func spk_engine_create(resourceDir: CString, outEngine: CPointer<CPointer<Unit>>): Int32
    func spk_engine_release(engine: CPointer<Unit>): Unit
    func spk_last_error(engine: CPointer<Unit>): CString
    func spk_open(engine: CPointer<Unit>, img: CPointer<SpkImage>, paramsJson: CString, outSession: CPointer<CPointer<Unit>>): Int32
    func spk_set_params(session: CPointer<Unit>, paramsJson: CString): Int32
    func spk_render(session: CPointer<Unit>, tier: CString, outResult: CPointer<SpkResult>): Int32
    func spk_result_free(result: CPointer<SpkResult>): Unit
    func spk_session_release(session: CPointer<Unit>): Unit
}
```
- 同时在 `spk_engine_wrapper.cj` 中封装安全 RAII / `Resource` 包装类（`SpkEngine` / `SpkSession`），确保 `CString` 与 `spk_result_free` 100% 在 `try ... finally` 中释放、不向外泄漏 `unsafe`。

#### [NEW] [entry/src/main/cangjie/core/resource_sync.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/core/resource_sync.cj)
- 对比 `rawfile/engine_resources/manifest.json` 与沙箱 `filesDir/engine_resources/manifest.json`，仅在首次启动或资源哈希变更时异步解压全部光谱数据与 `.spv`，支持进度回调。

#### [NEW] [entry/src/main/cangjie/core/film_params.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/core/film_params.cj)
- 动态解析引擎下发的胶片/相纸/扫描仪目录与默认参数 JSON，维护强类型 `FilmParams` 状态结构与序列化输出，保证与上游 JSON Wire 100% 兼容。

#### [NEW] [entry/src/main/cangjie/core/render_scheduler.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/core/render_scheduler.cj)
- 基于仓颉 `spawn` + `Mutex` + 单调递增版本号（`AtomicInt64`）构建单线程串行 Vulkan 渲染调度器：
  - **Latest-Wins 折叠**：滑块高频拖动时仅覆盖待渲染最新参数，队列绝不堆积；
  - **两段式交互渲染**：拖动期间请求 `"live"`（1600px），松手去抖 200ms 自动升级请求 `"preview"`（3400px）；
  - **全分辨率导出**：挂起交互队列 -> 渲染 `"full"` -> 调用 `spk_ohos_pack_rgba16_to_fd` 落盘 -> 释放结果并回收 GPU 池。

---

### Milestone 4: 仓颉 ArkUI 暗房 MVP 界面（手机 + 折叠屏/平板自适应）

基于仓颉声明式 UI（`@Entry` / `@Component` / `@State` / `@Watch`）构建深色专业暗房界面。

#### [NEW] [entry/src/main/cangjie/ui/darkroom_page.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/ui/darkroom_page.cj)
#### [NEW] [entry/src/main/cangjie/ui/darkroom_canvas.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/ui/darkroom_canvas.cj)
#### [NEW] [entry/src/main/cangjie/ui/control_panel.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/ui/control_panel.cj)
#### [NEW] [entry/src/main/cangjie/ui/diagnostics_dialog.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/ui/diagnostics_dialog.cj)
- **响应式暗房布局**：
  - 手机竖屏（窄屏）：顶部极简栏（导入 / 重置 / 诊断与许可 / 导出）+ 中部暗房画布 + 底部四分类控制抽屉；
  - 平板/折叠屏展开态（宽屏）：左侧全高暗房画布 + 右侧常驻参数调节侧栏；
- **画布交互**：
  - 支持双指缩放（1x–8x）、单指拖拽平移、双击复位；
  - 按住对比按钮瞬切 **原图 / 胶片模拟结果（Before / After）**；
  - 轻量状态角标实时展示档位（`LIVE` / `PREVIEW`）、渲染耗时（ms）与自动测光 EV；
- **V1 四大核心暗房控制分组**：
  1. **胶片（Film）**：胶片选择（彩负 / 黑白 / 电影卷）、画幅（135 / 120 / 4x5）、曝光补偿（EV）、色温/色调、自动测光开关；
  2. **显影与光学（Develop & Optical）**：颗粒开关/强度、光晕（Halation）、DIR 耦合、柔焦散射；
  3. **印相与扫描（Print & Scan）**：输出方式（暗房印相 / 扫描仪）、相纸型号、放大机曝光与 Y/M/C 滤色头、相纸反差/预闪、扫描仪黑白场与对比度；
  4. **边框与导出（Border & Export）**：胶片齿孔/边框（Overscan）、导出格式（JPEG / PNG）与质量；
- **诊断与合规弹窗**：实时呈现真机 Vulkan GPU 型号、`maxStorageBufferRange`、驱动版本，以及完整的 GPL-3.0 / CC BY-SA 4.0 许可文本。

> [!NOTE]
> **系统控件兜底模块（仅当仓颉 SDK 缺失对应控件时按需启用）**
> 若 Milestone 1 核查确认当前已装仓颉 SDK 暂未导出 `SaveButton` 或 `PhotoViewPicker`，则新增最小 ArkTS 互操作壳（`entry/src/main/ets/bridge/MediaBridge.ets` + `ohos.ark_interop`）专门承接选图 URI 与 `SaveButton` 免权限保存回调，其余全部保留在仓颉侧。

---

### V2 后续演进预留（不在 V1 范围）
- 交叉编译 LibRaw 0.22.2（`SPEKTRALAB_BUILD_NATIVE_RAW`）并接入文件选择器，支持 DNG / ARW / CR2 / NEF / RAF 16-bit 线性 RAW；
- 本地照片库与非破坏性配方（Recipe）管理；
- 10-bit Display P3 / HDR Vivid 输出与 `XComponent`（`VK_OHOS_surface`）零拷贝呈现。

---

## Verification Plan

### Automated / CLI Verification
1. **仓颉插件与 SDK 预检**：核实 DevEco Studio 仓颉工具链可编译 `aarch64-linux-ohos` 目标，并确认目标 SDK 的 UI / MediaKit 接口可用性。
2. **着色器编译门禁**：
   ```powershell
   .\scripts\compile_shaders.ps1
   ```
   验证全部 63 个 `.comp` 计算着色器无报错编译为非空 `.spv` 并生成 `manifest.json`。
3. **C++20 NDK + 仓颉混合 HAP 构建门禁**：
   ```powershell
   & "D:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.bat" assembleHap --no-daemon
   ```
   验证 `libspektralab_engine.so`、`libspk_ohos_io.so` 与仓颉产物在 `arm64-v8a` 下零报错编译、FFI 符号链接通过并产出可安装的 `.hap`。
4. **仓颉单元测试（`cjpm test` / 宿主机或设备端）**：覆盖 `FilmParams` JSON 序列化/反序列化、Latest-Wins 调度折叠逻辑与 `manifest.json` 校验逻辑。

### Manual Verification（真机必测项）
签名并安装 HAP 至 HarmonyOS 5.0+（或对应仓颉 SDK 支持的最低版本）真机后，逐项验证：
1. **Vulkan 与 C FFI 冒烟**：打开“诊断信息”弹窗，确认仓颉通过 C FFI 正常调用 `libspk_ohos_io.so` 与 `libspektralab_engine.so`，成功识别真机 GPU（Maleoon / Adreno）并输出 `maxStorageBufferRange` 与 `apiVersion`，无崩溃或内存泄漏。
2. **首次启动解压与二次秒开**：冷启动验证 `rawfile -> filesDir` 解压完整；二次冷启跳过解压直接就绪。
3. **选图与色彩/方向准确性**：导入竖拍 JPEG（带 EXIF 旋转）、PNG、HEIF（含 12MP 与 48MP/50MP 高像素），确认方向与 RGB 通道正确。
4. **暗房调参流畅度与画质**：
   - 切换彩负 / 黑白 / CineStill 胶片与相纸/扫描仪；
   - 快速连续拖动曝光与 Y/M/C 滤色头滑块，确认仓颉 `spawn` 调度器 Latest-Wins 生效、UI 帧率流畅不掉帧，松手 200ms 后自动升级至 `preview` 高清图；
   - 400% 缩放检查颗粒与光晕细节，长按原图对比无错位闪烁。
5. **全分辨率导出与内存稳定**：连续导出 5 张全分辨率成品至系统相册，验证成片画质与分辨率正确，并通过 Profiler / `hilog` 确认每次导出后内存回落、无 OOM 闪退。
6. **大屏/折叠屏断点适配**：验证窄屏上下布局与宽屏左右分栏布局切换正常。
