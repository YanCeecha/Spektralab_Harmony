package ohos_app_cangjie_entry

import std.collection.ArrayList
import std.collection.HashMap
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
import ohos_app_cangjie_entry.core.ContinuationSnapshot
import ohos_app_cangjie_entry.core.DarkroomLiveCapsule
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
import ohos_app_cangjie_entry.core.LumenCatalog
import ohos_app_cangjie_entry.core.LumenPresetOption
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
import ohos_app_cangjie_entry.ffi.composeContactSheetJpeg
import ohos_app_cangjie_entry.ffi.composeGalleryFrameJpeg
import ohos_app_cangjie_entry.ffi.decodePathToRgba8
import ohos_app_cangjie_entry.ffi.getLibRawVersion
import ohos_app_cangjie_entry.ffi.getLumenVersion
import ohos_app_cangjie_entry.ffi.renderFilmThumbRgba8
import ohos_app_cangjie_entry.ffi.renderLumenThumbRgba8
import ohos_app_cangjie_entry.ffi.triggerHapticTick

@Entry
@Component
class EntryView {
    private let scheduler: RenderScheduler = RenderScheduler()
    private let history: HistoryStack = HistoryStack()
    private let distributedSync: DistributedRecipeSync = DistributedRecipeSync()
    private let lightMeter: HardwareLightMeter = HardwareLightMeter()
    private let shareBridge: FilmShareBridge = FilmShareBridge()
    private let liveCapsule: DarkroomLiveCapsule = DarkroomLiveCapsule()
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
    private var touchSurfOffsetX: Float64 = 10.0
    private var touchSurfOffsetY: Float64 = 68.0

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

    // Phase 2.1-B: Clean-Room Linear Pre-Emulsion Physical Dodge & Burn
    @State var localExpActive: Bool = false
    @State var localSkyEv: Float64 = 0.0
    @State var localSkyHorizon: Float64 = 0.48
    @State var localSubjectEv: Float64 = 0.0
    @State var brushModeActive: Bool = false
    @State var brushToolIsBurn: Bool = false
    @State var brushRadiusNorm: Float64 = 0.14
    @State var brushStrengthEv: Float64 = 0.65
    @State var brushStampCount: Int64 = 0
    @State var brushCursorVisible: Bool = false
    @State var brushCursorX: Float64 = 0.0
    @State var brushCursorY: Float64 = 0.0
    private var brushStamps: ArrayList<Float32> = ArrayList<Float32>()
    private var lastBrushNormX: Float64 = -10.0
    private var lastBrushNormY: Float64 = -10.0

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
    @State var liveCapsuleStatus: String = "正在检测鸿蒙实况窗通道..."
    @State var continuationStatus: String = "跨端暗房接续已就绪 (onContinue)"
    @State var rollTitles: Array<String> = ["示例 #01"]
    @State var activeRollIndex: Int64 = 0
    @State var customRecipeCounter: Int64 = 1

    // Pure-Cangjie Dual-Track Film Rangefinder Camera & About Modal state
    private let aboutSwiperController: SwiperController = SwiperController()
    @State var aboutModalOpen: Bool = false
    @State var aboutPageIndex: Int64 = 0
    @State var aboutOrbUris: Array<String> = []
    @State var iconUris: Array<String> = []
    @State var mascotFloatUp: Bool = false
    @State var mascotBlink: Bool = false
    @State var mascotOrbitDeg: Float32 = 0.0
    private let aboutAnimEpoch = AtomicInt64(0)
    @State var cameraModalOpen: Bool = false
    @State var cameraPreviewPixelMap: Option<PixelMap> = Option<PixelMap>.None
    private var prevCameraPreviewPm: Option<PixelMap> = Option<PixelMap>.None
    @State var hasCameraPreview: Bool = false
    @State var cameraStatusText: String = "正在启动纯仓颉旁轴胶片相机..."
    @State var cameraZoomRatio: Float64 = 1.0
    @State var cameraFrontMode: Bool = false
    @State var cameraShutterFlash: Bool = false
    @State var cameraFramelineMode: Int64 = 0 // 0=35mm, 1=50mm, 2=XPAN 65:24

    // Mechanical Ruler Dial gesture tracking (non-reactive for zero-overhead 120Hz drags)
    private var dialDragStartX: Float64 = 0.0
    private var dialDragStartVal: Float64 = 0.0
    private var dialLastDetent: Int64 = 0
    private var dialActiveId: String = ""

    // Export & Diagnostics state
    @State var exportFormatMode: Int64 = 0 // 0=JPEG, 1=PNG, 2=16-bit TIFF Archive
    @State var exportGalleryFrameMode: Int64 = 0 // 0=None, 1=White Gallery Mat, 2=Darkroom Obsidian Mat
    @State var exportQuality: Float64 = 96.0
    @State var exportKeepExif: Bool = true
    @State var exportProgressPct: Float64 = 0.0
    @State var exportStageText: String = ""
    @State var filmSearchQuery: String = ""
    @State var favoriteFilmIds: Array<String> = []
    @State var totalFilmStockCount: Int64 = 34
    @State var filmThumbGen: Int64 = 0
    private var filmThumbs: HashMap<Int32, PixelMap> = HashMap<Int32, PixelMap>()

    // V3.5 Clean-Room Self-Developed LumenOptics Engine Lab state (Default Flagship Engine!)
    @State var useLumenV3: Bool = true
    @State var lumenPresetId: String = "celadon_mist"
    @State var lumenPresetName: String = "东方青瓷 · 烟雨"
    @State var lumenCategory: String = "全部"
    @State var lumenSearchQuery: String = ""
    @State var lumenPresets: Array<LumenPresetOption> = []
    @State var lumenVersionText: String = ""
    @State var lumenBenchOutput: String = ""
    @State var isRunningLumenBench: Bool = false
    @State var lumenThumbGen: Int64 = 0
    private var lumenThumbs: HashMap<String, PixelMap> = HashMap<String, PixelMap>()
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
        probeLiveCapsuleAndRegisterContinuation()
        bootstrapEngine()
    }

    public func aboutToDisappear(): Unit {
        lightMeter.stop()
        shareBridge.disarmKnockToShare()
        rangefinderCamera.stop()
        releasePixelMap(cameraPreviewPixelMap)
        releasePixelMap(prevCameraPreviewPm)
        cameraPreviewPixelMap = Option<PixelMap>.None
        prevCameraPreviewPm = Option<PixelMap>.None
        AppContextHolder.setIncomingPhotoListener(Option<(String) -> Unit>.None)
        AppContextHolder.setQuickActionListener(Option<(String, String) -> Unit>.None)
        AppContextHolder.setContinuationProvider(Option<() -> ContinuationSnapshot>.None)
        releasePixelMap(renderedPixelMap)
        releasePixelMap(originalPixelMap)
        renderedPixelMap = Option<PixelMap>.None
        originalPixelMap = Option<PixelMap>.None
        for ((_, tpm) in filmThumbs) {
            try { tpm.release() } catch (_: Exception) {}
        }
        filmThumbs.clear()
        for ((_, lpm) in lumenThumbs) {
            try { lpm.release() } catch (_: Exception) {}
        }
        lumenThumbs.clear()
        scheduler.shutdown()
    }

    private func probeLiveCapsuleAndRegisterContinuation(): Unit {
        this.liveCapsule.probeCapabilities({ status: String =>
            launch {
                this.liveCapsuleStatus = status
            }
        })
        AppContextHolder.setContinuationProvider(Some({ =>
            let isDemo = if (this.activeRollIndex >= 0 && this.activeRollIndex < this.photoRoll.size) {
                this.photoRoll[this.activeRollIndex].isDemo
            } else {
                true
            }
            let srcUri = if (this.activeRollIndex >= 0 && this.activeRollIndex < this.photoRoll.size) {
                this.photoRoll[this.activeRollIndex].uri
            } else {
                ""
            }
            return ContinuationSnapshot(
                this.params.serializeRecipe(),
                this.activeTab,
                this.localSkyEv,
                this.localSkyHorizon,
                this.localSubjectEv,
                srcUri,
                isDemo
            )
        }))
    }

    private func saveContinuationSnapshotManual(): Unit {
        triggerHapticTick(10)
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                spawn {
                    let (ok, info) = AppContextHolder.saveContinuationSnapshot(ctx)
                    launch {
                        if (ok) {
                            this.continuationStatus = "已写入分布式接续快照 · MatePad / PC 可直接流转"
                            this.showToast("跨端暗房快照已保存至 distributedfiles")
                        } else {
                            this.continuationStatus = "保存接续快照失败: ${info}"
                            this.showToast("接续快照保存失败: ${info}")
                        }
                    }
                }
            case None => ()
        }
    }

    private func restoreFromDistributedContinuation(): Unit {
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                spawn {
                    let snapOpt = AppContextHolder.loadContinuationSnapshot(ctx)
                    launch {
                        match (snapOpt) {
                            case Some(snap) =>
                                triggerHapticTick(14)
                                let restored = FilmParams.deserializeRecipe(snap.recipeText)
                                restored.inputColorSpace = this.params.inputColorSpace
                                restored.inputCctfDecoding = this.params.inputCctfDecoding
                                restored.outputColorSpace = this.params.outputColorSpace
                                this.params = restored
                                this.syncUiStateFromParams()
                                this.activeTab = snap.activeTab
                                this.localSkyEv = snap.localSkyEv
                                this.localSkyHorizon = snap.localSkyHorizon
                                this.localSubjectEv = snap.localSubjectEv
                                this.continuationStatus = "已从鸿蒙分布式快照无缝接续暗房"
                                if (!snap.isDemo && !snap.sourceUri.isEmpty()) {
                                    this.addAndOpenGalleryUri(snap.sourceUri)
                                } else {
                                    this.loadDemoSample()
                                }
                                this.showToast("已从鸿蒙设备无缝接续物理暗房")
                            case None =>
                                this.showToast("未找到分布式接续快照，请先保存或从另一设备发起流转")
                        }
                    }
                }
            case None => ()
        }
    }

    private func handleQuickAction(action: String, arg: String): Unit {
        if (action == "continue_restore") {
            this.restoreFromDistributedContinuation()
        } else if (action == "camera") {
            this.openRangefinderCamera(front: false)
        } else if (action == "import_raw") {
            this.pickRawPhoto()
        } else if (action == "film") {
            let targetId = if (arg.isEmpty()) { "kodak_portra_400" } else { arg }
            match (StockCatalog.findFilm(targetId)) {
                case Some(s) =>
                    this.selectFilmStock(s)
                    this.showToast("快捷直达 · 已装入 ${s.displayName}")
                case None => ()
            }
        }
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

                // Load local & HarmonyOS Distributed KV recipes + favorite films in background
                spawn {
                    let savedFavs = DarkroomStore.loadFavoriteFilms(ctx)
                    let localCustom = DarkroomStore.loadCustomRecipesLocal(ctx)
                    let okKv = this.distributedSync.initialize(ctx)
                    let synced = if (okKv) { this.distributedSync.loadAllSyncedRecipes() } else { Array<FilmRecipe>() }
                    let merged = this.mergeRecipes(localCustom, synced)
                    let statusStr = this.distributedSync.statusSummary
                    launch {
                        this.favoriteFilmIds = savedFavs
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
                    // Extract 4 studio-grade HDC crystal aurora SVG mascots + 8 vector darkroom icons
                    let orbUris = ResourceSync.ensureAboutOrbUris(ctx)
                    let darkIcons = ResourceSync.ensureDarkroomIconUris(ctx)
                    launch {
                        this.aboutOrbUris = orbUris
                        this.iconUris = darkIcons
                    }
                    // Build calibrated filmstrip canister thumbnails immediately from bundled hero photograph (DSC08599)
                    let lPresets = LumenCatalog.loadPresets()
                    let lVer = getLumenVersion()
                    launch {
                        this.lumenPresets = lPresets
                        this.lumenVersionText = lVer
                    }
                    match (ResourceSync.ensureFilmstripHeroPath(ctx)) {
                        case Some(heroPath) =>
                            let (heroRgba, hw, hh) = decodePathToRgba8(heroPath, UInt32(640))
                            if (heroRgba.size > 0 && hw > 0 && hh > 0) {
                                this.rebuildFilmstripThumbsAsync(heroRgba, hw, hh, true)
                                this.rebuildLumenThumbsAsync(heroRgba, hw, hh, lPresets)
                            }
                        case None => ()
                    }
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
                        let filmCount = Int64(StockCatalog.getFilmStocks().size)
                        launch {
                            this.totalFilmStockCount = filmCount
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
                                AppContextHolder.setQuickActionListener(Some({ act: String, arg: String =>
                                    launch {
                                        this.handleQuickAction(act, arg)
                                    }
                                }))
                                match (AppContextHolder.consumePendingQuickAction()) {
                                    case Some((act, arg)) =>
                                        if (act == "continue_restore") {
                                            this.restoreFromDistributedContinuation()
                                        } else {
                                            this.loadDemoSample()
                                            this.handleQuickAction(act, arg)
                                        }
                                    case None =>
                                        match (AppContextHolder.consumePendingIncomingPhotoUri()) {
                                            case Some(uri) =>
                                                this.addAndOpenGalleryUri(uri)
                                            case None =>
                                                this.loadDemoSample()
                                        }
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

    private func getLumenThumbForPreset(presetId: String): Option<PixelMap> {
        if (this.lumenThumbGen <= 0) {
            return None
        }
        return this.lumenThumbs.get(presetId)
    }

    private func rebuildLumenThumbsAsync(
        srcRgba: Array<UInt8>,
        srcW: UInt32,
        srcH: UInt32,
        presets: Array<LumenPresetOption>
    ): Unit {
        if (srcRgba.size == 0 || srcW == 0 || srcH == 0 || presets.size == 0) {
            return
        }
        spawn {
            let nextMap = HashMap<String, PixelMap>()
            for (preset in presets) {
                let thumbBytes = renderLumenThumbRgba8(srcRgba, srcW, srcH, preset.id, UInt32(192), UInt32(128))
                if (thumbBytes.size > 0) {
                    match (MediaBridge.createDisplayPixelMap(thumbBytes, UInt32(192), UInt32(128), isDisplayP3: true)) {
                        case Some(pm) => nextMap[preset.id] = pm
                        case None => ()
                    }
                }
            }
            launch {
                let oldThumbs = ArrayList<PixelMap>()
                for ((_, pm) in this.lumenThumbs) {
                    oldThumbs.add(pm)
                }
                this.lumenThumbs = nextMap
                this.lumenThumbGen += 1
                if (oldThumbs.size > 0) {
                    spawn {
                        sleep(Duration.millisecond * 200)
                        for (pm in oldThumbs) {
                            try { pm.release() } catch (_: Exception) {}
                        }
                    }
                }
            }
        }
    }

    private func setEngineMode(enableLumenV3: Bool): Unit {
        if (this.useLumenV3 == enableLumenV3) {
            return
        }
        triggerHapticTick(12)
        this.useLumenV3 = enableLumenV3
        if (enableLumenV3) {
            this.showToast("已切换至自研洁净室引擎 LumenOptics V3.0 · ${this.lumenPresetName}")
        } else {
            this.showToast("已切换回经典 81-nm 物理胶片引擎 · ${this.filmStockName}")
        }
        this.triggerRender(true)
    }

    private func selectLumenPreset(preset: LumenPresetOption): Unit {
        triggerHapticTick(10)
        this.lumenPresetId = preset.id
        this.lumenPresetName = preset.name
        this.useLumenV3 = true
        this.showToast("LumenOptics V3 · ${preset.name}")
        this.triggerRender(true)
    }

    private func getFilmThumbForStock(stock: StockOption): Option<PixelMap> {
        // Touch filmThumbGen so ArkUI tracks cache refreshes without resetting Scroll position
        if (this.filmThumbGen <= 0) {
            return None
        }
        let style = StockCatalog.thumbStyleForStock(stock)
        return this.filmThumbs.get(style)
    }

    private func rebuildFilmstripThumbsAsync(srcRgba: Array<UInt8>, srcW: UInt32, srcH: UInt32, isP3: Bool): Unit {
        if (srcRgba.size == 0 || srcW == 0 || srcH == 0) {
            return
        }
        spawn {
            let nextMap = HashMap<Int32, PixelMap>()
            let styles: Array<Int32> = [1, 2, 3, 4, 5, 6, 7, 8]
            for (st in styles) {
                let thumbBytes = renderFilmThumbRgba8(srcRgba, srcW, srcH, st, UInt32(192), UInt32(128))
                if (thumbBytes.size > 0) {
                    match (MediaBridge.createDisplayPixelMap(thumbBytes, UInt32(192), UInt32(128), isDisplayP3: isP3)) {
                        case Some(pm) => nextMap[st] = pm
                        case None => ()
                    }
                }
            }
            launch {
                let oldThumbs = ArrayList<PixelMap>()
                for ((_, pm) in this.filmThumbs) {
                    oldThumbs.add(pm)
                }
                this.filmThumbs = nextMap
                this.filmThumbGen += 1
                if (oldThumbs.size > 0) {
                    spawn {
                        sleep(Duration.millisecond * 200)
                        for (pm in oldThumbs) {
                            try { pm.release() } catch (_: Exception) {}
                        }
                    }
                }
            }
        }
    }

    private func applyOpenedPhoto(res: DecodedPhotoResult, isDemo: Bool): Unit {
        let origPm = if (res.ok) {
            MediaBridge.createDisplayPixelMap(res.origRgba, res.width, res.height, isDisplayP3: res.origIsDisplayP3)
        } else {
            Option<PixelMap>.None
        }
        // Only fall back to opened photo for filmstrip thumbs if bundled hero photo failed to load
        if (res.ok && this.filmThumbGen == 0) {
            this.rebuildFilmstripThumbsAsync(res.origRgba, res.width, res.height, res.origIsDisplayP3)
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
                if (this.useLumenV3) {
                    this.triggerRender(true)
                }
                if (isDemo) {
                    this.showToast(if (this.useLumenV3) { "LumenOptics V3.5 自研 GPU 暗房已就绪" } else { "暗房已就绪 · 内置光谱示例图" })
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

    private func resetLocalExposureState(reapply: Bool): Unit {
        this.localSkyEv = 0.0
        this.localSkyHorizon = 0.48
        this.localSubjectEv = 0.0
        this.brushStamps.clear()
        this.brushStampCount = 0
        this.brushModeActive = false
        this.brushCursorVisible = false
        this.localExpActive = false
        if (reapply) {
            triggerLocalExposureRender()
        }
    }

    private func triggerLocalExposureRender(): Unit {
        let active = (this.localSkyEv > 0.02 || this.localSkyEv < -0.02) ||
            (this.localSubjectEv > 0.02 || this.localSubjectEv < -0.02) ||
            (this.brushStampCount > 0)
        this.localExpActive = active
        if (this.useLumenV3) {
            this.triggerRender(true)
            return
        }
        this.isRendering = true
        this.errorMessage = ""
        let stampsArr = this.brushStamps.toArray()
        let count = UInt32(this.brushStampCount)
        this.scheduler.applyLocalExposureAsync(
            this.params,
            Float32(this.localSkyEv),
            Float32(this.localSkyHorizon),
            Float32(this.localSubjectEv),
            0.5,
            0.5,
            stampsArr,
            count,
            { upd: RenderUpdate => this.handleRenderUpdate(upd) },
            { err: String =>
                launch {
                    this.isRendering = false
                    this.errorMessage = err
                }
            }
        )
    }

    private func applyLocalExpPreset(preset: String): Unit {
        triggerHapticTick(10)
        if (preset == "off") {
            this.resetLocalExposureState(true)
            this.showToast("已关闭物理局部加减光，恢复原始曝光")
        } else if (preset == "sky_gnd") {
            this.localSkyEv = -1.2
            this.localSkyHorizon = 0.48
            this.showToast("天空渐变减光 -1.2 EV (线性光乳剂前压暗)")
            this.triggerLocalExposureRender()
        } else if (preset == "subject_pop") {
            this.localSkyEv = -0.5
            this.localSkyHorizon = 0.44
            this.localSubjectEv = 0.7
            this.showToast("主体聚光 +0.7 EV · 天空微压 -0.5 EV")
            this.triggerLocalExposureRender()
        } else if (preset == "brush") {
            this.brushModeActive = !this.brushModeActive
            if (this.brushModeActive) {
                this.splitWipeMode = false
                this.showBefore = false
                this.resetZoom()
                this.showToast("遮光笔已激活：直接在上方画面涂抹加减光")
            } else {
                this.brushCursorVisible = false
                this.showToast("已退出遮光笔模式")
            }
        }
    }

    private func clearBrushStrokes(): Unit {
        triggerHapticTick(8)
        this.brushStamps.clear()
        this.brushStampCount = 0
        this.showToast("已清除暗房遮光笔触")
        this.triggerLocalExposureRender()
    }

    private func addBrushStampAtCanvasVp(vx: Float64, vy: Float64): Unit {
        if (this.canvasWidthVp <= 10.0 || this.canvasHeightVp <= 10.0 || this.brushStamps.size >= 512) {
            return
        }
        // Account for ImageFit.Contain letterboxing so brush stamps align precisely with image pixels
        let srcW = if (this.currentSourceWidth > 0) { Float64(this.currentSourceWidth) } else { 1280.0 }
        let srcH = if (this.currentSourceHeight > 0) { Float64(this.currentSourceHeight) } else { 800.0 }
        let srcAspect = srcW / srcH
        let boxAspect = this.canvasWidthVp / this.canvasHeightVp
        var imgW = this.canvasWidthVp
        var imgH = this.canvasHeightVp
        var offX = 0.0
        var offY = 0.0
        if (srcAspect > boxAspect) {
            imgH = this.canvasWidthVp / srcAspect
            offY = (this.canvasHeightVp - imgH) * 0.5
        } else {
            imgW = this.canvasHeightVp * srcAspect
            offX = (this.canvasWidthVp - imgW) * 0.5
        }
        // Convert touch coordinates inside the center gesture surface into outer canvas coordinates
        let cx = this.touchSurfOffsetX + vx
        let cy = this.touchSurfOffsetY + vy
        let nx = clampF64((cx - offX) / imgW, 0.0, 1.0)
        let ny = clampF64((cy - offY) / imgH, 0.0, 1.0)
        let dx = nx - this.lastBrushNormX
        let dy = ny - this.lastBrushNormY
        if (dx * dx + dy * dy < 0.0012) {
            return
        }
        this.lastBrushNormX = nx
        this.lastBrushNormY = ny
        let evDelta = if (this.brushToolIsBurn) { -this.brushStrengthEv } else { this.brushStrengthEv }
        this.brushStamps.add(Float32(nx))
        this.brushStamps.add(Float32(ny))
        this.brushStamps.add(Float32(this.brushRadiusNorm))
        this.brushStamps.add(Float32(evDelta))
        this.brushStampCount = Int64(this.brushStamps.size / 4)
        this.localExpActive = true
    }

    private func loadDemoSample(): Unit {
        this.resetLocalExposureState(false)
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
            },
            skipInitialRender: this.useLumenV3
        )
    }

    private func openGalleryUri(uri: String): Unit {
        this.resetLocalExposureState(false)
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
            },
            skipInitialRender: this.useLumenV3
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
                this.hasCameraPreview = false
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
                            let toRelease = this.prevCameraPreviewPm
                            this.prevCameraPreviewPm = this.cameraPreviewPixelMap
                            this.cameraPreviewPixelMap = Some(pm)
                            this.hasCameraPreview = true
                            this.releasePixelMap(toRelease)
                        }
                    },
                    { capturedUri: String =>
                        launch {
                            triggerHapticTick(18)
                            let flLabel = if (this.cameraFramelineMode == 2) {
                                "XPAN 65:24 宽幅底片"
                            } else if (this.cameraFramelineMode == 1) {
                                "50mm 标准画幅底片"
                            } else {
                                "35mm 全幅底片"
                            }
                            this.closeRangefinderCamera()
                            this.showToast("${flLabel}已捕获 · 正在送入光学暗房显影...")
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
        let prevToRelease = this.prevCameraPreviewPm
        this.prevCameraPreviewPm = Option<PixelMap>.None
        // Defer PixelMap release slightly so ArkUI cleanly unmounts Image node first
        spawn {
            sleep(Duration.millisecond * 180)
            launch {
                if (!this.cameraModalOpen) {
                    this.cameraPreviewPixelMap = Option<PixelMap>.None
                }
            }
            this.releasePixelMap(pmToRelease)
            this.releasePixelMap(prevToRelease)
        }
    }

    private func triggerRangefinderShutter(): Unit {
        triggerHapticTick(16)
        this.cameraShutterFlash = true
        this.cameraStatusText = "快门捕获中 · 即将送入物理显影..."
        this.rangefinderCamera.triggerShutter(framelineMode: Int32(this.cameraFramelineMode))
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
                                this.showToast("XMAGE 原画已捕获 · 送入光学暗房显影...")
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
        let badge = if (upd.tier == "lumen_gpu") {
            "LUMEN GPU ⚡"
        } else if (upd.tier == "lumen_cpu" || upd.tier == "lumen_v3") {
            "LUMEN V3 ⚡"
        } else if (upd.tier == "lut") {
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
        if (this.useLumenV3) {
            let stampsArr = this.brushStamps.toArray()
            let stampCnt = UInt32(this.brushStampCount)
            this.scheduler.scheduleLumenRender(
                this.lumenPresetId,
                snapshot,
                Float32(this.localSkyEv),
                Float32(this.localSkyHorizon),
                Float32(this.localSubjectEv),
                stampsArr,
                stampCnt,
                { upd: RenderUpdate => this.handleRenderUpdate(upd) },
                { err: String =>
                    launch {
                        this.isRendering = false
                        this.errorMessage = err
                    }
                }
            )
            return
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

    private func cancelActiveExport(): Unit {
        triggerHapticTick(10)
        this.exportStageText = "正在中断 Vulkan 冲印节点..."
        this.scheduler.cancelActiveExport()
    }

    private func exportFullToGallery(): Unit {
        if (this.isExporting) {
            return
        }
        triggerHapticTick(12)
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                this.isExporting = true
                this.exportProgressPct = 4.0
                this.exportStageText = if (this.exportFormatMode == 2) {
                    "正在启动 16-bit 无损全分辨率冲印..."
                } else {
                    "正在启动全分辨率暗房冲印 (FULL)..."
                }
                this.errorMessage = ""
                let mode = this.exportFormatMode
                this.params.exportFormat = if (mode == 2) {
                    "image/tiff"
                } else if (mode == 1) {
                    "image/png"
                } else {
                    "image/jpeg"
                }
                this.params.exportQuality = UInt8(Int64(this.exportQuality))
                this.params.exportKeepExif = this.exportKeepExif
                let ext = if (mode == 2) { "tiff" } else if (mode == 1) { "png" } else { "jpg" }
                let ts = DateTime.now().toUnixTimeStamp().toSeconds()
                let sandboxOut = "${ctx.filesDir}/spektralab_export_${ts}.${ext}"
                let snapshot = this.params.clone()
                let exifDt = this.currentExifDate
                let filmName = if (this.useLumenV3) { this.lumenPresetName } else { this.filmStockName }
                let isLumen = this.useLumenV3
                let lPresetId = this.lumenPresetId
                let frameMode = this.exportGalleryFrameMode
                let exifCaption = this.exifSummaryText
                let outIsP3 = this.outputDisplayP3
                let qualU8 = UInt8(Int64(this.exportQuality))
                let framedOut = "${ctx.filesDir}/spektralab_framed_${ts}.jpg"
                this.liveCapsule.startDeveloping(
                    if (isLumen) { "LumenOptics V3 全分辨率冲印" } else { "暗房全分辨率冲印" },
                    "${filmName} · 物理光学显影中",
                    8
                )

                let onExportProgress: (String, Float64) -> Unit = { stageStr: String, pct: Float64 =>
                    this.liveCapsule.updateDeveloping("暗房全分辨率冲印", stageStr, Int64(pct))
                    launch {
                        if (this.isExporting) {
                            this.exportStageText = stageStr
                            this.exportProgressPct = pct
                        }
                    }
                }
                let onExportDone: (Bool, String, UInt32, UInt32, Float64) -> Unit = { ok: Bool, msg: String, w: UInt32, h: UInt32, ms: Float64 =>
                        if (!ok) {
                            this.liveCapsule.finishDeveloping("暗房冲印已终止", msg)
                            launch {
                                this.isExporting = false
                                this.exportProgressPct = 0.0
                                if (msg.contains("取消")) {
                                    this.showToast("已中止全分辨率冲印")
                                } else {
                                    this.errorMessage = "导出渲染失败: ${msg}"
                                }
                            }
                            return
                        }
                        if (mode != 2 && frameMode > 0) {
                            launch {
                                this.exportStageText = "正在排版画廊装裱相框与 EXIF 铭牌..."
                                this.exportProgressPct = 96.0
                            }
                            let (okFrame, errFrame) = composeGalleryFrameJpeg(
                                sandboxOut, framedOut, Int32(frameMode), filmName, exifCaption, qualU8, outIsP3
                            )
                            if (!okFrame) {
                                launch {
                                    this.isExporting = false
                                    this.exportProgressPct = 0.0
                                    this.errorMessage = "画廊相框装裱失败: ${errFrame}"
                                }
                                return
                            }
                            launch {
                                this.liveCapsule.finishDeveloping("暗房画廊装裱完成", "${filmName} 已就绪")
                                this.exportStageText = "画廊装裱完成 · 正在保存至系统相册..."
                                this.exportProgressPct = 100.0
                                MediaBridge.saveSandboxImageToGallery(ctx, framedOut, false, { savedOk: Bool, saveMsg: String =>
                                    launch {
                                        this.isExporting = false
                                        this.exportProgressPct = 0.0
                                        if (savedOk) {
                                            triggerHapticTick(18)
                                            this.showToast("${saveMsg} · 含画廊装裱相框")
                                        } else {
                                            this.showToast(saveMsg)
                                        }
                                    }
                                })
                            }
                            return
                        }
                        launch {
                            this.liveCapsule.finishDeveloping("暗房显影完成", "${filmName} · ${w}×${h} 已就绪")
                            this.exportStageText = "渲染完成 (${w}×${h}, ${formatFixed1(ms)}ms) · 正在保存..."
                            this.exportProgressPct = 100.0
                            if (mode == 2) {
                                let suggestedName = "SpektraLab_${if (isLumen) { lPresetId } else { this.filmStockId }}_${ts}_16bit.tiff"
                                MediaBridge.saveSandboxFileViaDocumentPicker(ctx, sandboxOut, suggestedName, { savedOk: Bool, saveMsg: String =>
                                    launch {
                                        this.isExporting = false
                                        this.exportProgressPct = 0.0
                                        if (savedOk) {
                                            triggerHapticTick(18)
                                            this.showToast("${saveMsg} (${w}×${h})")
                                        } else {
                                            this.showToast(saveMsg)
                                        }
                                    }
                                })
                            } else {
                                MediaBridge.saveSandboxImageToGallery(ctx, sandboxOut, mode == 1, { savedOk: Bool, saveMsg: String =>
                                    launch {
                                        this.isExporting = false
                                        this.exportProgressPct = 0.0
                                        if (savedOk) {
                                            triggerHapticTick(18)
                                            this.showToast("${saveMsg} (${w}×${h})")
                                        } else {
                                            this.showToast(saveMsg)
                                        }
                                    }
                                })
                            }
                        }
                }
                if (isLumen) {
                    this.scheduler.exportLumenFullToSandboxAsync(
                        lPresetId, filmName, snapshot, sandboxOut, exifDt, onExportProgress, onExportDone
                    )
                } else {
                    this.scheduler.exportFullToSandboxAsync(
                        snapshot, sandboxOut, exifDt, filmName, onExportProgress, onExportDone
                    )
                }
            case None =>
                this.errorMessage = "未获取到应用上下文"
        }
    }

    private func exportEntireRollToGallery(): Unit {
        if (this.isExporting || this.photoRoll.size == 0) {
            return
        }
        triggerHapticTick(12)
        // Persist current frame params into roll before batch developing
        if (this.activeRollIndex >= 0 && this.activeRollIndex < this.photoRoll.size) {
            this.photoRoll[this.activeRollIndex].params = this.params.clone()
        }
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                let rollSnap = this.photoRoll.toArray()
                let isPngBatch = (this.exportFormatMode == 1)
                let outDir = "${ctx.filesDir}"
                this.isExporting = true
                this.exportProgressPct = 2.0
                this.exportStageText = "正在准备整卷 ${rollSnap.size} 帧全分辨率冲印..."
                this.errorMessage = ""
                this.liveCapsule.startDeveloping("暗房显影罐 · 整卷冲印", "共 ${rollSnap.size} 帧 · 准备显影", 5)

                this.scheduler.exportRollBatchToSandboxAsync(
                    rollSnap,
                    outDir,
                    isPngBatch,
                    { stageStr: String, pct: Float64 =>
                        this.liveCapsule.updateDeveloping("暗房显影罐 · 整卷冲印", stageStr, Int64(pct))
                        launch {
                            if (this.isExporting) {
                                this.exportStageText = stageStr
                                this.exportProgressPct = pct
                            }
                        }
                    },
                    { ok: Bool, msg: String, paths: Array<String> =>
                        this.liveCapsule.finishDeveloping("整卷暗房冲印完成", if (ok) { "已完成 ${paths.size} 帧全分辨率显影" } else { msg })
                        launch {
                            if (!ok || paths.size == 0) {
                                this.isExporting = false
                                this.exportProgressPct = 0.0
                                this.showToast(msg)
                                // Restore currently active roll frame back into session
                                this.reloadCurrentActiveRollFrame()
                                return
                            }
                            this.exportStageText = "整卷 ${paths.size} 张冲印完成 · 请确认写入系统相册..."
                            this.exportProgressPct = 100.0
                            MediaBridge.saveSandboxImagesBatchToGallery(ctx, paths, isPngBatch, { savedOk: Bool, saveMsg: String =>
                                launch {
                                    this.isExporting = false
                                    this.exportProgressPct = 0.0
                                    if (savedOk) {
                                        triggerHapticTick(18)
                                    }
                                    this.showToast(saveMsg)
                                    this.reloadCurrentActiveRollFrame()
                                }
                            })
                        }
                    }
                )
            case None =>
                this.errorMessage = "未获取到应用上下文"
        }
    }

    private func exportContactSheetToGallery(): Unit {
        if (this.isExporting || this.photoRoll.size == 0) {
            return
        }
        triggerHapticTick(12)
        if (this.activeRollIndex >= 0 && this.activeRollIndex < this.photoRoll.size) {
            this.photoRoll[this.activeRollIndex].params = this.params.clone()
        }
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                let rollSnap = this.photoRoll.toArray()
                let outDir = "${ctx.filesDir}"
                let ts = DateTime.now().toUnixTimeStamp().toSeconds()
                let sheetOut = "${outDir}/spektralab_contact_sheet_${ts}.jpg"
                let hdrTitle = "SPEKTRALAB HARMONY  ·  ${this.filmStockName}"
                let rebateText = "${this.filmStockName.toAsciiUpper()}  5063"
                let outIsP3 = this.outputDisplayP3
                this.isExporting = true
                this.exportProgressPct = 3.0
                this.exportStageText = "正在冲印整卷 ${rollSnap.size} 帧以拼合 35mm 暗房联系表..."
                this.errorMessage = ""

                this.scheduler.exportRollBatchToSandboxAsync(
                    rollSnap,
                    outDir,
                    false,
                    { stageStr: String, pct: Float64 =>
                        launch {
                            if (this.isExporting) {
                                this.exportStageText = stageStr
                                this.exportProgressPct = pct * 0.85
                            }
                        }
                    },
                    { ok: Bool, msg: String, paths: Array<String> =>
                        if (!ok || paths.size == 0) {
                            launch {
                                this.isExporting = false
                                this.exportProgressPct = 0.0
                                this.showToast(msg)
                                this.reloadCurrentActiveRollFrame()
                            }
                            return
                        }
                        launch {
                            this.exportStageText = "正在排版 35mm 齿孔联系表 (${paths.size} 帧)..."
                            this.exportProgressPct = 92.0
                        }
                        let (okSheet, errSheet) = composeContactSheetJpeg(
                            paths, sheetOut, hdrTitle, rebateText, UInt8(95), outIsP3
                        )
                        launch {
                            if (!okSheet) {
                                this.isExporting = false
                                this.exportProgressPct = 0.0
                                this.errorMessage = "联系表排版失败: ${errSheet}"
                                this.reloadCurrentActiveRollFrame()
                                return
                            }
                            this.exportStageText = "35mm 暗房联系表已生成 · 正在保存至相册..."
                            this.exportProgressPct = 100.0
                            MediaBridge.saveSandboxImageToGallery(ctx, sheetOut, false, { savedOk: Bool, saveMsg: String =>
                                launch {
                                    this.isExporting = false
                                    this.exportProgressPct = 0.0
                                    if (savedOk) {
                                        triggerHapticTick(18)
                                        this.showToast("35mm 暗房联系表 (${paths.size} 帧) ${saveMsg}")
                                    } else {
                                        this.showToast(saveMsg)
                                    }
                                    this.reloadCurrentActiveRollFrame()
                                }
                            })
                        }
                    }
                )
            case None =>
                this.errorMessage = "未获取到应用上下文"
        }
    }

    private func reloadCurrentActiveRollFrame(): Unit {
        if (this.activeRollIndex >= 0 && this.activeRollIndex < this.photoRoll.size) {
            let cur = this.photoRoll[this.activeRollIndex]
            if (cur.isDemo) {
                loadDemoSample()
            } else {
                openGalleryUri(cur.uri)
            }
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

        // Phase 2.1-B: Darkroom physical Dodge & Burn brush mode on canvas
        if (this.brushModeActive && touches.size == 1) {
            let t0 = touches[0]
            match (evt.eventType) {
                case TouchType.Down =>
                    this.lastBrushNormX = -10.0
                    this.lastBrushNormY = -10.0
                    this.brushCursorX = t0.x
                    this.brushCursorY = t0.y
                    this.brushCursorVisible = true
                    triggerHapticTick(5)
                    this.addBrushStampAtCanvasVp(t0.x, t0.y)
                case TouchType.Move =>
                    this.brushCursorX = t0.x
                    this.brushCursorY = t0.y
                    this.brushCursorVisible = true
                    this.addBrushStampAtCanvasVp(t0.x, t0.y)
                case TouchType.Up =>
                    this.brushCursorVisible = false
                    triggerHapticTick(8)
                    this.triggerLocalExposureRender()
                case TouchType.Cancel =>
                    this.brushCursorVisible = false
                case _ => ()
            }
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

    private func isFavoriteFilm(stockId: String): Bool {
        for (id in this.favoriteFilmIds) {
            if (id == stockId) {
                return true
            }
        }
        return false
    }

    private func toggleFavoriteFilm(stockId: String): Unit {
        triggerHapticTick(8)
        let next = ArrayList<String>()
        var existed = false
        for (id in this.favoriteFilmIds) {
            if (id == stockId) {
                existed = true
            } else {
                next.add(id)
            }
        }
        if (!existed) {
            next.add(stockId)
        }
        let arr = next.toArray()
        this.favoriteFilmIds = arr
        match (AppContextHolder.getContext()) {
            case Some(ctx) =>
                spawn {
                    DarkroomStore.saveFavoriteFilms(ctx, arr)
                }
            case None => ()
        }
        this.showToast(if (existed) { "已取消收藏胶片" } else { "已收藏并置顶胶片 ★" })
    }

    private func filteredFilms(): Array<StockOption> {
        return StockCatalog.filterFilms(this.selectedCategory, this.filmSearchQuery, this.favoriteFilmIds)
    }

    // Phase 2.1-D: Tactile Mechanical Camera Ruler Dial dispatcher (Leica/Hasselblad knurled wheel)
    private func applyDialValue(dialId: String, val: Float64, immediate: Bool): Unit {
        if (dialId == "ev") {
            this.exposureEv = val
            this.params.exposureCompensationEv = val
        } else if (dialId == "gamma") {
            this.densityGamma = val
            this.params.densityCurveGamma = val
        } else if (dialId == "print_exp") {
            this.printExposure = val
            this.params.printExposure = val
        } else if (dialId == "y_shift") {
            this.yFilterShift = val
            this.params.yFilterShift = val
        } else if (dialId == "m_shift") {
            this.mFilterShift = val
            this.params.mFilterShift = val
        }
        this.triggerRender(immediate)
    }

    private func getDialValue(dialId: String): Float64 {
        if (dialId == "ev") { return this.exposureEv }
        if (dialId == "gamma") { return this.densityGamma }
        if (dialId == "print_exp") { return this.printExposure }
        if (dialId == "y_shift") { return this.yFilterShift }
        if (dialId == "m_shift") { return this.mFilterShift }
        return 0.0
    }

    private func nudgeDial(dialId: String, delta: Float64, minVal: Float64, maxVal: Float64, stepVal: Float64): Unit {
        triggerHapticTick(6)
        this.recordUndoPoint()
        let cur = this.getDialValue(dialId)
        let snapped = Float64(Int64((clampF64(cur + delta, minVal, maxVal) / stepVal) + (if (cur + delta >= 0.0) { 0.5 } else { -0.5 }))) * stepVal
        this.applyDialValue(dialId, clampF64(snapped, minVal, maxVal), true)
    }

    private func resetDialToDefault(dialId: String, defaultVal: Float64): Unit {
        triggerHapticTick(10)
        this.recordUndoPoint()
        this.applyDialValue(dialId, defaultVal, true)
    }

    private func handleDialTouch(
        dialId: String,
        minVal: Float64,
        maxVal: Float64,
        stepVal: Float64,
        evt: TouchEvent
    ): Unit {
        let touches = evt.touches
        if (touches.size == 0) {
            return
        }
        let t0 = touches[0]
        match (evt.eventType) {
            case TouchType.Down =>
                this.dialActiveId = dialId
                this.dialDragStartX = t0.x
                this.dialDragStartVal = this.getDialValue(dialId)
                this.dialLastDetent = Int64(this.dialDragStartVal / stepVal)
                this.recordUndoPoint()
            case TouchType.Move =>
                if (this.dialActiveId != dialId) {
                    return
                }
                let span = maxVal - minVal
                // 240 vp horizontal travel spans the full dial range with smooth micro-detents
                let rawVal = this.dialDragStartVal + ((t0.x - this.dialDragStartX) / 240.0) * span
                let clamped = clampF64(rawVal, minVal, maxVal)
                let detentIdx = Int64((clamped / stepVal) + (if (clamped >= 0.0) { 0.5 } else { -0.5 }))
                let snapped = clampF64(Float64(detentIdx) * stepVal, minVal, maxVal)
                if (detentIdx != this.dialLastDetent) {
                    this.dialLastDetent = detentIdx
                    triggerHapticTick(4)
                    this.applyDialValue(dialId, snapped, false)
                }
            case TouchType.Up =>
                if (this.dialActiveId == dialId) {
                    this.dialActiveId = ""
                    this.applyDialValue(dialId, this.getDialValue(dialId), true)
                }
            case TouchType.Cancel =>
                this.dialActiveId = ""
            case _ => ()
        }
    }

    @Builder
    func buildRulerDial(
        dialId: String,
        label: String,
        valueText: String,
        currentVal: Float64,
        minVal: Float64,
        maxVal: Float64,
        stepVal: Float64,
        defaultVal: Float64,
        accentHex: UInt32
    ) {
        Column {
            Row {
                Text(label)
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                Row {
                    Text(valueText)
                        .fontSize(11)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(accentHex))
                        .padding(left: 7, right: 7, top: 2, bottom: 2)
                        .backgroundColor(Color(0xFF12151C))
                        .borderRadius(6)
                        .borderWidth(1)
                        .borderColor(Color(0xFF282D38))
                        .onClick({ _ => this.resetDialToDefault(dialId, defaultVal) })
                }
            }
            .width(100.percent)
            .justifyContent(FlexAlign.SpaceBetween)
            .alignItems(VerticalAlign.Center)
            .margin(bottom: 5)

            // Machined gunmetal recessed gauge well with knurled tick ruler + center safelight needle
            Row {
                Column {
                    Text("−")
                        .fontSize(14)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                }
                .width(28)
                .height(34)
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
                .backgroundColor(Color(0xFF151821))
                .borderRadius(7)
                .onClick({ _ => this.nudgeDial(dialId, -stepVal, minVal, maxVal, stepVal) })

                Stack(alignContent: Alignment.Center) {
                    // Sliding precision ruler ticks
                    Row {
                        ForEach(
                            [-14, -13, -12, -11, -10, -9, -8, -7, -6, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14],
                            itemGenerator: { tickIdx: Int64, _: Int64 =>
                                Column {}
                                    .width(if (tickIdx % 5 == 0) { 2 } else { 1 })
                                    .height(if (tickIdx % 5 == 0) { 17 } else if (tickIdx % 2 == 0) { 11 } else { 7 })
                                    .borderRadius(1)
                                    .backgroundColor(Color(if (tickIdx == 0) { accentHex } else if (tickIdx % 5 == 0) { 0xFFD1D5DB } else { 0xFF4B5563 }))
                                    .margin(left: 3, right: 3)
                            },
                            keyGenerator: { tickIdx: Int64, _: Int64 => "${dialId}_t_${tickIdx}" }
                        )
                    }
                    .height(22)
                    .alignItems(VerticalAlign.Bottom)
                    .translate(
                        x: (-((currentVal - defaultVal) / (maxVal - minVal)) * 120.0).vp,
                        y: 2.0.vp
                    )

                    // Fixed center glowing darkroom needle reticle
                    Column {
                        Column {}
                            .width(5)
                            .height(5)
                            .borderRadius(3)
                            .backgroundColor(Color(accentHex))
                        Column {}
                            .width(2)
                            .height(23)
                            .backgroundColor(Color(accentHex))
                            .borderRadius(1)
                            .margin(top: 1)
                    }
                    .alignItems(HorizontalAlign.Center)
                }
                .layoutWeight(1)
                .height(34)
                .margin(left: 6, right: 6)
                .backgroundColor(Color(0xFF0A0C10))
                .borderRadius(8)
                .borderWidth(1)
                .borderColor(Color(0xFF232732))
                .clip(true)
                .onTouch({ evt: TouchEvent => this.handleDialTouch(dialId, minVal, maxVal, stepVal, evt) })

                Column {
                    Text("+")
                        .fontSize(14)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                }
                .width(28)
                .height(34)
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
                .backgroundColor(Color(0xFF151821))
                .borderRadius(7)
                .onClick({ _ => this.nudgeDial(dialId, stepVal, minVal, maxVal, stepVal) })
            }
            .width(100.percent)
            .alignItems(VerticalAlign.Center)
        }
        .width(100.percent)
        .margin(bottom: 10)
    }

    @Builder
    func buildTopBar() {
        Row {
            Row {
                if (this.iconUris.size > 7 && !this.iconUris[7].isEmpty()) {
                    Image(this.iconUris[7])
                        .width(22)
                        .height(22)
                        .objectFit(ImageFit.Contain)
                        .margin(right: 6)
                        .onClick({ _ => this.openAboutModal() })
                }
                Column {
                    Row {
                        Text("SPEKTRALAB")
                            .fontSize(15)
                            .fontWeight(FontWeight.Bold)
                            .fontColor(Color(DarkroomTheme.ACCENT))
                            .onClick({ _ => this.openAboutModal() })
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
                    Text("HarmonyOS 3.5 · 纯仓颉 ⓘ")
                        .fontSize(9)
                        .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                        .onClick({ _ => this.openAboutModal() })
                }
                .alignItems(HorizontalAlign.Start)
            }
            .alignItems(VerticalAlign.Center)

            Row {
                // Machined circular Undo button with vector SVG icon
                Column {
                    if (this.iconUris.size > 0 && !this.iconUris[0].isEmpty()) {
                        Image(this.iconUris[0])
                            .width(15)
                            .height(15)
                            .opacity(if (this.canUndo) { 1.0 } else { 0.35 })
                    } else {
                        Text("↶").fontSize(12).fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    }
                }
                .width(30)
                .height(30)
                .borderRadius(15)
                .backgroundColor(Color(DarkroomTheme.BG_CARD))
                .borderWidth(1)
                .borderColor(Color(0xFF262A35))
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
                .onClick({ _ => this.performUndo() })

                // Machined circular Redo button with vector SVG icon
                Column {
                    if (this.iconUris.size > 1 && !this.iconUris[1].isEmpty()) {
                        Image(this.iconUris[1])
                            .width(15)
                            .height(15)
                            .opacity(if (this.canRedo) { 1.0 } else { 0.35 })
                    } else {
                        Text("↷").fontSize(12).fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    }
                }
                .width(30)
                .height(30)
                .borderRadius(15)
                .backgroundColor(Color(DarkroomTheme.BG_CARD))
                .borderWidth(1)
                .borderColor(Color(0xFF262A35))
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.Center)
                .margin(left: 5)
                .onClick({ _ => this.performRedo() })

                // Machined Import pill with vector SVG icon
                Row {
                    if (this.iconUris.size > 2 && !this.iconUris[2].isEmpty()) {
                        Image(this.iconUris[2])
                            .width(13)
                            .height(13)
                            .margin(right: 4)
                    }
                    Text("导入")
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                }
                .height(30)
                .padding(left: 9, right: 10)
                .backgroundColor(Color(DarkroomTheme.BG_CARD))
                .borderRadius(15)
                .borderWidth(1)
                .borderColor(Color(0xFF262A35))
                .alignItems(VerticalAlign.Center)
                .margin(left: 6)
                .onClick({ _ => this.pickPhoto() })

                // Signature Amber Export pill with vector SVG icon
                Row {
                    if (this.iconUris.size > 3 && !this.iconUris[3].isEmpty()) {
                        Image(this.iconUris[3])
                            .width(13)
                            .height(13)
                            .margin(right: 4)
                    }
                    Text(if (this.isExporting) { "导出中" } else { "导出" })
                        .fontSize(11)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(DarkroomTheme.BG_ROOT))
                }
                .height(30)
                .padding(left: 10, right: 11)
                .backgroundColor(Color(DarkroomTheme.ACCENT))
                .borderRadius(15)
                .alignItems(VerticalAlign.Center)
                .margin(left: 6)
                .onClick({ _ => this.exportFullToGallery() })
            }
            .alignItems(VerticalAlign.Center)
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
                                .width(2)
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
                                    .width(2)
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
                                    .width(2)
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
                                    .width(2)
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
                                        .backgroundColor(Color(if (this.showBefore) { DarkroomTheme.TEXT_PRIMARY } else if (this.useLumenV3) { DarkroomTheme.SUCCESS } else { DarkroomTheme.ACCENT }))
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

                                    Text(" ${if (this.useLumenV3) { this.lumenPresetName } else { this.filmStockName }} · ${this.renderElapsedText}")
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

                // Unobstructed center gesture surface (with live glowing brush ring when painting)
                Stack(alignContent: Alignment.TopStart) {
                    if (this.brushModeActive) {
                        Row {
                            Text(if (this.brushToolIsBurn) { "暗房减光笔 -${formatFixed2(this.brushStrengthEv)}EV" } else { "暗房加光笔 +${formatFixed2(this.brushStrengthEv)}EV" })
                                .fontSize(10)
                                .fontWeight(FontWeight.Bold)
                                .fontColor(Color(if (this.brushToolIsBurn) { 0xFF38BDF8 } else { DarkroomTheme.ACCENT }))
                            Text(" · ${this.brushStampCount} 笔")
                                .fontSize(10)
                                .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                            Button("退出画笔")
                                .fontSize(9)
                                .fontColor(Color(DarkroomTheme.BG_ROOT))
                                .backgroundColor(Color(DarkroomTheme.ACCENT))
                                .borderRadius(10)
                                .height(20)
                                .padding(left: 7, right: 7)
                                .margin(left: 8)
                                .onClick({ _ => this.applyLocalExpPreset("brush") })
                        }
                        .padding(left: 10, right: 8, top: 4, bottom: 4)
                        .backgroundColor(Color(0xDD11141A))
                        .borderRadius(14)
                        .borderWidth(1)
                        .borderColor(Color(if (this.brushToolIsBurn) { 0x8838BDF8 } else { 0x88E59A3C }))
                        .margin(top: 6, left: 6)
                    }

                    if (this.brushModeActive && this.brushCursorVisible) {
                        Column {}
                            .width(Float64(this.brushRadiusNorm * this.canvasWidthVp * 1.4).vp)
                            .height(Float64(this.brushRadiusNorm * this.canvasWidthVp * 1.4).vp)
                            .borderRadius(Float64(this.brushRadiusNorm * this.canvasWidthVp * 0.7).vp)
                            .borderWidth(2)
                            .borderColor(Color(if (this.brushToolIsBurn) { 0xCC38BDF8 } else { 0xCCE59A3C }))
                            .backgroundColor(Color(if (this.brushToolIsBurn) { 0x2638BDF8 } else { 0x26E59A3C }))
                            .translate(
                                x: (this.brushCursorX - this.brushRadiusNorm * this.canvasWidthVp * 0.7).vp,
                                y: (this.brushCursorY - this.brushRadiusNorm * this.canvasWidthVp * 0.7).vp
                            )
                    }
                }
                .width(100.percent)
                .layoutWeight(1)
                .onAreaChange({ _: Area, newArea: Area =>
                    let px: Float64 = match (newArea.position.x) {
                        case Some(v) =>
                            match (v) {
                                case f: Float64 => f
                                case _ => 10.0
                            }
                        case None => 10.0
                    }
                    let py: Float64 = match (newArea.position.y) {
                        case Some(v) =>
                            match (v) {
                                case f: Float64 => f
                                case _ => 68.0
                            }
                        case None => 68.0
                    }
                    this.touchSurfOffsetX = px
                    this.touchSurfOffsetY = py
                })
                .onTouch({ evt: TouchEvent => this.handleCanvasTouch(evt) })

                if (!this.immersiveMode) {
                    Row {
                        if (this.hasDisplayImage) {
                            buildHistogramWidget()
                        } else {
                            Row {}
                        }

                        Row {
                            Row {
                                if (this.iconUris.size > 4 && !this.iconUris[4].isEmpty()) {
                                    Image(this.iconUris[4])
                                        .width(12)
                                        .height(12)
                                        .margin(right: 3)
                                }
                                Text("拍摄")
                                    .fontSize(10)
                                    .fontWeight(FontWeight.Bold)
                                    .fontColor(Color(DarkroomTheme.BG_ROOT))
                            }
                            .height(28)
                            .padding(left: 7, right: 8)
                            .backgroundColor(Color(DarkroomTheme.SUCCESS))
                            .borderRadius(14)
                            .alignItems(VerticalAlign.Center)
                            .onClick({ _ => this.openRangefinderCamera(front: false) })

                            Row {
                                if (!this.splitWipeMode && this.iconUris.size > 5 && !this.iconUris[5].isEmpty()) {
                                    Image(this.iconUris[5])
                                        .width(12)
                                        .height(12)
                                        .margin(right: 3)
                                }
                                Text(if (this.splitWipeMode) { "退出" } else { "分屏" })
                                    .fontSize(10)
                                    .fontColor(Color(if (this.splitWipeMode) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            }
                            .height(28)
                            .padding(left: 7, right: 8)
                            .backgroundColor(Color(if (this.splitWipeMode) { DarkroomTheme.ACCENT } else { 0xD8151820 }))
                            .borderRadius(14)
                            .borderWidth(1)
                            .borderColor(Color(if (this.splitWipeMode) { DarkroomTheme.ACCENT } else { 0x2EFFFFFF }))
                            .alignItems(VerticalAlign.Center)
                            .margin(left: 4)
                            .onClick({ _ => this.toggleSplitWipe() })

                            Row {
                                if (!this.showBefore && this.iconUris.size > 6 && !this.iconUris[6].isEmpty()) {
                                    Image(this.iconUris[6])
                                        .width(12)
                                        .height(12)
                                        .margin(right: 3)
                                }
                                Text(if (this.showBefore) { "原图" } else { "对比" })
                                    .fontSize(10)
                                    .fontColor(Color(if (this.showBefore) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            }
                            .height(28)
                            .padding(left: 7, right: 8)
                            .backgroundColor(Color(if (this.showBefore) { DarkroomTheme.ACCENT } else { 0xD8151820 }))
                            .borderRadius(14)
                            .borderWidth(1)
                            .borderColor(Color(if (this.showBefore) { DarkroomTheme.ACCENT } else { 0x2EFFFFFF }))
                            .alignItems(VerticalAlign.Center)
                            .margin(left: 4)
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

                            Row {
                                Text("${formatFixed1(Float64(this.zoomScale))}×")
                                    .fontSize(10)
                                    .fontWeight(FontWeight.Medium)
                                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                            }
                            .height(28)
                            .padding(left: 8, right: 8)
                            .backgroundColor(Color(0xD8151820))
                            .borderRadius(14)
                            .borderWidth(1)
                            .borderColor(Color(0x2EFFFFFF))
                            .alignItems(VerticalAlign.Center)
                            .margin(left: 4)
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
            // V3.0 Engine Lab A/B Switcher: Legacy 81-nm vs Clean-Room Self-Developed LumenOptics V3
            Row {
                Row {
                    Text("经典 81-nm (${this.totalFilmStockCount})")
                        .fontSize(10)
                        .fontWeight(if (!this.useLumenV3) { FontWeight.Bold } else { FontWeight.Normal })
                        .fontColor(Color(if (!this.useLumenV3) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_SECONDARY }))
                }
                .layoutWeight(1)
                .height(28)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .backgroundColor(Color(if (!this.useLumenV3) { DarkroomTheme.ACCENT } else { 0x00000000 }))
                .borderRadius(9)
                .onClick({ _ => this.setEngineMode(false) })

                Row {
                    Text("自研 Lumen V3 · 洁净室 ⚡")
                        .fontSize(10)
                        .fontWeight(if (this.useLumenV3) { FontWeight.Bold } else { FontWeight.Normal })
                        .fontColor(Color(if (this.useLumenV3) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.SUCCESS }))
                }
                .layoutWeight(1)
                .height(28)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .backgroundColor(Color(if (this.useLumenV3) { DarkroomTheme.SUCCESS } else { 0x00000000 }))
                .borderRadius(9)
                .onClick({ _ => this.setEngineMode(true) })
            }
            .width(100.percent)
            .padding(3)
            .backgroundColor(Color(0xFF0E1015))
            .borderRadius(11)
            .borderWidth(1)
            .borderColor(Color(if (this.useLumenV3) { DarkroomTheme.SUCCESS } else { 0xFF232732 }))
            .margin(bottom: 10)

            if (this.useLumenV3) {
                // V3.5 Clean-Room Self-Developed Optical Preset Deck (36 Fitted Profiles + Search & Categories)
                Row {
                    TextInput(placeholder: "搜索 36 款自研光学滤镜 (青瓷 / 赛博 / 反转 / 红外)...", text: this.lumenSearchQuery)
                        .layoutWeight(1)
                        .height(30)
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                        .placeholderColor(Color(DarkroomTheme.TEXT_MUTED))
                        .backgroundColor(Color(DarkroomTheme.BG_CARD))
                        .borderRadius(10)
                        .padding(left: 10, right: 8)
                        .onChange({ val: String => this.lumenSearchQuery = val })

                    if (!this.lumenSearchQuery.isEmpty()) {
                        Button("清除")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                            .backgroundColor(Color(DarkroomTheme.BG_CARD))
                            .borderRadius(10)
                            .height(28)
                            .padding(left: 8, right: 8)
                            .margin(left: 6)
                            .onClick({ _ => this.lumenSearchQuery = "" })
                    } else {
                        Text("${LumenCatalog.filterPresets(this.lumenCategory, this.lumenSearchQuery).size}/${this.lumenPresets.size}")
                            .fontSize(10)
                            .fontWeight(FontWeight.Bold)
                            .fontColor(Color(DarkroomTheme.SUCCESS))
                            .margin(left: 8)
                    }
                }
                .width(100.percent)
                .alignItems(VerticalAlign.Center)
                .margin(bottom: 7)

                Row {
                    Scroll {
                        Row {
                            ForEach(LumenCatalog.getCategories(), itemGenerator: { cat: String, _: Int64 =>
                                Button(cat)
                                    .fontSize(10)
                                    .fontColor(Color(if (this.lumenCategory == cat) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_SECONDARY }))
                                    .backgroundColor(Color(if (this.lumenCategory == cat) { DarkroomTheme.SUCCESS } else { DarkroomTheme.BG_CARD }))
                                    .borderRadius(12)
                                    .height(25)
                                    .padding(left: 9, right: 9)
                                    .margin(right: 6)
                                    .onClick({ _ =>
                                        triggerHapticTick(6)
                                        this.lumenCategory = cat
                                    })
                            }, keyGenerator: { cat: String, _: Int64 => "lcat_${cat}" })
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
                        .height(25)
                        .padding(left: 8, right: 8)
                        .margin(left: 6)
                        .onClick({ _ => this.resetAllAdjustments() })
                }
                .width(100.percent)
                .margin(bottom: 8)

                Scroll {
                    Row {
                        ForEach(LumenCatalog.filterPresets(this.lumenCategory, this.lumenSearchQuery), itemGenerator: { preset: LumenPresetOption, _: Int64 =>
                            Column {
                                // Top 35mm Sprocket Strip
                                Row {
                                    ForEach([0, 1, 2, 3, 4, 5], itemGenerator: { sp: Int64, _: Int64 =>
                                        Column {}
                                            .width(9)
                                            .height(4)
                                            .borderRadius(1)
                                            .backgroundColor(Color(if (this.lumenPresetId == preset.id) { 0xFF143528 } else { 0xFF1D212B }))
                                    }, keyGenerator: { sp: Int64, _: Int64 => "${preset.id}_lsp_${sp}" })
                                }
                                .width(100.percent)
                                .height(9)
                                .padding(left: 7, right: 7)
                                .backgroundColor(Color(0xFF07080B))
                                .justifyContent(FlexAlign.SpaceBetween)
                                .alignItems(VerticalAlign.Center)

                                // Real LumenOptics V3 rendered thumbnail of DSC08599
                                Stack(alignContent: Alignment.TopEnd) {
                                    if (let Some(lPm) <- this.getLumenThumbForPreset(preset.id)) {
                                        Image(lPm)
                                            .width(100.percent)
                                            .height(62)
                                            .objectFit(ImageFit.Cover)
                                    } else {
                                        Column {}
                                            .width(100.percent)
                                            .height(62)
                                            .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                                    }
                                    Row {
                                        Column {}
                                            .width(4)
                                            .height(62)
                                            .backgroundColor(Color(preset.accentColor))
                                        Blank()
                                        Text(if (preset.isOriginal) { "原创" } else { "标定" })
                                            .fontSize(8)
                                            .fontWeight(FontWeight.Bold)
                                            .fontColor(Color(DarkroomTheme.BG_ROOT))
                                            .padding(left: 5, right: 5, top: 1, bottom: 1)
                                            .backgroundColor(Color(if (preset.isOriginal) { DarkroomTheme.SUCCESS } else { DarkroomTheme.ACCENT }))
                                            .borderRadius(5)
                                            .margin(top: 4, right: 4)
                                    }
                                    .width(100.percent)
                                    .height(62)
                                    .alignItems(VerticalAlign.Top)
                                }
                                .width(100.percent)
                                .height(62)

                                Column {
                                    Text(preset.name)
                                        .fontSize(11)
                                        .fontWeight(FontWeight.Bold)
                                        .fontColor(Color(if (this.lumenPresetId == preset.id) { DarkroomTheme.SUCCESS } else { DarkroomTheme.TEXT_PRIMARY }))
                                        .maxLines(1)
                                    Row {
                                        Text(preset.isoLabel)
                                            .fontSize(8)
                                            .fontWeight(FontWeight.Bold)
                                            .fontColor(Color(if (this.lumenPresetId == preset.id) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                            .padding(left: 4, right: 4, top: 1, bottom: 1)
                                            .backgroundColor(Color(if (this.lumenPresetId == preset.id) { DarkroomTheme.SUCCESS } else { 0xFF232732 }))
                                            .borderRadius(3)
                                        Text(preset.category)
                                            .fontSize(8)
                                            .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                                            .margin(left: 5)
                                            .maxLines(1)
                                    }
                                    .margin(top: 4)
                                    .alignItems(VerticalAlign.Center)
                                }
                                .width(100.percent)
                                .padding(left: 8, right: 7, top: 6, bottom: 6)
                                .alignItems(HorizontalAlign.Start)
                            }
                            .width(146)
                            .height(118)
                            .margin(right: 9)
                            .backgroundColor(Color(if (this.lumenPresetId == preset.id) { 0xFF10241C } else { 0xFF151821 }))
                            .borderWidth(if (this.lumenPresetId == preset.id) { 1.5 } else { 1 })
                            .borderColor(Color(if (this.lumenPresetId == preset.id) { DarkroomTheme.SUCCESS } else { 0xFF262A35 }))
                            .borderRadius(10)
                            .clip(true)
                            .onClick({ _ => this.selectLumenPreset(preset) })
                        }, keyGenerator: { preset: LumenPresetOption, _: Int64 => preset.id })
                    }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width(100.percent)
                .margin(bottom: 14)
            } else {
            // Search all 121 measured film stocks + live match counter
            Row {
                TextInput(placeholder: "搜索 ${this.totalFilmStockCount} 款实测胶片 (Portra / Velvia / Agfa / Ilford)...", text: this.filmSearchQuery)
                    .layoutWeight(1)
                    .height(32)
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .placeholderColor(Color(DarkroomTheme.TEXT_MUTED))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(10)
                    .padding(left: 10, right: 8)
                    .onChange({ val: String =>
                        this.filmSearchQuery = val
                    })

                if (!this.filmSearchQuery.isEmpty()) {
                    Button("清除")
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                        .backgroundColor(Color(DarkroomTheme.BG_CARD))
                        .borderRadius(10)
                        .height(30)
                        .padding(left: 8, right: 8)
                        .margin(left: 6)
                        .onClick({ _ => this.filmSearchQuery = "" })
                } else {
                    Text("${this.filteredFilms().size}/${this.totalFilmStockCount}")
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                        .margin(left: 8)
                }
            }
            .width(100.percent)
            .alignItems(VerticalAlign.Center)
            .margin(bottom: 8)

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

            // Skeuomorphic 35mm Metal Film Canister Cards with sprocket perforations & live emulsion thumbnails
            Scroll {
                Row {
                    ForEach(this.filteredFilms(), itemGenerator: { stock: StockOption, _: Int64 =>
                        Column {
                            // Top 35mm Darkroom Sprocket Perforation Rebate Strip
                            Row {
                                ForEach([0, 1, 2, 3, 4, 5], itemGenerator: { sp: Int64, _: Int64 =>
                                    Column {}
                                        .width(9)
                                        .height(4)
                                        .borderRadius(1)
                                        .backgroundColor(Color(if (this.filmStockId == stock.id) { 0xFF2D2418 } else { 0xFF1D212B }))
                                }, keyGenerator: { sp: Int64, _: Int64 => "${stock.id}_sp_${sp}" })
                            }
                            .width(100.percent)
                            .height(9)
                            .padding(left: 7, right: 7)
                            .backgroundColor(Color(0xFF07080B))
                            .justifyContent(FlexAlign.SpaceBetween)
                            .alignItems(VerticalAlign.Center)

                            // Live Photo Filmstrip Preview Window
                            Stack(alignContent: Alignment.TopEnd) {
                                if (let Some(thumbPm) <- this.getFilmThumbForStock(stock)) {
                                    Image(thumbPm)
                                        .width(100.percent)
                                        .height(62)
                                        .objectFit(ImageFit.Cover)
                                } else {
                                    Column {}
                                        .width(100.percent)
                                        .height(62)
                                        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                                }

                                // Left emulsion brand color stripe + Top-right star favorite button
                                Row {
                                    Column {}
                                        .width(4)
                                        .height(62)
                                        .backgroundColor(Color(stock.accentColor))
                                    Blank()
                                    Text(if (this.isFavoriteFilm(stock.id)) { "★" } else { "☆" })
                                        .fontSize(12)
                                        .fontColor(Color(if (this.isFavoriteFilm(stock.id)) { DarkroomTheme.ACCENT } else { DarkroomTheme.TEXT_PRIMARY }))
                                        .padding(left: 6, right: 6, top: 2, bottom: 2)
                                        .backgroundColor(Color(0x9907080A))
                                        .borderRadius(8)
                                        .margin(top: 4, right: 4)
                                        .onClick({ _ => this.toggleFavoriteFilm(stock.id) })
                                }
                                .width(100.percent)
                                .height(62)
                                .alignItems(VerticalAlign.Top)
                            }
                            .width(100.percent)
                            .height(62)

                            // Bottom Brushed Metallic Canister Plate with DX-Code Dots
                            Column {
                                Row {
                                    Text(stock.displayName)
                                        .fontSize(11)
                                        .fontWeight(FontWeight.Bold)
                                        .fontColor(Color(if (this.filmStockId == stock.id) { DarkroomTheme.ACCENT } else { DarkroomTheme.TEXT_PRIMARY }))
                                        .maxLines(1)
                                        .layoutWeight(1)
                                }
                                .width(100.percent)
                                Row {
                                    Text(stock.isoLabel)
                                        .fontSize(8)
                                        .fontWeight(FontWeight.Bold)
                                        .fontColor(Color(if (this.filmStockId == stock.id) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                        .padding(left: 4, right: 4, top: 1, bottom: 1)
                                        .backgroundColor(Color(if (this.filmStockId == stock.id) { DarkroomTheme.ACCENT } else { 0xFF232732 }))
                                        .borderRadius(3)
                                    Text(stock.category)
                                        .fontSize(8)
                                        .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                                        .margin(left: 5)
                                        .maxLines(1)
                                        .layoutWeight(1)
                                    // Metallic DX canister contact dots
                                    Row {
                                        Column {}.width(3).height(3).borderRadius(2).backgroundColor(Color(stock.accentColor))
                                        Column {}.width(3).height(3).borderRadius(2).backgroundColor(Color(0xFF4B5563)).margin(left: 2)
                                    }
                                }
                                .width(100.percent)
                                .margin(top: 4)
                                .alignItems(VerticalAlign.Center)
                            }
                            .width(100.percent)
                            .padding(left: 8, right: 7, top: 6, bottom: 6)
                            .alignItems(HorizontalAlign.Start)
                        }
                        .width(146)
                        .height(118)
                        .margin(right: 9)
                        .backgroundColor(Color(if (this.filmStockId == stock.id) { 0xFF211B13 } else { 0xFF151821 }))
                        .borderWidth(if (this.filmStockId == stock.id) { 1.5 } else { 1 })
                        .borderColor(Color(if (this.filmStockId == stock.id) { DarkroomTheme.ACCENT } else { 0xFF262A35 }))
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
            }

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

            // Tactile Mechanical Ruler Dials for Exposure EV & Density Gamma (click value badge to snap to default)
            buildRulerDial(
                "ev",
                "曝光补偿 (EV · 点数值归零)",
                "${formatSigned2(this.exposureEv)} EV",
                this.exposureEv,
                -4.0,
                4.0,
                0.05,
                0.0,
                DarkroomTheme.ACCENT
            )

            buildRulerDial(
                "gamma",
                "显影反差 (Gamma)",
                formatFixed2(this.densityGamma),
                this.densityGamma,
                0.5,
                2.0,
                0.05,
                1.0,
                DarkroomTheme.ACCENT
            )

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
            // Phase 2.1-B: Clean-Room Linear Pre-Emulsion Physical Dodge & Burn Card
            Column {
                Row {
                    Column {
                        Row {
                            Text("物理局部加减光 (Dodge & Burn)")
                                .fontSize(12)
                                .fontWeight(FontWeight.Bold)
                                .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                            if (this.localExpActive) {
                                Text("已生效")
                                    .fontSize(9)
                                    .fontWeight(FontWeight.Bold)
                                    .fontColor(Color(DarkroomTheme.BG_ROOT))
                                    .backgroundColor(Color(DarkroomTheme.ACCENT))
                                    .borderRadius(4)
                                    .padding(left: 5, right: 5, top: 1, bottom: 1)
                                    .margin(left: 6)
                            }
                        }
                        .alignItems(VerticalAlign.Center)
                        Text("线性光乳剂前曝光调节 · 真实参与 81-nm H&D 曲线与光晕")
                            .fontSize(9)
                            .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                            .margin(top: 2)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    if (this.localExpActive) {
                        Button("重置")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                            .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                            .borderRadius(10)
                            .height(24)
                            .padding(left: 8, right: 8)
                            .onClick({ _ => this.applyLocalExpPreset("off") })
                    }
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(VerticalAlign.Center)
                .margin(bottom: 8)

                // Quick darkroom Dodge & Burn preset pills
                Scroll {
                    Row {
                        Button("天空压暗 -1.2EV")
                            .fontSize(10)
                            .fontColor(Color(if (this.localSkyEv < -0.1) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            .backgroundColor(Color(if (this.localSkyEv < -0.1) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                            .borderRadius(12)
                            .height(26)
                            .padding(left: 9, right: 9)
                            .margin(right: 6)
                            .onClick({ _ => this.applyLocalExpPreset("sky_gnd") })

                        Button("主体聚光 +0.7EV")
                            .fontSize(10)
                            .fontColor(Color(if (this.localSubjectEv > 0.1) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            .backgroundColor(Color(if (this.localSubjectEv > 0.1) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                            .borderRadius(12)
                            .height(26)
                            .padding(left: 9, right: 9)
                            .margin(right: 6)
                            .onClick({ _ => this.applyLocalExpPreset("subject_pop") })

                        Button(if (this.brushModeActive) { "退出遮光笔 (${this.brushStampCount})" } else { "暗房遮光笔" })
                            .fontSize(10)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(Color(if (this.brushModeActive) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.SUCCESS }))
                            .backgroundColor(Color(if (this.brushModeActive) { DarkroomTheme.SUCCESS } else { DarkroomTheme.BG_PANEL }))
                            .borderRadius(12)
                            .height(26)
                            .padding(left: 9, right: 9)
                            .onClick({ _ => this.applyLocalExpPreset("brush") })
                    }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width(100.percent)
                .margin(bottom: 8)

                // Sky GND Slider
                Row {
                    Text("天空渐变减光 (Sky GND)")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    Text("${formatSigned2(this.localSkyEv)} EV")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.localSkyEv, min: -2.5, max: 1.5, step: 0.1)
                    .trackColor(Color(DarkroomTheme.BG_PANEL))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.localSkyEv = v
                        match (mode) {
                            case SliderChangeMode.End =>
                                triggerHapticTick(6)
                                this.triggerLocalExposureRender()
                            case _ => ()
                        }
                    })

                if (this.localSkyEv < -0.05 || this.localSkyEv > 0.05) {
                    Row {
                        Text("地平线过渡位置")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                        Text("${Int64(this.localSkyHorizon * 100.0)}%")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.ACCENT))
                    }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                    Slider(value: this.localSkyHorizon, min: 0.2, max: 0.78, step: 0.02)
                        .trackColor(Color(DarkroomTheme.BG_PANEL))
                        .selectedColor(Color(DarkroomTheme.ACCENT))
                        .onChange({ v: Float64, mode: SliderChangeMode =>
                            this.localSkyHorizon = v
                            match (mode) {
                                case SliderChangeMode.End => this.triggerLocalExposureRender()
                                case _ => ()
                            }
                        })
                }

                // Subject Radial Dodge/Burn Slider
                Row {
                    Text("中心主体聚光 (Subject Light)")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    Text("${formatSigned2(this.localSubjectEv)} EV")
                        .fontSize(11)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }.width(100.percent).justifyContent(FlexAlign.SpaceBetween)
                Slider(value: this.localSubjectEv, min: -2.0, max: 2.0, step: 0.1)
                    .trackColor(Color(DarkroomTheme.BG_PANEL))
                    .selectedColor(Color(DarkroomTheme.ACCENT))
                    .onChange({ v: Float64, mode: SliderChangeMode =>
                        this.localSubjectEv = v
                        match (mode) {
                            case SliderChangeMode.End =>
                                triggerHapticTick(6)
                                this.triggerLocalExposureRender()
                            case _ => ()
                        }
                    })

                // Darkroom Brush Tool Controls (visible when brush mode active or strokes exist)
                if (this.brushModeActive || this.brushStampCount > 0) {
                    Row {
                        Button("加光笔 Dodge (+)")
                            .fontSize(10)
                            .fontColor(Color(if (!this.brushToolIsBurn) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            .backgroundColor(Color(if (!this.brushToolIsBurn) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                            .borderRadius(10)
                            .height(26)
                            .padding(left: 9, right: 9)
                            .onClick({ _ =>
                                triggerHapticTick(6)
                                this.brushToolIsBurn = false
                            })

                        Button("减光笔 Burn (-)")
                            .fontSize(10)
                            .fontColor(Color(if (this.brushToolIsBurn) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                            .backgroundColor(Color(if (this.brushToolIsBurn) { 0xFF38BDF8 } else { DarkroomTheme.BG_PANEL }))
                            .borderRadius(10)
                            .height(26)
                            .padding(left: 9, right: 9)
                            .margin(left: 6)
                            .onClick({ _ =>
                                triggerHapticTick(6)
                                this.brushToolIsBurn = true
                            })

                        if (this.brushStampCount > 0) {
                            Button("清除笔触 (${this.brushStampCount})")
                                .fontSize(10)
                                .fontColor(Color(DarkroomTheme.ERROR))
                                .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                                .borderRadius(10)
                                .height(26)
                                .padding(left: 8, right: 8)
                                .margin(left: 6)
                                .onClick({ _ => this.clearBrushStrokes() })
                        }
                    }
                    .width(100.percent)
                    .margin(top: 6, bottom: 6)

                    Row {
                        Text("笔刷光晕半径 ${Int64(this.brushRadiusNorm * 100.0)}% · 强度 ${formatFixed2(this.brushStrengthEv)} EV")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                    }.width(100.percent)

                    Slider(value: this.brushStrengthEv, min: 0.2, max: 1.5, step: 0.05)
                        .trackColor(Color(DarkroomTheme.BG_PANEL))
                        .selectedColor(Color(if (this.brushToolIsBurn) { 0xFF38BDF8 } else { DarkroomTheme.ACCENT }))
                        .onChange({ v: Float64, _: SliderChangeMode => this.brushStrengthEv = v })
                }
            }
            .width(100.percent)
            .padding(10)
            .backgroundColor(Color(DarkroomTheme.BG_CARD))
            .borderRadius(12)
            .borderWidth(1)
            .borderColor(Color(if (this.localExpActive || this.brushModeActive) { DarkroomTheme.ACCENT } else { DarkroomTheme.BORDER }))
            .margin(bottom: 12)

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

                // Tactile Enlarger Mechanical Ruler Dials (Print Exposure + Y/M Dichroic Filter Head)
                buildRulerDial(
                    "print_exp",
                    "放大机曝光 (Print Exposure)",
                    "${formatFixed2(this.printExposure)}×",
                    this.printExposure,
                    0.2,
                    4.0,
                    0.05,
                    1.0,
                    DarkroomTheme.ACCENT
                )

                buildRulerDial(
                    "y_shift",
                    "黄色滤色头 (Y · 冷暖)",
                    formatSigned2(this.yFilterShift),
                    this.yFilterShift,
                    -1.0,
                    1.0,
                    0.02,
                    0.0,
                    0xFFEAB308
                )

                buildRulerDial(
                    "m_shift",
                    "品红滤色头 (M · 绿品)",
                    formatSigned2(this.mFilterShift),
                    this.mFilterShift,
                    -1.0,
                    1.0,
                    0.02,
                    0.0,
                    0xFFEC4899
                )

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
                    Text("支持多图入卷 · 同步配方 · 整卷导出")
                        .fontSize(9)
                        .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(VerticalAlign.Center)
                .margin(bottom: 7)

                Scroll {
                    Row {
                        Button("导入 RAW")
                            .fontSize(10)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(Color(DarkroomTheme.BG_ROOT))
                            .backgroundColor(Color(DarkroomTheme.SUCCESS))
                            .borderRadius(10)
                            .height(25)
                            .padding(left: 9, right: 9)
                            .onClick({ _ => this.pickRawPhoto() })
                        Button("批量入卷")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.BG_ROOT))
                            .backgroundColor(Color(DarkroomTheme.ACCENT))
                            .borderRadius(10)
                            .height(25)
                            .padding(left: 9, right: 9)
                            .margin(left: 6)
                            .onClick({ _ => this.importBatchRoll() })
                        Button("同步整卷")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                            .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                            .borderRadius(10)
                            .height(25)
                            .padding(left: 9, right: 9)
                            .margin(left: 6)
                            .onClick({ _ => this.syncRecipeToEntireRoll() })
                        Button("整卷导出")
                            .fontSize(10)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(Color(DarkroomTheme.ACCENT))
                            .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                            .borderRadius(10)
                            .height(25)
                            .padding(left: 9, right: 9)
                            .margin(left: 6)
                            .onClick({ _ => this.exportEntireRollToGallery() })
                        Button("35mm 联系表")
                            .fontSize(10)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                            .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                            .borderRadius(10)
                            .height(25)
                            .padding(left: 9, right: 9)
                            .margin(left: 6)
                            .onClick({ _ => this.exportContactSheetToGallery() })
                    }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .width(100.percent)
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
                    Button("JPEG")
                        .fontSize(11)
                        .fontColor(Color(if (this.exportFormatMode == 0) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                        .backgroundColor(Color(if (this.exportFormatMode == 0) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                        .borderRadius(12)
                        .height(28)
                        .padding(left: 11, right: 11)
                        .onClick({ _ => this.exportFormatMode = 0 })

                    Button("PNG (无损)")
                        .fontSize(11)
                        .fontColor(Color(if (this.exportFormatMode == 1) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                        .backgroundColor(Color(if (this.exportFormatMode == 1) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                        .borderRadius(12)
                        .height(28)
                        .padding(left: 11, right: 11)
                        .margin(left: 6)
                        .onClick({ _ => this.exportFormatMode = 1 })

                    Button("16-bit TIFF 归档")
                        .fontSize(11)
                        .fontColor(Color(if (this.exportFormatMode == 2) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                        .backgroundColor(Color(if (this.exportFormatMode == 2) { DarkroomTheme.SUCCESS } else { DarkroomTheme.BG_PANEL }))
                        .borderRadius(12)
                        .height(28)
                        .padding(left: 11, right: 11)
                        .margin(left: 6)
                        .onClick({ _ => this.exportFormatMode = 2 })
                }
                .margin(bottom: 8)

                if (this.exportFormatMode != 2) {
                    Row {
                        Text("画廊装裱相框")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                        Row {
                            Button("无相框")
                                .fontSize(10)
                                .fontColor(Color(if (this.exportGalleryFrameMode == 0) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                .backgroundColor(Color(if (this.exportGalleryFrameMode == 0) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                                .borderRadius(10)
                                .height(24)
                                .padding(left: 8, right: 8)
                                .onClick({ _ => this.exportGalleryFrameMode = 0 })
                            Button("白边画廊")
                                .fontSize(10)
                                .fontColor(Color(if (this.exportGalleryFrameMode == 1) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                .backgroundColor(Color(if (this.exportGalleryFrameMode == 1) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                                .borderRadius(10)
                                .height(24)
                                .padding(left: 8, right: 8)
                                .margin(left: 5)
                                .onClick({ _ => this.exportGalleryFrameMode = 1 })
                            Button("暗房黑框")
                                .fontSize(10)
                                .fontColor(Color(if (this.exportGalleryFrameMode == 2) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.TEXT_PRIMARY }))
                                .backgroundColor(Color(if (this.exportGalleryFrameMode == 2) { DarkroomTheme.ACCENT } else { DarkroomTheme.BG_PANEL }))
                                .borderRadius(10)
                                .height(24)
                                .padding(left: 8, right: 8)
                                .margin(left: 5)
                                .onClick({ _ => this.exportGalleryFrameMode = 2 })
                        }
                    }
                    .width(100.percent)
                    .justifyContent(FlexAlign.SpaceBetween)
                    .alignItems(VerticalAlign.Center)
                    .margin(bottom: 8)
                }

                if (this.exportFormatMode == 2) {
                    Text("真实 16-bit/通道未压缩 RGB TIFF · 完整保留 81 波长 Vulkan 65535 级物理色阶")
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.SUCCESS))
                        .margin(bottom: 8)
                } else if (this.exportFormatMode == 0) {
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

                Button(if (this.isExporting) {
                    "正在全分辨率冲印 (${Int64(this.exportProgressPct)}%)..."
                } else if (this.exportFormatMode == 2) {
                    "导出 16-bit 无损 TIFF 归档至「文件管理」"
                } else {
                    "导出全分辨率成品至系统相册"
                })
                    .width(100.percent)
                    .height(38)
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color(DarkroomTheme.BG_ROOT))
                    .backgroundColor(Color(if (this.exportFormatMode == 2) { DarkroomTheme.SUCCESS } else { DarkroomTheme.ACCENT }))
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
                    Button(if (this.isRunningLumenBench) { "压测中..." } else { "Lumen V3.6 GPU/CPU 对决" })
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(DarkroomTheme.BG_ROOT))
                        .backgroundColor(Color(DarkroomTheme.SUCCESS))
                        .borderRadius(10)
                        .height(28)
                        .padding(left: 9, right: 9)
                        .onClick({ _ =>
                            if (!this.isRunningLumenBench) {
                                triggerHapticTick(10)
                                this.isRunningLumenBench = true
                                this.lumenBenchOutput = "正在 Maleoon 920C Vulkan GPU vs 6核 CPU 上运行 1280×800 洁净室对决..."
                                this.scheduler.runLumenBenchmarkAsync({ report: String =>
                                    launch {
                                        this.isRunningLumenBench = false
                                        this.lumenBenchOutput = report
                                    }
                                })
                            }
                        })

                    Button(if (this.isRunningSmokeTest) { "自检中..." } else { "81-nm 自检" })
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                        .borderRadius(10)
                        .height(28)
                        .padding(left: 9, right: 9)
                        .margin(left: 6)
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

                    Button("释放显存")
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                        .borderRadius(10)
                        .height(28)
                        .padding(left: 9, right: 9)
                        .margin(left: 6)
                        .onClick({ _ =>
                            let freed = this.scheduler.trimGpuMemory()
                            this.showToast("已释放 GPU 缓冲池 ${freed / (1024 * 1024)} MiB")
                        })
                }

                if (!this.lumenBenchOutput.isEmpty()) {
                    Text(this.lumenBenchOutput)
                        .fontSize(10)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(Color(DarkroomTheme.SUCCESS))
                        .margin(top: 8)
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

            // 4.5. HarmonyOS All-Scenario Continuation, LiveViewKit Capsule & Home Shortcuts Card (Phase 2.1-C)
            Column {
                Text("鸿蒙全场景 · 跨端接续 / 实况窗 / 桌面快捷方式")
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .margin(bottom: 4)
                Text("跨端接续: ${this.continuationStatus}")
                    .fontSize(10)
                    .fontColor(Color(DarkroomTheme.SUCCESS))
                Text("显影实况窗: ${this.liveCapsuleStatus}")
                    .fontSize(10)
                    .fontColor(Color(DarkroomTheme.ACCENT))
                    .margin(top: 2)
                Text("长按图标快捷直达: 胶片旁轴快拍 · Portra 400 暗房 · 导入 16-bit RAW")
                    .fontSize(9)
                    .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                    .margin(top: 2, bottom: 8)

                Row {
                    Button("保存跨端接续快照")
                        .fontSize(10)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(Color(DarkroomTheme.BG_ROOT))
                        .backgroundColor(Color(DarkroomTheme.ACCENT))
                        .borderRadius(10)
                        .height(26)
                        .padding(left: 10, right: 10)
                        .onClick({ _ => this.saveContinuationSnapshotManual() })

                    Button("从分布式快照恢复")
                        .fontSize(10)
                        .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                        .backgroundColor(Color(DarkroomTheme.BG_PANEL))
                        .borderRadius(10)
                        .height(26)
                        .padding(left: 10, right: 10)
                        .margin(left: 8)
                        .onClick({ _ => this.restoreFromDistributedContinuation() })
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
                if (this.hasCameraPreview && this.cameraPreviewPixelMap.isSome()) {
                    Image(this.cameraPreviewPixelMap.getOrThrow())
                        .width(100.percent)
                        .height(100.percent)
                        .objectFit(ImageFit.Cover)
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

                // Optical Rangefinder Brightlines (35mm / 50mm / XPAN 65:24) + Coupled Focus Patch
                Stack(alignContent: Alignment.Center) {
                    // XPAN 65:24 panoramic dark letterbox masks matching exact captured 65:24 crop!
                    if (this.cameraFramelineMode == 2) {
                        Column {
                            Column {}
                                .width(100.percent)
                                .height(36.percent)
                                .backgroundColor(Color(0xC8040507))
                            Blank()
                            Column {}
                                .width(100.percent)
                                .height(36.percent)
                                .backgroundColor(Color(0xC8040507))
                        }
                        .width(100.percent)
                        .height(100.percent)
                    }

                    // Precision Engraved Leica-style Optical Brightline Frame
                    Column {
                        Row {
                            Column {}
                                .width(18).height(18)
                                .borderWidth(EdgeWidths(top: 2.vp, left: 2.vp))
                                .borderColor(Color(0xDDFFFBEB))
                            Column {}
                                .width(18).height(18)
                                .borderWidth(EdgeWidths(top: 2.vp, right: 2.vp))
                                .borderColor(Color(0xDDFFFBEB))
                        }
                        .width(100.percent)
                        .justifyContent(FlexAlign.SpaceBetween)

                        // Center Coupled Rangefinder Golden Split-Image Focus Patch
                        Stack(alignContent: Alignment.Center) {
                            Column {}
                                .width(48)
                                .height(32)
                                .backgroundColor(Color(0x1FE59A3C))
                                .borderWidth(1)
                                .borderColor(Color(0xAAE59A3C))
                                .borderRadius(2)
                            Column {}.width(10).height(1).backgroundColor(Color(0xCCE59A3C))
                            Column {}.width(1).height(10).backgroundColor(Color(0xCCE59A3C))
                        }
                        .width(48)
                        .height(32)

                        Row {
                            Column {}
                                .width(18).height(18)
                                .borderWidth(EdgeWidths(bottom: 2.vp, left: 2.vp))
                                .borderColor(Color(0xDDFFFBEB))
                            Column {}
                                .width(18).height(18)
                                .borderWidth(EdgeWidths(bottom: 2.vp, right: 2.vp))
                                .borderColor(Color(0xDDFFFBEB))
                        }
                        .width(100.percent)
                        .justifyContent(FlexAlign.SpaceBetween)
                    }
                    .width(if (this.cameraFramelineMode == 0) { 94.percent } else if (this.cameraFramelineMode == 1) { 70.percent } else { 96.percent })
                    .height(if (this.cameraFramelineMode == 0) { 90.percent } else if (this.cameraFramelineMode == 1) { 70.percent } else { 28.percent })
                    .justifyContent(FlexAlign.SpaceBetween)
                    .alignItems(HorizontalAlign.Center)
                    .animationStart(AnimateParam(duration: 240, curve: Curve.FastOutSlowIn))
                    .animationEnd()

                    // Top & Bottom Viewfinder HUD Pills (Brightline Selector + Meter Readout)
                    Column {
                        Row {
                            ForEach([0, 1, 2], itemGenerator: { fm: Int64, _: Int64 =>
                                Text(if (fm == 0) { "35mm" } else if (fm == 1) { "50mm" } else { "XPAN" })
                                    .fontSize(9)
                                    .fontWeight(FontWeight.Bold)
                                    .fontColor(Color(if (this.cameraFramelineMode == fm) { DarkroomTheme.BG_ROOT } else { DarkroomTheme.ACCENT }))
                                    .padding(left: 8, right: 8, top: 3, bottom: 3)
                                    .backgroundColor(Color(if (this.cameraFramelineMode == fm) { DarkroomTheme.ACCENT } else { 0xAA07080A }))
                                    .borderRadius(8)
                                    .margin(left: 3, right: 3)
                                    .onClick({ _ =>
                                        triggerHapticTick(6)
                                        this.cameraFramelineMode = fm
                                    })
                            }, keyGenerator: { fm: Int64, _: Int64 => "fm_${fm}" })
                        }
                        .width(100.percent)
                        .justifyContent(FlexAlign.Center)
                        .padding(top: 10)

                        Row {
                            Text(if (this.lightMeterActive) { this.meterShutterText } else { "测光就绪 · 实拍直出 81 波长物理暗房" })
                                .fontSize(10)
                                .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                                .padding(left: 9, right: 9, top: 3, bottom: 3)
                                .backgroundColor(Color(0xAA07080A))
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
                }
                .width(100.percent)
                .height(100.percent)

                // Mechanical Twin Focal-Plane Shutter Curtain Flash
                if (this.cameraShutterFlash) {
                    Column {
                        Column {}.width(100.percent).layoutWeight(1).backgroundColor(Color(0xEE040507))
                        Column {}.width(100.percent).height(4).backgroundColor(Color(0xFFE59A3C))
                        Column {}.width(100.percent).layoutWeight(1).backgroundColor(Color(0xEE040507))
                    }
                    .width(100.percent)
                    .height(100.percent)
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

    @Builder
    func buildExportProgressOverlay() {
        Column {
            Column {
                Row {
                    Row {
                        LoadingProgress()
                            .width(18)
                            .height(18)
                            .color(Color(DarkroomTheme.ACCENT))
                        Text("81 波长物理暗房全分辨率冲印")
                            .fontSize(13)
                            .fontWeight(FontWeight.Bold)
                            .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                            .margin(left: 8)
                    }
                    .alignItems(VerticalAlign.Center)

                    Text("${Int64(this.exportProgressPct)}%")
                        .fontSize(13)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Color(DarkroomTheme.ACCENT))
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(VerticalAlign.Center)

                Text(this.exportStageText)
                    .fontSize(11)
                    .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    .margin(top: 8, bottom: 10)
                    .maxLines(2)

                // Smooth amber progress track
                Stack(alignContent: Alignment.Start) {
                    Column {}
                        .width(100.percent)
                        .height(6)
                        .backgroundColor(Color(DarkroomTheme.BG_ROOT))
                        .borderRadius(3)
                    Column {}
                        .width(clampF64(this.exportProgressPct, 2.0, 100.0).percent)
                        .height(6)
                        .backgroundColor(Color(if (this.exportFormatMode == 2) { DarkroomTheme.SUCCESS } else { DarkroomTheme.ACCENT }))
                        .borderRadius(3)
                        .animationStart(AnimateParam(duration: 180, curve: Curve.EaseOut))
                        .animationEnd()
                }
                .width(100.percent)
                .height(6)
                .margin(bottom: 14)

                Button("取消冲印 (spk_cancel)")
                    .width(100.percent)
                    .height(34)
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .borderRadius(10)
                    .onClick({ _ => this.cancelActiveExport() })
            }
            .width(86.percent)
            .padding(16)
            .backgroundColor(Color(DarkroomTheme.BG_PANEL))
            .borderRadius(16)
            .borderWidth(1)
            .borderColor(Color(DarkroomTheme.BORDER))
            .alignItems(HorizontalAlign.Start)
        }
        .width(100.percent)
        .height(100.percent)
        .backgroundColor(Color(0xB807080A))
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
    }

    private func openAboutModal(): Unit {
        triggerHapticTick(8)
        this.aboutPageIndex = 0
        this.mascotFloatUp = false
        this.mascotBlink = false
        this.mascotOrbitDeg = 0.0
        this.aboutModalOpen = true
        let myEpoch = this.aboutAnimEpoch.fetchAdd(1) + 1
        // Gentle 60fps-interpolated HDC-style floating + blinking + orbital loop while modal is open
        spawn {
            var tick: Int64 = 0
            while (this.aboutModalOpen && this.aboutAnimEpoch.load() == myEpoch) {
                tick += 1
                let floatPhase = (tick % 2 == 1)
                let nextDeg = Float32((tick * 90) % 36000)
                launch {
                    if (this.aboutModalOpen) {
                        this.mascotFloatUp = floatPhase
                        this.mascotOrbitDeg = nextDeg
                    }
                }
                if (tick % 3 == 0) {
                    sleep(Duration.millisecond * 380)
                    if (!this.aboutModalOpen || this.aboutAnimEpoch.load() != myEpoch) { break }
                    launch { this.mascotBlink = true }
                    sleep(Duration.millisecond * 140)
                    if (!this.aboutModalOpen || this.aboutAnimEpoch.load() != myEpoch) { break }
                    launch { this.mascotBlink = false }
                    sleep(Duration.millisecond * 380)
                } else {
                    sleep(Duration.millisecond * 900)
                }
            }
        }
    }

    private func closeAboutModal(): Unit {
        triggerHapticTick(6)
        this.aboutAnimEpoch.fetchAdd(1)
        this.aboutModalOpen = false
    }

    @Builder
    func buildCuteHdcMascotOrb(orbIndex: Int64, primaryHex: UInt32, glowHex: UInt32, badgeText: String) {
        Stack(alignContent: Alignment.Center) {
            // Studio-grade W3C SVG crystal aurora mascot orb (includes seamless radial aura)
            if (orbIndex >= 0 && orbIndex < this.aboutOrbUris.size && !this.aboutOrbUris[orbIndex].isEmpty()) {
                Image(this.aboutOrbUris[orbIndex])
                    .width(138)
                    .height(138)
                    .objectFit(ImageFit.Contain)
                    .translate(x: 0, y: if (this.mascotFloatUp) { -5 } else { 3 })
                    .rotate(angle: if (this.mascotFloatUp) { 2.5 } else { -2.5 })
                    .scale(x: if (this.mascotBlink) { 1.05 } else if (this.mascotFloatUp) { 1.03 } else { 0.98 }, y: if (this.mascotBlink) { 0.95 } else if (this.mascotFloatUp) { 1.03 } else { 0.98 })
                    .animationStart(AnimateParam(duration: 900, curve: Curve.EaseInOut))
                    .animationEnd()
            } else {
                Column {}
                    .width(72)
                    .height(72)
                    .borderRadius(36)
                    .backgroundColor(Color(primaryHex))
            }

            // Micro optical badge chip at top-right of stage
            Text(badgeText)
                .fontSize(8)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                .padding(left: 7, right: 7, top: 2, bottom: 2)
                .backgroundColor(Color(0xBB0A0C10))
                .borderRadius(8)
                .borderWidth(1)
                .borderColor(Color(0x44FFFFFF))
                .translate(x: 58, y: -46)
        }
        .width(172)
        .height(126)
    }

    @Builder
    func buildAboutSlideCard(
        orbIndex: Int64,
        primaryHex: UInt32,
        glowHex: UInt32,
        badgeText: String,
        title: String,
        subtitle: String,
        desc: String
    ) {
        Column {
            buildCuteHdcMascotOrb(orbIndex, primaryHex, glowHex, badgeText)

            Text(title)
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(Color(DarkroomTheme.TEXT_PRIMARY))
                .margin(top: 4)
                .textAlign(TextAlign.Center)

            Text(subtitle)
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color(primaryHex))
                .margin(top: 3)
                .textAlign(TextAlign.Center)

            Text(desc)
                .fontSize(11)
                .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                .margin(top: 7)
                .textAlign(TextAlign.Center)
                .maxLines(4)
        }
        .width(100.percent)
        .padding(left: 12, right: 12, top: 6, bottom: 10)
        .backgroundColor(Color(DarkroomTheme.BG_CARD))
        .borderRadius(14)
        .alignItems(HorizontalAlign.Center)
    }

    @Builder
    func buildAboutModalOverlay() {
        Column {
            Column {
                // Brand Header
                Row {
                    Column {
                        Row {
                            Text("SPEKTRALAB")
                                .fontSize(18)
                                .fontWeight(FontWeight.Bold)
                                .fontColor(Color(DarkroomTheme.ACCENT))
                            Text("v3.5 · 自研 GPU")
                                .fontSize(9)
                                .fontWeight(FontWeight.Bold)
                                .fontColor(Color(DarkroomTheme.BG_ROOT))
                                .backgroundColor(Color(DarkroomTheme.SUCCESS))
                                .borderRadius(4)
                                .padding(left: 6, right: 6, top: 2, bottom: 2)
                                .margin(left: 7)
                        }
                        .alignItems(VerticalAlign.Center)

                        Text("鸿蒙原生 81 波长物理胶片暗房 · 左右滑动探索")
                            .fontSize(10)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                            .margin(top: 3)
                    }
                    .alignItems(HorizontalAlign.Start)

                    Column {
                        Text("×")
                            .fontSize(18)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(Color(DarkroomTheme.TEXT_SECONDARY))
                    }
                    .width(30)
                    .height(30)
                    .borderRadius(15)
                    .backgroundColor(Color(DarkroomTheme.BG_CARD))
                    .justifyContent(FlexAlign.Center)
                    .alignItems(HorizontalAlign.Center)
                    .onClick({ _ => this.closeAboutModal() })
                }
                .width(100.percent)
                .justifyContent(FlexAlign.SpaceBetween)
                .alignItems(VerticalAlign.Top)
                .margin(bottom: 12)

                // Horizontal 4-page Feature Carousel with Cute Animated HDC-Style Crystal SVG Orbs
                Swiper(controller: this.aboutSwiperController) {
                    buildAboutSlideCard(
                        0,
                        0xE59A3C,
                        0x28E59A3C,
                        "81-NM",
                        "81 波长光谱物理暗房",
                        "380–780 nm 实测乳剂与放大机光学",
                        "内置 130 份实测胶片与相纸光谱曲线，真实模拟银盐颗粒、片基光晕、Wratten/黑柔光学滤镜、135/120 齿孔片边与 90 年代石英日期后背。"
                    )
                    buildAboutSlideCard(
                        1,
                        0x2FA36B,
                        0x282FA36B,
                        "P3 · 16-BIT",
                        "16-bit RAW · Display P3 广色域",
                        "LibRaw 0.22.2 线性解码与无损归档",
                        "支持 DNG/ARW/NEF/CR3 16-bit 线性 ProPhoto 解码、端到端 Display P3 ICC 色彩管理、画廊装裱相框、35mm 联系表与真 16-bit 无损 RGB TIFF 归档。"
                    )
                    buildAboutSlideCard(
                        2,
                        0x38BDF8,
                        0x2838BDF8,
                        "HARMONY",
                        "鸿蒙全场景独创交互体验",
                        "碰一碰递胶卷 · 双轨旁轴胶片相机",
                        "支持 ShareKit 手机轻碰互传 .spkfilm 胶卷配方、DistributedKV 跨端配方库同步、零拷贝双轨旁轴胶片相机（含 XMAGE 直拍）与硬件多光谱测光表。"
                    )
                    buildAboutSlideCard(
                        3,
                        0xC084FC,
                        0x28C084FC,
                        "CANGJIE",
                        "100% 纯仓颉 + 零 NAPI 架构",
                        "Pure Cangjie 1.2 · Vulkan Compute",
                        "零 ArkTS UI 代码，仓颉并发暗房调度直连 OHOS NDK C++20/Vulkan 管线；下一代完全自研洁净室光学引擎 LumenOptics 持续演进中。"
                    )
                }
                .index(UInt32(this.aboutPageIndex))
                .indicator(false)
                .loop(false)
                .duration(280)
                .curve(Curve.FastOutSlowIn)
                .width(100.percent)
                .height(242)
                .onChange({ idx: Int32 =>
                    triggerHapticTick(5)
                    this.aboutPageIndex = Int64(idx)
                })

                // 4 Interactive Pagination Dots
                Row {
                    ForEach([0, 1, 2, 3], itemGenerator: { pIdx: Int64, _: Int64 =>
                        Column {}
                            .width(if (this.aboutPageIndex == pIdx) { 20 } else { 7 })
                            .height(7)
                            .borderRadius(4)
                            .backgroundColor(Color(if (this.aboutPageIndex == pIdx) { DarkroomTheme.ACCENT } else { 0xFF3A3F4B }))
                            .margin(left: 4, right: 4)
                            .animationStart(AnimateParam(duration: 220, curve: Curve.FastOutSlowIn))
                            .animationEnd()
                            .onClick({ _ =>
                                triggerHapticTick(5)
                                this.aboutPageIndex = pIdx
                            })
                    }, keyGenerator: { pIdx: Int64, _: Int64 => "dot_${pIdx}" })
                }
                .width(100.percent)
                .justifyContent(FlexAlign.Center)
                .alignItems(VerticalAlign.Center)
                .margin(top: 12, bottom: 12)

                // Live Device & License Footer
                Column {
                    Text("设备引擎: ${this.gpuSummary}")
                        .fontSize(9)
                        .fontColor(Color(DarkroomTheme.SUCCESS))
                        .maxLines(1)
                    Text("开源合规: GPL-3.0-or-later · CC BY-SA 4.0 · LibRaw 0.22.2 (LGPL-2.1) · MIT")
                        .fontSize(9)
                        .fontColor(Color(DarkroomTheme.TEXT_MUTED))
                        .margin(top: 2)
                        .maxLines(1)
                }
                .width(100.percent)
                .padding(left: 10, right: 10, top: 8, bottom: 8)
                .backgroundColor(Color(DarkroomTheme.BG_ROOT))
                .borderRadius(9)
                .alignItems(HorizontalAlign.Start)
                .margin(bottom: 12)

                Button("返回物理暗房")
                    .width(100.percent)
                    .height(36)
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(Color(DarkroomTheme.BG_ROOT))
                    .backgroundColor(Color(DarkroomTheme.ACCENT))
                    .borderRadius(10)
                    .onClick({ _ => this.closeAboutModal() })
            }
            .width(90.percent)
            .padding(16)
            .backgroundColor(Color(DarkroomTheme.BG_PANEL))
            .borderRadius(18)
            .borderWidth(1)
            .borderColor(Color(DarkroomTheme.BORDER))
            .alignItems(HorizontalAlign.Start)
            // Absorb card taps so tapping inside the modal doesn't dismiss it
            .onClick({ _ => () })
        }
        .width(100.percent)
        .height(100.percent)
        .backgroundColor(Color(0xC807080A))
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .onClick({ _ => this.closeAboutModal() })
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

            if (this.isExporting) {
                buildExportProgressOverlay()
            }

            if (this.aboutModalOpen) {
                buildAboutModalOverlay()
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
