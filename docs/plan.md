# SpektraLab Harmony 长期演进路线图（V2.x → V3.x → V4.x）

> **当前起点（2026-12-10）**：V2.0 基线（M1–M5 核心）已于 **Huawei nova 14 Pro（`Maleoon 920C`, Vulkan 1.3.309, HarmonyOS NEXT API 26）** 完成全阶段真机联调验收（详见 [v2_integration_report.md](v2_integration_report.md)）。
>
> **长期战略三大主轴**：
> 1. **V2.1 — 全场景收口与工业级 UI 美学重塑**：补齐 V2.0 清单中剩余的跨端/外设/实况窗/小艺意图/缩略图条/零拷贝直绘能力，并引入专项美工设计体系对暗房界面进行旗舰级视觉升级。
> 2. **V3.x — Clean-Room 全自研光学与光谱滤镜引擎（彻底去 Fork）**：告别对上游 `SpektraLab` / `spektrafilm`（GPL-3.0 + CC BY-SA 4.0）的依赖，基于**公开科学文献、CIE 国际色度标准与厂商公开光学技术手册**从零构建 100% 自主可控的 C++20/Vulkan 计算光学引擎与原创滤镜宇宙。
> 3. **V4.x — NPU 异构计算光学 × 鸿蒙全场景影像旗舰**：端侧 NPU 深度/语义融合计算光学、60 FPS 实况照片/4K 电影胶片管线与创作者节点式光学配方工坊。

---

## 第一阶段：V2.1 — 补齐 1/2/3 全量能力 & 美工级工业 UI 重塑

### 1.1 补齐清单第一类：跨设备协同与大师外设
- [x] **跨端分布式暗房接续（Ability Continuation）**：
  - 已在 [app_context.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/core/app_context.cj) 与 [main_ability.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/main_ability.cj) 实现 `distributedfiles`（`/data/storage/el2/distributedfiles/spektralab_continue_state.txt` + 原图镜像）自动保存（退后台自动同步 + Tab 5 手动保存/恢复）与 `LaunchReason.Continuation` 接续恢复逻辑，完整保留 `FilmParams`、Tab 页与局部加减光状态，nova 14 Pro 真机实测写入分布式目录成功。
- [ ] **跨端相机与图库直传（`ServiceCollaborationKit`）**：
  - 平板/PC 端暗房内一键触发「从身旁华为手机拍摄/取图」，实时调用手机 XMAGE 镜头并将原图直传大屏暗房。
- [ ] **MatePad M-Pencil 压感暗房遮光笔（`Penkit`）**：
  - 采集手写笔压感（`pressure`）、倾角（`tiltX/Y`）与双击笔身切橡皮擦事件，在画布上以真实暗房“摇晃遮光板”方式绘制 16-bit 软边 Dodge & Burn 局部曝光蒙版，压感线性映射曝光增益（`-2.5 EV ~ +2.5 EV`）。

### 1.2 补齐清单第二类：突破上游 Vulkan 限制（端侧 AI × 物理局部加减光）
> 上游 `spk_set_scene_layers` 在非 Metal 构建中显式返回 `SPK_ERR_UNSUPPORTED`。本阶段直接以**自研 Vulkan 计算着色器**率先落地该模块，作为 V3.0 自研光学引擎的第一块实战基石。
- [x] **自研乳剂前线性光物理局部加减光引擎（Pre-Emulsion Dodge & Burn + 暗房遮光笔）**：
  - 已在 `spk_ohos_io.cpp` 实现洁净室线性光局部曝光核 `spk_ohos_apply_local_exposure_f32`（支持 Sky GND 渐变减光 + 主体中心聚光 + 128 笔软边遮光笔触，在线性辐照度空间 $L_{\text{out}} = L_{\text{in}} \cdot 2^{\text{EV}\cdot M(x,y)}$ 执行，先于 81-nm 乳剂 H&D 曲线与光晕计算）；
  - 已在 `NativeEngineHost` 缓存干净底片浮点源并在 Tab 2「显影」与画布上完整接入 Sky GND / 主体聚光 / 加光笔 (`Dodge +`) / 减光笔 (`Burn -`) 及像素级坐标对齐，nova 14 Pro 真机实测验证通过。
- [ ] **端侧 NPU 语义分割增强（`CoreVisionKit`）**：
  - 后续以纯仓颉 `ohos.ark_interop` 桥接 `CoreVisionKit` 输出 16-bit 人像/天空语义蒙版直连上述自研局部曝光核。

### 1.3 补齐清单第三类：鸿蒙系统级体验与底层图形进阶
- [x] **后台实时胶片缩略图预览条（Filmstrip Preview）**：已内置 `DSC08599` 高清基准图（[filmstrip_hero.jpg](file:///D:/projects/Spektralab_Harmony/entry/src/main/resources/rawfile/filmstrip_hero.jpg)），后台毫秒级生成 8 大乳剂色系实时缩略图并嵌入全部 121 款胶片暗盒卡片，nova 14 Pro 真机验收通过。
- [x] **鸿蒙实况窗「暗房显影罐」（`LiveViewKit` + `NotificationKit` 双轨胶囊）**：
  - 已新增纯仓颉 [live_capsule.cj](file:///D:/projects/Spektralab_Harmony/entry/src/main/cangjie/core/live_capsule.cj)（`ohos.ark_interop` 直连 `@hms.core.liveview.liveViewManager` 与 `@ohos.notificationManager` 自动降级），在单张全分辨率导出与整卷批量冲印中实时推送进度与完成提醒，nova 14 Pro 真机探测 `liveView=true notify=true` 双通道就绪。
- [x] **桌面长按快捷方式（`shortcuts_config.json`）与意图直达路由**：
  - 已在 [shortcuts_config.json](file:///D:/projects/Spektralab_Harmony/entry/src/main/resources/base/profile/shortcuts_config.json) 与 [module.json5](file:///D:/projects/Spektralab_Harmony/entry/src/main/module.json5) 注册 3 项原生桌面长按快捷入口（`胶片旁轴快拍` / `Portra 400 暗房` / `导入 16-bit RAW`），并在 `MainAbility` + `EntryView` 落地 `spektralab.action.*` 意图路由，nova 14 Pro 实测冷启直达零拷贝旁轴胶片相机通过。
- [ ] **`XComponent` + `VK_OHOS_surface` 零拷贝呈现 & HDR Vivid 探索**：
  - 评估以 Vulkan Swapchain 直绘 `OHNativeWindow` 替代每帧 `rgba16 -> CPU -> PixelMap` 拷贝，目标拖动延迟再降 40%、内存峰值下降 30%；
  - 结合 `spk_session_hdr_curve` 与鸿蒙 `HDR_VIVID` 窗口能力探索高动态反转片高光增益显示。

### 1.4 专项：美工级工业 UI 视觉重塑（Darkroom Industrial Design 2.5）
- [x] **品牌与工业设计语言重定义**：
  - 确立经典旁轴暗房视觉体系（哑光枪灰金属 + 琥珀安全灯 `#E59A3C` + 光学镀膜翠绿 `#2FA36B`）；
  - 全套 8 枚自绘 W3C 矢量 SVG 暗房图标库（[ic_film_brand.svg](file:///D:/projects/Spektralab_Harmony/entry/src/main/resources/rawfile/ic_film_brand.svg) 光圈徽标、`ic_undo`/`ic_redo`/`ic_import`/`ic_export`/`ic_camera`/`ic_split`/`ic_compare`）完整落地顶栏与画布玻璃胶囊 HUD，nova 14 Pro 真机验收通过。
- [x] **触觉化精密暗房控件（Tactile Controls）**：
  - 曝光补偿（EV）、显影反差（Gamma）、放大机曝光与 Y/M 滤色头全面升级为**精密机械滚轮刻度尺（Ruler Dial）**（支持左右拖动逐格线性马达震动、`−/+` 微调与点按数值一键归零）；
  - 121 款胶片卡片升级为**35mm 齿孔金属胶片暗盒卡片**（顶部 35mm 齿孔片边、品牌乳剂色条、实时实拍缩略图窗口、金属 ISO 铭牌与 DX 触点）；
  - 旁轴胶片相机升级为 **`35mm / 50mm / XPAN 65:24` 光学亮线框 + 中心琥珀黄斑联动对焦窗 + 双幕帘机械快门过场**，nova 14 Pro 真机实拍验收通过。
- [x] **暗房装裱与联系表导出（Contact Sheet & Gallery Frame）+ 横向 4 页水晶极光 SVG 萌球关于弹窗**：基于 `stb_truetype` + 系统 `HarmonyOS_Sans.ttf` 实现「白边画廊 / 暗房黑框」博物馆级装裱相框与 35mm 齿孔暗房联系表（`1A`–`9A`）；顶栏 `SPEKTRALAB` 挂接横向 4 页 `Swiper` + 4 枚底部圆点指示器 + 4 枚自绘 W3C 水晶极光悬浮 SVG 萌球（`about_orb_1..4.svg`），均已在 nova 14 Pro 真机验收通过。
- [ ] **三端自适应精细打磨**：针对直板机、折叠屏展开态（左右暗房台）、MatePad 横屏工作站分别定稿布局与交互热区规范。

---

## 第二阶段：V3.x — Clean-Room 全自研物理光学与自研滤镜引擎

### 2.1 战略目标与 Clean-Room 洁净室规范
当前 V2.x 底层链接的 `third_party/SpektraLab`（及其继承自 `spektrafilm` 的数据）受 **GPL-3.0-or-later + CC BY-SA 4.0** 协议约束，且 Vulkan 非 Metal 路径缺少部分特性。V3.x 将启动**代号 `LumenOptics` 的 100% 自主研发计算光学引擎**：
- **洁净室铁律**：严禁复制或逆向改写任何上游 `SpektraLab` / `spektrafilm` 的源码、着色器与曲线数组；所有物理公式仅来自公开发表的学术论文与教科书，所有光谱数据仅来自国际公开标准（CIE/ICC/CVRL）与胶片/滤镜厂商公开发行的技术手册（PDF）独立重新数字化与拟合。
- **完全自主版权与商业友好**：自研核心采用自有协议，自研滤镜与预设库形成真正属于本产品的差异化审美护城河。

### 2.2 公开权威光学资料库与物理模型依据（已核验）

| 模块 | 公开权威资料 / 数据来源 | 物理建模方法 |
|---|---|---|
| **国际色度与标准光源基座** | • **CIE 1931 2° / CIE 1964 10° / CIE 2006** 颜色匹配函数与 LMS 锥体基本函数（CIE Official Data Portal / ICC Colorimetry Registry / [CVRL `cvrl.org`](http://www.cvrl.org/)）<br>• **D50 / D55 / D65 / Illuminant A** 光谱功率分布（SPD）<br>• Python `colour-science`（BSD-3-Clause）用于离线数据校验与曲线拟合 | 离线构建 380–780 nm（5 nm 步长，81 通道或 41 通道自适应）纯公共领域色度基表，用于全部光谱积分与白点色适应（Bradford / CAT16）。 |
| **线性 RGB → 物理反射光谱升维** | • Wenzel Jakob & Johannes Hanika, *"A Low-Dimensional Function Space for Efficient Spectral Upsampling"*, **Eurographics / CGF 2019**（[RGL EPFL 公开论文](https://rgl.epfl.ch/publications/Jakob2019Spectral)） | 将任意线性工作空间 RGB 映射为平滑、能量守恒的 3 次多项式 Sigmoid 光谱系数 $(c_0, c_1, c_2)$，在移动端 Vulkan Compute 上仅需数条 FMA 指令即可零查表爆炸地还原连续物理光谱。 |
| **胶片特征曲线与光谱灵敏度（厂商公开 PDF）** | • **Kodak Alaris 官方技术手册**：Portra 400 (`E-4040` / `E-4050`)、Ektar 100 (`E-4046`)、Tri-X 400 (`F-4017`) —— 公开 H&D 特征曲线（Status M / Diffuse Visual）、250–750 nm 光谱灵敏度与 MTF 曲线<br>• **Fujifilm 官方产品公报（PIB）**：Velvia 50 (`RVP50`, Status A)、Provia 100F (`RDPIII`)、Pro 400H（第四青色感色层特性）<br>• **Ilford Photo 官方技术手册**：HP5 Plus 400 楔形光谱图（Wedge Spectrogram, 2850K）与不同显影液 Gamma 曲线族 | 离线编写自研 Python 数字化拟合工具（`tools/optics_fitter/`），从公开 PDF 独立拟合参数化 H&D 曲线（五参数 Logistic / 样条肩趾模型）、3 层或 4 层光谱感色响应及染料光谱吸收基（C/M/Y 峰值波长与半高宽），产出自有 `.lopt` 二进制/JSON 光学资产。 |
| **镜头光学滤镜透过率** | • **Kodak Publication No. B-3** (*Kodak Wratten Filters / Filters for Scientific and Technical Uses*) 公开光谱透过率与光密度规格（W2/W8/W12/W15/W21/W25/W58/W80A/W85B） | 在光谱域直接与场景辐射谱相乘 $L'(\lambda) = L(\lambda)\cdot T_{\text{filter}}(\lambda)$，真实还原黑白红滤镜压暗蓝天、80A/85B 色温转换滤镜及红外摄影切光效果。 |
| **乳剂吸收、光晕与光学柔光散射** | • **Beer-Lambert 定律**（$D = \epsilon c L$）+ **Kubelka-Munk 双通量辐射传输理论**（吸收系数 $K$ 与散射系数 $S$）<br>• **Fresnel 背面反射与全内反射光晕 PSF** + **Mie / 双高斯宽尾扩散 PSF** | 用分离式多尺度 FFT / 多级金字塔卷积在 Vulkan 上高效模拟：① 乳剂层内侧向散射（MTF 柔和度）；② 片基背面反射红橙光晕（Halation）；③ 物理黑柔 / 白柔 / 电影星芒 / 镜头微雾（Optical Diffusion）。 |
| **分辨率无关银盐微粒物理合成** | • Alasdair Newson, Noura Faraj, Bruno Galerne, Julie Delon, *"A Stochastic Film Grain Model for Resolution-Independent Rendering"*, **CGF 2017 & IPOL Vol. 7**（DOI: `10.5201/ipol.2017.192`） | 基于随机几何 **Boolean Model** 与蒙特卡洛局部微元采样，在 Vulkan Compute 中直接按物理微米尺度（35mm / 120 / 4×5）生成真正分辨率无关、无限放大不出现像素块马赛克的有机银盐颗粒，且自动随局部密度呈现高光/暗部颗粒疏密变化。 |
| **现代感知色貌与广色域 / HDR 输出** | • **ACES 2.0 开源规范**（[`aces-aswf/aces-core`](https://github.com/aces-aswf/aces-core), Apache-2.0）<br>• **CAM16 / Hellwig & Fairchild (2022) `JMh` 色貌模型** | 将显影/印相后的高动态线性光经感知 `JMh` 空间完成色调压缩与色域平滑映射，彻底杜绝霓虹高光色相偏移（Abney 效应）与断层，原生支持 **Display P3 / sRGB / Rec.2020 HDR Vivid**。 |

### 2.3 自研原创滤镜宇宙（超越单纯“复刻老胶片”）
依托自研 `LumenOptics` 模块化物理管线，构建**两套并行且可自由混搭的滤镜资产**：
1. **经典物理暗房系列（Public-Data Calibrated）**：基于公开技术手册独立拟合的 20+ 核心经典胶片与暗房相纸模型（暖调人像彩负、高饱和风光反转、钨丝灯电影卷、经典全色与正色黑白、红外 720nm 摄影模拟）。
2. **自主原创光学风格系列（Signature Originals — 打造专属品牌审美）**：
   - **东方青瓷 / 江南烟雨（Celadon Mist）**：自研四通道青蓝光谱偏移 + 柔和中频微雾 PSF + 柔和肩部滚降；
   - **赛博霓虹光晕（Chromatic Halation）**：定制长波双峰 Fresnel 背面散射 + 高光红色光晕 + 暗部青绿化学互抑矩阵；
   - **徕卡极简黑白（Monochrom Silver）**：高银盐密度对比 + 定制黄橙滤镜光谱加权 + 极细微粒随机几何模型；
   - **晨光复古人像（Amber Portrait）**：肤色波段（580–620 nm）高纯度保护 + 阴影暖褐染色 + 低反差影院印相曲线；
   - **变形宽银幕电影感（Anamorphic Cinema）**：水平拉伸光斑 PSF（蓝色/琥珀横向拉丝眩光）+ 电影 2.39:1 宽幅片门 + 低对比阴影承托。

### 2.4 V3.x 分阶段去 Fork 落地节奏
- [x] **V3.0（引擎原型与双引擎并行验证 — 已完成真机实测）**：
  - 已独立新建 [native/lumen_optics/](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/) 自研 C++20 洁净室光学引擎（编译为独立动态库 `liblumen_optics.so`，零上游 `SpektraLab`/`spektrafilm` 代码与曲线依赖），实现 CIE XYZ → ACEScg AP1 光学工作空间、5 参数 Logistic H&D 特性曲线、Beer-Lambert 暗部/高光分色、$O(N)$ 分离式 Fresnel 光晕 / Mie 柔光扩散 / 变形宽银幕横向眩光、密度加权随机银盐微粒与色相守恒高光滚降；
  - 首批交付 **10 款自研/公开数据标定光学预设**（5 款原创旗舰：`东方青瓷·烟雨`、`晨光暖调人像`、`赛博霓虹光晕`、`徕卡极简银盐`、`变形宽银幕电影` + 4 款公开数据标定经典模型 + `红外 720nm 木效应`）；
  - 应用内已上线 **「经典 81-nm (121) | 自研 Lumen V3 · 洁净室 ⚡」** 一键 A/B 切换，完整支持实拍缩略图、机械刻度滚轮、乳剂前 Dodge & Burn 与全分辨率 JPEG/PNG/画廊相框/16-bit TIFF 导出；nova 14 Pro 真机实测 `1280×800` 渲染仅需 **`96.9 – 104.7 ms`**（对比旧引擎 `1200–1628 ms` **提速 12×–15×**，零编译警告）。
- [x] **V3.2（全量 36 滤镜生态、Vulkan 1.3 Compute GPU 加速与离线光学拟合流水线 — 已完成真机验收）**：
  - 上线 [tools/optics_fitter/fit_lumen_catalog.py](file:///D:/projects/Spektralab_Harmony/tools/optics_fitter/fit_lumen_catalog.py) 离线最小二乘 H&D 曲线拟合工具链（最大拟合 RMSE `0.00722`），将自研滤镜库扩充至 **36 款**（6 大类：`自研原创` / `经典彩负` / `电影宽银幕` / `风光反转` / `银盐黑白` / `实验与拍立得`），支持分类筛选与即时搜索；
  - 新增 100% 洁净室 GLSL 450 → SPIR-V **Vulkan 1.3 Compute 后端**（[lumen_film.comp](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/shaders/lumen_film.comp) + [lumen_vulkan.cpp](file:///D:/projects/Spektralab_Harmony/native/lumen_optics/src/lumen_vulkan.cpp)，运行时直连 `libvulkan.so`，零 `volk` 依赖），nova 14 Pro `Maleoon 920C` 实测 `1280×800` 渲染仅需 **`18.0 ms`（55.5 FPS，对比 6 核 CPU SIMD 提速 6.4×、对比旧上游引擎提速 67×–90×）**！
- [x] **V3.5（自研引擎默认旗舰化与全链路功能闭环 — 已完成真机验收，暂存本地不推 GitHub）**：
  - `LumenOptics V3.5` 已成为默认主引擎（`LUMEN GPU ⚡` 实时状态徽标 + Tab 5 一键 GPU/CPU 性能对决），完整内置洁净室 135/120/XPAN/拍立得齿孔片门与 90 年代红橙石英日期后背（同开实测 `19.9 ms`），并保留旧 81-nm 引擎 A/B 切换待最终商业发布时一键物理剥离 `third_party/SpektraLab`。
- [x] **V3.6 – V3.8（3.x 极限性能压测、全 GPU 局部加减光与 30FPS 旁轴相机收口 — 已全部真机验收）**：
  - V3.6/V3.7：单 `VkCommandBuffer` 4-Pass 全 GPU 驻留 + `shared uint sHist[256]` 共享内存直方图 + `mediump` FP16 双发 ALU + 零超越函数多项式 EOTF/OETF + `fp16x4`/`HOST_CACHED` 显存优化 + `≤1280px` 实时代理与零分配乒乓双缓冲；
  - V3.8：乳剂前物理 Dodge & Burn（Sky GND + 主体聚光 + 64 笔暗房遮光笔）**100% 全 GPU 化**（实测 **`9.48 ms` / `105.5 FPS`**，零 CPU 遍历、100% 缓存命中）、4 线程 ARM64 NEON `fp16x4` 并行源打包（`24MP` 冷打包 `51.6 ms → 20.7 ms`），叠加 27.3 FPS 行主序 LUT 旁轴取景、`35mm`/`50mm`/`XPAN 65:24` 实拍物理裁切、XMAGE 前台自动导入与非 64px 对齐行距解码修复；
  - Huawei nova 14 Pro（`Maleoon 920C`）V3.8 实测：**300 帧 `1280×800` 中位 `9.43 ms`（峰值 `4.34 ms` / `230 FPS`，P99 `11.79 ms`，温漂 `-2.3%`）**、**全 36 滤镜 `8.38–10.72 ms`**、**`9.2MP` `37.43 ms`（`28.3×` CPU）**、**`12.6MP 16-bit` `41.79 ms`（`301 MP/s`）**、**`24.0MP DSLR` `76.7 ms`（`312.8 MP/s`）**（详见 [lumen_performance_report.md](lumen_performance_report.md)）。

---

## 第三阶段：V4.x — 下一代计算光学 × 鸿蒙全场景影像旗舰

### 4.1 端侧 NPU + Vulkan 异构计算光学
- **单目深度估计 × 物理镜头焦外散景（Computational Bokeh）**：调用鸿蒙端侧 NPU 深度图，结合物理光学散景 PSF（模拟 50mm f/1.2 旋焦、猫眼口径蚀与老镜头色散）实现真光学景深重聚焦。
- **语义光照感知暗房（Scene-Aware Spectral Relighting）**：自动识别画面中的肤色、天空、霓虹点光源与阴影材质，智能给出分区域物理曝光建议与自适应光晕强度。

### 4.2 60 FPS 实时动态影像与电影胶片工作流
- **鸿蒙实况照片（Moving Photo / Live Photo）物理显影**：将自研 `LumenOptics` Vulkan 管线拓展至实况照片视频轨，导出时同步保留动态影像与胶片质感。
- **4K 实时物理胶片电影相机**：结合 `XComponent + VK_OHOS_surface` 零拷贝相机表面与自研轻量化光谱 Shader，在华为旗舰芯片上实现 **4K 30/60 FPS 实时胶片滤镜录拍**（支持 Log 输入直出电影色调）。

### 4.3 开放式「光学配方工坊 & 创作者生态」
- **可视化节点式滤镜工坊**：向进阶摄影师开放 H&D 特征曲线编辑器、光谱通道增益、光晕/扩散 PSF 调节与颗粒微米参数，一键封装为自有 `.loptfilm` 实体胶卷盒；
- **全场景社交与云端暗房**：基于鸿蒙碰一碰、分布式接续与云端创作者市集，构建摄影师之间“定制胶卷 → 碰一碰递卷 → 全设备同步冲印”的完整生态闭环。

---

## 总览里程碑时间轴（2.x → 4.x）

| 版本 | 战略定位 | 核心里程碑交付 |
|---|---|---|
| **V2.0（已完成）** | 鸿蒙纯仓颉物理暗房基线 | M1–M5 全部真机联调通过（LibRaw 16-bit RAW、Display P3 端到端、ShareKit 碰一碰、双轨旁轴相机、130 目录检索、16-bit TIFF、整卷导出） |
| **V2.1** | 全场景补齐 + 美工级工业 UI | 补齐跨端接续/M-Pencil/AI 局部物理曝光/实况窗/小艺意图/桌面卡片/缩略图条/`VK_OHOS_surface`；全量暗房工业 UI 与装裱相框美工升级 |
| **V3.0–3.2** | 自研光学引擎 `LumenOptics` | 基于 CIE + Jakob-Hanika + 厂商公开手册 + Newson-Delon 颗粒 + ACES 2.0 建成自研 C++20/Vulkan 引擎与首批 40+ 自研/经典滤镜（交互 < 150ms） |
| **V3.5** | 彻底去 Fork 独立自主 | 全量切换至自研 `LumenOptics`，移除上游 `third_party/SpektraLab` 子模块，100% 自主知识产权与协议自由 |
| **V4.x** | 计算光学 × 鸿蒙全场景旗舰 | NPU 深度物理散景、语义光谱重照、实况照片 & 4K 实时胶片录拍、可视化节点光学工坊与创作者胶卷生态 |
