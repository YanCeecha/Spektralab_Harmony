# SpektraLab Harmony 2.0 Plan List（从 MVP 到真实可用的鸿蒙仓颉暗房）

> **当前基线（V2.0 M1–M5 全阶段真机联调通过，已推基线 `d4e1cb2` + M5 本地联调通过待提交）**：已完成 100% 纯仓颉 V2.0 沉浸式暗房五大里程碑核心交付，并在 **Huawei nova 14 Pro（`Maleoon 920C`, Vulkan 1.3.309, `maxStorageBufferRange = 1024 MiB`, HarmonyOS NEXT API 26）** 完成全阶段联合回归验收：12.6MP 实拍交互 **402–624 ms**、16-bit Bayer DNG 线性解码、端到端 Display P3 色彩管理、ShareKit 碰一碰递胶卷与 `.spkfilm` 装卷、纯仓颉双轨旁轴胶片相机实拍直出暗房、130 份实测配置动态搜索收藏、实时 `spk_progress` 进度浮层、**6,144,316 字节 16-bit 无损 TIFF 归档**、**2 帧整卷批量相册入库**及 Vulkan 自检 **158.94 ms**（完整联调报告见 [v2_integration_report.md](v2_integration_report.md)）。
>
> **V2.0 核心目标**：作为真正的大版本，从“内置示例图 MVP”跃迁为**旗舰级鸿蒙原生专业物理暗房**，围绕五大支柱推进：**① 深度融入鸿蒙生态 ② 仓颉沉浸式 UI 与流畅动效 ③ 真实场景可用性 ④ 专业光学与色彩真实性 ⑤ 鸿蒙独有的跨端/AI/交互原生创新（Android / iOS 所没有的差异化杀手锏）**。

---

## 支柱一：深度融入鸿蒙系统生态（HarmonyOS Ecosystem）

让 SpektraLab 像系统原生暗房一样自然生长在 HarmonyOS 中，而不只是一个独立沙箱工具。

### 1.1 系统级沉浸式窗口与安全区适配 `[P0]`
- [x] **全屏沉浸式状态栏与手势条**：在 `MainAbility.onWindowStageCreate` 中调用 `window.setWindowLayoutFullScreen(true)` 与 `setWindowSystemBarProperties`（透明背景 `#00000000` + 浅色状态栏图标/文字 + `#07080A` 窗口底色），已于 nova 14 Pro 真机验收消除顶部白边。
- [x] **动态安全区避让（AvoidArea）**：查询 `AvoidAreaType.TypeSystem` 与 `TypeNavigationIndicator` 并按 `display.densityPixels` 换算精确 `vp` 安全边距（nova 14 Pro 实测 `top=44.74vp`, `bottom=27.85vp`），暗房底色无缝铺满整屏。
- [x] **折叠屏/平板/自由多窗平滑响应**：监听窗口尺寸变化事件，宽屏/展开态平滑过渡为左右分栏专业工作站布局。

### 1.2 系统级多入口与相册闭环 `[P0]`
- [x] **真机相册选图全场景支持**：`MediaBridge` 纯仓颉显式拉起华为系统安全图库（`com.huawei.hmos.photos` / `com.huawei.hmos.photos.MainAbility`），支持单选与多选（`multipleselect`, 最多 9 张批量入卷）。
- [x] **系统图库「分享 / 用其他应用打开」直达暗房**：已在 `entry/src/main/module.json5` 注册 `ohos.want.action.viewData` / `ohos.want.action.editData`（`scheme: file`, `utd: general.image`），`MainAbility.onCreate` / `onNewWant` 冷热启动直达暗房。
- [x] **EXIF 拍摄信息解析与导出暗房签名**：`libspk_ohos_io.so` 解码时提取真实相机型号、焦距、光圈、快门、ISO、拍摄日期并显示在画布角标；导出 JPEG 写入标准 7-bit ASCII `Software` 胶片配方签名（`SpektraLab Harmony - <Film>`）且不回写旧拍摄日期（确保成片直接置顶系统图库时间轴，默认去定位 GPS），并校验 POSIX 分块拷贝真实写入字节数。
- [x] **免权限相册保存**：通过 `showAssetsCreationDialog` + `OpenMode.READ_WRITE`（无 `O_CREAT`）+ `spk_ohos_copy_fd_to_fd` + `fsync` 稳定保存全分辨率成片至相册（nova 14 Pro 实机验收导出 **3072×4096 / 4.74 MB** 正常显示于系统相册最新顶部），Toast 展示真实写入体积与分辨率。

### 1.3 物理暗房触感反馈（Haptics） `[P1]`
- [x] **线性马达机械刻度震动**：在 `libspk_ohos_io.so` 中通过 `libohvibrator.z.so` (`OH_Vibrator_PlayVibration`) 实现克制微震动（切卷、分屏过中线、滑块落点、撤销重做、导出完成）。

---

## 支柱二：基于仓颉的沉浸式 UI 与流畅动效（Cangjie UI & Motion）

在 100% 纯仓颉 ArkUI 上打造具备胶片暗房气质、操作跟手的视觉与动效体验。

### 2.1 全能暗房画布手势与对比交互 `[P0]`
- [x] **自由双指捏合缩放 + 单指平移 + 双击复位**：纯仓颉 `onTouch` 多指手势支持 1×–6× 无级双指捏合缩放、放大态单指边界钳制平移以及双击 1× / 2.5× 切换。
- [x] **纯净赏片模式（Tap-to-Immerse）**：单击画布中央一键隐藏顶栏、HUD 与控制面板，全屏沉浸赏片，再次轻点恢复。
- [x] **分屏卷帘对比（Split Wipe Before/After）**：支持「分屏」实时左右拖动对比原图与胶片，过中线带微震动反馈，保留「对比」按住看原图按钮。

### 2.2 视觉质感、胶片美学与微动效 `[P1]`
- [x] **平滑缩放/位移动效、滑动子菜单与悬浮自动消失 Toast**：
  - 5 个控制面板子菜单升级为**连续滑动琥珀胶囊 + 底部高亮滑条**（`240ms FastOutSlowIn`）与 **`Swiper` 横向滑动切换**（`260ms FastOutSlowIn`），支持点按与左右手势双向同步；
  - 画布变换启用 `animationStart(AnimateParam)`，顶部悬浮胶囊 Toast 2.4 秒自动消失。
- [x] **胶片品牌色带识别卡**：34 款经典胶片卡片升级为左置品牌乳剂色带（Kodak 金黄/琥珀、Fuji 翠绿、CineStill 霓虹红、Ektachrome 反转蓝、黑白银灰）+ `ISO` 徽标与工艺标签。
- [x] **后台实时胶片缩略图预览条（Filmstrip Preview）**：基于内置实景基准图（`filmstrip_hero.jpg`）后台毫秒级生成 8 大乳剂色系缩略图，直接嵌入全部 121 款胶片暗盒卡片顶部（已在 nova 14 Pro 真机验证）。
- [x] **RGB 分通道直方图模式**：`libspk_ohos_io.so` 单遍计算 Luma + R/G/B 64-bin 直方图，点击画布左下角直方图循环切换「LUMA 亮度 / RGB 三通道叠加 / 隐藏」（已在 nova 14 Pro 实机截图验收）。

---

## 支柱三：真实用户的日常可用性（Real-World Usability）

确保用户导入自己的真实手机/相机照片后，**快、稳、顺手、不怕丢失进度**。

### 3.1 真机性能与跟手度优化 `[P0]`
- [x] **首次渲染预热、移动端 1120px 交互加速与瞬时取消**：
  - 启动后台自动调用 `spk_warm_up("kodak_portra_400", "kodak_portra_endura")`；
  - 移动端交互态启用上游原生 `preview_long_edge = 1120`（实机 12.6MP OnePlus 12 照片由 6432ms 降至 **430–624ms**，提速 **10×**；点击导出仍走全分辨率 `full` 档）；
  - 接入无锁跨线程 `spk_cancel(session, NULL)`，新交互立即在 Vulkan 节点边界打断旧渲染，等待环严格按序列号同步不再提前消失；
  - 切换相纸优先走 `spk_preview_stock_lut`（`LUT ⚡`），印相参数复用负片走 `spk_reprint`；
  - 全面兼容 E-6 反转片直扫（自动关闭扫描仪白/黑场校正）、Overscan 齿孔边框导出（自动关闭 `striped` 与片门比例自适配）及自定义配方套用。
- [x] **导出 `full` 档实时进度条与中途取消**：全分辨率单张导出、16-bit 无损归档导出与整卷批量冲印均接入上游 `spk_progress` 实时阶段/百分比进度浮层与一键 `spk_cancel` 中途取消（已在 nova 14 Pro 真机抓拍 `60% · 底片扫描仪与广色域映射...` 进度卡片验证）。

### 3.2 构图裁剪与几何校正 `[P0]`
- [x] **无损几何暗房面板（Geometry & Crop）**：已完整对接上游 `geometry_crop_x/y/w/h`、`geometry_rotation_deg`（-25°~+25° 水平拉直）、`geometry_quarter_turns`（90° 旋转，旋转前原图坐标系对齐片门比例）、`geometry_flip_h`（水平镜像）。
- [x] **经典胶片画幅比例裁切**：一键切换 `原比例` / `3:2` / `4:3` / `4:5` / `1:1` / `16:9` / `65:24 XPAN 宽幅`，开启胶片齿孔边框时在冷启动恢复、导入新图与旋转时自动按物理片门毫米比例精确裁切（已修复冷启动/切图与 90° 旋转片门竞态，0 报错）。

### 3.3 配方预设、撤销重做与多图工作台 `[P1]`
- [x] **撤销 / 重做（Undo / Redo）与状态自动保存**：
  - 30 步环形历史栈 `HistoryStack`，顶栏一键「撤销 / 重做」；
  - 基于纯仓颉 `ohos.data.preferences` 自动保存上次暗房参数与自定义配方，重开无缝恢复。
- [x] **暗房配方系统（Recipes / Presets）**：内置 6 套大师胶片配方（Portra 黄金时刻、霓虹赛博 800T、富士反转风光、街头硬派红滤镜、日系过曝清新、XPAN 电影宽幅）+ 一键「+ 保存配方」存入本地及分布式库。
- [x] **一卷多图工作台（Film Roll）与整卷批量导出**：支持「批量入卷（最多 9 张）」、卷轴底片独立参数切换、「同步配方至整卷」以及「整卷导出」（按各帧独立参数后台逐帧全分辨率冲印并经单次系统相册授权批量落盘，全程支持实时进度与中途取消）。

---

## 支柱四：真实性与专业摄影价值（Photographic Authenticity）

发挥 SpektraLab 相比普通“手机滤镜 App”的核心护城河——**基于真实物理光学与线性光数据的暗房还原**。

### 4.1 相机 RAW（DNG / ARW / NEF / CR2 / CR3 / RAF）16-bit 线性解码 `[P0]`
- [x] **交叉编译 LibRaw 0.22.2 至 OHOS `arm64-v8a`**：新增 `scripts/setup_libraw.ps1`（SHA-256 校验拉取官方 `LibRaw 0.22.2`）并通过上游 `third_party/SpektraLab/engine/cmake/LibRaw.cmake` 静态交叉编译进 `libspk_ohos_io.so`；支持文件头自动嗅探与 16-bit 线性 ProPhoto RGB 解码（匹配上游 `raw_decoder.cpp` 策略、48MP+ 自动半分辨率降内存、EXIF 与拍摄日期自动提取、纯仓颉 `ohos.ark_interop` 直调官方 `@ohos.file.picker.DocumentViewPicker` 及 `general.raw-image` 系统打开入口），已同步更新 `THIRD_PARTY_NOTICES.md` 与应用内 LGPL-2.1 许可声明，并于 nova 14 Pro 真机完成 16-bit Bayer DNG 实机导入、EXIF/日期后背自动曝光及分屏对比全链路验收。

### 4.2 Display P3 广色域与高动态真实色彩 `[P0]`
- [x] **窗口级 Display P3 广色域启用**：`MainAbility` 自动检测 `mainWindow.isWideGamutSupported()` 并切换 `ColorSpace.WideGamut`（nova 14 Pro 实机验证 `wideGamut=true`，顶栏点亮绿色 `P3` 标识）。
- [x] **端到端 P3 渲染与导出色彩管理**：
  - **输入自动识别**：解码 JPEG/PNG/HEIF 时通过 `OH_PixelmapNative_GetColorSpaceNative` 自动识别 `Display P3` / `Adobe RGB (1998)` / `BT.709` / `BT.2020` / `sRGB`，RAW 自动标注线性 `ProPhoto RGB`（`input_cctf_decoding = false`）；
  - **显示全链路广色域**：顶栏 `P3 / sRGB` 胶囊与导出面板支持实时切换输出色域（复用负片 `spk_reprint` 加速），原图对比（含线性 ProPhoto RAW Bradford 矩阵转换）与渲染帧均通过仓颉 `ohos.graphics.color_space_manager` 标记 `PixelMap.setColorSpace(DisplayP3 / Srgb)`；
  - **导出 ICC 写入**：`spk_ohos_pack_rgba16_to_fd` 落盘前通过 `OH_NativeColorSpaceManager_CreateFromName(DISPLAY_P3 / SRGB)` + `OH_PixelmapNative_SetColorSpaceNative` 为导出 JPEG/PNG 写入对应色域 ICC。

### 4.3 完整释放上游物理暗房与光学特性 `[P1]`
- [x] **Scene Latitude（RFC-023 场景宽容度物理映射）**：已对接 `spk_scene_latitude` 自动测量画面高光/阴影并拟合当前胶片 D-LogE 特性曲线肩部。
- [x] **黑白物理镜头滤镜 & 光学扩散柔光滤镜**：显影页已完整接入上游 `camera_filter`（W8 淡黄 / W15 深黄 / W21 橙 / W25 红 / W58 绿）与 `diffusion_filter_*`（黑柔 Black Pro-Mist / 白柔 Pro-Mist / Glimmerglass / CineBloom）。
- [x] **真实胶片片边齿孔、暗房漏光与 90 年代石英日期后背（Overscan & Date Imprint）**：
  - 已在 `libspk_ohos_io.so` 自动映射系统 `/system/fonts/HarmonyOS_Sans.ttf` 为 `SPEKTRALAB_FONT_DIR`；
  - 构图页完整开放 90 年代石英日期后背（自动读取照片 EXIF 日期物理曝光至胶片红层，已在 nova 14 Pro 实机渲染出橙红发光 `'26 12 07`！）、`135 / 135_xpan / 135_sprocket / 135_half / 120` 齿孔边框与物理漏光（`spk_leak_frame.comp`）。
- [x] **完整 130 份实测胶片目录动态检索与星标收藏**：`spk_ohos_scan_profiles` 启动自动扫描全部 130 份实测配置（121 款胶片 + 9 款相纸，含 `derived_from` 继承解析），胶片页支持实时关键词搜索、`★ 收藏` 分类与持久化收藏置顶（已在 nova 14 Pro 真机验证 `121/121` 与 `1/121` 星标筛选）。

### 4.4 进阶图形与高动态输出 `[P2]`
- [x] **真 16-bit 无损 RGB TIFF 归档导出**：新增 `spk_ohos_pack_rgba16_to_tiff_path` 直接从引擎 `rgba16` 写出未压缩 16-bit/通道 Baseline TIFF（完整保留 65535 级物理色阶与 `Display P3 / sRGB` 色彩描述及 `Software` 签名），经 `@ohos.file.picker.DocumentViewPicker.save` 零权限保存至「文件管理」（已在 nova 14 Pro 真机验证导出 `6,144,316` 字节 `1280×800` 16-bit TIFF 至 `Download`）。
- [ ] **`XComponent` + `VK_OHOS_surface` 零拷贝呈现评估**：当高分辨率连续拖动对 `rgba16 -> PixelMap` 拷贝带宽提出更高要求时，升级为 Vulkan 直绘 `OHNativeWindow`，进一步降低延迟与内存峰值。

---

## 支柱五：鸿蒙原生独创体验（Android / iOS 所没有的 2.0 杀手锏）

结合 HarmonyOS 6/7（API 24–26）独有的分布式底座、系统级智慧框架与上游 `SpektraLab` 引擎内置的物理光学接口，打造只有鸿蒙用户能享受到的差异化摄影体验。

> **架构原则**：优先使用仓颉 SDK 26.0 原生支持的鸿蒙能力（`ohos.data.distributed_kv_store`、`ohos.multimedia.camera`、`ohos.sensor`）；涉及仅在 HMS Kit 中导出的系统能力（`ShareKit`、`LiveViewKit`、`CoreVisionKit`、`IntentsKit`、`Penkit`），通过极薄的系统能力适配层按需桥接，核心暗房 UI、并发调度与物理引擎依然保持纯仓颉 + C FFI 架构。

### 5.1 「碰一碰」递胶卷——物理配方瞬传（`ShareKit` Knock-to-Share） `[P0 · 鸿蒙独创]`
- [x] **华为手机顶部轻碰传配方**：在 100% 纯仓颉工程中通过 `ohos.ark_interop` 桥接 HMS `ShareKit`（`collaboration.harmonyShare` + `collaboration.systemShare`），冷启动自动挂载 `harmonyShare.on('knockShare')` 监听，并支持一键拉起华为原生系统分享面板递出附带当前 Display P3 成片缩略图与完整 `FilmParams` 物理配方的 `.spkfilm` 实体胶卷卡片（已在 nova 14 Pro 真机验证系统分享面板与「可碰一碰分享至 HarmonyOS 5 及以上版本手机」完整呈现）。
- [x] **一键装卷即用**：支持通过系统打开入口（`module.json5` 注册 `general.plain-text`）或文件选择器导入 `.spkfilm` 胶卷罐，自动解析并装入好友配方、触发 81 波长 Vulkan 重显并自动同步保存至本地与分布式配方库（已在 nova 14 Pro 真机验证 `tokyo_neon.spkfilm` 一键装卷并入库 `好友 · 东京霓虹 Velvia 50`）。

### 5.2 跨端分布式暗房接续 & 无服务器配方云同步（Continuation + `distributed_kv_store`） `[P0 · 鸿蒙独创]`
- [ ] **手机拍、平板/PC 接续精修（Ability Continuation）**：在手机上导入照片选好胶片后，靠近 MatePad 或 HarmonyOS PC 时通过系统 Dock 栏一键流转接续——自动迁移当前源图、全部 81 波长暗房参数与 Undo/Redo 历史栈到大屏继续精修放大机滤色头与颗粒细节。
- [x] **全设备配方自动分布式同步（纯仓颉 `ohos.data.distributed_kv_store`）**：无需自建账号与云端服务器，同一华为账号下的手机、平板、鸿蒙 PC 自动同步自建胶片配方库（已在 nova 14 Pro 真机验证 `spektralab_recipes_kv` 初始化与跨端写入成功！）。
- [ ] **跨端相机直传暗房（`ServiceCollaborationKit`）**：在平板或鸿蒙 PC 端点击“从手机取图/拍摄”，直接调用身旁华为手机的 XMAGE 相机或相册将原图无缝拉进大屏暗房。

### 5.3 端侧 AI 语义分割 × 物理光谱局部加减光（`CoreVisionKit` + 上游 `spk_set_scene_layers`） `[P0 · 鸿蒙独创]`
- [ ] **AI 物理局部 Dodge & Burn（暗房遮光与加光）**：调用鸿蒙端侧 NPU `CoreVisionKit` 对当前照片一键语义分割出「人像主体 / 天空 / 前景 / 背景」生成 16-bit 软边蒙版，直接喂给上游引擎已编译就绪的 **`spk_set_scene_layers`（`spk_scene_layers.comp`）**！
  - 与传统后期 App 的 RGB 局部拉亮度不同，这是**在光线照射到胶片乳剂之前**的物理曝光加减（如“天空物理减光 -1.2 EV 保云层层次 + 人像加光 +0.5 EV”），高光色彩与胶片特征曲线完全真实自然！
- [ ] **MatePad M-Pencil 压感暗房遮光笔（`Penkit`）**：在华为平板上用 M-Pencil 直接在暗房画布上手绘局部遮挡/加光区域，笔尖压感直接映射局部曝光 `log_gain`，还原大师级暗房手工摇晃遮光板的真实体验。

### 5.4 鸿蒙实况窗「暗房显影罐」（`LiveViewKit`） `[P1 · 鸿蒙独创]`
- [ ] **后台批量冲印实况胶囊**：当用户批量全分辨率冲印一整卷（如 12 / 24 / 36 张）照片或处理高像素 RAW 时，切回桌面或使用其他 App，顶部实况胶囊与锁屏卡片实时展示 **“暗房显影中 · 14/36 张 · CineStill 800T”** 进度条与预估剩余时间，全部出片后震动通知并一键跳转相册成片。

### 5.5 纯仓颉原生「双轨物理胶片相机」（`ohos.multimedia.camera` + `ohos.sensor`） `[P1 · 鸿蒙独创]`
- [x] **边拍边看真胶片影调**：以 100% 纯仓颉 `kit.CameraKit`（`CameraInput` / `PreviewOutput` / `PhotoSession` / AF / AE / 1.0×–2.0× 变焦 / 前后摄切换）搭配零拷贝 OHOS NDK `OH_ImageReceiverNative` DMA 帧管线（RAII 即时归还 `OH_ImageNative`，零 `Bufferqueue` 泄漏与零 GC 抖动）构建全屏 35mm 旁轴胶片取景器，取景流实时模拟 `Portra / Gold / CineStill 800T / Fuji / E-6 Slide / B&W` 胶片影调并叠加实时测光 HUD。
- [x] **按快门即物理显影（双轨直拍）**：
  - **轨一（旁轴快门直出）**：按下机械快门即时抓取全分辨率 `960×1280` 中性 Display P3 帧并自动送入 81 波长 Vulkan 光谱暗房按当前胶片卷显影成片（已在 nova 14 Pro 真机验证端到端 `CineStill 800T` 直拍直出）；
  - **轨二（XMAGE 原画直拍）**：内嵌免权限华为原生 `@ohos.multimedia.cameraPicker` 安全相机通道（支持 `W/1x/2x/3x/5x` 光学焦段），快门原画直入物理暗房。
- [x] **传感器物理测光表与环境智能荐卷（纯仓颉 `ohos.sensor`）**：实时读取华为手机多光谱环境光传感器（Lux 照度 + Kelvin 色温），按 ISO 2720 换算机械胶片机推荐快门/光圈组合并按环境光照/色温一键推荐最佳胶片卷。

### 5.6 小艺意图框架 & 桌面胶卷盒万能卡片（`IntentsKit` + FormKit） `[P1 · 鸿蒙独创]`
- [ ] **小艺语音/智慧建议直达暗房（`IntentsKit` / `AgentFrameworkKit`）**：支持对小艺说 *“把最新拍的照片用 Kodak Portra 400 冲印”* 或在相册场景下由小艺建议直接唤起 SpektraLab 暗房并自动匹配推荐胶片。
- [ ] **桌面万能卡片「今日胶卷盒」**：提供 2×2 / 4×2 复古暗房桌面卡片，展示当前装入的胶卷型号、本卷已冲印张数与最近成片缩略图，点卡片直接进入暗房或快拍。

---

## 分阶段执行路线图（V2.0 Milestones）

| 阶段 | 代号 | 当前状态 | 核心交付内容 | 真机验收标准（Huawei nova 14 Pro） |
|---|---|---|---|---|
| **2.0-M1** | **沉浸式与真图闭环** | **已完成 & 真机验收** | 全屏沉浸式状态栏/避让区、纯净赏片模式、双指缩放平移手势、分屏卷帘对比、华为安全图库选图+EXIF解析+图库分享入口+相册顶置全分辨率导出（3072×4096）、1120px 10× 提速与 `spk_cancel` 瞬时打断、滑动胶囊 + `Swiper` 子菜单 | 实拍 12.6MP 照片导入与导出全链路通过，状态栏无白边，交互渲染 402–624ms，成片 4.74 MB 置顶华为图库 |
| **2.0-M2** | **实用暗房工作流** | **核心已完成**（余缩略图预览条 & 实况窗批量导出） | 构图裁剪与拉直（含 XPAN 宽幅）、30 步 Undo/Redo 与 `Preferences` 持久化、6 套大师配方 + 自定义配方、RGB 三通道直方图、线性马达触感、一卷多图工作台（9 张入卷/整卷同步配方） | 裁剪+套用配方+撤销重做+整卷同步真机稳定运行，零崩溃与 OOM |
| **2.0-M3** | **真实 RAW、广色域与 AI 局部物理加减光** | **核心已真机验收**（nova 14 Pro 已通过 LibRaw 0.22.2 16-bit 线性 DNG 解码 + `DocumentViewPicker` + 端到端 Display P3 渲染/切换 + RFC-023 `Scene Latitude` 验收；余局部物理加减光） | 交叉编译 LibRaw 0.22.2（支持华为专业模式 DNG 及主流相机 RAW）、Display P3 端到端色彩管理、`Scene Latitude` 宽容度映射、**端侧 AI 语义分割 × 物理局部加减光** | 已于 nova 14 Pro 真机验收 16-bit Bayer DNG 导入、`ProPhoto RGB (线性 16-bit) → Display P3 (广色域 ICC)` 渲染、Bradford 分屏对比及 `P3 ↔ sRGB` 实时切换 |
| **2.0-M4** | **鸿蒙全场景生态独创体验** | **核心已真机验收**（nova 14 Pro 已验收 `ShareKit` 碰一碰递胶卷 + `.spkfilm` 自动装卷 + 纯仓颉双轨旁轴胶片相机/XMAGE 直拍直出 + `distributed_kv_store` 跨端配方 + `ohos.sensor` 物理测光表；余跨端流转接续实测、小艺意图与桌面卡片） | **「碰一碰」传胶卷配方（`ShareKit`）**、**跨端分布式接续（手机->平板/PC）与 `distributed_kv_store` 配方同步**、**纯仓颉原生双轨胶片相机（`CameraKit` + NDK 零拷贝接收器 + `cameraPicker` + `sensor`）**、小艺意图（`IntentsKit`）与桌面胶卷盒卡片 | 已于 nova 14 Pro 真机验收 ShareKit 递胶卷卡片与 `.spkfilm` 装卷、旁轴相机实时 `CineStill 800T` 取景与快门直出 81 波长 Vulkan 暗房、XMAGE 免权限直拍通道 |
| **2.0-M5** | **完整光学暗房与大师归档** | **核心已真机验收**（nova 14 Pro 已验收 130 份全量胶片动态检索/收藏 + `spk_progress` 实时导出进度与 `spk_cancel` 取消 + 真 16-bit 无损 TIFF 归档导出 + 整卷批量导出 + 齿孔/日期后背/光学滤镜/漏光；余平板 M-Pencil 外设压感） | 真实 135/120 胶片齿孔片边（`HarmonyOS_Sans.ttf`）与自动 EXIF 石英日期后背、黑白物理 Wratten 滤镜 & 黑柔扩散滤镜、暗房漏光、**130 份全量实测配置动态扫描与搜索收藏**、**导出进度条与中途取消**、**真 16-bit 无损 RGB TIFF 归档导出**、**整卷批量导出** | 已于 nova 14 Pro 真机验收 `121/121` 全目录检索与 `★ 收藏`、`60%` 实时导出进度浮层及 `6,144,316` 字节 16-bit 无损 TIFF 归档落盘 |

---

## 2.0 核心质量红线（Definition of Done）
1. **仓颉优先的原生架构**：核心 UI、并发调度、分布式 KV、相机/传感器与 C FFI 引擎直连坚持 100% 纯仓颉实现；仅针对 HMS 特色系统 Kit（碰一碰/实况窗/AI 分割/小艺意图）保留最薄的标准化桥接。
2. **真机零崩溃与内存可控**：在 nova 14 Pro 上连续编辑与导出 10 张 12MP–50MP 实拍照片及 RAW 文件，每次全分辨率导出后及时释放 GPU 缓冲池，无 LMK 杀进程。
3. **开源合规不降级**：新增 LibRaw（LGPL-2.1 / CDDL-1.0）等原生依赖时同步更新根目录 `THIRD_PARTY_NOTICES.md` 与应用内许可声明页。
