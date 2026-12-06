package ohos_app_cangjie_entry

import std.collection.ArrayList
import std.time.DateTime
import kit.ArkUI.*
import kit.ImageKit.PixelMap
import ohos.arkui.state_macro_manage.Entry
import ohos.arkui.state_macro_manage.Component
import ohos.arkui.state_macro_manage.State
import ohos.arkui.state_macro_manage.Builder
import ohos.base.launch

import ohos_app_cangjie_entry.core.AppContextHolder
import ohos_app_cangjie_entry.core.FilmParams
import ohos_app_cangjie_entry.core.StockCatalog
import ohos_app_cangjie_entry.core.StockOption
import ohos_app_cangjie_entry.core.PrintOption
import ohos_app_cangjie_entry.core.FormatOption
import ohos_app_cangjie_entry.core.ResourceSync
import ohos_app_cangjie_entry.core.MediaBridge
import ohos_app_cangjie_entry.core.RenderScheduler
import ohos_app_cangjie_entry.core.RenderUpdate
import ohos_app_cangjie_entry.ffi.VulkanDiagnostics

@Entry
@Component
class EntryView {
    private let scheduler: RenderScheduler = RenderScheduler()
    private var params: FilmParams = FilmParams()
    private var renderedPixelMap: Option<PixelMap> = Option<PixelMap>.None
    private var originalPixelMap: Option<PixelMap> = Option<PixelMap>.None
    private var initialized: Bool = false

    // Engine & status state
    @State var isBootstrapping: Bool = true
    @State var bootStatus: String = "正在准备 SpektraLab 光谱暗房引擎..."
    @State var statusMessage: String = ""
    @State var errorMessage: String = ""
    @State var isRendering: Bool = false
    @State var isExporting: Bool = false

    // Display canvas state
    @State var displayPixelMap: Option<PixelMap> = Option<PixelMap>.None
    @State var hasDisplayImage: Bool = false
    @State var showBefore: Bool = false
    @State var zoomScale: Float32 = 1.0
    @State var showHistogram: Bool = true
    @State var histogramBins: Array<UInt32> = Array<UInt32>(64, repeat: 0)
    @State var renderBadge: String = "LIVE"
    @State var renderElapsedText: String = "-- ms"
    @State var imageSizeText: String = ""
    @State var isWideLayout: Bool = false

    // Navigation & filter state
    @State var activeTab: Int64 = 0
    @State var selectedCategory: String = "全部"

    // Reactive parameter mirrors for ArkUI controls
    @State var filmStockId: String = "kodak_portra_400"
    @State var filmStockName: String = "Kodak Portra 400"
    @State var filmFormatMm: Float64 = 36.0
    @State var autoExposure: Bool = true
    @State var exposureEv: Float64 = 0.0
    @State var densityGamma: Float64 = 1.0

    @State var grainActive: Bool = true
    @State var grainAmount: Float64 = 1.0
    @State var grainSoftness: Float64 = 1.0
    @State var halationActive: Bool = true
    @State var halationAmount: Float64 = 1.0
    @State var dirCouplersActive: Bool = true
    @State var dirCouplersAmount: Float64 = 1.0
    @State var lensBlurUm: Float64 = 0.0

    @State var printStockId: String = "kodak_portra_endura"
    @State var scanFilm: Bool = false
    @State var printExposure: Float64 = 1.0
    @State var yFilterShift: Float64 = 0.0
    @State var mFilterShift: Float64 = 0.0
    @State var preflashExposure: Float64 = 0.0
    @State var contrastMaskActive: Bool = false
    @State var contrastMaskHighlights: Float64 = 0.0
    @State var contrastMaskShadows: Float64 = 0.0
    @State var glareActive: Bool = false
    @State var glareAmount: Float64 = 1.0
    @State var scannerWhiteCorr: Bool = true
    @State var scannerBlackCorr: Bool = true

    // Export & Diagnostics state
    @State var exportIsPng: Bool = false
    @State var exportQuality: Float64 = 96.0
    @State var gpuSummary: String = "正在探测 Vulkan GPU..."
    @State var buildInfoText: String = ""
    @State var smokeTestOutput: String = ""
    @State var isRunningSmokeTest: Bool = false
    @State var showLicenseText: Bool = false
    @State var licensePreview: String = ""

    public func aboutToAppear(): Unit {
        if (initialized) {
            return
        }
        initialized = true
        bootstrapEngine()
    }

    public func aboutToDisappear(): Unit {
        releasePixelMap(renderedPixelMap)
        releasePixelMap(originalPixelMap)
        renderedPixelMap = Option<PixelMap>.None
        originalPixelMap = Option<PixelMap>.None
        scheduler.shutdown()
    }

    private func releasePixelMap(pmOpt: Option<PixelMap>): Unit {
        match (pmOpt) {
            case Some(pm) =>
                try {
                    pm.release()
                } catch (_: Exception) {}
            case None => ()
        }
    }

    private func bootstrapEngine(): Unit {
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                spawn {
                    let (okSync, dirOrErr) = ResourceSync.ensureEngineResources(ctx, { cur: Int64, total: Int64, msg: String =>
                        launch {
                            this.bootStatus = msg
                        }
                    })
                    if (!okSync) {
                        launch {
                            this.isBootstrapping = false
                            this.errorMessage = dirOrErr
                        }
                        return
                    }
                    launch {
                        this.bootStatus = "正在初始化 Vulkan 光谱计算引擎..."
                    }
                    this.scheduler.initEngineAsync(dirOrErr, { okEng: Bool, engMsg: String, vk: VulkanDiagnostics =>
                        let stripeTag = if (vk.shouldUseStriped) { "自动分块" } else { "整帧直算" }
                        let summary = if (vk.available) {
                            "${vk.deviceName} · Vulkan ${vk.apiVersion} · Storage ${vk.maxStorageBufferMB} MiB · ${stripeTag}"
                        } else {
                            "Vulkan 不可用: ${vk.errorMessage}"
                        }
                        let bInfo = this.scheduler.getBuildInfo()
                        launch {
                            this.gpuSummary = summary
                            this.buildInfoText = bInfo
                            this.isBootstrapping = false
                            if (!okEng) {
                                this.errorMessage = "引擎启动失败: ${engMsg}"
                            } else {
                                this.statusMessage = "暗房已就绪，正在加载示例场景..."
                                this.loadDemoSample()
                            }
                        }
                    })
                }
            case None =>
                this.isBootstrapping = false
                this.errorMessage = "未获取到 UIAbilityContext"
        }
    }

    private func loadDemoSample(): Unit {
        this.isRendering = true
        this.errorMessage = ""
        this.scheduler.openSampleAsync(
            this.params,
            { ok: Bool, msg: String, origRgba: Array<UInt8>, w: UInt32, h: UInt32 =>
                let origPm = if (ok) { MediaBridge.createDisplayPixelMap(origRgba, w, h) } else { Option<PixelMap>.None }
                launch {
                    if (ok) {
                        this.releasePixelMap(this.originalPixelMap)
                        this.originalPixelMap = origPm
                        this.imageSizeText = "${w}×${h} (内置示例)"
                        this.statusMessage = "已加载内置暗房示例图"
                    } else {
                        this.isRendering = false
                        this.errorMessage = "加载示例失败: ${msg}"
                    }
                }
            },
            { upd: RenderUpdate => this.handleRenderUpdate(upd) },
            { err: String =>
                launch {
                    this.isRendering = false
                    this.errorMessage = err
                }
            }
        )
    }

    private func pickPhoto(): Unit {
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                MediaBridge.pickPhotoFromGallery(ctx, { uriOpt: Option<String>, msg: String =>
                    match (uriOpt) {
                        case Some(uri) =>
                            launch {
                                this.isRendering = true
                                this.errorMessage = ""
                                this.statusMessage = "正在解码照片并注入光谱管线..."
                            }
                            this.scheduler.openGalleryUriAsync(
                                uri,
                                this.params,
                                { ok: Bool, openMsg: String, origRgba: Array<UInt8>, w: UInt32, h: UInt32 =>
                                    let origPm = if (ok) { MediaBridge.createDisplayPixelMap(origRgba, w, h) } else { Option<PixelMap>.None }
                                    launch {
                                        if (ok) {
                                            this.releasePixelMap(this.originalPixelMap)
                                            this.originalPixelMap = origPm
                                            this.zoomScale = 1.0
                                            this.showBefore = false
                                            this.imageSizeText = "${w}×${h}"
                                            this.statusMessage = "已导入相册照片 (${w}×${h})"
                                        } else {
                                            this.isRendering = false
                                            this.errorMessage = "打开照片失败: ${openMsg}"
                                        }
                                    }
                                },
                                { upd: RenderUpdate => this.handleRenderUpdate(upd) },
                                { err: String =>
                                    launch {
                                        this.isRendering = false
                                        this.errorMessage = err
                                    }
                                }
                            )
                        case None =>
                            if (!msg.isEmpty() && msg != "未选择图片") {
                                launch {
                                    this.statusMessage = msg
                                }
                            }
                    }
                })
            case None =>
                this.errorMessage = "未获取到应用上下文"
        }
    }

    private func handleRenderUpdate(upd: RenderUpdate): Unit {
        let pmOpt = MediaBridge.createDisplayPixelMap(upd.frame.rgba8, upd.frame.width, upd.frame.height)
        let badge = if (upd.tier == "preview") { "PREVIEW" } else if (upd.tier == "full") { "FULL" } else { "LIVE" }
        let elapsed = "${formatFixed1(upd.frame.elapsedMs)} ms"
        let bins = upd.frame.histogram64
        launch {
            match (pmOpt) {
                case Some(newPm) =>
                    let oldPm = this.renderedPixelMap
                    this.renderedPixelMap = Some(newPm)
                    if (!this.showBefore) {
                        this.displayPixelMap = Some(newPm)
                        this.hasDisplayImage = true
                    }
                    this.releasePixelMap(oldPm)
                case None => ()
            }
            this.histogramBins = bins
            this.renderBadge = badge
            this.renderElapsedText = elapsed
            this.isRendering = false
            this.errorMessage = ""
        }
    }

    private func triggerRender(isFinal: Bool): Unit {
        this.isRendering = true
        let snapshot = this.params.clone()
        this.scheduler.scheduleRender(
            snapshot,
            "live",
            { upd: RenderUpdate => this.handleRenderUpdate(upd) },
            { err: String =>
                launch {
                    this.isRendering = false
                    this.errorMessage = err
                }
            }
        )
        if (isFinal) {
            this.scheduler.schedulePreviewUpgrade(
                snapshot,
                220,
                { upd: RenderUpdate => this.handleRenderUpdate(upd) },
                { err: String =>
                    launch {
                        this.isRendering = false
                        this.errorMessage = err
                    }
                }
            )
        }
    }

    private func onSliderModeChange(mode: SliderChangeMode): Unit {
        match (mode) {
            case SliderChangeMode.End => triggerRender(true)
            case SliderChangeMode.Click => triggerRender(true)
            case _ => triggerRender(false)
        }
    }

    private func selectFilmStock(stock: StockOption): Unit {
        this.params.selectFilm(stock)
        this.filmStockId = stock.id
        this.filmStockName = stock.displayName
        this.printStockId = this.params.printStock
        this.scanFilm = this.params.scanFilm
        this.printExposure = this.params.printExposure
        this.yFilterShift = this.params.yFilterShift
        this.mFilterShift = this.params.mFilterShift
        this.statusMessage = "已切换胶片: ${stock.displayName}"
        triggerRender(true)
    }

    private func selectPrintStock(paper: PrintOption): Unit {
        this.params.printStock = paper.id
        this.params.scanFilm = false
        this.printStockId = paper.id
        this.scanFilm = false
        this.statusMessage = "已切换相纸: ${paper.displayName}"
        triggerRender(true)
    }

    private func resetAllAdjustments(): Unit {
        this.params.resetAdjustments()
        this.exposureEv = this.params.exposureCompensationEv
        this.densityGamma = this.params.densityCurveGamma
        this.grainActive = this.params.grainActive
        this.grainAmount = this.params.grainAmount
        this.grainSoftness = this.params.grainSoftnessUm
        this.halationActive = this.params.halationActive
        this.halationAmount = this.params.halationAmount
        this.dirCouplersActive = this.params.dirCouplersActive
        this.dirCouplersAmount = this.params.dirCouplersAmount
        this.lensBlurUm = this.params.lensBlurUm
        this.printExposure = this.params.printExposure
        this.yFilterShift = this.params.yFilterShift
        this.mFilterShift = this.params.mFilterShift
        this.preflashExposure = this.params.preflashExposure
        this.glareActive = this.params.glareActive
        this.glareAmount = this.params.glareAmount
        this.contrastMaskActive = this.params.contrastMaskActive
        this.contrastMaskHighlights = this.params.contrastMaskHighlights
        this.contrastMaskShadows = this.params.contrastMaskShadows
        this.statusMessage = "已重置全部暗房参数"
        triggerRender(true)
    }

    private func runAutoSolve(target: String, label: String): Unit {
        this.isRendering = true
        this.statusMessage = "正在执行${label}..."
        this.scheduler.solveAutoAsync(
            target,
            { ok: Bool, reply: String =>
                launch {
                    if (ok) {
                        this.statusMessage = "${label}完成"
                    } else {
                        this.isRendering = false
                        this.errorMessage = "${label}失败: ${reply}"
                    }
                }
            },
            { upd: RenderUpdate => this.handleRenderUpdate(upd) },
            { err: String =>
                launch {
                    this.isRendering = false
                    this.errorMessage = err
                }
            }
        )
    }

    private func exportFullToGallery(): Unit {
        if (this.isExporting) {
            return
        }
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                this.isExporting = true
                this.errorMessage = ""
                this.statusMessage = "正在渲染全分辨率成品（FULL）..."
                this.params.exportFormat = if (this.exportIsPng) { "image/png" } else { "image/jpeg" }
                this.params.exportQuality = UInt8(Int64(this.exportQuality))
                let ext = if (this.exportIsPng) { "png" } else { "jpg" }
                let ts = DateTime.now().toUnixTimeStamp().toSeconds()
                let sandboxOut = "${ctx.filesDir}/spektralab_export_${ts}.${ext}"
                let snapshot = this.params.clone()
                let isPngFlag = this.exportIsPng

                this.scheduler.exportFullToSandboxAsync(snapshot, sandboxOut, { ok: Bool, msg: String, w: UInt32, h: UInt32, ms: Float64 =>
                    if (!ok) {
                        launch {
                            this.isExporting = false
                            this.errorMessage = "导出渲染失败: ${msg}"
                        }
                        return
                    }
                    launch {
                        this.statusMessage = "渲染完成 (${w}×${h}, ${formatFixed1(ms)}ms)，等待保存确认..."
                        MediaBridge.saveSandboxImageToGallery(ctx, sandboxOut, isPngFlag, { savedOk: Bool, saveMsg: String =>
                            launch {
                                this.isExporting = false
                                if (savedOk) {
                                    this.statusMessage = "${saveMsg} (${w}×${h})"
                                } else {
                                    this.statusMessage = saveMsg
                                }
                            }
                        })
                    }
                })
            case None =>
                this.errorMessage = "未获取到应用上下文"
        }
    }

    private func setBeforeOverlay(active: Bool): Unit {
        this.showBefore = active
        if (active) {
            match (this.originalPixelMap) {
                case Some(pm) =>
                    this.displayPixelMap = Some(pm)
                    this.hasDisplayImage = true
                case None => ()
            }
        } else {
            match (this.renderedPixelMap) {
                case Some(pm) =>
                    this.displayPixelMap = Some(pm)
                    this.hasDisplayImage = true
                case None => ()
            }
        }
    }

    private func cycleZoom(): Unit {
        if (this.zoomScale < 1.5) {
            this.zoomScale = 2.0
        } else if (this.zoomScale < 3.0) {
            this.zoomScale = 4.0
        } else {
            this.zoomScale = 1.0
        }
    }

    private func filteredFilms(): Array<StockOption> {
        let all = StockCatalog.getFilmStocks()
        if (this.selectedCategory == "全部") {
            return all
        }
        let list = ArrayList<StockOption>()
        for (s in all) {
            if (s.category == this.selectedCategory) {
                list.add(s)
            }
        }
        return list.toArray()
    }

    @Builder
    func buildTopBar() {
        Row {
            Column {
                Text("SPEKTRALAB")
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color(DarkroomTheme.ACCENT))
                Text("HarmonyOS · Cangjie")
                    .fontSize(10)
                    .fontColor(Color(DarkroomTheme.TEXT_MUTED))
            }
            .alignItems(HorizontalAlign.Start)

            Row {
                Button("导入相册")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(16)
                    .height(32)
                    .padding(left: 12, right: 12)
                    .onClick({ _ => this.pickPhoto() })

                Button("重置")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(16)
                    .height(32)
                    .padding(left: 10, right: 10)
                    .margin(left: 6)
                    .onClick({ _ => this.resetAllAdjustments() })

                Button(if (this.isExporting) { "导出中..." } else { "导出" })
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Color(DarkroomTheme.BG_ROOT))
                    .backgroundColor(Color(DarkroomTheme.ACCENT))
                    .borderRadius(16)
                    .height(32)
                    .padding(left: 12, right: 12)
                    .margin(left: 6)
                    .onClick({ _ => this.exportFullToGallery() })
            }
        }
        .width(100.percent)
        .height(52)
        .padding(left: 14, right: 14)
        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
        .justifyContent(FlexAlign.SpaceBetween)
        .alignItems(VerticalAlign.Center)
    }

    @Builder
    func buildCanvasPane() {
        Stack(alignContent: Alignment.Center) {
            if (this.hasDisplayImage && this.displayPixelMap.isSome()) {
                Image(this.displayPixelMap.getOrThrow())
                    .width(100.percent)
                    .height(100.percent)
                    .objectFit(ImageFit.Contain)
                    .scale(x: this.zoomScale, y: this.zoomScale)
            } else {
                Column {
                    if (this.isBootstrapping) {
                        LoadingProgress()
                            .width(36)
                            .height(36)
                            .color(Color(DarkroomTheme.ACCENT))
                        Text(this.bootStatus)
                            .fontSize(13)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                            .margin(top: 10)
                    } else {
                        Text("点击「导入相册」开始物理胶片暗房精修")
                            .fontSize(14)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                        Button("加载内置暗房示例图")
                            .fontSize(13)
                            .fontColor(Color(DarkroomTheme.BG_ROOT))
                            .backgroundColor(Color(DarkroomTheme.ACCENT))
                            .borderRadius(18)
                            .margin(top: 12)
                            .padding(left: 16, right: 16)
                            .height(36)
                            .onClick({ _ => this.loadDemoSample() })
                    }
                }
            }

            // Clean 4-corner HUD overlay spanning the darkroom canvas without obstructing the center photo
            Column {
                // Top HUD row: Left = telemetry badge, Right = active rendering pill
                Row {
                    Column {
                        Row {
                            Text(if (this.showBefore) { "原图 BEFORE" } else { this.renderBadge })
                                .fontSize(10)
                                .fontWeight(FontWeight.Bold)
                                .fontColor(Color(DarkroomTheme.BG_ROOT))
                                .backgroundColor(Color(if (this.showBefore) { DarkroomTheme.TEXT_PRIMARY } else { DarkroomTheme.ACCENT }))
                                .borderRadius(4)
                                .padding(left: 6, right: 6, top: 2, bottom: 2)

                            Text(" ${this.filmStockName} · ${this.renderElapsedText}")
                                .fontSize(11)
                                .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                                .margin(left: 4)
                        }
                        .padding(left: 8, right: 10, top: 5, bottom: 5)
                        .backgroundColor(Color(0xC8101216))
                        .borderRadius(8)

                        if (!this.imageSizeText.isEmpty()) {
                            Text(this.imageSizeText)
                                .fontSize(10)
                                .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                                .margin(top: 4, left: 4)
                        }
                    }
                    .alignItems(HorizontalAlign.Start)

                    if (this.isRendering) {
                        Row {
                            LoadingProgress()
                                .width(15)
                                .height(15)
                                .color(Color(DarkroomTheme.ACCENT))
                            Text("光谱计算中")
                                .fontSize(11)
                                .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                                .margin(left: 6)
                        }
                        .padding(left: 10, right: 10, top: 5, bottom: 5)
                        .backgroundColor(Color(0xD814171D))
                        .borderRadius(12)
                    }
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(VerticalAlign.Top)

                // Bottom HUD row: Left = 32-bar luminance histogram, Right = Hold Before/After & Zoom
                Row {
                    if (this.showHistogram && this.hasDisplayImage) {
                        Row {
                            ForEach(this.histogramBins, itemGenerator: { bin: UInt32, idx: Int64 =>
                                if (idx % 2 == 0) {
                                    Column {}
                                        .width(3)
                                        .height(Int64(bin * 32 / 1000 + 2))
                                        .backgroundColor(Color(0xD8E59A3C))
                                        .margin(right: 1)
                                }
                            }, keyGenerator: { _: UInt32, idx: Int64 => "${idx}" })
                        }
                        .height(38)
                        .padding(left: 6, right: 6, top: 3, bottom: 2)
                        .alignItems(VerticalAlign.Bottom)
                        .backgroundColor(Color(0xC00D0E12))
                        .borderRadius(6)
                    } else {
                        Row {}
                    }

                    Row {
                        Button(if (this.showBefore) { "原图" } else { "按住对比" })
                            .fontSize(11)
                            .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                            .backgroundColor(Color(if (this.showBefore) { DarkroomTheme.ACCENT } else { 0xD81D212B }))
                            .borderRadius(14)
                            .height(28)
                            .padding(left: 10, right: 10)
                            .onTouch({ evt: TouchEvent =>
                                match (evt.eventType) {
                                    case TouchType.Down => this.setBeforeOverlay(true)
                                    case TouchType.Up => this.setBeforeOverlay(false)
                                    case TouchType.Cancel => this.setBeforeOverlay(false)
                                    case _ => ()
                                }
                            })

                        Button("${formatFixed1(Float64(this.zoomScale))}×")
                            .fontSize(11)
                            .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                            .backgroundColor(Color(0xD81D212B))
                            .borderRadius(14)
                            .height(28)
                            .padding(left: 10, right: 10)
                            .margin(left: 6)
                            .onClick({ _ => this.cycleZoom() })
                    }
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(VerticalAlign.Bottom)
            }
            .width(100.percent)
            .height(100.percent)
            .padding(10)
            .justifyContent(FlexAlign.SpaceBetween)
        }
        .width(100.percent)
        .height(100.percent)
        .backgroundColor(Color(DarkroomTheme.BG_CANVAS))
        .clip(true)
    }

    @Builder
    func buildTabHeader() {
        Row {
            buildTabButton("胶片", 0)
            buildTabButton("显影", 1)
            buildTabButton("印相", 2)
            buildTabButton("导出/诊断", 3)
        }
        .width(100.percent)
        .height(42)
        .padding(left: 8, right: 8)
        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
        .justifyContent(FlexAlign.SpaceAround)
        .alignItems(VerticalAlign.Center)
    }

    @Builder
    func buildTabButton(label: String, idx: Int64) {
        Button(label)
            .fontSize(12)
            .fontWeight(if (this.activeTab == idx) { FontWeight.Bold } else { FontWeight.Normal })
            .fontColor(Color(if (this.activeTab == idx) { DarkroomTheme.ACCENT } else { DarkroomTheme.TEXT_SECONDARY }))
            .backgroundColor(Color(if (this.activeTab == idx) { DarkroomTheme.ACCENT_SOFT } else { DarkroomTheme.BG_PANEL }))
            .borderRadius(14)
            .height(30)
            .padding(left: 12, right: 12)
            .onClick({ _ => this.activeTab = idx })
    }

    @Builder
    func buildFilmTab() {
        Column {
            // Category pills
            Scroll {
                Row {
                    ForEach(StockCatalog.getCategories(), itemGenerator: { cat: String, _: Int64 =>
                        Button(cat)
                            .fontSize(11)
                            .fontColor(Color(if (this.selectedCategory == cat) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_SECONDARY }))
                            .backgroundColor(Color(if (this.selectedCategory == cat) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                            .borderRadius(12)
                            .height(26)
                            .padding(left: 10, right: 10)
                            .margin(right: 6)
                            .onClick({ _ => this.selectedCategory = cat })
                    }, keyGenerator: { cat: String, _: Int64 => cat })
                }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width(100.percent)
            .margin(bottom: 10)

            // Film stock horizontal cards
            Scroll {
                Row {
                    ForEach(this.filteredFilms(), itemGenerator: { stock: StockOption, _: Int64 =>
                        Column {
                            Text(stock.displayName)
                                .fontSize(12)
                                .fontWeight(FontWeight.Medium)
                                .fontColor(Color(if (this.filmStockId == stock.id) { DarkroomTheme.ACCENT } else { DarkroomTheme.TEXT_PRIMARY }))
                                .maxLines(2)
                            Text(stock.category)
                                .fontSize(10)
                                .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                                .margin(top: 4)
                        }
                        .width(116)
                        .height(62)
                        .padding(8)
                        .margin(right: 8)
                        .alignItems(HorizontalAlign.Start)
                        .justifyContent(FlexAlign.SpaceBetween)
                        .backgroundColor(Color(if (this.filmStockId == stock.id) { DarkroomTheme.BG_CARD_ACTIVE } else { DarkroomTheme.BG_CARD }))
                        .borderRadius(10)
                        .onClick({ _ => this.selectFilmStock(stock) })
                    }, keyGenerator: { stock: StockOption, _: Int64 => stock.id })
                }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width(100.percent)
            .margin(bottom: 14)

            // Film format selector (drives physical grain & halation micrometer scaling)
            Text("物理画幅（决定颗粒与光晕微米尺度）")
                .fontSize(11)
                .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                .margin(bottom: 6)
            Scroll {
                Row {
                    ForEach(StockCatalog.getFormatOptions(), itemGenerator: { fmt: FormatOption, _: Int64 =>
                        Button(fmt.label)
                            .fontSize(11)
                            .fontColor(Color(if (this.filmFormatMm == fmt.formatMm) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            .backgroundColor(Color(if (this.filmFormatMm == fmt.formatMm) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                            .borderRadius(12)
                            .height(28)
                            .padding(left: 10, right: 10)
                            .margin(right: 6)
                            .onClick({ _ =>
                                this.filmFormatMm = fmt.formatMm
                                this.params.filmFormatMm = fmt.formatMm
                                this.triggerRender(true)
                            })
                    }, keyGenerator: { fmt: FormatOption, _: Int64 => fmt.label })
                }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width(100.percent)
            .margin(bottom: 14)

            // Auto exposure toggle
            Row {
                Text("自动测光 (Auto Exposure)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.autoExposure)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        this.autoExposure = isOn
                        this.params.autoExposure = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .alignItems(VerticalAlign.Center)
            .margin(bottom: 10)

            // Exposure compensation slider
            Row {
                Text("曝光补偿 (EV)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Text("${formatSigned2(this.exposureEv)} EV")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.ACCENT))
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            Slider(value: this.exposureEv, min: -4.0, max: 4.0, step: 0.05)
                .trackColor(Color(DarkroomTheme.BG_CARD))
                .selectedColor(Color(DarkroomTheme.ACCENT))
                .blockColor(Color(DarkroomTheme.TEXT_PRIMARY))
                .onChange({ v: Float64, mode: SliderChangeMode =>
                    this.exposureEv = v
                    this.params.exposureCompensationEv = v
                    this.onSliderModeChange(mode)
                })
                .margin(bottom: 10)

            // Density curve gamma
            Row {
                Text("显影反差 (Gamma)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Text(formatFixed2(this.densityGamma))
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.ACCENT))
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            Slider(value: this.densityGamma, min: 0.5, max: 2.0, step: 0.05)
                .trackColor(Color(DarkroomTheme.BG_CARD))
                .selectedColor(Color(DarkroomTheme.ACCENT))
                .blockColor(Color(DarkroomTheme.TEXT_PRIMARY))
                .onChange({ v: Float64, mode: SliderChangeMode =>
                    this.densityGamma = v
                    this.params.densityCurveGamma = v
                    this.onSliderModeChange(mode)
                })
        }
        .alignItems(HorizontalAlign.Start)
        .width(100.percent)
    }

    @Builder
    func buildDevelopTab() {
        Column {
            // Film Grain
            Row {
                Text("物理颗粒 (Micro-Grain)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.grainActive)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        this.grainActive = isOn
                        this.params.grainActive = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .margin(bottom: 6)

            if (this.grainActive) {
                Row {
                    Text("颗粒强度")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    Text(formatFixed2(this.grainAmount))
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.grainAmount, min: 0.0, max: 2.0, step: 0.05)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.grainAmount = v
                        this.params.grainAmount = v
                        this.onSliderModeChange(mode)
                    })

                Row {
                    Text("颗粒柔和度 (μm)")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    Text("${formatFixed1(this.grainSoftness)} μm")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.grainSoftness, min: 0.0, max: 8.0, step: 0.2)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.grainSoftness = v
                        this.params.grainSoftnessUm = v
                        this.onSliderModeChange(mode)
                    })
                    .margin(bottom: 10)
            }

            // Halation
            Row {
                Text("胶片光晕 (Halation)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.halationActive)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        this.halationActive = isOn
                        this.params.halationActive = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .margin(bottom: 6)

            if (this.halationActive) {
                Row {
                    Text("光晕强度")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    Text(formatFixed2(this.halationAmount))
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.halationAmount, min: 0.0, max: 3.0, step: 0.05)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.halationAmount = v
                        this.params.halationAmount = v
                        this.onSliderModeChange(mode)
                    })
                    .margin(bottom: 10)
            }

            // DIR Couplers
            Row {
                Text("显影抑制剂耦合 (DIR Couplers)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.dirCouplersActive)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        this.dirCouplersActive = isOn
                        this.params.dirCouplersActive = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .margin(bottom: 6)

            if (this.dirCouplersActive) {
                Row {
                    Text("DIR 耦合强度")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    Text(formatFixed2(this.dirCouplersAmount))
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.dirCouplersAmount, min: 0.0, max: 3.0, step: 0.05)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.dirCouplersAmount = v
                        this.params.dirCouplersAmount = v
                        this.onSliderModeChange(mode)
                    })
                    .margin(bottom: 10)
            }

            // Lens blur
            Row {
                Text("镜头柔焦散射 (Lens Blur)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Text("${formatFixed1(this.lensBlurUm)} μm")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.ACCENT))
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            Slider(value: this.lensBlurUm, min: 0.0, max: 40.0, step: 0.5)
                .trackColor(Color(DarkroomTheme.BG_CARD))
                .selectedColor(Color(DarkroomTheme.ACCENT))
                .onChange({ v: Float64, mode: SliderChangeMode =>
                    this.lensBlurUm = v
                    this.params.lensBlurUm = v
                    this.onSliderModeChange(mode)
                })
        }
        .alignItems(HorizontalAlign.Start)
        .width(100.percent)
    }

    @Builder
    func buildPrintTab() {
        Column {
            // Enlarger Print vs Film Scanner mode
            Row {
                Text("输出模式：底片直扫 (Scan Film)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.scanFilm)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        this.scanFilm = isOn
                        this.params.scanFilm = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .margin(bottom: 10)

            // Quick Darkroom Auto Solve buttons
            Row {
                Button("自动印相曝光")
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(12)
                    .height(30)
                    .padding(left: 10, right: 10)
                    .onClick({ _ => this.runAutoSolve("exposure", "自动印相曝光") })

                Button("自动放大机校色")
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(12)
                    .height(30)
                    .padding(left: 10, right: 10)
                    .margin(left: 8)
                    .onClick({ _ => this.runAutoSolve("filter_pack", "自动放大机校色") })
            }
            .margin(bottom: 12)

            if (!this.scanFilm) {
                Text("暗房相纸 (Print Paper)")
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    .margin(bottom: 6)
                Scroll {
                    Row {
                        ForEach(StockCatalog.getPrintStocks(), itemGenerator: { paper: PrintOption, _: Int64 =>
                            Button(paper.displayName)
                                .fontSize(11)
                                .fontColor(Color(if (this.printStockId == paper.id) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                .backgroundColor(Color(if (this.printStockId == paper.id) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                                .borderRadius(12)
                                .height(30)
                                .padding(left: 10, right: 10)
                                .margin(right: 6)
                                .onClick({ _ => this.selectPrintStock(paper) })
                        }, keyGenerator: { paper: PrintOption, _: Int64 => paper.id })
                    }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width(100.percent)
                .margin(bottom: 12)

                // Enlarger print exposure
                Row {
                    Text("放大机曝光 (Print Exposure)")
                        .fontSize(12)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    Text("${formatFixed2(this.printExposure)}×")
                        .fontSize(12)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.printExposure, min: 0.2, max: 4.0, step: 0.05)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.printExposure = v
                        this.params.printExposure = v
                        this.onSliderModeChange(mode)
                    })

                // Yellow / Magenta Color Head
                Row {
                    Text("黄色滤色头 (Y · 冷暖)")
                        .fontSize(12)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    Text(formatSigned2(this.yFilterShift))
                        .fontSize(12)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.yFilterShift, min: -1.0, max: 1.0, step: 0.02)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.yFilterShift = v
                        this.params.yFilterShift = v
                        this.onSliderModeChange(mode)
                    })

                Row {
                    Text("品红滤色头 (M · 绿品)")
                        .fontSize(12)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    Text(formatSigned2(this.mFilterShift))
                        .fontSize(12)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.mFilterShift, min: -1.0, max: 1.0, step: 0.02)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.mFilterShift = v
                        this.params.mFilterShift = v
                        this.onSliderModeChange(mode)
                    })

                Row {
                    Text("相纸预闪 (Pre-Flash)")
                        .fontSize(12)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    Text(formatFixed2(this.preflashExposure))
                        .fontSize(12)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.preflashExposure, min: 0.0, max: 0.5, step: 0.01)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.preflashExposure = v
                        this.params.preflashExposure = v
                        this.onSliderModeChange(mode)
                    })
                    .margin(bottom: 8)
            }

            // Contrast Mask
            Row {
                Text("暗房反差遮罩 (Contrast Mask)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.contrastMaskActive)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        this.contrastMaskActive = isOn
                        this.params.contrastMaskActive = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .margin(bottom: 6)

            if (this.contrastMaskActive) {
                Row {
                    Text("高光压回")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    Text(formatFixed2(this.contrastMaskHighlights))
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.contrastMaskHighlights, min: 0.0, max: 2.0, step: 0.05)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.contrastMaskHighlights = v
                        this.params.contrastMaskHighlights = v
                        this.onSliderModeChange(mode)
                    })

                Row {
                    Text("暗部提亮")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    Text(formatFixed2(this.contrastMaskShadows))
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.contrastMaskShadows, min: 0.0, max: 2.0, step: 0.05)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.contrastMaskShadows = v
                        this.params.contrastMaskShadows = v
                        this.onSliderModeChange(mode)
                    })
            }

            // Scanner White / Black Correction
            Row {
                Text("扫描仪白场校正")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.scannerWhiteCorr)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        this.scannerWhiteCorr = isOn
                        this.params.scannerWhiteCorrection = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .margin(top: 6)

            Row {
                Text("扫描仪黑场校正")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.scannerBlackCorr)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        this.scannerBlackCorr = isOn
                        this.params.scannerBlackCorrection = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .margin(top: 6)
        }
        .alignItems(HorizontalAlign.Start)
        .width(100.percent)
    }

    @Builder
    func buildExportAndDiagnosticsTab() {
        Column {
            // Export Settings Card
            Column {
                Text("全分辨率暗房导出")
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .margin(bottom: 8)

                Row {
                    Button("JPEG (体积小)")
                        .fontSize(11)
                        .fontColor(Color(if (!this.exportIsPng) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                        .backgroundColor(Color(if (!this.exportIsPng) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                        .borderRadius(12)
                        .height(30)
                        .padding(left: 12, right: 12)
                        .onClick({ _ => this.exportIsPng = false })

                    Button("PNG (无损)")
                        .fontSize(11)
                        .fontColor(Color(if (this.exportIsPng) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                        .backgroundColor(Color(if (this.exportIsPng) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                        .borderRadius(12)
                        .height(30)
                        .padding(left: 12, right: 12)
                        .margin(left: 8)
                        .onClick({ _ => this.exportIsPng = true })
                }
                .margin(bottom: 10)

                if (!this.exportIsPng) {
                    Row {
                        Text("JPEG 质量")
                            .fontSize(11)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                        Text("${Int64(this.exportQuality)}%")
                            .fontSize(11)
                            .fontColor(Color(DarkroomTheme.ACCENT))
                    }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                    Slider(value: this.exportQuality, min: 80.0, max: 100.0, step: 1.0)
                        .trackColor(Color(DarkroomTheme.BG_PANEL))
                        .selectedColor(Color(DarkroomTheme.ACCENT))
                        .onChange({ v: Float64, _ => this.exportQuality = v })
                        .margin(bottom: 10)
                }

                Button(if (this.isExporting) { "正在全分辨率渲染并保存..." } else { "导出全分辨率成品至系统相册" })
                    .width(100.percent)
                    .height(40)
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color(DarkroomTheme.BG_ROOT))
                    .backgroundColor(Color(DarkroomTheme.ACCENT))
                    .borderRadius(10)
                    .onClick({ _ => this.exportFullToGallery() })
            }
            .width(100.percent)
            .padding(12)
            .backgroundColor(Color(DarkroomTheme.BG_CARD))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
            .margin(bottom: 12)

            // Vulkan & Engine Diagnostics Card
            Column {
                Text("Vulkan GPU 与引擎诊断")
                    .fontSize(13)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .margin(bottom: 6)

                Text(this.gpuSummary)
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.SUCCESS))
                    .margin(bottom: 4)

                if (!this.buildInfoText.isEmpty()) {
                    Text("Engine: ${this.buildInfoText}")
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                        .margin(bottom: 8)
                }

                Row {
                    Button(if (this.isRunningSmokeTest) { "自检中..." } else { "运行 Vulkan 自检" })
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                        .borderRadius(10)
                        .height(30)
                        .padding(left: 10, right: 10)
                        .onClick({ _ =>
                            if (!this.isRunningSmokeTest) {
                                this.isRunningSmokeTest = true
                                this.smokeTestOutput = "正在真机 Vulkan 上执行 81 波长渲染冒烟自检..."
                                this.scheduler.runSmokeTestAsync({ report: String =>
                                    launch {
                                        this.isRunningSmokeTest = false
                                        this.smokeTestOutput = report
                                    }
                                })
                            }
                        })

                    Button("释放 GPU 显存池")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                        .borderRadius(10)
                        .height(30)
                        .padding(left: 10, right: 10)
                        .margin(left: 8)
                        .onClick({ _ =>
                            let freed = this.scheduler.trimGpuMemory()
                            this.statusMessage = "已释放 GPU 缓冲池 ${freed / (1024 * 1024)} MiB"
                        })
                }

                if (!this.smokeTestOutput.isEmpty()) {
                    Text(this.smokeTestOutput)
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                        .margin(top: 8)
                }
            }
            .width(100.percent)
            .padding(12)
            .backgroundColor(Color(DarkroomTheme.BG_CARD))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
            .margin(bottom: 12)

            // Open Source License Compliance Card
            Column {
                Row {
                    Text("开源许可声明 (GPL-3.0 / CC BY-SA 4.0)")
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    Button(if (this.showLicenseText) { "收起" } else { "查看" })
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                        .borderRadius(10)
                        .height(26)
                        .padding(left: 10, right: 10)
                        .onClick({ _ =>
                            this.showLicenseText = !this.showLicenseText
                            if (this.showLicenseText && this.licensePreview.isEmpty()) {
                                let resDir = this.scheduler.getResourcesDir()
                                let gpl = ResourceSync.readLicenseText(resDir, "LICENSE")
                                let cc = ResourceSync.readLicenseText(resDir, "SPEKTRAFILM_LICENSE.txt")
                                let gplHead = if (gpl.size > 900) { gpl[0..900] + "\n..." } else { gpl }
                                let ccHead = if (cc.size > 700) { cc[0..700] + "\n..." } else { cc }
                                this.licensePreview = "【SpektraLab Engine — GPL-3.0-or-later】\n${gplHead}\n\n【Spektrafilm Profiles — CC BY-SA 4.0】\n${ccHead}"
                            }
                        })
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(VerticalAlign.Center)

                Text("基于上游 JamesQiu2005/SpektraLab (GPL-3.0-or-later) 与 Andrea Volpato spektrafilm 光谱数据 (CC BY-SA 4.0)。")
                    .fontSize(10)
                    .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                    .margin(top: 6)

                if (this.showLicenseText) {
                    Text(this.licensePreview)
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                        .margin(top: 8)
                }
            }
            .width(100.percent)
            .padding(12)
            .backgroundColor(Color(DarkroomTheme.BG_CARD))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
        }
        .alignItems(HorizontalAlign.Start)
        .width(100.percent)
    }

    @Builder
    func buildControlDeck() {
        Column {
            if (!this.errorMessage.isEmpty()) {
                Text(this.errorMessage)
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.ERROR))
                    .width(100.percent)
                    .padding(left: 14, right: 14, top: 6, bottom: 6)
                    .backgroundColor(Color(0xFF2B1416))
            } else if (!this.statusMessage.isEmpty()) {
                Text(this.statusMessage)
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    .width(100.percent)
                    .padding(left: 14, right: 14, top: 5, bottom: 5)
                    .backgroundColor(Color(0xFF101318))
            }

            buildTabHeader()

            Scroll {
                Column {
                    if (this.activeTab == 0) {
                        buildFilmTab()
                    } else if (this.activeTab == 1) {
                        buildDevelopTab()
                    } else if (this.activeTab == 2) {
                        buildPrintTab()
                    } else {
                        buildExportAndDiagnosticsTab()
                    }
                }
                .padding(left: 14, right: 14, top: 10, bottom: 20)
                .width(100.percent)
            }
            .scrollable(ScrollDirection.Vertical)
            .scrollBar(BarState.Auto)
            .layoutWeight(1)
            .width(100.percent)
        }
        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
    }

    func build() {
        Column {
            buildTopBar()

            if (this.isWideLayout) {
                // Foldable expanded / Tablet landscape darkroom workstation layout
                Row {
                    Column {
                        buildCanvasPane()
                    }
                    .layoutWeight(1)
                    .height(100.percent)

                    Column {
                        buildControlDeck()
                    }
                    .width(380)
                    .height(100.percent)
                }
                .layoutWeight(1)
                .width(100.percent)
            } else {
                // Phone portrait darkroom layout
                Column {
                    Column {
                        buildCanvasPane()
                    }
                    .layoutWeight(1)
                    .width(100.percent)

                    Column {
                        buildControlDeck()
                    }
                    .height(47.percent)
                    .width(100.percent)
                }
                .layoutWeight(1)
                .width(100.percent)
            }
        }
        .width(100.percent)
        .height(100.percent)
        .backgroundColor(Color(DarkroomTheme.BG_ROOT))
        .onAreaChange({ _: Area, newArea: Area =>
            let w: Float64 = match (newArea.width) {
                case v: Float64 => v
                case _ => 0.0
            }
            let wide = w >= 680.0
            if (wide != this.isWideLayout) {
                this.isWideLayout = wide
            }
        })
    }
}
