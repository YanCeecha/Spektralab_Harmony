# SpektraLab Harmony V3.x — Clean-Room `LumenOptics` 实测验收报告

- **验收日期**：2026-12-10
- **真机环境**：Huawei nova 14 Pro（`Maleoon 920C` · Vulkan 1.3.309 · HarmonyOS NEXT API 26 · `1224×2776` Display P3）
- **洁净室声明**：`native/lumen_optics/` 与 `tools/optics_fitter/` 为 100% 独立原创代码，零引用 `third_party/SpektraLab`、`spektrafilm` 或 `volk`，完全基于公开 CIE 色度学、ACEScg AP1 光学空间、5 参数 Logistic H&D 拟合与自研 Vulkan 1.3 Compute Shader（GLSL 450 → SPIR-V）。

---

## 一、核心交付清单（V3.0 → V3.2 → V3.5 → V3.6 极限性能优化）

| 里程碑 | 核心成果 | 真机验收结果 |
|---|---|---|
| **V3.0 引擎原型** | 独立动态库 `liblumen_optics.so` + 6 阶段光学管线 + 应用内 A/B 双引擎切换 | `1280×800` CPU 6核 SIMD `96.9–104.7 ms`（对比旧引擎提速 **12×–15×**） |
| **V3.2 光学拟合与 36 滤镜宇宙** | `tools/optics_fitter/fit_lumen_catalog.py` 最小二乘 H&D 拟合工具链 + **36 款洁净室滤镜**（6 大类：`自研原创` 10 / `经典彩负` 8 / `电影宽银幕` 5 / `风光反转` 4 / `银盐黑白` 5 / `实验与拍立得` 4） | 全量 36 款最大拟合 RMSE = **`0.00722`**；Tab 1 支持分类胶囊筛选 + 即时搜索 + `DSC08599` 真图实时渲染预览 |
| **V3.2 Vulkan 1.3 Compute GPU 后端** | 洁净室 GLSL 450 `lumen_film.comp` → `lumen_film_spv.h` + 运行时 `dlopen("libvulkan.so")` 持久化管线 | **Maleoon 920C 首代 GPU 实测 `18.0 ms`（55.5 FPS）**，相对 6 核 CPU SIMD (`115.0 ms`) **再提速 6.4×** |
| **V3.5 默认旗舰与暗房闭环** | 设为默认主引擎（`LUMEN GPU ⚡` 徽标，保留一键 A/B 回切旧引擎）；新增洁净室 **135/120/XPAN/拍立得齿孔片门** + **90 年代红橙石英日期后背** + 乳剂前物理 Dodge & Burn + 16-bit TIFF/画廊装裱导出 | 齿孔片门 + 石英日期后背同开实测 **`19.9 ms`**；零崩溃、零内存泄漏 |
| **V3.6 全 GPU 4-Pass 管线与极限访存优化** | ① **单 CommandBuffer 4-Pass 全 GPU 驻留**（[lumen_glow_extract.comp](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/shaders/lumen_glow_extract.comp) + [lumen_blur_sep.comp](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/shaders/lumen_blur_sep.comp) + [lumen_film.comp](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/shaders/lumen_film.comp)，彻底消灭 CPU 1/4 分辨率光晕下采样与模糊）；<br>② **着色器内工作组共享内存直方图（`shared uint sHist[256]`）**，零 CPU 整帧扫描回读；<br>③ **`exp2`/`log2` 精确代数恒等化简 + `fp16x4` 64-bit 合并读（源带宽降 33%）+ 纯 `DEVICE_LOCAL` `vec4` 辉光缓冲 + `HOST_CACHED` 非阻塞回读**；<br>④ **自动 `≤1280px` 抗锯齿实时代理缓存 + 零分配乒乓双缓冲**（12MP/48MP RAW 拖动滑块零 4MB GC 抖动，导出保持全原图分辨率） | **`1280×800` 实时仅 `8.7 ms`（115 FPS!!）**，相对 V3.5 (`18.0ms + ~3.5ms CPU直方图`) **再提速 2.47×**，相对 6 核 CPU (`117.4 ms`) **提速 13.5×**，相对旧上游 81-nm 引擎 (`1200–1628 ms`) **综合暴涨 138×–187×**！<br>**`3840×2400` 9.2MP 4K+ 仅 `46.4 ms`（21.5 FPS）**，相对 6 核 CPU (`1007.8 ms`) **提速 21.7×**！ |

---

## 二、Huawei nova 14 Pro（Maleoon 920C）真机基准实测演进

| 渲染引擎 / 后端 | 分辨率与色彩空间 | 实测耗时 | 帧率 / 相对旧引擎加速比 |
|---|---|---|---|
| 旧上游 `SpektraLab` 81-nm Vulkan | `1280×800` · Display P3 | `1200 – 1628 ms` | `0.6–0.8 FPS` · `1.0×`（基准） |
| 自研 `LumenOptics V3.5`（6 核 C++20 SIMD CPU） | `1280×800` · Display P3 | `115.0 – 117.4 ms` | `8.5 FPS` · `10.4× – 14.2×` |
| 自研 `LumenOptics V3.5`（单 Pass GPU + CPU 辉光/直方图） | `1280×800` · Display P3 | `18.0 ms`（含直方图 ~`21.5 ms`） | `55.5 FPS` · `66.7× – 90.4×` |
| 自研 `LumenOptics V3.6`（4-Pass 全 GPU + `shared` 直方图，首版） | `1280×800` · Display P3 | `11.5 ms` | `87 FPS` · `104× – 141×` |
| **自研 `LumenOptics V3.6.1`（`fp16x4` + `DEVICE_LOCAL vec4` + `HOST_CACHED`）** | **`1280×800` · Display P3** | **`8.7 ms`**（热切 UI 实测 `10.7 ms`） | **`115 FPS` · `138× – 187×`** |
| 自研 `LumenOptics V3.6`（6 核 C++20 SIMD CPU） | `3840×2400` (9.2MP) · Display P3 | `1007.8 ms` | `1.0 FPS` |
| **自研 `LumenOptics V3.6.1`（4-Pass 全 GPU + `fp16x4`/`HOST_CACHED`）** | **`3840×2400` (9.2MP) · Display P3** | **`46.4 ms`**（从首版 `83.1 ms` 再降 44%） | **`21.5 FPS` · 相对 CPU `21.7×`** |

---

## 三、关键源码索引

- 离线公开数据拟合工具：[tools/optics_fitter/fit_lumen_catalog.py](file:///D:/projects/Spektralab_Harmony/tools/optics_fitter/fit_lumen_catalog.py)
- 自研洁净室引擎头文件：[native/lumen_optics/include/lumen_optics.h](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/include/lumen_optics.h)
- CIE/ACEScg AP1 色度学内核：[native/lumen_optics/src/lumen_colorimetry.h](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/src/lumen_colorimetry.h)
- 36 款拟合光学预设表：[native/lumen_optics/src/lumen_presets.h](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/src/lumen_presets.h)
- 4-Pass 全 GPU Compute 着色器与运行时：[lumen_glow_extract.comp](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/shaders/lumen_glow_extract.comp)、[lumen_blur_sep.comp](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/shaders/lumen_blur_sep.comp)、[lumen_film.comp](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/shaders/lumen_film.comp)、[lumen_vulkan.cpp](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/src/lumen_vulkan.cpp)
- 实时代理、零分配乒乓缓冲与调度：[spk_ohos_io.cpp](file:///D:/projects/Spektralab_Harmony/entry/src/main/cpp/src/spk_ohos_io.cpp)、[spk_ffi.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/ffi/spk_ffi.cj)、[lumen_catalog.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/core/lumen_catalog.cj)
