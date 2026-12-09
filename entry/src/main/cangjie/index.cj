package ohos_app_cangjie_entry

import std.collection.ArrayList
import std.math.sqrt
import std.sync.AtomicInt64
import std.time.DateTime
import kit.ArkUI.*
import kit.ImageKit.PixelMap
import ohos.arkui.state_macro_manage.Entry
import ohos.arkui.state_macro_manage.Component
import ohos.arkui.state_macro_manage.State
import ohos.arkui.state_macro_manage.Builder
import ohos.base.launch

import ohos_app_cangjie_entry.core.AppContextHolder
import ohos_app_cangjie_entry.core.DarkroomStore
import ohos_app_cangjie_entry.core.DistributedRecipeSync
import ohos_app_cangjie_entry.core.FilmCanisterPayload
import ohos_app_cangjie_entry.core.FilmParams
import ohos_app_cangjie_entry.core.FilmRecipe
import ohos_app_cangjie_entry.core.FilmShareBridge
import ohos_app_cangjie_entry.core.FormatOption
import ohos_app_cangjie_entry.core.HardwareLightMeter
import ohos_app_cangjie_entry.core.HistoryStack
import ohos_app_cangjie_entry.core.LightMeterReading
import ohos_app_cangjie_entry.core.MediaBridge
import ohos_app_cangjie_entry.core.PhotoRollItem
import ohos_app_cangjie_entry.core.PrintOption
import ohos_app_cangjie_entry.core.RangefinderFilmCamera
import ohos_app_cangjie_entry.core.RenderScheduler
import ohos_app_cangjie_entry.core.RenderUpdate
import ohos_app_cangjie_entry.core.ResourceSync
import ohos_app_cangjie_entry.core.StockCatalog
import ohos_app_cangjie_entry.core.StockOption
import ohos_app_cangjie_entry.ffi.DecodedPhotoResult
import ohos_app_cangjie_entry.ffi.VulkanDiagnostics
import ohos_app_cangjie_entry.ffi.getLibRawVersion
import ohos_app_cangjie_entry.ffi.triggerHapticTick

@Entry
@Component
class EntryView {
    private let scheduler: RenderScheduler = RenderScheduler()
    private let history: HistoryStack = HistoryStack()
    private let distributedSync: DistributedRecipeSync = DistributedRecipeSync()
    private let lightMeter: HardwareLightMeter = HardwareLightMeter()
    private let shareBridge: FilmShareBridge = FilmShareBridge()
    private let rangefinderCamera: RangefinderFilmCamera = RangefinderFilmCamera()
    private let tabSwiperController: SwiperController = SwiperController()
    private var params: FilmParams = FilmParams()
    private var renderedPixelMap: Option<PixelMap> = Option<PixelMap>.None
    private var originalPixelMap: Option<PixelMap> = Option<PixelMap>.None
    private var lastRenderedRgba: Array<UInt8> = Array<UInt8>()
    private var lastRenderedW: UInt32 = 0
    private var lastRenderedH: UInt32 = 0
    private var lastRenderedIsP3: Bool = false
    private var initialized: Bool = false
    private var currentExifDate: String = ""
    private var currentSourceWidth: UInt32 = 1280
    private var currentSourceHeight: UInt32 = 800
    private var toastSeq: AtomicInt64 = AtomicInt64(0)
    private var sliderDragStartSnapshot: Option<FilmParams> = Option<FilmParams>.None
    private var photoRoll: ArrayList<PhotoRollItem> = ArrayList<PhotoRollItem>()

    // Gesture tracking state (non-reactive for zero-overhead 120Hz touch handling)
    private var touchStartX: Float64 = 0.0
    private var touchStartY: Float64 = 0.0
    private var touchLastX: Float64 = 0.0
    private var touchLastY: Float64 = 0.0
    private var touchMovedDist: Float64 = 0.0
    private var touchDownMs: Int64 = 0
    private var lastTapMs: Int64 = 0
    private var isPinching: Bool = false
    private var pinchStartDist: Float64 = 1.0
    private var pinchStartZoom: Float64 = 1.0
    private var wasSplitMidCrossed: Bool = false
    private var singleTapSeq: AtomicInt64 = AtomicInt64(0)

    // Safe area insets & immersive layout
    @State var topInsetVp: Float64 = 38.0
    @State var bottomInsetVp: Float64 = 16.0
    @State var wideGamutActive: Bool = false
    @State var outputDisplayP3: Bool = false
    @State var currentIsRaw: Bool = false
    @State var currentInputColorSpace: String = "sRGB"
    @State var currentInputIsLinear: Bool = false
    @State var immersiveMode: Bool = false
    @State var isWideLayout: Bool = false
    @State var canvasWidthVp: Float64 = 360.0
    @State var canvasHeightVp: Float64 = 380.0

    // Undo / Redo reactive indicators
    @State var canUndo: Bool = false
    @State var canRedo: Bool = false

    // Engine & status state
    @State var isBootstrapping: Bool = true
    @State var bootStatus: String = "正在准备 SpektraLab 光谱暗房引擎..."
    @State var toastMessage: String = ""
    @State var errorMessage: String = ""
    @State var isRendering: Bool = false
    @State var isExporting: Bool = false

    // Display canvas state
    @State var displayPixelMap: Option<PixelMap> = Option<PixelMap>.None
    @State var origPreviewPixelMap: Option<PixelMap> = Option<PixelMap>.None
    @State var hasDisplayImage: Bool = false
    @State var showBefore: Bool = false
    @State var splitWipeMode: Bool = false
    @State var splitRatio: Float64 = 0.5
    @State var zoomScale: Float32 = 1.0
    @State var panX: Float64 = 0.0
    @State var panY: Float64 = 0.0

    // Histogram mode: 0 = Luma, 1 = RGB 3-Channel, 2 = Hidden
    @State var histogramMode: Int64 = 0
    @State var histogramBins: Array<UInt32> = Array<UInt32>(64, repeat: 0)
    @State var histRBins: Array<UInt32> = Array<UInt32>(64, repeat: 0)
    @State var histGBins: Array<UInt32> = Array<UInt32>(64, repeat: 0)
    @State var histBBins: Array<UInt32> = Array<UInt32>(64, repeat: 0)

    @State var renderBadge: String = "LIVE"
    @State var renderElapsedText: String = "-- ms"
    @State var imageSizeText: String = ""
    @State var exifSummaryText: String = ""

    // Navigation & filter state (0=胶片, 1=显影, 2=印相, 3=构图, 4=配方/导出)
    @State var activeTab: Int64 = 0
    @State var tabBarWidthVp: Float64 = 360.0
    @State var selectedCategory: String = "全部"

    // Reactive parameter mirrors for ArkUI controls
    @State var filmStockId: String = "kodak_portra_400"
    @State var filmStockName: String = "Kodak Portra 400"
    @State var filmFormatMm: Float64 = 36.0
    @State var autoExposure: Bool = true
    @State var exposureEv: Float64 = 0.0
    @State var densityGamma: Float64 = 1.0
    @State var sceneLatitudeActive: Bool = false
    @State var sceneLatitudeHint: String = "按当前胶片特性曲线自动保护高光与暗部"

    // Hardware Incident Light Meter (ohos.sensor.SensorId.AmbientLight)
    @State var lightMeterActive: Bool = false
    @State var meterLuxText: String = "-- Lux"
    @State var meterEvText: String = "EV --"
    @State var meterShutterText: String = "f/2.8 -- · f/5.6 --"
    @State var meterRecFilmId: String = "kodak_portra_400"
    @State var meterRecFilmLabel: String = "等待传感器读数..."

    // Geometry, Filters, Overscan & Date Back mirrors
    @State var cropPreset: String = "原比例"
    @State var rotationDeg: Float64 = 0.0
    @State var quarterTurns: Int64 = 0
    @State var flipH: Bool = false
    @State var cameraFilter: String = ""
    @State var diffusionActive: Bool = false
    @State var diffusionFamily: String = "black_pro_mist"
    @State var diffusionStrength: Float64 = 0.5
    @State var overscanActive: Bool = false
    @State var overscanFormat: String = "135"
    @State var overscanLeaks: Float64 = 0.0
    @State var leakKind: String = "off"
    @State var dateImprintActive: Bool = false
    @State var dateImprintText: String = "'26 12 07"
    @State var dateImprintStyle: String = "lcd"
    @State var dateImprintCorner: String = "br"

    // Develop mirrors
    @State var grainActive: Bool = true
    @State var grainAmount: Float64 = 1.0
    @State var grainSoftness: Float64 = 1.0
    @State var halationActive: Bool = true
    @State var halationAmount: Float64 = 1.0
    @State var dirCouplersActive: Bool = true
    @State var dirCouplersAmount: Float64 = 1.0
    @State var lensBlurUm: Float64 = 0.0

    // Print mirrors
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

    // Recipes, Distributed Sync, Knock-to-Share & Film Roll state
    @State var allRecipes: Array<FilmRecipe> = DarkroomStore.getBuiltInRecipes()
    @State var distributedSyncStatus: String = "正在连接鸿蒙分布式协同..."
    @State var distributedOnline: Bool = false
    @State var knockShareReady: Bool = false
    @State var knockShareStatus: String = "正在初始化鸿蒙碰一碰递胶卷..."
    @State var rollTitles: Array<String> = ["示例 #01"]
    @State var activeRollIndex: Int64 = 0
    @State var customRecipeCounter: Int64 = 1

    // Pure-Cangjie Dual-Track Film Rangefinder Camera state
    @State var cameraModalOpen: Bool = false
    @State var cameraPreviewPixelMap: Option<PixelMap> = Option<PixelMap>.None
    @State var hasCameraPreview: Bool = false
    @State var cameraStatusText: String = "正在启动纯仓颉旁轴胶片相机..."
    @State var cameraZoomRatio: Float64 = 1.0
    @State var cameraFrontMode: Bool = false
    @State var cameraShutterFlash: Bool = false

    // Export & Diagnostics state
    @State var exportIsPng: Bool = false
    @State var exportQuality: Float64 = 96.0
    @State var exportKeepExif: Bool = true
    @State var gpuSummary: String = "正在探测 Vulkan GPU..."
    @State var buildInfoText: String = ""
    @State var librawInfoText: String = ""
    @State var smokeTestOutput: String = ""
    @State var isRunningSmokeTest: Bool = false
    @State var showLicenseText: Bool = false
    @State var licensePreview: String = ""

    public func aboutToAppear(): Unit {
        if (initialized) {
            return
        }
        initialized = true
        this.topInsetVp = AppContextHolder.getTopInsetVp()
        this.bottomInsetVp = AppContextHolder.getBottomInsetVp()
        this.wideGamutActive = AppContextHolder.isWideGamutActive()
        this.outputDisplayP3 = this.wideGamutActive
        this.params.outputColorSpace = if (this.outputDisplayP3) { "Display P3" } else { "sRGB" }
        this.librawInfoText = getLibRawVersion()
        initPersistenceAndSync()
        armKnockShareIfAvailable()
        bootstrapEngine()
    }

    public func aboutToDisappear(): Unit {
        lightMeter.stop()
        shareBridge.disarmKnockToShare()
        rangefinderCamera.stop()
        releasePixelMap(cameraPreviewPixelMap)
        cameraPreviewPixelMap = Option<PixelMap>.None
        AppContextHolder.setIncomingPhotoListener(Option<(String) -> Unit>.None)
        releasePixelMap(renderedPixelMap)
        releasePixelMap(originalPixelMap)
        renderedPixelMap = Option<PixelMap>.None
        originalPixelMap = Option<PixelMap>.None
        scheduler.shutdown()
    }

    private func armKnockShareIfAvailable(): Unit {
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                this.shareBridge.armKnockToShare(
                    ctx,
                    { =>
                        let sub = "EV ${formatSigned2(this.exposureEv)} · Gamma ${formatFixed2(this.densityGamma)}"
                        return (this.filmStockName, sub, this.params.clone(), this.lastRenderedRgba, this.lastRenderedW, this.lastRenderedH, this.lastRenderedIsP3)
                    },
                    { ready: Bool, msg: String =>
                        launch {
                            this.knockShareReady = ready
                            this.knockShareStatus = msg
                        }
                    }
                )
            case None => ()
        }
    }

    private func initPersistenceAndSync(): Unit {
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                // Restore last-used darkroom recipe from Preferences
                match (DarkroomStore.loadLastParams(ctx)) {
                    case Some(saved) =>
                        saved.outputColorSpace = if (this.outputDisplayP3) { "Display P3" } else { "sRGB" }
                        this.params = saved
                        syncUiStateFromParams()
                    case None => ()
                }
                // Initialize default demo item in photo roll
                this.photoRoll.clear()
                this.photoRoll.add(PhotoRollItem("demo_01", "", true, "示例 #01", this.params))
                this.rollTitles = ["示例 #01"]
                this.activeRollIndex = 0

                // Load local & HarmonyOS Distributed KV recipes in background
                spawn {
                    let localCustom = DarkroomStore.loadCustomRecipesLocal(ctx)
                    let okKv = this.distributedSync.initialize(ctx)
                    let synced = if (okKv) { this.distributedSync.loadAllSyncedRecipes() } else { Array<FilmRecipe>() }
                    let merged = this.mergeRecipes(localCustom, synced)
                    let statusStr = this.distributedSync.statusSummary
                    launch {
                        this.allRecipes = merged
                        this.distributedOnline = okKv
                        this.distributedSyncStatus = statusStr
                        this.customRecipeCounter = Int64(localCustom.size + synced.size + 1)
                    }
                }
            case None => ()
        }
    }

    private func mergeRecipes(localCustom: Array<FilmRecipe>, synced: Array<FilmRecipe>): Array<FilmRecipe> {
        let out = ArrayList<FilmRecipe>()
        let seen = ArrayList<String>()
        for (r in synced) {
            out.add(r)
            seen.add(r.id)
        }
        for (r in localCustom) {
            var exists = false
            for (sid in seen) {
                if (sid == r.id) {
                    exists = true
                    break
                }
            }
            if (!exists) {
                out.add(r)
                seen.add(r.id)
            }
        }
        for (r in DarkroomStore.getBuiltInRecipes()) {
            out.add(r)
        }
        return out.toArray()
    }

    private func syncUiStateFromParams(): Unit {
        this.filmStockId = this.params.filmStock
        match (StockCatalog.findFilm(this.params.filmStock)) {
            case Some(s) => this.filmStockName = s.displayName
            case None => this.filmStockName = this.params.filmStock
        }
        this.filmFormatMm = this.params.filmFormatMm
        this.autoExposure = this.params.autoExposure
        this.exposureEv = this.params.exposureCompensationEv
        this.densityGamma = this.params.densityCurveGamma
        this.cropPreset = this.params.cropPreset
        this.rotationDeg = this.params.geometryRotationDeg
        this.quarterTurns = this.params.geometryQuarterTurns
        this.flipH = this.params.geometryFlipH
        this.cameraFilter = this.params.cameraFilter
        this.diffusionActive = this.params.diffusionActive
        this.diffusionFamily = this.params.diffusionFamily
        this.diffusionStrength = this.params.diffusionStrength
        this.grainActive = this.params.grainActive
        this.grainAmount = this.params.grainAmount
        this.grainSoftness = this.params.grainSoftnessUm
        this.halationActive = this.params.halationActive
        this.halationAmount = this.params.halationAmount
        this.dirCouplersActive = this.params.dirCouplersActive
        this.dirCouplersAmount = this.params.dirCouplersAmount
        this.lensBlurUm = this.params.lensBlurUm
        this.overscanActive = this.params.overscanActive
        this.overscanFormat = this.params.overscanFormat
        this.overscanLeaks = this.params.overscanLeaks
        this.leakKind = this.params.leakKind
        this.dateImprintActive = this.params.dateImprintActive
        this.dateImprintText = this.params.dateImprintText
        this.dateImprintStyle = this.params.dateImprintStyle
        this.dateImprintCorner = this.params.dateImprintCorner
        this.printStockId = this.params.printStock
        this.scanFilm = this.params.scanFilm
        this.printExposure = this.params.printExposure
        this.yFilterShift = this.params.yFilterShift
        this.mFilterShift = this.params.mFilterShift
        this.preflashExposure = this.params.preflashExposure
        this.glareActive = this.params.glareActive
        this.glareAmount = this.params.glareAmount
        this.contrastMaskActive = this.params.contrastMaskActive
        this.contrastMaskHighlights = this.params.contrastMaskHighlights
        this.contrastMaskShadows = this.params.contrastMaskShadows
        this.scannerWhiteCorr = this.params.scannerWhiteCorrection
        this.scannerBlackCorr = this.params.scannerBlackCorrection
        this.outputDisplayP3 = (this.params.outputColorSpace == "Display P3")
    }

    private func recordUndoPoint(): Unit {
        this.history.pushUndoSnapshot(this.params)
        this.canUndo = this.history.canUndo
        this.canRedo = this.history.canRedo
    }

    private func performUndo(): Unit {
        match (this.history.undo(this.params)) {
            case Some(prev) =>
                triggerHapticTick(8)
                this.params = prev
                syncUiStateFromParams()
                this.canUndo = this.history.canUndo
                this.canRedo = this.history.canRedo
                this.showToast("已撤销上一步调整")
                triggerRender(true)
            case None => ()
        }
    }

    private func performRedo(): Unit {
        match (this.history.redo(this.params)) {
            case Some(next) =>
                triggerHapticTick(8)
                this.params = next
                syncUiStateFromParams()
                this.canUndo = this.history.canUndo
                this.canRedo = this.history.canRedo
                this.showToast("已重做调整")
                triggerRender(true)
            case None => ()
        }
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

    private func showToast(msg: String): Unit {
        this.toastMessage = msg
        let mySeq = toastSeq.fetchAdd(1) + 1
        spawn {
            sleep(Duration.millisecond * 2400)
            if (this.toastSeq.load() == mySeq) {
                launch {
                    this.toastMessage = ""
                }
            }
        }
    }

    private func bootstrapEngine(): Unit {
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                spawn {
                    let (okSync, dirOrErr) = ResourceSync.ensureEngineResources(ctx, { _: Int64, _: Int64, msg: String =>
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
                                AppContextHolder.setIncomingPhotoListener(Some({ incomingUri: String =>
                                    launch {
                                        this.addAndOpenGalleryUri(incomingUri)
                                    }
                                }))
                                match (AppContextHolder.consumePendingIncomingPhotoUri()) {
                                    case Some(uri) =>
                                        this.addAndOpenGalleryUri(uri)
                                    case None =>
                                        this.loadDemoSample()
                                }
                            }
                        }
                    })
                }
            case None =>
                this.isBootstrapping = false
                this.errorMessage = "未获取到 UIAbilityContext"
        }
    }

    private func applyOpenedPhoto(res: DecodedPhotoResult, isDemo: Bool): Unit {
        let origPm = if (res.ok) {
            MediaBridge.createDisplayPixelMap(res.origRgba, res.width, res.height, isDisplayP3: res.origIsDisplayP3)
        } else {
            Option<PixelMap>.None
        }
        launch {
            if (res.ok) {
                this.releasePixelMap(this.originalPixelMap)
                this.originalPixelMap = origPm
                this.origPreviewPixelMap = origPm
                this.currentSourceWidth = res.width
                this.currentSourceHeight = res.height
                this.currentIsRaw = res.isRaw
                this.currentInputColorSpace = res.inputColorSpace
                this.currentInputIsLinear = res.inputIsLinear
                this.params.inputColorSpace = res.inputColorSpace
                this.params.inputCctfDecoding = !res.inputIsLinear
                if (this.params.overscanActive) {
                    this.params.applyOverscanGateCrop(this.params.overscanFormat, res.width, res.height)
                    this.cropPreset = this.params.overscanFormat
                } else if (this.params.cropPreset != "原比例") {
                    this.params.applyCropAspect(this.params.cropPreset, res.width, res.height)
                }
                this.currentExifDate = res.exifDate
                if (!res.exifDate.isEmpty()) {
                    let qDate = FilmParams.formatExifDateToQuartz(res.exifDate)
                    this.params.dateImprintText = qDate
                    this.dateImprintText = qDate
                }
                this.zoomScale = 1.0
                this.panX = 0.0
                this.panY = 0.0
                this.showBefore = false
                if (isDemo) {
                    this.imageSizeText = "${res.width}×${res.height} · 示例"
                } else if (res.originalWidth > res.width || res.originalHeight > res.height) {
                    this.imageSizeText = "${res.originalWidth}×${res.originalHeight} → ${res.width}×${res.height}"
                } else {
                    this.imageSizeText = "${res.width}×${res.height}"
                }
                this.exifSummaryText = res.exifSummary
                if (isDemo) {
                    this.showToast("暗房已就绪 · 内置光谱示例图")
                } else if (res.isRaw) {
                    this.showToast("已载入 16-bit 线性 RAW (${res.originalWidth}×${res.originalHeight} · ${res.inputColorSpace})")
                } else if (res.inputColorSpace == "Display P3") {
                    this.showToast("已载入广色域 P3 底片 (${res.width}×${res.height})")
                } else {
                    this.showToast("已载入底片 (${res.width}×${res.height})")
                }
            } else {
                this.isRendering = false
                this.errorMessage = "打开照片失败: ${res.message}"
            }
        }
    }

    private func loadDemoSample(): Unit {
        this.isRendering = true
        this.errorMessage = ""
        this.scheduler.openSampleAsync(
            this.params,
            { res: DecodedPhotoResult => this.applyOpenedPhoto(res, true) },
            { upd: RenderUpdate => this.handleRenderUpdate(upd) },
            { err: String =>
                launch {
                    this.isRendering = false
                    this.errorMessage = err
                }
            }
        )
    }

    private func openGalleryUri(uri: String): Unit {
        this.isRendering = true
        this.errorMessage = ""
        this.showToast("正在解码照片 / RAW 并检测色域与 EXIF...")
        this.scheduler.openGalleryUriAsync(
            uri,
            this.params,
            { res: DecodedPhotoResult => this.applyOpenedPhoto(res, false) },
            { upd: RenderUpdate => this.handleRenderUpdate(upd) },
            { err: String =>
                launch {
                    this.isRendering = false
                    this.errorMessage = err
                }
            }
        )
    }

    private func refreshRollTitles(): Unit {
        let list = ArrayList<String>()
        for (item in this.photoRoll) {
            list.add(item.title)
        }
        this.rollTitles = list.toArray()
    }

    private func applyIncomingFilmCanister(canister: FilmCanisterPayload): Unit {
        triggerHapticTick(16)
        recordUndoPoint()
        let loaded = canister.params.clone()
        loaded.dateImprintText = this.params.dateImprintText
        loaded.inputColorSpace = this.params.inputColorSpace
        loaded.inputCctfDecoding = this.params.inputCctfDecoding
        loaded.outputColorSpace = this.params.outputColorSpace
        if (loaded.overscanActive) {
            loaded.applyOverscanGateCrop(loaded.overscanFormat, this.currentSourceWidth, this.currentSourceHeight)
        } else if (loaded.cropPreset != "原比例") {
            loaded.applyCropAspect(loaded.cropPreset, this.currentSourceWidth, this.currentSourceHeight)
        }
        this.params = loaded
        syncUiStateFromParams()

        // Also save friend's film canister into personal + distributed recipe library
        let id = "shared_${DateTime.now().toUnixTimeStamp().toSeconds()}"
        let rec = FilmRecipe(id, "好友 · ${canister.title}", canister.subtitle, 0x38BDF8, loaded.serializeRecipe(), false, this.distributedOnline)
        let nextList = ArrayList<FilmRecipe>()
        nextList.add(rec)
        for (r in this.allRecipes) {
            nextList.add(r)
        }
        this.allRecipes = nextList.toArray()
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                let snapshot = this.allRecipes
                spawn {
                    DarkroomStore.saveCustomRecipesLocal(ctx, snapshot)
                    this.distributedSync.putRecipe(rec)
                }
            case None => ()
        }
        this.showToast("已装入好友递来的「${canister.title}」胶卷配方")
        triggerRender(true)
    }

    private func addAndOpenGalleryUri(uri: String): Unit {
        // Check if the incoming file is a .spkfilm film canister shared via Knock-to-Share / Huawei Share
        match (FilmShareBridge.tryReadCanisterFromUri(uri)) {
            case Some(canister) =>
                applyIncomingFilmCanister(canister)
                return
            case None => ()
        }
        let idx = this.photoRoll.size + 1
        let numStr = if (idx < 10) { "0${idx}" } else { "${idx}" }
        let item = PhotoRollItem("roll_${idx}_${DateTime.now().toUnixTimeStamp().toMilliseconds()}", uri, false, "底片 #${numStr}", this.params)
        this.photoRoll.add(item)
        this.activeRollIndex = this.photoRoll.size - 1
        refreshRollTitles()
        openGalleryUri(uri)
    }

    private func switchRollFrame(idx: Int64): Unit {
        if (idx < 0 || idx >= this.photoRoll.size || idx == this.activeRollIndex) {
            return
        }
        triggerHapticTick(8)
        // Save current frame params before switching
        if (this.activeRollIndex >= 0 && this.activeRollIndex < this.photoRoll.size) {
            this.photoRoll[this.activeRollIndex].params = this.params.clone()
        }
        this.activeRollIndex = idx
        let target = this.photoRoll[idx]
        this.params = target.params.clone()
        syncUiStateFromParams()
        this.history.clear()
        this.canUndo = false
        this.canRedo = false
        if (target.isDemo) {
            loadDemoSample()
        } else {
            openGalleryUri(target.uri)
        }
    }

    private func pickPhoto(): Unit {
        triggerHapticTick(8)
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                MediaBridge.pickPhotoFromGallery(ctx, { uriOpt: Option<String>, msg: String =>
                    match (uriOpt) {
                        case Some(uri) =>
                            launch {
                                this.addAndOpenGalleryUri(uri)
                            }
                        case None =>
                            if (!msg.isEmpty() && msg != "未选择图片") {
                                launch {
                                    this.showToast(msg)
                                }
                            }
                    }
                })
            case None =>
                this.errorMessage = "未获取到应用上下文"
        }
    }

    private func pickRawPhoto(): Unit {
        triggerHapticTick(8)
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                MediaBridge.pickRawFile(ctx, { uriOpt: Option<String>, msg: String =>
                    match (uriOpt) {
                        case Some(uri) =>
                            launch {
                                this.showToast("正在使用 LibRaw 解码 16-bit 线性 RAW...")
                                this.addAndOpenGalleryUri(uri)
                            }
                        case None =>
                            if (!msg.isEmpty() && msg != "未选择 RAW 文件") {
                                launch {
                                    this.showToast(msg)
                                }
                            }
                    }
                })
            case None =>
                this.errorMessage = "未获取到应用上下文"
        }
    }

    private func setOutputColorSpace(useP3: Bool): Unit {
        if (this.outputDisplayP3 == useP3) {
            return
        }
        triggerHapticTick(8)
        this.outputDisplayP3 = useP3
        this.params.outputColorSpace = if (useP3) { "Display P3" } else { "sRGB" }
        this.showToast(if (useP3) {
            "色彩输出已切换为 Display P3 广色域 (渲染与导出同步写入 ICC)"
        } else {
            "色彩输出已切换为 sRGB 标准色域 (通用网络分享)"
        })
        triggerRender(true)
    }

    private func shareCurrentFilmCanister(): Unit {
        triggerHapticTick(12)
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                let sub = "EV ${formatSigned2(this.exposureEv)} · Gamma ${formatFixed2(this.densityGamma)}"
                this.showToast("正在打包「${this.filmStockName}」胶卷配方卡片...")
                this.shareBridge.openSystemShareSheet(
                    ctx,
                    this.filmStockName,
                    sub,
                    this.params.clone(),
                    this.lastRenderedRgba,
                    this.lastRenderedW,
                    this.lastRenderedH,
                    this.lastRenderedIsP3,
                    { ok: Bool, msg: String =>
                        launch {
                            this.showToast(msg)
                        }
                    }
                )
            case None =>
                this.errorMessage = "未获取到应用上下文"
        }
    }

    private func openRangefinderCamera(front!: Bool = false): Unit {
        triggerHapticTick(10)
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                this.cameraModalOpen = true
                this.cameraFrontMode = front
                this.cameraZoomRatio = 1.0
                this.cameraStatusText = "正在启动纯仓颉旁轴胶片取景器..."
                if (!this.lightMeterActive) {
                    this.toggleHardwareLightMeter(true)
                }
                this.rangefinderCamera.requestCameraPermissionAndStart(
                    ctx,
                    front,
                    this.filmStockId,
                    { pm: PixelMap =>
                        launch {
                            if (!this.cameraModalOpen) {
                                this.releasePixelMap(Some(pm))
                                return
                            }
                            let oldPm = this.cameraPreviewPixelMap
                            this.cameraPreviewPixelMap = Some(pm)
                            this.hasCameraPreview = true
                            this.releasePixelMap(oldPm)
                        }
                    },
                    { capturedUri: String =>
                        launch {
                            triggerHapticTick(18)
                            this.closeRangefinderCamera()
                            this.showToast("快门已触发 · 正在送入 81 波长 Vulkan 暗房显影...")
                            this.addAndOpenGalleryUri(capturedUri)
                        }
                    },
                    { ok: Bool, msg: String =>
                        launch {
                            this.cameraStatusText = msg
                            if (!ok) {
                                this.showToast(msg)
                            }
                        }
                    }
                )
            case None =>
                this.errorMessage = "未获取到应用上下文"
        }
    }

    private func closeRangefinderCamera(): Unit {
        this.cameraModalOpen = false
        this.hasCameraPreview = false
        this.cameraShutterFlash = false
        this.rangefinderCamera.stop()
        let pmToRelease = this.cameraPreviewPixelMap
        // Defer PixelMap release slightly so ArkUI cleanly unmounts Image node first
        spawn {
            sleep(Duration.millisecond * 180)
            launch {
                if (!this.cameraModalOpen) {
                    this.cameraPreviewPixelMap = Option<PixelMap>.None
                }
            }
            this.releasePixelMap(pmToRelease)
        }
    }

    private func triggerRangefinderShutter(): Unit {
        triggerHapticTick(16)
        this.cameraShutterFlash = true
        this.cameraStatusText = "快门捕获中 · 即将送入物理显影..."
        this.rangefinderCamera.triggerShutter()
        spawn {
            sleep(Duration.millisecond * 140)
            launch {
                this.cameraShutterFlash = false
            }
        }
    }

    private func captureWithXmageDirect(): Unit {
        triggerHapticTick(10)
        let wasModal = this.cameraModalOpen
        if (wasModal) {
            this.closeRangefinderCamera()
        }
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                MediaBridge.captureWithXmageCamera(ctx, { uriOpt: Option<String>, msg: String =>
                    match (uriOpt) {
                        case Some(uri) =>
                            launch {
                                this.showToast("XMAGE 原画已捕获 · 送入 81 波长物理暗房显影...")
                                this.addAndOpenGalleryUri(uri)
                            }
                        case None =>
                            if (!msg.isEmpty() && msg != "已取消拍摄") {
                                launch {
                                    this.showToast(msg)
                                }
                            }
                    }
                })
            case None =>
                this.errorMessage = "未获取到应用上下文"
        }
    }

    private func selectCameraFilm(stockId: String): Unit {
        match (StockCatalog.findFilm(stockId)) {
            case Some(s) =>
                triggerHapticTick(8)
                this.params.selectFilm(s)
                syncUiStateFromParams()
                this.rangefinderCamera.setFilmStock(s.id)
            case None => ()
        }
    }

    private func toggleCameraZoom(): Unit {
        triggerHapticTick(8)
        let nextZoom = if (this.cameraZoomRatio < 1.5) { 2.0 } else { 1.0 }
        this.cameraZoomRatio = this.rangefinderCamera.setZoomRatio(nextZoom)
    }

    private func importBatchRoll(): Unit {
        triggerHapticTick(10)
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                MediaBridge.pickPhotosBatchFromGallery(ctx, 9, { uris: Array<String>, msg: String =>
                    if (uris.size == 0) {
                        if (!msg.isEmpty() && msg != "未选择图片") {
                            launch {
                                this.showToast(msg)
                            }
                        }
                        return
                    }
                    launch {
                        let firstNewIdx = this.photoRoll.size
                        for (u in uris) {
                            let n = this.photoRoll.size + 1
                            let numStr = if (n < 10) { "0${n}" } else { "${n}" }
                            this.photoRoll.add(PhotoRollItem("roll_${n}_${DateTime.now().toUnixTimeStamp().toMilliseconds()}", u, false, "底片 #${numStr}", this.params))
                        }
                        this.refreshRollTitles()
                        this.activeRollIndex = firstNewIdx
                        this.openGalleryUri(uris[0])
                        this.showToast("已入卷 ${uris.size} 张照片至胶卷卷轴")
                    }
                })
            case None =>
                this.errorMessage = "未获取到应用上下文"
        }
    }

    private func syncRecipeToEntireRoll(): Unit {
        triggerHapticTick(12)
        for (item in this.photoRoll) {
            item.params = this.params.clone()
        }
        this.showToast("已将当前胶片配方同步至整卷 (${this.photoRoll.size} 张)")
    }

    private func saveCurrentAsCustomRecipe(): Unit {
        triggerHapticTick(14)
        let idx = this.customRecipeCounter
        this.customRecipeCounter += 1
        let id = "user_${DateTime.now().toUnixTimeStamp().toSeconds()}_${idx}"
        let name = "${this.filmStockName} #${idx}"
        let subtitle = if (this.diffusionActive) {
            "黑柔 ${formatFixed2(this.diffusionStrength)} · EV ${formatSigned2(this.exposureEv)}"
        } else {
            "EV ${formatSigned2(this.exposureEv)} · Gamma ${formatFixed2(this.densityGamma)}"
        }
        let recipe = FilmRecipe(id, name, subtitle, 0x34D399, this.params.serializeRecipe(), false, this.distributedOnline)

        // Prepend to UI list
        let nextList = ArrayList<FilmRecipe>()
        nextList.add(recipe)
        for (r in this.allRecipes) {
            nextList.add(r)
        }
        this.allRecipes = nextList.toArray()

        // Persist locally + push to HarmonyOS Distributed KV Store!
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                let snapshot = this.allRecipes
                spawn {
                    DarkroomStore.saveCustomRecipesLocal(ctx, snapshot)
                    let synced = this.distributedSync.putRecipe(recipe)
                    let st = this.distributedSync.statusSummary
                    launch {
                        this.distributedSyncStatus = st
                        this.showToast(if (synced) { "已保存并分布式同步配方「${name}」" } else { "已保存本地配方「${name}」" })
                    }
                }
            case None => ()
        }
    }

    private func applyRecipe(recipe: FilmRecipe): Unit {
        triggerHapticTick(12)
        recordUndoPoint()
        let loaded = FilmParams.deserializeRecipe(recipe.payload)
        loaded.dateImprintText = this.params.dateImprintText
        loaded.inputColorSpace = this.params.inputColorSpace
        loaded.inputCctfDecoding = this.params.inputCctfDecoding
        loaded.outputColorSpace = this.params.outputColorSpace
        if (loaded.overscanActive) {
            loaded.applyOverscanGateCrop(loaded.overscanFormat, this.currentSourceWidth, this.currentSourceHeight)
        } else if (loaded.cropPreset != "原比例") {
            loaded.applyCropAspect(loaded.cropPreset, this.currentSourceWidth, this.currentSourceHeight)
        }
        this.params = loaded
        syncUiStateFromParams()
        this.showToast("已应用配方 · ${recipe.name}")
        triggerRender(true)
    }

    private func handleRenderUpdate(upd: RenderUpdate): Unit {
        let frameIsP3 = (upd.frame.outputColorSpace == "Display P3")
        let pmOpt = MediaBridge.createDisplayPixelMap(upd.frame.rgba8, upd.frame.width, upd.frame.height, isDisplayP3: frameIsP3)
        this.lastRenderedRgba = upd.frame.rgba8
        this.lastRenderedW = upd.frame.width
        this.lastRenderedH = upd.frame.height
        this.lastRenderedIsP3 = frameIsP3
        let badge = if (upd.tier == "lut") {
            "LUT ⚡"
        } else if (upd.frame.reprint) {
            "REPRINT ⚡"
        } else if (upd.tier == "full") {
            "FULL"
        } else {
            "LIVE"
        }
        let elapsed = "${formatFixed1(upd.frame.elapsedMs)} ms"
        let binsL = upd.frame.histogram64
        let binsR = upd.frame.histR64
        let binsG = upd.frame.histG64
        let binsB = upd.frame.histB64
        let latestSeqNow = this.scheduler.getLatestSeq()
        let isStillBusy = (upd.tier == "lut") || (upd.seq < latestSeqNow)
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
            this.histogramBins = binsL
            this.histRBins = binsR
            this.histGBins = binsG
            this.histBBins = binsB
            this.renderBadge = badge
            this.renderElapsedText = elapsed
            this.isRendering = isStillBusy
            this.errorMessage = ""
        }
    }

    private func triggerRender(isFinal: Bool): Unit {
        this.isRendering = true
        let snapshot = this.params.clone()
        // Keep active roll item in sync
        if (this.activeRollIndex >= 0 && this.activeRollIndex < this.photoRoll.size) {
            this.photoRoll[this.activeRollIndex].params = snapshot.clone()
        }
        // Coalesce rapid slider drags (65ms) while final taps/releases fire immediately (0ms).
        // Interactive edits render crisp 1120px live tier (~7x faster than 3400px desktop preview);
        // full-resolution 4096px renders automatically on Export!
        let coalesceMs: Int64 = if (isFinal) { 0 } else { 65 }
        this.scheduler.scheduleRender(
            snapshot,
            "live",
            coalesceMs,
            { upd: RenderUpdate => this.handleRenderUpdate(upd) },
            { err: String =>
                launch {
                    this.isRendering = false
                    this.errorMessage = err
                }
            }
        )
        if (isFinal) {
            match (AppContextHolder.getContext()) {
                case Some(ctx) =>
                    spawn {
                        DarkroomStore.saveLastParams(ctx, snapshot)
                    }
                case None => ()
            }
        }
    }

    private func onSliderModeChange(mode: SliderChangeMode): Unit {
        match (mode) {
            case SliderChangeMode.Begin =>
                if (this.sliderDragStartSnapshot.isNone()) {
                    this.sliderDragStartSnapshot = Some(this.params.clone())
                }
                triggerRender(false)
            case SliderChangeMode.End =>
                match (this.sliderDragStartSnapshot) {
                    case Some(before) =>
                        this.history.pushUndoSnapshot(before)
                        this.canUndo = this.history.canUndo
                        this.canRedo = this.history.canRedo
                        this.sliderDragStartSnapshot = Option<FilmParams>.None
                    case None => ()
                }
                triggerHapticTick(6)
                triggerRender(true)
            case SliderChangeMode.Click =>
                recordUndoPoint()
                triggerHapticTick(6)
                triggerRender(true)
            case _ => triggerRender(false)
        }
    }

    private func selectFilmStock(stock: StockOption): Unit {
        triggerHapticTick(10)
        recordUndoPoint()
        this.params.selectFilm(stock)
        syncUiStateFromParams()
        this.showToast("切换胶片 · ${stock.displayName}")
        triggerRender(true)
    }

    private func selectPrintStock(paper: PrintOption): Unit {
        triggerHapticTick(10)
        recordUndoPoint()
        this.params.printStock = paper.id
        this.params.scanFilm = false
        this.printStockId = paper.id
        this.scanFilm = false
        this.showToast("切换相纸 · ${paper.displayName}")
        this.isRendering = true
        this.scheduler.switchPrintStockFast(
            this.params,
            { upd: RenderUpdate => this.handleRenderUpdate(upd) },
            { err: String =>
                launch {
                    this.isRendering = false
                    this.errorMessage = err
                }
            }
        )
    }

    private func toggleSceneLatitude(enable: Bool): Unit {
        triggerHapticTick(10)
        this.sceneLatitudeActive = enable
        this.isRendering = true
        this.showToast(if (enable) { "正在测量画面宽容度并拟合胶片肩部..." } else { "已关闭宽容度保护" })
        this.scheduler.applyAutoSceneLatitudeAsync(
            enable,
            { ok: Bool, summary: String =>
                launch {
                    this.sceneLatitudeHint = summary
                    this.showToast(summary)
                    if (!ok) {
                        this.isRendering = false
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

    private func toggleHardwareLightMeter(enable: Bool): Unit {
        triggerHapticTick(10)
        if (!enable) {
            this.lightMeter.stop()
            this.lightMeterActive = false
            return
        }
        let ok = this.lightMeter.start(
            { =>
                match (StockCatalog.findFilm(this.filmStockId)) {
                    case Some(s) => HardwareLightMeter.parseFilmIso(s.isoLabel)
                    case None => 400.0
                }
            },
            { reading: LightMeterReading =>
                let luxStr = if (reading.kelvin > 1000.0) {
                    "${formatFixed1(reading.lux)} Lux · ${Int64(reading.kelvin)}K"
                } else {
                    "${formatFixed1(reading.lux)} Lux"
                }
                let evStr = "EV100 ${formatFixed1(reading.ev100)}"
                let shStr = "f/2.8 ${reading.shutterF28} · f/5.6 ${reading.shutterF56}"
                let recId = reading.recommendedFilmId
                let recLbl = reading.recommendedFilmLabel
                launch {
                    this.meterLuxText = luxStr
                    this.meterEvText = evStr
                    this.meterShutterText = shStr
                    this.meterRecFilmId = recId
                    this.meterRecFilmLabel = recLbl
                }
            }
        )
        this.lightMeterActive = ok
        if (!ok) {
            this.showToast("当前设备不支持环境光传感器或未授权")
        }
    }

    private func resetAllAdjustments(): Unit {
        triggerHapticTick(14)
        recordUndoPoint()
        this.params.resetAdjustments()
        syncUiStateFromParams()
        this.showToast("已重置全部暗房参数")
        triggerRender(true)
    }

    private func runAutoSolve(target: String, label: String): Unit {
        triggerHapticTick(10)
        recordUndoPoint()
        this.isRendering = true
        this.showToast("正在执行${label}...")
        this.scheduler.solveAutoAsync(
            target,
            { ok: Bool, reply: String =>
                launch {
                    if (ok) {
                        this.showToast("${label}完成")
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
        triggerHapticTick(12)
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                this.isExporting = true
                this.errorMessage = ""
                this.showToast("正在渲染全分辨率成品 (FULL)...")
                this.params.exportFormat = if (this.exportIsPng) { "image/png" } else { "image/jpeg" }
                this.params.exportQuality = UInt8(Int64(this.exportQuality))
                this.params.exportKeepExif = this.exportKeepExif
                let ext = if (this.exportIsPng) { "png" } else { "jpg" }
                let ts = DateTime.now().toUnixTimeStamp().toSeconds()
                let sandboxOut = "${ctx.filesDir}/spektralab_export_${ts}.${ext}"
                let snapshot = this.params.clone()
                let isPngFlag = this.exportIsPng
                let exifDt = this.currentExifDate
                let filmName = this.filmStockName

                this.scheduler.exportFullToSandboxAsync(snapshot, sandboxOut, exifDt, filmName, { ok: Bool, msg: String, w: UInt32, h: UInt32, ms: Float64 =>
                    if (!ok) {
                        launch {
                            this.isExporting = false
                            this.errorMessage = "导出渲染失败: ${msg}"
                        }
                        return
                    }
                    launch {
                        this.showToast("渲染完成 (${w}×${h}, ${formatFixed1(ms)}ms)")
                        MediaBridge.saveSandboxImageToGallery(ctx, sandboxOut, isPngFlag, { savedOk: Bool, saveMsg: String =>
                            launch {
                                this.isExporting = false
                                if (savedOk) {
                                    triggerHapticTick(18)
                                    this.showToast("${saveMsg} (${w}×${h})")
                                } else {
                                    this.showToast(saveMsg)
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

    private func toggleSplitWipe(): Unit {
        triggerHapticTick(10)
        this.splitWipeMode = !this.splitWipeMode
        if (this.splitWipeMode) {
            this.showBefore = false
            this.zoomScale = 1.0
            this.panX = 0.0
            this.panY = 0.0
            this.splitRatio = 0.5
            this.showToast("左右拖动画面实时对比原图与胶片")
        }
    }

    private func resetZoom(): Unit {
        this.zoomScale = 1.0
        this.panX = 0.0
        this.panY = 0.0
    }

    private func cycleZoom(): Unit {
        triggerHapticTick(8)
        if (this.splitWipeMode) {
            this.splitWipeMode = false
        }
        if (this.zoomScale < 1.5) {
            this.zoomScale = 2.5
        } else if (this.zoomScale < 3.5) {
            this.zoomScale = 4.5
        } else {
            this.resetZoom()
        }
    }

    private func cycleHistogramMode(): Unit {
        triggerHapticTick(6)
        this.histogramMode = (this.histogramMode + 1) % 3
    }

    private func handleCanvasTouch(evt: TouchEvent): Unit {
        if (!this.hasDisplayImage) {
            return
        }
        let touches = evt.touches
        if (touches.size == 0) {
            return
        }

        if (this.splitWipeMode) {
            let t0 = touches[0]
            if (this.canvasWidthVp > 10.0) {
                let newRatio = clampF64(t0.x / this.canvasWidthVp, 0.06, 0.94)
                let crossedCenter = (this.splitRatio < 0.5 && newRatio >= 0.5) || (this.splitRatio > 0.5 && newRatio <= 0.5)
                if (crossedCenter && !this.wasSplitMidCrossed) {
                    triggerHapticTick(6)
                    this.wasSplitMidCrossed = true
                } else if (newRatio < 0.45 || newRatio > 0.55) {
                    this.wasSplitMidCrossed = false
                }
                this.splitRatio = newRatio
            }
            return
        }

        if (touches.size >= 2) {
            let t0 = touches[0]
            let t1 = touches[1]
            let dx = t1.x - t0.x
            let dy = t1.y - t0.y
            let dist = sqrt(dx * dx + dy * dy)
            if (!this.isPinching) {
                this.isPinching = true
                this.pinchStartDist = if (dist < 10.0) { 10.0 } else { dist }
                this.pinchStartZoom = Float64(this.zoomScale)
            } else if (this.pinchStartDist > 1.0) {
                let rawZoom = this.pinchStartZoom * (dist / this.pinchStartDist)
                let clamped = clampF64(rawZoom, 1.0, 6.0)
                this.zoomScale = Float32(clamped)
                if (clamped <= 1.02) {
                    this.panX = 0.0
                    this.panY = 0.0
                }
            }
            return
        }

        let t0 = touches[0]
        match (evt.eventType) {
            case TouchType.Down =>
                this.isPinching = false
                this.touchStartX = t0.x
                this.touchStartY = t0.y
                this.touchLastX = t0.x
                this.touchLastY = t0.y
                this.touchMovedDist = 0.0
                this.touchDownMs = DateTime.now().toUnixTimeStamp().toMilliseconds()

            case TouchType.Move =>
                if (this.isPinching) {
                    return
                }
                let dx = t0.x - this.touchLastX
                let dy = t0.y - this.touchLastY
                this.touchLastX = t0.x
                this.touchLastY = t0.y
                let stepDist = sqrt(dx * dx + dy * dy)
                this.touchMovedDist += stepDist

                if (Float64(this.zoomScale) > 1.05) {
                    let z = Float64(this.zoomScale)
                    let maxPanX = this.canvasWidthVp * (z - 1.0) * 0.5
                    let maxPanY = this.canvasHeightVp * (z - 1.0) * 0.5
                    this.panX = clampF64(this.panX + dx, -maxPanX, maxPanX)
                    this.panY = clampF64(this.panY + dy, -maxPanY, maxPanY)
                }

            case TouchType.Up =>
                if (this.isPinching) {
                    this.isPinching = false
                    return
                }
                let nowMs = DateTime.now().toUnixTimeStamp().toMilliseconds()
                let pressDuration = nowMs - this.touchDownMs
                if (this.touchMovedDist < 14.0 && pressDuration < 320) {
                    if (nowMs - this.lastTapMs < 290) {
                        this.singleTapSeq.fetchAdd(1)
                        this.lastTapMs = 0
                        triggerHapticTick(10)
                        if (Float64(this.zoomScale) > 1.2) {
                            this.resetZoom()
                        } else {
                            this.zoomScale = 2.5
                        }
                    } else {
                        this.lastTapMs = nowMs
                        let seq = this.singleTapSeq.fetchAdd(1) + 1
                        spawn {
                            sleep(Duration.millisecond * 260)
                            if (this.singleTapSeq.load() == seq) {
                                launch {
                                    this.immersiveMode = !this.immersiveMode
                                }
                            }
                        }
                    }
                }

            case TouchType.Cancel =>
                this.isPinching = false
            case _ => ()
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
                Row {
                    Text("SPEKTRALAB")
                        .fontSize(15)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                    Text(if (this.outputDisplayP3) { "P3" } else { "sRGB" })
                        .fontSize(9)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(if (this.outputDisplayP3) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_SECONDARY }))
                        .backgroundColor(Color(if (this.outputDisplayP3) { DarkroomTheme.SUCCESS } else { DarkroomTheme.BG_CARD }))
                        .borderRadius(3)
                        .padding(left: 5, right: 5, top: 1, bottom: 1)
                        .margin(left: 5)
                        .onClick({ _ => this.setOutputColorSpace(!this.outputDisplayP3) })
                }
                .alignItems(VerticalAlign.Center)
                Text("HarmonyOS 2.0 · Cangjie")
                    .fontSize(9)
                    .fontColor(Color(DarkroomTheme.TEXT_MUTED))
            }
            .alignItems(HorizontalAlign.Start)

            Row {
                Button("撤销")
                    .fontSize(11)
                    .fontColor(Color(if (this.canUndo) { DarkroomTheme.TEXT_PRIMARY } else { DarkroomTheme.TEXT_MUTED }))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(14)
                    .height(30)
                    .padding(left: 9, right: 9)
                    .onClick({ _ => this.performUndo() })

                Button("重做")
                    .fontSize(11)
                    .fontColor(Color(if (this.canRedo) { DarkroomTheme.TEXT_PRIMARY } else { DarkroomTheme.TEXT_MUTED }))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(14)
                    .height(30)
                    .padding(left: 9, right: 9)
                    .margin(left: 4)
                    .onClick({ _ => this.performRedo() })

                Button("导入")
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(14)
                    .height(30)
                    .padding(left: 10, right: 10)
                    .margin(left: 5)
                    .onClick({ _ => this.pickPhoto() })

                Button(if (this.isExporting) { "导出中" } else { "导出" })
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Color(DarkroomTheme.BG_ROOT))
                    .backgroundColor(Color(DarkroomTheme.ACCENT))
                    .borderRadius(14)
                    .height(30)
                    .padding(left: 11, right: 11)
                    .margin(left: 5)
                    .onClick({ _ => this.exportFullToGallery() })
            }
        }
        .width(100.percent)
        .padding(left: 14, right: 14, top: this.topInsetVp + 6.0, bottom: 8.0)
        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
        .justifyContent(FlexAlign.SpaceBetween)
        .alignItems(VerticalAlign.Center)
    }

    @Builder
    func buildHistogramWidget() {
        if (this.histogramMode == 0) {
            Column {
                Row {
                    ForEach(this.histogramBins, itemGenerator: { bin: UInt32, idx: Int64 =>
                        if (idx % 2 == 0) {
                            Column {}
                                .width(3)
                                .height(Int64(bin * 32 / 1000 + 2))
                                .backgroundColor(Color(0xD8E59A3C))
                                .margin(right: 1)
                        }
                    }, keyGenerator: { _: UInt32, idx: Int64 => "l_${idx}" })
                }
                .height(34)
                .alignItems(VerticalAlign.Bottom)
                Text("LUMA · 点击切RGB")
                    .fontSize(8)
                    .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                    .margin(top: 2)
            }
            .padding(left: 7, right: 7, top: 4, bottom: 3)
            .backgroundColor(Color(DarkroomTheme.BG_GLASS))
            .borderRadius(8)
            .alignItems(HorizontalAlign.Start)
            .onClick({ _ => this.cycleHistogramMode() })
        } else if (this.histogramMode == 1) {
            Column {
                Stack(alignContent: Alignment.BottomStart) {
                    Row {
                        ForEach(this.histRBins, itemGenerator: { bin: UInt32, idx: Int64 =>
                            if (idx % 2 == 0) {
                                Column {}
                                    .width(3)
                                    .height(Int64(bin * 32 / 1000 + 1))
                                    .backgroundColor(Color(DarkroomTheme.HIST_R))
                                    .margin(right: 1)
                            }
                        }, keyGenerator: { _: UInt32, idx: Int64 => "r_${idx}" })
                    }
                    .height(34)
                    .alignItems(VerticalAlign.Bottom)

                    Row {
                        ForEach(this.histGBins, itemGenerator: { bin: UInt32, idx: Int64 =>
                            if (idx % 2 == 0) {
                                Column {}
                                    .width(3)
                                    .height(Int64(bin * 32 / 1000 + 1))
                                    .backgroundColor(Color(DarkroomTheme.HIST_G))
                                    .margin(right: 1)
                            }
                        }, keyGenerator: { _: UInt32, idx: Int64 => "g_${idx}" })
                    }
                    .height(34)
                    .alignItems(VerticalAlign.Bottom)

                    Row {
                        ForEach(this.histBBins, itemGenerator: { bin: UInt32, idx: Int64 =>
                            if (idx % 2 == 0) {
                                Column {}
                                    .width(3)
                                    .height(Int64(bin * 32 / 1000 + 1))
                                    .backgroundColor(Color(DarkroomTheme.HIST_B))
                                    .margin(right: 1)
                            }
                        }, keyGenerator: { _: UInt32, idx: Int64 => "b_${idx}" })
                    }
                    .height(34)
                    .alignItems(VerticalAlign.Bottom)
                }
                .height(34)
                Text("RGB · 点击隐藏")
                    .fontSize(8)
                    .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                    .margin(top: 2)
            }
            .padding(left: 7, right: 7, top: 4, bottom: 3)
            .backgroundColor(Color(DarkroomTheme.BG_GLASS))
            .borderRadius(8)
            .alignItems(HorizontalAlign.Start)
            .onClick({ _ => this.cycleHistogramMode() })
        } else {
            Button("直方图")
                .fontSize(10)
                .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                .backgroundColor(Color(DarkroomTheme.BG_GLASS))
                .borderRadius(12)
                .height(26)
                .padding(left: 9, right: 9)
                .onClick({ _ => this.cycleHistogramMode() })
        }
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
                    .translate(x: this.panX.vp, y: this.panY.vp)
                    .animationStart(AnimateParam(duration: 140, curve: Curve.EaseOut))
                    .animationEnd()

                // Interactive Split-Wipe Curtain (Left = Original BEFORE, Right = Film AFTER)
                if (this.splitWipeMode && this.origPreviewPixelMap.isSome()) {
                    Stack(alignContent: Alignment.TopStart) {
                        Column {
                            Image(this.origPreviewPixelMap.getOrThrow())
                                .width(this.canvasWidthVp.vp)
                                .height(this.canvasHeightVp.vp)
                                .objectFit(ImageFit.Contain)
                        }
                        .width((this.canvasWidthVp * this.splitRatio).vp)
                        .height(100.percent)
                        .clip(true)
                        .alignItems(HorizontalAlign.Start)

                        Column {
                            Column {}
                                .width(2)
                                .layoutWeight(1)
                                .backgroundColor(Color(DarkroomTheme.ACCENT))

                            Text("< >")
                                .fontSize(10)
                                .fontWeight(FontWeight.Bold)
                                .fontColor(Color(DarkroomTheme.BG_ROOT))
                                .backgroundColor(Color(DarkroomTheme.ACCENT))
                                .borderRadius(14)
                                .padding(left: 8, right: 8, top: 4, bottom: 4)

                            Column {}
                                .width(2)
                                .layoutWeight(1)
                                .backgroundColor(Color(DarkroomTheme.ACCENT))
                        }
                        .width(38)
                        .height(100.percent)
                        .alignItems(HorizontalAlign.Center)
                        .translate(x: (this.canvasWidthVp * this.splitRatio - 19.0).vp, y: 0.0.vp)
                    }
                    .width(100.percent)
                    .height(100.percent)
                }
            } else {
                Column {
                    if (this.isBootstrapping || this.isRendering) {
                        LoadingProgress()
                            .width(36)
                            .height(36)
                            .color(Color(DarkroomTheme.ACCENT))
                        Text(if (this.isBootstrapping) { this.bootStatus } else { "暗房显影中 · 81 波长 Vulkan 光谱计算..." })
                            .fontSize(13)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                            .margin(top: 10)
                    } else {
                        Text("点击「导入」开始物理胶片暗房精修")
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

            // Clean 4-corner HUD overlay with unobstructed center touch surface for pinch/pan/tap/split-wipe
            Column {
                if (!this.immersiveMode) {
                    Column {
                        Row {
                            Column {
                                Row {
                                    Text(if (this.showBefore) { "原图 BEFORE" } else if (this.splitWipeMode) { "原图 | 胶片" } else { this.renderBadge })
                                        .fontSize(10)
                                        .fontWeight(FontWeight.Bold)
                                        .fontColor(Color(DarkroomTheme.BG_ROOT))
                                        .backgroundColor(Color(if (this.showBefore) { DarkroomTheme.TEXT_PRIMARY } else { DarkroomTheme.ACCENT }))
                                        .borderRadius(4)
                                        .padding(left: 6, right: 6, top: 2, bottom: 2)

                                    if (this.currentIsRaw) {
                                        Text("RAW 16-bit")
                                            .fontSize(9)
                                            .fontWeight(FontWeight.Bold)
                                            .fontColor(Color(DarkroomTheme.BG_ROOT))
                                            .backgroundColor(Color(DarkroomTheme.SUCCESS))
                                            .borderRadius(4)
                                            .padding(left: 5, right: 5, top: 2, bottom: 2)
                                            .margin(left: 4)
                                    }

                                    Text(" ${this.filmStockName} · ${this.renderElapsedText}")
                                        .fontSize(11)
                                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                                        .margin(left: 4)
                                }
                                .padding(left: 8, right: 10, top: 5, bottom: 5)
                                .backgroundColor(Color(DarkroomTheme.BG_GLASS))
                                .borderRadius(8)

                                if (!this.exifSummaryText.isEmpty()) {
                                    Text("${this.exifSummaryText} · ${this.imageSizeText}")
                                        .fontSize(9)
                                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                                        .padding(left: 7, right: 7, top: 2, bottom: 2)
                                        .backgroundColor(Color(0x990B0C0F))
                                        .borderRadius(5)
                                        .margin(top: 4)
                                        .maxLines(1)
                                } else if (!this.imageSizeText.isEmpty()) {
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
                                        .width(14)
                                        .height(14)
                                        .color(Color(DarkroomTheme.ACCENT))
                                    Text("光谱计算")
                                        .fontSize(10)
                                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                                        .margin(left: 5)
                                }
                                .padding(left: 9, right: 9, top: 5, bottom: 5)
                                .backgroundColor(Color(DarkroomTheme.BG_GLASS))
                                .borderRadius(12)
                            }
                        }
                        .width(100.percent)
                        .justifyContent(FlexAlign.SpaceBetween)
                        .alignItems(VerticalAlign.Top)

                        if (!this.errorMessage.isEmpty()) {
                            Text(this.errorMessage)
                                .fontSize(11)
                                .fontColor(Color(DarkroomTheme.ERROR))
                                .padding(left: 12, right: 12, top: 6, bottom: 6)
                                .backgroundColor(Color(0xE82B1416))
                                .borderRadius(14)
                                .margin(top: 8)
                                .onClick({ _ => this.errorMessage = "" })
                        } else if (!this.toastMessage.isEmpty()) {
                            Text(this.toastMessage)
                                .fontSize(11)
                                .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                                .padding(left: 12, right: 12, top: 5, bottom: 5)
                                .backgroundColor(Color(0xD81B2029))
                                .borderRadius(14)
                                .margin(top: 8)
                        }
                    }
                    .width(100.percent)
                    .alignItems(HorizontalAlign.Center)
                } else {
                    Row {
                        Text("${this.filmStockName} · 轻点画面退出沉浸")
                            .fontSize(11)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                            .padding(left: 12, right: 12, top: 5, bottom: 5)
                            .backgroundColor(Color(0x9911141A))
                            .borderRadius(14)
                            .onClick({ _ => this.immersiveMode = false })
                    }
                    .width(100.percent)
                    .padding(top: this.topInsetVp)
                    .justifyContent(FlexAlign.Center)
                }

                // Unobstructed center gesture surface
                Column {}
                    .width(100.percent)
                    .layoutWeight(1)
                    .onTouch({ evt: TouchEvent => this.handleCanvasTouch(evt) })

                if (!this.immersiveMode) {
                    Row {
                        if (this.hasDisplayImage) {
                            buildHistogramWidget()
                        } else {
                            Row {}
                        }

                        Row {
                            Button("拍摄")
                                .fontSize(11)
                                .fontWeight(FontWeight.Medium)
                                .fontColor(Color(DarkroomTheme.BG_ROOT))
                                .backgroundColor(Color(DarkroomTheme.SUCCESS))
                                .borderRadius(14)
                                .height(28)
                                .padding(left: 10, right: 10)
                                .onClick({ _ => this.openRangefinderCamera(front: false) })

                            Button(if (this.splitWipeMode) { "退出分屏" } else { "分屏" })
                                .fontSize(11)
                                .fontColor(Color(if (this.splitWipeMode) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                .backgroundColor(Color(if (this.splitWipeMode) { DarkroomTheme.ACCENT } else { 0xD81B2029 }))
                                .borderRadius(14)
                                .height(28)
                                .padding(left: 10, right: 10)
                                .margin(left: 5)
                                .onClick({ _ => this.toggleSplitWipe() })

                            Button(if (this.showBefore) { "原图" } else { "对比" })
                                .fontSize(11)
                                .fontColor(Color(if (this.showBefore) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                .backgroundColor(Color(if (this.showBefore) { DarkroomTheme.ACCENT } else { 0xD81B2029 }))
                                .borderRadius(14)
                                .height(28)
                                .padding(left: 10, right: 10)
                                .margin(left: 6)
                                .onTouch({ evt: TouchEvent =>
                                    match (evt.eventType) {
                                        case TouchType.Down =>
                                            this.splitWipeMode = false
                                            this.setBeforeOverlay(true)
                                        case TouchType.Up => this.setBeforeOverlay(false)
                                        case TouchType.Cancel => this.setBeforeOverlay(false)
                                        case _ => ()
                                    }
                                })

                            Button("${formatFixed1(Float64(this.zoomScale))}×")
                                .fontSize(11)
                                .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                                .backgroundColor(Color(0xD81B2029))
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
                } else {
                    Row {
                        Button("退出沉浸")
                            .fontSize(11)
                            .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                            .backgroundColor(Color(DarkroomTheme.BG_GLASS))
                            .borderRadius(16)
                            .height(30)
                            .padding(left: 12, right: 12)
                            .onClick({ _ => this.immersiveMode = false })
                    }
                    .width(100.percent)
                    .padding(bottom: this.bottomInsetVp)
                    .justifyContent(FlexAlign.Center)
                }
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
        .onAreaChange({ _: Area, newArea: Area =>
            let cw: Float64 = match (newArea.width) {
                case v: Float64 => v
                case _ => 360.0
            }
            let ch: Float64 = match (newArea.height) {
                case v: Float64 => v
                case _ => 380.0
            }
            if (cw > 10.0) {
                this.canvasWidthVp = cw
            }
            if (ch > 10.0) {
                this.canvasHeightVp = ch
            }
        })
    }

    @Builder
    func buildTabHeader() {
        Stack(alignContent: Alignment.Start) {
            // Smoothly gliding amber capsule indicator behind the 5 tabs
            Column {
                Column {}
                    .width(100.percent)
                    .height(28)
                    .backgroundColor(Color(DarkroomTheme.ACCENT_SOFT))
                    .borderRadius(14)
                Column {}
                    .width(22)
                    .height(2)
                    .backgroundColor(Color(DarkroomTheme.ACCENT))
                    .borderRadius(1)
                    .margin(top: 2)
            }
            .width((this.tabBarWidthVp / 5.0 - 6.0).vp)
            .alignItems(HorizontalAlign.Center)
            .translate(x: (Float64(this.activeTab) * (this.tabBarWidthVp / 5.0) + 3.0).vp, y: 0.0.vp)
            .animationStart(AnimateParam(duration: 240, curve: Curve.FastOutSlowIn))
            .animationEnd()

            // 5 evenly-spaced transparent tab labels
            Row {
                buildTabButton("胶片", 0)
                buildTabButton("显影", 1)
                buildTabButton("印相", 2)
                buildTabButton("构图", 3)
                buildTabButton("配方/导出", 4)
            }
            .width(100.percent)
            .height(100.percent)
            .alignItems(VerticalAlign.Center)
        }
        .width(100.percent)
        .height(44)
        .padding(left: 6, right: 6)
        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
        .onAreaChange({ _: Area, newArea: Area =>
            let w: Float64 = match (newArea.width) {
                case v: Float64 => v
                case _ => 360.0
            }
            if (w > 60.0) {
                this.tabBarWidthVp = w - 12.0
            }
        })
    }

    @Builder
    func buildTabButton(label: String, idx: Int64) {
        Column {
            Text(label)
                .fontSize(12)
                .fontWeight(if (this.activeTab == idx) { FontWeight.Bold } else { FontWeight.Normal })
                .fontColor(Color(if (this.activeTab == idx) { DarkroomTheme.ACCENT } else { DarkroomTheme.TEXT_SECONDARY }))
                .animationStart(AnimateParam(duration: 200, curve: Curve.EaseInOut))
                .animationEnd()
        }
        .layoutWeight(1)
        .height(34)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .onClick({ _ =>
            if (this.activeTab != idx) {
                triggerHapticTick(6)
                this.activeTab = idx
            }
        })
    }

    @Builder
    func buildFilmTab() {
        Column {
            // Category pills + quick Reset
            Row {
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
                                .onClick({ _ =>
                                    triggerHapticTick(6)
                                    this.selectedCategory = cat
                                })
                        }, keyGenerator: { cat: String, _: Int64 => cat })
                    }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .layoutWeight(1)

                Button("重置")
                    .fontSize(10)
                    .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(12)
                    .height(26)
                    .padding(left: 9, right: 9)
                    .margin(left: 6)
                    .onClick({ _ => this.resetAllAdjustments() })
            }
            .width(100.percent)
            .margin(bottom: 10)

            // Emulsion-striped analog film canister cards
            Scroll {
                Row {
                    ForEach(this.filteredFilms(), itemGenerator: { stock: StockOption, _: Int64 =>
                        Row {
                            Column {}
                                .width(4)
                                .height(100.percent)
                                .backgroundColor(Color(stock.accentColor))
                                .borderRadius(2)

                            Column {
                                Text(stock.displayName)
                                    .fontSize(12)
                                    .fontWeight(FontWeight.Medium)
                                    .fontColor(Color(if (this.filmStockId == stock.id) { DarkroomTheme.ACCENT } else { DarkroomTheme.TEXT_PRIMARY }))
                                    .maxLines(2)
                                Row {
                                    Text(stock.isoLabel)
                                        .fontSize(9)
                                        .fontWeight(FontWeight.Bold)
                                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                                        .padding(left: 4, right: 4, top: 1, bottom: 1)
                                        .backgroundColor(Color(0x40000000))
                                        .borderRadius(3)
                                    Text(stock.category)
                                        .fontSize(9)
                                        .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                                        .margin(left: 4)
                                        .maxLines(1)
                                }
                                .margin(top: 4)
                                .alignItems(VerticalAlign.Center)
                            }
                            .layoutWeight(1)
                            .height(100.percent)
                            .padding(left: 7, right: 6, top: 6, bottom: 6)
                            .alignItems(HorizontalAlign.Start)
                            .justifyContent(FlexAlign.SpaceBetween)
                        }
                        .width(136)
                        .height(66)
                        .margin(right: 8)
                        .backgroundColor(Color(if (this.filmStockId == stock.id) { DarkroomTheme.BG_CARD_ACTIVE } else { DarkroomTheme.BG_CARD }))
                        .borderRadius(10)
                        .clip(true)
                        .onClick({ _ => this.selectFilmStock(stock) })
                    }, keyGenerator: { stock: StockOption, _: Int64 => stock.id })
                }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width(100.percent)
            .margin(bottom: 14)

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
                                triggerHapticTick(8)
                                this.recordUndoPoint()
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

            Row {
                Text("自动测光 (Auto Exposure)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.autoExposure)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        triggerHapticTick(8)
                        this.recordUndoPoint()
                        this.autoExposure = isOn
                        this.params.autoExposure = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .alignItems(VerticalAlign.Center)
            .margin(bottom: 10)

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
                .margin(bottom: 12)

            // RFC-023 Scene Latitude dynamic range protection
            Row {
                Column {
                    Text("场景宽容度保护 (Scene Latitude)")
                        .fontSize(12)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    Text(this.sceneLatitudeHint)
                        .fontSize(9)
                        .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                        .maxLines(1)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Toggle(ToggleType.Switch, isOn: this.sceneLatitudeActive)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool => this.toggleSceneLatitude(isOn) })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .alignItems(VerticalAlign.Center)
            .margin(bottom: 12)

            // HarmonyOS Native Hardware Ambient Light Meter (ohos.sensor)
            Column {
                Row {
                    Column {
                        Text("鸿蒙真机物理测光表 (Ambient Light Sensor)")
                            .fontSize(11)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                        Text("实时读取环境照度与色温，换算机械胶片机曝光组合")
                            .fontSize(9)
                            .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    Toggle(ToggleType.Switch, isOn: this.lightMeterActive)
                        .selectedColor(Color(DarkroomTheme.SUCCESS))
                        .onChange({ isOn: Bool => this.toggleHardwareLightMeter(isOn) })
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(VerticalAlign.Center)

                if (this.lightMeterActive) {
                    Row {
                        Text(this.meterLuxText)
                            .fontSize(11)
                            .fontWeight(FontWeight.Bold)
                            .fontColor(Color(DarkroomTheme.SUCCESS))
                        Text(this.meterEvText)
                            .fontSize(11)
                            .fontColor(Color(DarkroomTheme.ACCENT))
                    }
                    .width(100.percent)
                    .justifyContent(FlexAlign.SpaceBetween)
                    .margin(top: 6)

                    Text("推荐快门: ${this.meterShutterText}")
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                        .margin(top: 3)

                    Row {
                        Text("环境推荐: ${this.meterRecFilmLabel}")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                            .layoutWeight(1)
                        Button("一键换卷")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.BG_ROOT))
                            .backgroundColor(Color(DarkroomTheme.ACCENT))
                            .borderRadius(10)
                            .height(24)
                            .padding(left: 8, right: 8)
                            .onClick({ _ =>
                                match (StockCatalog.findFilm(this.meterRecFilmId)) {
                                    case Some(s) => this.selectFilmStock(s)
                                    case None => ()
                                }
                            })
                    }
                    .width(100.percent)
                    .alignItems(VerticalAlign.Center)
                    .margin(top: 6)
                }
            }
            .width(100.percent)
            .padding(10)
            .backgroundColor(Color(DarkroomTheme.BG_CARD))
            .borderRadius(10)
            .alignItems(HorizontalAlign.Start)
        }
        .alignItems(HorizontalAlign.Start)
        .width(100.percent)
    }

    @Builder
    func buildDevelopTab() {
        Column {
            // Optical Diffusion Filter (Black Pro-Mist / Pro-Mist / Glimmerglass / CineBloom)
            Row {
                Text("光学柔光滤镜 (黑柔 / CineBloom)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.diffusionActive)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        triggerHapticTick(8)
                        this.recordUndoPoint()
                        this.diffusionActive = isOn
                        this.params.diffusionActive = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .margin(bottom: 6)

            if (this.diffusionActive) {
                Scroll {
                    Row {
                        ForEach(["black_pro_mist", "pro_mist", "glimmerglass", "cinebloom"], itemGenerator: { fam: String, _: Int64 =>
                            Button(if (fam == "black_pro_mist") { "黑柔 Black Pro-Mist" } else if (fam == "pro_mist") { "白柔 Pro-Mist" } else if (fam == "glimmerglass") { "微光 Glimmerglass" } else { "CineBloom" })
                                .fontSize(10)
                                .fontColor(Color(if (this.diffusionFamily == fam) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                .backgroundColor(Color(if (this.diffusionFamily == fam) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                                .borderRadius(12)
                                .height(26)
                                .padding(left: 10, right: 10)
                                .margin(right: 6)
                                .onClick({ _ =>
                                    triggerHapticTick(8)
                                    this.recordUndoPoint()
                                    this.diffusionFamily = fam
                                    this.params.diffusionFamily = fam
                                    this.triggerRender(true)
                                })
                        }, keyGenerator: { fam: String, _: Int64 => fam })
                    }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width(100.percent)
                .margin(bottom: 6)

                Row {
                    Text("柔光强度")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    Text(formatFixed2(this.diffusionStrength))
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.diffusionStrength, min: 0.0, max: 1.5, step: 0.05)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.diffusionStrength = v
                        this.params.diffusionStrength = v
                        this.onSliderModeChange(mode)
                    })
                    .margin(bottom: 10)
            }

            // Wratten Camera Color Filters (classic B&W & color optical filters)
            Text("镜头光谱滤镜 (Wratten 光学滤镜)")
                .fontSize(11)
                .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                .margin(bottom: 6)
            Scroll {
                Row {
                    ForEach(["", "w8", "w15", "w21", "w25", "w58"], itemGenerator: { cf: String, _: Int64 =>
                        Button(if (cf.isEmpty()) { "无滤镜" } else if (cf == "w8") { "W8 淡黄" } else if (cf == "w15") { "W15 深黄" } else if (cf == "w21") { "W21 橙镜" } else if (cf == "w25") { "W25 红镜" } else { "W58 绿镜" })
                            .fontSize(10)
                            .fontColor(Color(if (this.cameraFilter == cf) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            .backgroundColor(Color(if (this.cameraFilter == cf) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                            .borderRadius(12)
                            .height(26)
                            .padding(left: 10, right: 10)
                            .margin(right: 6)
                            .onClick({ _ =>
                                triggerHapticTick(8)
                                this.recordUndoPoint()
                                this.cameraFilter = cf
                                this.params.cameraFilter = cf
                                this.triggerRender(true)
                            })
                    }, keyGenerator: { cf: String, _: Int64 => "cf_${cf}" })
                }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width(100.percent)
            .margin(bottom: 12)

            // Film Grain
            Row {
                Text("物理颗粒 (Micro-Grain)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.grainActive)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        triggerHapticTick(8)
                        this.recordUndoPoint()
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
                        triggerHapticTick(8)
                        this.recordUndoPoint()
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
                        triggerHapticTick(8)
                        this.recordUndoPoint()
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
            Row {
                Text("输出模式：底片直扫 (Scan Film)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.scanFilm)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        triggerHapticTick(8)
                        this.recordUndoPoint()
                        this.scanFilm = isOn
                        this.params.scanFilm = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .margin(bottom: 10)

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
                Text("暗房相纸 (Print Paper · 极速复用底片)")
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

            Row {
                Text("暗房反差遮罩 (Contrast Mask)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.contrastMaskActive)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        triggerHapticTick(8)
                        this.recordUndoPoint()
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

            if (!StockCatalog.isSlideFilm(this.filmStockId)) {
                Row {
                    Text("扫描仪白场校正")
                        .fontSize(12)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    Toggle(ToggleType.Switch, isOn: this.scannerWhiteCorr)
                        .selectedColor(Color(DarkroomTheme.ACCENT))
                        .onChange({ isOn: Bool =>
                            triggerHapticTick(8)
                            this.recordUndoPoint()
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
                            triggerHapticTick(8)
                            this.recordUndoPoint()
                            this.scannerBlackCorr = isOn
                            this.params.scannerBlackCorrection = isOn
                            this.triggerRender(true)
                        })
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .margin(top: 6)
            } else {
                Text("当前为 E-6 反转片直扫模式，自动保留原生反转片反差与正片色彩。")
                    .fontSize(10)
                    .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                    .margin(top: 8)
            }
        }
        .alignItems(HorizontalAlign.Start)
        .width(100.percent)
    }

    @Builder
    func buildGeometryAndBorderTab() {
        Column {
            // Crop Aspect Ratio Presets (including Hasselblad 65:24 XPAN!)
            Text("画幅裁剪比例 (含哈苏 65:24 XPAN 宽幅)")
                .fontSize(11)
                .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                .margin(bottom: 6)
            Scroll {
                Row {
                    ForEach(["原比例", "3:2", "4:3", "4:5", "1:1", "16:9", "65:24 XPAN"], itemGenerator: { preset: String, _: Int64 =>
                        Button(preset)
                            .fontSize(11)
                            .fontColor(Color(if (this.cropPreset == preset) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            .backgroundColor(Color(if (this.cropPreset == preset) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                            .borderRadius(12)
                            .height(28)
                            .padding(left: 10, right: 10)
                            .margin(right: 6)
                            .onClick({ _ =>
                                triggerHapticTick(8)
                                this.recordUndoPoint()
                                if (this.overscanActive) {
                                    this.overscanActive = false
                                    this.params.overscanActive = false
                                    this.showToast("已切换自定义画幅，自动关闭齿孔片门边框")
                                }
                                this.params.applyCropAspect(preset, this.currentSourceWidth, this.currentSourceHeight)
                                this.cropPreset = preset
                                this.triggerRender(true)
                            })
                    }, keyGenerator: { preset: String, _: Int64 => preset })
                }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width(100.percent)
            .margin(bottom: 12)

            // Straighten angle + 90 deg rotation + mirror flip
            Row {
                Text("水平校正 (Straighten)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Text("${formatFixed1(this.rotationDeg)}°")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.ACCENT))
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            Slider(value: this.rotationDeg, min: -25.0, max: 25.0, step: 0.5)
                .trackColor(Color(DarkroomTheme.BG_CARD))
                .selectedColor(Color(DarkroomTheme.ACCENT))
                .onChange({ v: Float64, mode: SliderChangeMode =>
                    this.rotationDeg = v
                    this.params.geometryRotationDeg = v
                    this.onSliderModeChange(mode)
                })
                .margin(bottom: 8)

            Row {
                Button("旋转 90° (${this.quarterTurns * 90}°)")
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(12)
                    .height(30)
                    .padding(left: 12, right: 12)
                    .onClick({ _ =>
                        triggerHapticTick(10)
                        this.recordUndoPoint()
                        this.quarterTurns = (this.quarterTurns + 1) % 4
                        this.params.geometryQuarterTurns = this.quarterTurns
                        this.triggerRender(true)
                    })

                Button(if (this.flipH) { "水平镜像 · 开" } else { "水平镜像" })
                    .fontSize(11)
                    .fontColor(Color(if (this.flipH) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                    .backgroundColor(Color(if (this.flipH) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                    .borderRadius(12)
                    .height(30)
                    .padding(left: 12, right: 12)
                    .margin(left: 8)
                    .onClick({ _ =>
                        triggerHapticTick(10)
                        this.recordUndoPoint()
                        this.flipH = !this.flipH
                        this.params.geometryFlipH = this.flipH
                        this.triggerRender(true)
                    })
            }
            .margin(bottom: 14)

            // 90s Quartz Date Back (Real red-layer emulsion exposure!)
            Row {
                Column {
                    Text("90 年代石英日期后背 (Quartz Date Back)")
                        .fontSize(12)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    Text("自动读取 EXIF 拍摄日期 · 物理曝光至胶片红层: ${this.dateImprintText}")
                        .fontSize(9)
                        .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                }
                .alignItems(HorizontalAlign.Start)
                Toggle(ToggleType.Switch, isOn: this.dateImprintActive)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        triggerHapticTick(10)
                        this.recordUndoPoint()
                        this.dateImprintActive = isOn
                        this.params.dateImprintActive = isOn
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .alignItems(VerticalAlign.Center)
            .margin(bottom: 8)

            if (this.dateImprintActive) {
                Row {
                    ForEach(["lcd", "dots"], itemGenerator: { st: String, _: Int64 =>
                        Button(if (st == "lcd") { "七段管 LCD" } else { "点阵 LED" })
                            .fontSize(10)
                            .fontColor(Color(if (this.dateImprintStyle == st) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            .backgroundColor(Color(if (this.dateImprintStyle == st) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                            .borderRadius(10)
                            .height(26)
                            .padding(left: 10, right: 10)
                            .margin(right: 6)
                            .onClick({ _ =>
                                triggerHapticTick(6)
                                this.dateImprintStyle = st
                                this.params.dateImprintStyle = st
                                this.triggerRender(true)
                            })
                    }, keyGenerator: { st: String, _: Int64 => st })

                    ForEach(["br", "bl", "tr", "tl"], itemGenerator: { cn: String, _: Int64 =>
                        Button(if (cn == "br") { "右下" } else if (cn == "bl") { "左下" } else if (cn == "tr") { "右上" } else { "左上" })
                            .fontSize(10)
                            .fontColor(Color(if (this.dateImprintCorner == cn) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            .backgroundColor(Color(if (this.dateImprintCorner == cn) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                            .borderRadius(10)
                            .height(26)
                            .padding(left: 8, right: 8)
                            .margin(right: 4)
                            .onClick({ _ =>
                                triggerHapticTick(6)
                                this.dateImprintCorner = cn
                                this.params.dateImprintCorner = cn
                                this.triggerRender(true)
                            })
                    }, keyGenerator: { cn: String, _: Int64 => cn })
                }
                .margin(bottom: 12)
            }

            // Film Border Overscan & Sprocket Holes
            Row {
                Text("胶片齿孔片基边框 (Overscan Border)")
                    .fontSize(12)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Toggle(ToggleType.Switch, isOn: this.overscanActive)
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ isOn: Bool =>
                        triggerHapticTick(10)
                        this.recordUndoPoint()
                        this.overscanActive = isOn
                        this.params.overscanActive = isOn
                        if (isOn) {
                            this.params.applyOverscanGateCrop(this.overscanFormat, this.currentSourceWidth, this.currentSourceHeight)
                            this.cropPreset = this.overscanFormat
                        }
                        this.triggerRender(true)
                    })
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .margin(bottom: 8)

            if (this.overscanActive) {
                Scroll {
                    Row {
                        ForEach(["135", "135_xpan", "135_sprocket", "135_half", "120_645", "120_6x6", "120_6x7"], itemGenerator: { fmt: String, _: Int64 =>
                            Button(fmt)
                                .fontSize(10)
                                .fontColor(Color(if (this.overscanFormat == fmt) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                .backgroundColor(Color(if (this.overscanFormat == fmt) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                                .borderRadius(10)
                                .height(26)
                                .padding(left: 10, right: 10)
                                .margin(right: 6)
                                .onClick({ _ =>
                                    triggerHapticTick(8)
                                    this.recordUndoPoint()
                                    this.overscanFormat = fmt
                                    this.params.overscanFormat = fmt
                                    this.params.applyOverscanGateCrop(fmt, this.currentSourceWidth, this.currentSourceHeight)
                                    this.cropPreset = fmt
                                    this.triggerRender(true)
                                })
                        }, keyGenerator: { fmt: String, _: Int64 => fmt })
                    }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width(100.percent)
                .margin(bottom: 10)
            }

            // Physical Film Light Leaks (runs spk_leak_frame.comp on Vulkan!)
            Text("暗房漏光效果 (Light Leaks)")
                .fontSize(11)
                .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                .margin(bottom: 6)
            Scroll {
                Row {
                    ForEach(["off", "auto", "band", "wash", "spot"], itemGenerator: { lk: String, _: Int64 =>
                        Button(if (lk == "off") { "关闭" } else if (lk == "auto") { "随机漏光" } else if (lk == "band") { "缝隙光带" } else if (lk == "wash") { "边缘漫光" } else { "红窗光斑" })
                            .fontSize(10)
                            .fontColor(Color(if (this.leakKind == lk) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            .backgroundColor(Color(if (this.leakKind == lk) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                            .borderRadius(10)
                            .height(26)
                            .padding(left: 10, right: 10)
                            .margin(right: 6)
                            .onClick({ _ =>
                                triggerHapticTick(8)
                                this.recordUndoPoint()
                                this.leakKind = lk
                                this.params.leakKind = lk
                                if (lk != "off" && this.overscanLeaks < 0.2) {
                                    this.overscanLeaks = 1.0
                                    this.params.overscanLeaks = 1.0
                                } else if (lk == "off") {
                                    this.overscanLeaks = 0.0
                                    this.params.overscanLeaks = 0.0
                                }
                                this.triggerRender(true)
                            })
                    }, keyGenerator: { lk: String, _: Int64 => lk })
                }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width(100.percent)
            .margin(bottom: 6)

            if (this.leakKind != "off") {
                Row {
                    Text("漏光曝光强度")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    Text(formatFixed2(this.overscanLeaks))
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.overscanLeaks, min: 0.0, max: 3.0, step: 0.1)
                    .trackColor(Color(DarkroomTheme.BG_CARD))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.overscanLeaks = v
                        this.params.overscanLeaks = v
                        this.onSliderModeChange(mode)
                    })
            }
        }
        .alignItems(HorizontalAlign.Start)
        .width(100.percent)
    }

    @Builder
    func buildRecipesAndExportTab() {
        Column {
            // 1. Multi-Photo Film Roll Card
            Column {
                Row {
                    Text("胶卷卷轴 (${this.rollTitles.size} 帧)")
                        .fontSize(12)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    Row {
                        Button("导入 RAW")
                            .fontSize(10)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(Color(DarkroomTheme.BG_ROOT))
                            .backgroundColor(Color(DarkroomTheme.SUCCESS))
                            .borderRadius(10)
                            .height(24)
                            .padding(left: 8, right: 8)
                            .onClick({ _ => this.pickRawPhoto() })
                        Button("批量入卷")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.BG_ROOT))
                            .backgroundColor(Color(DarkroomTheme.ACCENT))
                            .borderRadius(10)
                            .height(24)
                            .padding(left: 8, right: 8)
                            .margin(left: 5)
                            .onClick({ _ => this.importBatchRoll() })
                        Button("同步整卷")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                            .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                            .borderRadius(10)
                            .height(24)
                            .padding(left: 8, right: 8)
                            .margin(left: 5)
                            .onClick({ _ => this.syncRecipeToEntireRoll() })
                    }
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(VerticalAlign.Center)
                .margin(bottom: 8)

                Scroll {
                    Row {
                        ForEach(this.rollTitles, itemGenerator: { title: String, idx: Int64 =>
                            Button(title)
                                .fontSize(11)
                                .fontColor(Color(if (this.activeRollIndex == idx) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                .backgroundColor(Color(if (this.activeRollIndex == idx) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                                .borderRadius(10)
                                .height(28)
                                .padding(left: 10, right: 10)
                                .margin(right: 6)
                                .onClick({ _ => this.switchRollFrame(idx) })
                        }, keyGenerator: { title: String, idx: Int64 => "${idx}_${title}" })
                    }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width(100.percent)
            }
            .width(100.percent)
            .padding(11)
            .backgroundColor(Color(DarkroomTheme.BG_CARD))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
            .margin(bottom: 10)

            // 2. Darkroom Film Recipes + HarmonyOS Distributed KV Sync & Knock-to-Share Card
            Column {
                Row {
                    Column {
                        Text("暗房配方 · 分布式 & 碰一碰递胶卷")
                            .fontSize(12)
                            .fontWeight(FontWeight.Bold)
                            .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                        Text(this.distributedSyncStatus)
                            .fontSize(9)
                            .fontColor(Color(if (this.distributedOnline) { DarkroomTheme.SUCCESS } else { DarkroomTheme.TEXT_MUTED }))
                            .margin(top: 2)
                        Text(this.knockShareStatus)
                            .fontSize(9)
                            .fontColor(Color(if (this.knockShareReady) { DarkroomTheme.ACCENT } else { DarkroomTheme.TEXT_MUTED }))
                            .margin(top: 1)
                    }
                    .alignItems(HorizontalAlign.Start)

                    Row {
                        Button("递胶卷")
                            .fontSize(10)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(Color(DarkroomTheme.BG_ROOT))
                            .backgroundColor(Color(DarkroomTheme.ACCENT))
                            .borderRadius(12)
                            .height(26)
                            .padding(left: 9, right: 9)
                            .onClick({ _ => this.shareCurrentFilmCanister() })

                        Button("+ 保存")
                            .fontSize(10)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(Color(DarkroomTheme.BG_ROOT))
                            .backgroundColor(Color(DarkroomTheme.SUCCESS))
                            .borderRadius(12)
                            .height(26)
                            .padding(left: 9, right: 9)
                            .margin(left: 5)
                            .onClick({ _ => this.saveCurrentAsCustomRecipe() })
                    }
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(VerticalAlign.Center)
                .margin(bottom: 8)

                Scroll {
                    Row {
                        ForEach(this.allRecipes, itemGenerator: { rec: FilmRecipe, _: Int64 =>
                            Row {
                                Column {}
                                    .width(4)
                                    .height(100.percent)
                                    .backgroundColor(Color(rec.accentColor))
                                    .borderRadius(2)
                                Column {
                                    Text(rec.name)
                                        .fontSize(11)
                                        .fontWeight(FontWeight.Medium)
                                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                                        .maxLines(1)
                                    Text(if (rec.isSynced) { "鸿蒙跨端 · ${rec.subtitle}" } else { rec.subtitle })
                                        .fontSize(9)
                                        .fontColor(Color(if (rec.isSynced) { DarkroomTheme.SUCCESS } else { DarkroomTheme.TEXT_MUTED }))
                                        .maxLines(1)
                                        .margin(top: 3)
                                }
                                .padding(left: 7, right: 8, top: 6, bottom: 6)
                                .alignItems(HorizontalAlign.Start)
                            }
                            .height(50)
                            .margin(right: 8)
                            .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                            .borderRadius(9)
                            .clip(true)
                            .onClick({ _ => this.applyRecipe(rec) })
                        }, keyGenerator: { rec: FilmRecipe, _: Int64 => rec.id })
                    }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width(100.percent)
            }
            .width(100.percent)
            .padding(11)
            .backgroundColor(Color(DarkroomTheme.BG_CARD))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
            .margin(bottom: 10)

            // 3. Export Settings & End-to-End Color Management Card
            Column {
                Text("全分辨率暗房导出与色彩管理")
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .margin(bottom: 6)

                Text("当前链路: ${this.currentInputColorSpace}${if (this.currentInputIsLinear) { " (线性 16-bit)" } else { "" }} → ${if (this.outputDisplayP3) { "Display P3 (广色域 ICC)" } else { "sRGB (标准 ICC)" }}")
                    .fontSize(10)
                    .fontColor(Color(if (this.outputDisplayP3) { DarkroomTheme.SUCCESS } else { DarkroomTheme.TEXT_SECONDARY }))
                    .margin(bottom: 8)

                Row {
                    Button("Display P3 广色域")
                        .fontSize(11)
                        .fontColor(Color(if (this.outputDisplayP3) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                        .backgroundColor(Color(if (this.outputDisplayP3) { DarkroomTheme.SUCCESS } else { DarkroomTheme.BG_PANEL }))
                        .borderRadius(12)
                        .height(28)
                        .padding(left: 11, right: 11)
                        .onClick({ _ => this.setOutputColorSpace(true) })

                    Button("sRGB 标准色域")
                        .fontSize(11)
                        .fontColor(Color(if (!this.outputDisplayP3) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                        .backgroundColor(Color(if (!this.outputDisplayP3) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                        .borderRadius(12)
                        .height(28)
                        .padding(left: 11, right: 11)
                        .margin(left: 8)
                        .onClick({ _ => this.setOutputColorSpace(false) })
                }
                .margin(bottom: 8)

                Row {
                    Button("JPEG (体积小)")
                        .fontSize(11)
                        .fontColor(Color(if (!this.exportIsPng) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                        .backgroundColor(Color(if (!this.exportIsPng) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                        .borderRadius(12)
                        .height(28)
                        .padding(left: 12, right: 12)
                        .onClick({ _ => this.exportIsPng = false })

                    Button("PNG (无损)")
                        .fontSize(11)
                        .fontColor(Color(if (this.exportIsPng) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                        .backgroundColor(Color(if (this.exportIsPng) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                        .borderRadius(12)
                        .height(28)
                        .padding(left: 12, right: 12)
                        .margin(left: 8)
                        .onClick({ _ => this.exportIsPng = true })
                }
                .margin(bottom: 8)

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
                        .margin(bottom: 6)

                    Row {
                        Text("写入胶片配方 EXIF 签名 (去定位 · 按导出时间置顶相册)")
                            .fontSize(11)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                        Toggle(ToggleType.Switch, isOn: this.exportKeepExif)
                            .selectedColor(Color(DarkroomTheme.ACCENT))
                            .onChange({ isOn: Bool =>
                                this.exportKeepExif = isOn
                                this.params.exportKeepExif = isOn
                            })
                    }
                    .width(100.percent)
                    .justifyContent(FlexAlign.SpaceBetween)
                    .alignItems(VerticalAlign.Center)
                    .margin(bottom: 8)
                }

                Button(if (this.isExporting) { "正在全分辨率渲染并保存..." } else { "导出全分辨率成品至系统相册" })
                    .width(100.percent)
                    .height(38)
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color(DarkroomTheme.BG_ROOT))
                    .backgroundColor(Color(DarkroomTheme.ACCENT))
                    .borderRadius(10)
                    .onClick({ _ => this.exportFullToGallery() })
            }
            .width(100.percent)
            .padding(11)
            .backgroundColor(Color(DarkroomTheme.BG_CARD))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
            .margin(bottom: 10)

            // 4. Vulkan & Engine Diagnostics Card
            Column {
                Text("Vulkan GPU 与引擎诊断")
                    .fontSize(12)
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
                        .margin(bottom: 3)
                }

                if (!this.librawInfoText.isEmpty()) {
                    Text("RAW 解码: ${this.librawInfoText} · 窗口广色域=${if (this.wideGamutActive) { "Display P3" } else { "sRGB" }}")
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                        .margin(bottom: 8)
                }

                Row {
                    Button(if (this.isRunningSmokeTest) { "自检中..." } else { "运行 Vulkan 自检" })
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                        .borderRadius(10)
                        .height(28)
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
                        .height(28)
                        .padding(left: 10, right: 10)
                        .margin(left: 8)
                        .onClick({ _ =>
                            let freed = this.scheduler.trimGpuMemory()
                            this.showToast("已释放 GPU 缓冲池 ${freed / (1024 * 1024)} MiB")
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
            .padding(11)
            .backgroundColor(Color(DarkroomTheme.BG_CARD))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
            .margin(bottom: 10)

            // 5. Open Source License Compliance Card
            Column {
                Row {
                    Text("开源许可声明 (GPL-3.0 / CC BY-SA 4.0 / LGPL-2.1)")
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    Button(if (this.showLicenseText) { "收起" } else { "查看" })
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                        .borderRadius(10)
                        .height(24)
                        .padding(left: 10, right: 10)
                        .onClick({ _ =>
                            this.showLicenseText = !this.showLicenseText
                            if (this.showLicenseText && this.licensePreview.isEmpty()) {
                                let resDir = this.scheduler.getResourcesDir()
                                let gpl = ResourceSync.readLicenseText(resDir, "LICENSE")
                                let cc = ResourceSync.readLicenseText(resDir, "SPEKTRAFILM_LICENSE.txt")
                                let lr = ResourceSync.readLicenseText(resDir, "LIBRAW_COPYRIGHT")
                                let gplHead = if (gpl.size > 800) { gpl[0..800] + "\n..." } else { gpl }
                                let ccHead = if (cc.size > 600) { cc[0..600] + "\n..." } else { cc }
                                let lrHead = if (lr.size > 600) { lr[0..600] + "\n..." } else { lr }
                                this.licensePreview = "【SpektraLab Engine — GPL-3.0-or-later】\n${gplHead}\n\n【Spektrafilm Profiles — CC BY-SA 4.0】\n${ccHead}\n\n【LibRaw 0.22.2 — LGPL-2.1】\n${lrHead}"
                            }
                        })
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(VerticalAlign.Center)

                Text("基于上游 JamesQiu2005/SpektraLab (GPL-3.0-or-later)、Andrea Volpato spektrafilm 光谱数据 (CC BY-SA 4.0) 与 LibRaw 0.22.2 (LGPL-2.1)。")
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
            .padding(11)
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
            buildTabHeader()

            // Smooth horizontal sliding Swiper synced with the gliding amber tab pill!
            Swiper(controller: this.tabSwiperController) {
                Scroll {
                    Column {
                        buildFilmTab()
                    }
                    .padding(left: 14, right: 14, top: 10, bottom: this.bottomInsetVp + 18.0)
                    .width(100.percent)
                }
                .scrollable(ScrollDirection.Vertical)
                .scrollBar(BarState.Auto)
                .width(100.percent)
                .height(100.percent)

                Scroll {
                    Column {
                        buildDevelopTab()
                    }
                    .padding(left: 14, right: 14, top: 10, bottom: this.bottomInsetVp + 18.0)
                    .width(100.percent)
                }
                .scrollable(ScrollDirection.Vertical)
                .scrollBar(BarState.Auto)
                .width(100.percent)
                .height(100.percent)

                Scroll {
                    Column {
                        buildPrintTab()
                    }
                    .padding(left: 14, right: 14, top: 10, bottom: this.bottomInsetVp + 18.0)
                    .width(100.percent)
                }
                .scrollable(ScrollDirection.Vertical)
                .scrollBar(BarState.Auto)
                .width(100.percent)
                .height(100.percent)

                Scroll {
                    Column {
                        buildGeometryAndBorderTab()
                    }
                    .padding(left: 14, right: 14, top: 10, bottom: this.bottomInsetVp + 18.0)
                    .width(100.percent)
                }
                .scrollable(ScrollDirection.Vertical)
                .scrollBar(BarState.Auto)
                .width(100.percent)
                .height(100.percent)

                Scroll {
                    Column {
                        buildRecipesAndExportTab()
                    }
                    .padding(left: 14, right: 14, top: 10, bottom: this.bottomInsetVp + 18.0)
                    .width(100.percent)
                }
                .scrollable(ScrollDirection.Vertical)
                .scrollBar(BarState.Auto)
                .width(100.percent)
                .height(100.percent)
            }
            .index(UInt32(this.activeTab))
            .loop(false)
            .indicator(false)
            .duration(260)
            .curve(Curve.FastOutSlowIn)
            .cachedCount(2)
            .onChange({ idx: Int32 =>
                let nextIdx = Int64(idx)
                if (this.activeTab != nextIdx) {
                    triggerHapticTick(6)
                    this.activeTab = nextIdx
                }
            })
            .layoutWeight(1)
            .width(100.percent)
        }
        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
    }

    @Builder
    func buildRangefinderCameraOverlay() {
        Column {
            // Rangefinder Top HUD Bar
            Row {
                Button("返回暗房")
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(14)
                    .height(30)
                    .padding(left: 11, right: 11)
                    .onClick({ _ => this.closeRangefinderCamera() })

                Column {
                    Text("${this.filmStockName}")
                        .fontSize(12)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                    Text(if (this.lightMeterActive) { "${this.meterLuxText} · ${this.meterEvText}" } else { this.cameraStatusText })
                        .fontSize(9)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                        .margin(top: 1)
                }
                .alignItems(HorizontalAlign.Center)

                Button(if (this.cameraFrontMode) { "后摄" } else { "前摄" })
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(14)
                    .height(30)
                    .padding(left: 11, right: 11)
                    .onClick({ _ => this.openRangefinderCamera(front: !this.cameraFrontMode) })
            }
            .width(100.percent)
            .padding(left: 14, right: 14, top: this.topInsetVp + 8.0, bottom: 10.0)
            .justifyContent(FlexAlign.SpaceBetween)
            .alignItems(VerticalAlign.Center)

            // Live Film LUT Viewfinder Viewport with Rangefinder Framelines
            Stack(alignContent: Alignment.Center) {
                if (this.hasCameraPreview) {
                    if (let Some(camPm) <- this.cameraPreviewPixelMap) {
                        Image(camPm)
                            .width(100.percent)
                            .height(100.percent)
                            .objectFit(ImageFit.Cover)
                    }
                } else {
                    Column {
                        LoadingProgress()
                            .width(34)
                            .height(34)
                            .color(Color(DarkroomTheme.ACCENT))
                        Text(this.cameraStatusText)
                            .fontSize(12)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                            .margin(top: 10)
                    }
                    .alignItems(HorizontalAlign.Center)
                }

                // Subtle Rangefinder Center Focus Patch & Meter Readout
                Column {
                    Row {
                        Text("35mm RANGEFINDER · LIVE FILM LUT")
                            .fontSize(9)
                            .fontWeight(FontWeight.Bold)
                            .fontColor(Color(DarkroomTheme.ACCENT))
                            .padding(left: 8, right: 8, top: 3, bottom: 3)
                            .backgroundColor(Color(0x9907080A))
                            .borderRadius(8)
                    }
                    .width(100.percent)
                    .justifyContent(FlexAlign.Center)
                    .padding(top: 10)

                    Column {}
                        .width(42)
                        .height(28)
                        .borderWidth(1)
                        .borderColor(Color(0x88E59A3C))
                        .borderRadius(2)

                    Row {
                        Text(if (this.lightMeterActive) { this.meterShutterText } else { "测光就绪 · 实拍直出 81 波长物理暗房" })
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                            .padding(left: 9, right: 9, top: 3, bottom: 3)
                            .backgroundColor(Color(0x9907080A))
                            .borderRadius(8)
                    }
                    .width(100.percent)
                    .justifyContent(FlexAlign.Center)
                    .padding(bottom: 10)
                }
                .width(100.percent)
                .height(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(HorizontalAlign.Center)

                if (this.cameraShutterFlash) {
                    Column {}
                        .width(100.percent)
                        .height(100.percent)
                        .backgroundColor(Color(0xCCFFFFFF))
                }
            }
            .width(100.percent)
            .layoutWeight(1)
            .backgroundColor(Color(0xFF040507))
            .clip(true)

            // Bottom Mechanical Deck: Quick Film Strip + Zoom + Shutter + XMAGE Pro
            Column {
                Scroll {
                    Row {
                        ForEach(
                            ["kodak_portra_400", "kodak_gold_200", "cinestill_800t", "fujifilm_pro_400h", "fujifilm_velvia_50", "kodak_trix_400"],
                            itemGenerator: { sid: String, _: Int64 =>
                                Button(match (StockCatalog.findFilm(sid)) {
                                    case Some(s) => s.displayName
                                    case None => sid
                                })
                                    .fontSize(10)
                                    .fontColor(Color(if (this.filmStockId == sid) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                    .backgroundColor(Color(if (this.filmStockId == sid) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_CARD }))
                                    .borderRadius(12)
                                    .height(28)
                                    .padding(left: 10, right: 10)
                                    .margin(right: 6)
                                    .onClick({ _ => this.selectCameraFilm(sid) })
                            },
                            keyGenerator: { sid: String, _: Int64 => sid }
                        )
                    }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width(100.percent)
                .margin(bottom: 14)

                Row {
                    Button("${formatFixed1(this.cameraZoomRatio)}×")
                        .fontSize(12)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                        .backgroundColor(Color(DarkroomTheme.BG_CARD))
                        .borderRadius(20)
                        .width(56)
                        .height(40)
                        .onClick({ _ => this.toggleCameraZoom() })

                    // Mechanical Film Camera Shutter Release
                    Column {
                        Column {}
                            .width(54)
                            .height(54)
                            .borderRadius(27)
                            .backgroundColor(Color(DarkroomTheme.ACCENT))
                    }
                    .width(68)
                    .height(68)
                    .borderRadius(34)
                    .borderWidth(3)
                    .borderColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .justifyContent(FlexAlign.Center)
                    .alignItems(HorizontalAlign.Center)
                    .onClick({ _ => this.triggerRangefinderShutter() })

                    Button("XMAGE")
                        .fontSize(11)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(DarkroomTheme.BG_ROOT))
                        .backgroundColor(Color(DarkroomTheme.SUCCESS))
                        .borderRadius(20)
                        .height(40)
                        .padding(left: 12, right: 12)
                        .onClick({ _ => this.captureWithXmageDirect() })
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceEvenly)
                .alignItems(VerticalAlign.Center)
            }
            .width(100.percent)
            .padding(left: 14, right: 14, top: 12.0, bottom: this.bottomInsetVp + 18.0)
            .backgroundColor(Color(DarkroomTheme.BG_PANEL))
        }
        .width(100.percent)
        .height(100.percent)
        .backgroundColor(Color(DarkroomTheme.BG_ROOT))
    }

    func build() {
        Stack(alignContent: Alignment.TopStart) {
            Column {
                if (!this.immersiveMode) {
                    buildTopBar()
                }

                if (this.isWideLayout) {
                    Row {
                        Column {
                            buildCanvasPane()
                        }
                        .layoutWeight(1)
                        .height(100.percent)

                        if (!this.immersiveMode) {
                            Column {
                                buildControlDeck()
                            }
                            .width(380)
                            .height(100.percent)
                        }
                    }
                    .layoutWeight(1)
                    .width(100.percent)
                } else {
                    Column {
                        Column {
                            buildCanvasPane()
                        }
                        .layoutWeight(1)
                        .width(100.percent)

                        if (!this.immersiveMode) {
                            Column {
                                buildControlDeck()
                            }
                            .height(47.percent)
                            .width(100.percent)
                        }
                    }
                    .layoutWeight(1)
                    .width(100.percent)
                }
            }
            .width(100.percent)
            .height(100.percent)
            .backgroundColor(Color(DarkroomTheme.BG_ROOT))

            if (this.cameraModalOpen) {
                buildRangefinderCameraOverlay()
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
