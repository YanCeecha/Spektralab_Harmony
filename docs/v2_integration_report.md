# SpektraLab Harmony 2.0 全阶段真机联调报告（M1–M5）

- **联调日期**：2026-12-10
- **测试真机**：Huawei nova 14 Pro（`MIA-AL00`，序列号 `4CY9K25422006588`）
- **系统与 GPU**：HarmonyOS NEXT API 26 · `Maleoon 920C` · Vulkan `1.3.309` · `maxStorageBufferRange = 1024 MiB` · 窗口广色域 `Display P3`
- **构建基线**：纯仓颉（Cangjie 1.2.0 / SDK 26.0.1，零 `.ets` 文件）+ 零 NAPI C FFI + OHOS NDK C++20/Vulkan + LibRaw `0.22.2`（`BUILD SUCCESSFUL`，C++ / Cangjie 零编译错误与零源码告警）

---

## 一、全阶段联合验收矩阵（M1–M5）

| 阶段 | 联调用例 | 验证路径 | 实测结果 | 状态 |
|---|---|---|---|---|
| **M1** | 沉浸式窗口与 Display P3 广色域 | 冷启动 `MainAbility` 检测 `isWideGamutSupported()`、避让区与顶栏 `P3` 标识 | 全屏无白边，`wideGamut=true`，顶栏点亮绿色 `P3`，`Display P3 ↔ sRGB` 实时切换正常 | **PASS** |
| **M1** | 81 波长 Vulkan 引擎自检与性能 | Tab 5 点击「运行 Vulkan 自检」 | `{"ok":true,"gpu":"Maleoon 920C","vulkan":"1.3.309","maxStorageMB":1024,"renderedWidth":160,"renderedHeight":100,"elapsedMs":158.94,"meanLuma":0.3515,"outputColorSpace":"Display P3","rawDecoder":"LibRaw 0.22.2 (16-bit Linear ProPhoto)"}` | **PASS** |
| **M2** | 分屏卷帘对比、直方图与持久化 | 点击画布「分屏」与左下角直方图；强杀重启验证参数、星标收藏与跨端配方持久化 | 分屏中线手柄 `< >` 对齐；`Kodak Portra 400 ★` 与 2 条跨端配方在重装重启后完整恢复 | **PASS** |
| **M3** | LibRaw 0.22.2 16-bit 线性 RAW 解码 | 通过 `@ohos.file.picker.DocumentViewPicker` 导入 16-bit Bayer RGGB `.dng` | 自动识别 `RAW 16-bit`，线性 `ProPhoto RGB → Display P3 (广色域 ICC)` 渲染、Bradford 分屏对比及 EXIF/日期后背读取通过 | **PASS** |
| **M4** | 「碰一碰」递胶卷与 `.spkfilm` 自动装卷 | 冷启动检查 `harmonyShare.on('knockShare')`；点击「递胶卷」弹出系统卡片；经文件选择器导入 `tokyo_neon.spkfilm` | 碰一碰就绪；系统分享卡片完整携带 Display P3 显影缩略图；`.spkfilm` 自动装卷入库 `好友 · 东京霓虹 Velvia 50` 并触发 `560.3 ms` 81 波长重显 | **PASS** |
| **M4** | 纯仓颉双轨旁轴胶片相机 | 点击画布「拍摄」→ 切换 `CineStill 800T` / `Kodak Gold 200` → 触发机械快门 → 拉起 `XMAGE` 通道 | 零拷贝 NDK `OH_ImageReceiverNative` 实时预览零 `Bufferqueue` 泄漏；快门直出 `960×1280` Display P3 底片自动入暗房显影（`1461.9–1593.2 ms`）；XMAGE 安全访问多焦段相机拉起通过 | **PASS** |
| **M5** | 130 份实测目录动态扫描、搜索与收藏 | 冷启动扫描 `profiles/`；Tab 1 核验总数、点亮星标并切换 `★ 收藏` | 自动扫描全部 **130 份**配置（121 款胶片 + 9 款相纸）；搜索栏显示 `121/121`，点亮星标后 `★ 收藏` 实时筛选 `1/121` 且置顶持久化 | **PASS** |
| **M5** | 全分辨率导出 `spk_progress` 实时进度与取消 | 选中 `16-bit TIFF 归档` / `整卷导出` 触发全分辨率渲染 | 实时浮层展示 Vulkan 阶段文案（`底片扫描仪与广色域映射... 60%` / `整卷冲印 1/2 · 25%`）、平滑进度条与 `取消冲印 (spk_cancel)` 按钮 | **PASS** |
| **M5** | 真 16-bit 无损 RGB TIFF 归档导出 | 选择 `16-bit TIFF 归档` → 点击导出 → 通过 `DocumentViewPicker.save` 保存至 `Download` | 写入精确 **`6,144,316` 字节**（`1280×800×3×2 + 316B` Baseline TIFF IFD，`Display P3` 描述与 `Software` 标签），Toast 显示 `已导出 16-bit 无损 TIFF 归档 (5.8 MB) (1280×800)` | **PASS** |
| **M5** | 一卷多图「整卷批量导出」 | 2 帧卷轴（`示例 #01` + 旁轴实拍 `底片 #02`）点击「同步整卷」→「整卷导出」→ 确认系统批量入库弹窗 | 逐帧全分辨率冲印完成，单次唤起 `SaveUIExtensionAbility`（`允许“SpektraLab”保存 2 张图片？` 双图叠卡预览），批量落盘相册并无缝恢复当前活跃底片 | **PASS** |

---

## 二、稳定性与架构核验结论

1. **零崩溃与零资源泄漏**：完整连续执行冷启动、分屏对比、相机实时取景+快门直拍、16-bit TIFF 归档导出、2 帧整卷批量导出与 Vulkan 自检全链路，进程无 `cjerror` / `cppcrash`，`CameraDaemon/StreamBufferQueue` 零 `RequestSurfaceBuffer` 告警，每次全分辨率导出后均触发 `spk_trim_pool(0)` 回收 GPU 显存池。
2. **UI 细节回归修复**：在联调中发现 Tab 5 胶卷卷轴标题行与 4 个操作按钮在窄屏下偏紧，已调整为独立标题行 + 横向可滚操作条并完成真机复验。
3. **当前边界与后续可选增强**（非阻塞项）：
   - `5.2` 跨端流转接续（`continuable: true` 已配置并被系统 `DSched_Service` 识别，待双设备现场联调）；
   - `5.3` 端侧 AI 语义分割 × 局部物理加减光（注：上游 `spk_set_scene_layers` 当前在非 Metal CMake/Vulkan 目标返回 `SPK_ERR_UNSUPPORTED`，需配合上游 Vulkan 端口）；
   - `5.4 / 5.6` 实况窗显影罐、小艺意图框架与桌面万能卡片、平板 M-Pencil 压感遮光笔。
