package ohos_app_cangjie_entry.core

import std.collection.ArrayList
import std.sync.AtomicBool
import std.sync.AtomicInt64
import std.sync.Mutex
import kit.PerformanceAnalysisKit.Hilog
import ohos_app_cangjie_entry.ffi.DecodedPhotoResult
import ohos_app_cangjie_entry.ffi.NativeEngineHost
import ohos_app_cangjie_entry.ffi.RenderedFrame
import ohos_app_cangjie_entry.ffi.VulkanDiagnostics
import ohos_app_cangjie_entry.ffi.probeVulkanDevice
import ohos_app_cangjie_entry.ffi.runEngineSmokeTest
import ohos_app_cangjie_entry.ffi.runLumenBenchmark
import ohos_app_cangjie_entry.ffi.setupEdgeFonts
import ohos_app_cangjie_entry.ffi.stampExportJpegExif

public struct RenderUpdate {
    public let frame: RenderedFrame
    public let tier: String
    public let seq: Int64

    public init(frame: RenderedFrame, tier: String, seq: Int64) {
        this.frame = frame
        this.tier = tier
        this.seq = seq
    }
}

public class RenderScheduler {
    private let engineMutex = Mutex()
    private let queueMutex = Mutex()
    private let host = NativeEngineHost()

    private var pendingSeq = AtomicInt64(0)
    private var pendingParamsJson: String = ""
    private var pendingShootSig: String = ""
    private var pendingTier: String = "live"
    private var pendingOutputColorSpace: String = "sRGB"
    private var pendingPreferReprint: Bool = false
    private var pendingCoalesceMs: Int64 = 0
    private var hasPendingWork: Bool = false
    private var workerRunning: Bool = false
    private var lastRenderedShootSig: String = ""
    private var lastRenderedTier: String = ""
    private var lastOutputColorSpace: String = "sRGB"
    private let exportCancelled = AtomicBool(false)
    private let exportActive = AtomicBool(false)
    private var resourcesDir: String = ""
    private var vulkanInfo: VulkanDiagnostics = probeVulkanDevice()
    private var forceStripedOnMobile: Bool = false

    public func getLatestSeq(): Int64 {
        return pendingSeq.load()
    }

    public func getVulkanInfo(): VulkanDiagnostics {
        return vulkanInfo
    }

    public func getResourcesDir(): String {
        return resourcesDir
    }

    public func getBuildInfo(): String {
        synchronized(engineMutex) {
            return host.getBuildInfo()
        }
    }

    public func getMemoryReportJson(): String {
        synchronized(engineMutex) {
            return host.getMemoryReportJson()
        }
    }

    public func initEngineAsync(
        resDir: String,
        onDone: (Bool, String, VulkanDiagnostics) -> Unit
    ): Unit {
        resourcesDir = resDir
        spawn {
            let vk = probeVulkanDevice()
            vulkanInfo = vk
            forceStripedOnMobile = vk.shouldUseStriped
            if (!vk.available) {
                onDone(false, "Vulkan 不可用: ${vk.errorMessage}", vk)
                return
            }
            var ok = false
            var msg = ""
            synchronized(engineMutex) {
                setupEdgeFonts(resDir)
                let scannedCount = StockCatalog.loadFromResourcesDir(resDir)
                Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Dynamic StockCatalog loaded: ${scannedCount} measured profiles"])
                let (s, m) = host.initialize(resDir)
                ok = s
                msg = m
                if (ok) {
                    let warmed = host.warmUp("kodak_portra_400", "kodak_portra_endura")
                    Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Engine warm_up Portra 400 + Endura: ${warmed}"])
                }
            }
            onDone(ok, msg, vk)
        }
    }

    public func runSmokeTestAsync(onDone: (String) -> Unit): Unit {
        let dir = resourcesDir
        spawn {
            let report = runEngineSmokeTest(dir)
            onDone(report)
        }
    }

    public func runLumenBenchmarkAsync(onDone: (String) -> Unit): Unit {
        spawn {
            var report = ""
            synchronized(engineMutex) {
                report = runLumenBenchmark()
            }
            onDone(report)
        }
    }

    public func openSampleAsync(
        params: FilmParams,
        onOpened: (DecodedPhotoResult) -> Unit,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit,
        skipInitialRender!: Bool = false
    ): Unit {
        let renderParams = params.clone()
        if (renderParams.overscanActive) {
            renderParams.applyOverscanGateCrop(renderParams.overscanFormat, 1280, 800)
        } else if (renderParams.cropPreset != "原比例") {
            renderParams.applyCropAspect(renderParams.cropPreset, 1280, 800)
        }
        let dstIsP3 = (renderParams.outputColorSpace == "Display P3")
        lastOutputColorSpace = renderParams.outputColorSpace
        pendingSeq.fetchAdd(1)
        host.cancelSession()
        spawn {
            var res = DecodedPhotoResult.fail("Engine busy")
            synchronized(engineMutex) {
                res = host.openSampleImage(1280, 800, dstIsP3, { inCs: String, isLin: Bool =>
                    renderParams.inputColorSpace = inCs
                    renderParams.inputCctfDecoding = !isLin
                    return renderParams.toWireJson(forceStripedOnMobile)
                })
                lastRenderedShootSig = ""
                lastRenderedTier = ""
            }
            onOpened(res)
            if (res.ok) {
                renderParams.inputColorSpace = res.inputColorSpace
                renderParams.inputCctfDecoding = !res.inputIsLinear
                if (renderParams.overscanActive) {
                    renderParams.applyOverscanGateCrop(renderParams.overscanFormat, res.width, res.height)
                } else if (renderParams.cropPreset != "原比例") {
                    renderParams.applyCropAspect(renderParams.cropPreset, res.width, res.height)
                }
                if (!res.exifDate.isEmpty()) {
                    renderParams.dateImprintText = FilmParams.formatExifDateToQuartz(res.exifDate)
                }
                if (!skipInitialRender) {
                    scheduleRender(renderParams, "live", 0, onRendered, onError)
                }
            } else {
                onError(res.message)
            }
        }
    }

    public func openGalleryUriAsync(
        uri: String,
        params: FilmParams,
        onOpened: (DecodedPhotoResult) -> Unit,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit,
        skipInitialRender!: Bool = false
    ): Unit {
        let renderParams = params.clone()
        let dstIsP3 = (renderParams.outputColorSpace == "Display P3")
        lastOutputColorSpace = renderParams.outputColorSpace
        pendingSeq.fetchAdd(1)
        host.cancelSession()
        spawn {
            let decodeCap: UInt32 = if (vulkanInfo.deviceLocalMemoryMB > 0 && vulkanInfo.deviceLocalMemoryMB < 3072) {
                3200
            } else {
                4096
            }
            let openedOpt = MediaBridge.withReadOnlyFd(uri, { fd: Int32 =>
                synchronized(engineMutex) {
                    let r = host.openImageFromFd(fd, decodeCap, dstIsP3, { inCs: String, isLin: Bool =>
                        renderParams.inputColorSpace = inCs
                        renderParams.inputCctfDecoding = !isLin
                        return renderParams.toWireJson(forceStripedOnMobile)
                    })
                    lastRenderedShootSig = ""
                    lastRenderedTier = ""
                    return r
                }
            })
            match (openedOpt) {
                case Some(res) =>
                    onOpened(res)
                    if (res.ok) {
                        renderParams.inputColorSpace = res.inputColorSpace
                        renderParams.inputCctfDecoding = !res.inputIsLinear
                        if (renderParams.overscanActive) {
                            renderParams.applyOverscanGateCrop(renderParams.overscanFormat, res.width, res.height)
                        } else if (renderParams.cropPreset != "原比例") {
                            renderParams.applyCropAspect(renderParams.cropPreset, res.width, res.height)
                        }
                        if (!res.exifDate.isEmpty()) {
                            renderParams.dateImprintText = FilmParams.formatExifDateToQuartz(res.exifDate)
                        }
                        if (!skipInitialRender) {
                            scheduleRender(renderParams, "live", 0, onRendered, onError)
                        }
                    } else {
                        onError(res.message)
                    }
                case None =>
                    let failRes = DecodedPhotoResult.fail("无法打开所选相册或 RAW 文件")
                    onOpened(failRes)
                    onError(failRes.message)
            }
        }
    }

    // Latest-Wins coalescing scheduler with immediate spk_cancel on stale in-flight renders!
    public func scheduleRender(
        params: FilmParams,
        tier: String,
        coalesceMs: Int64,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        let json = params.toWireJson(forceStripedOnMobile)
        let shootSig = params.shootLayerSignature(forceStripedOnMobile)
        let outCs = params.outputColorSpace
        let allowReprint = !params.scanFilm
        pendingSeq.fetchAdd(1)
        var shouldStartWorker = false
        var shouldCancelCurrent = false

        synchronized(queueMutex) {
            pendingParamsJson = json
            pendingShootSig = shootSig
            pendingTier = tier
            pendingOutputColorSpace = outCs
            pendingPreferReprint = allowReprint
            pendingCoalesceMs = coalesceMs
            hasPendingWork = true
            if (!workerRunning) {
                workerRunning = true
                shouldStartWorker = true
            } else {
                shouldCancelCurrent = true
            }
        }

        // Immediately cancel any stale render between Vulkan nodes so new edits never queue behind old work
        if (shouldCancelCurrent) {
            host.cancelSession()
        }

        if (shouldStartWorker) {
            spawn {
                drainQueue(onRendered, onError)
            }
        }
    }

    // Fast 3D LUT instant print stock preview (<40ms) followed by fast live-tier spectral reprint
    public func switchPrintStockFast(
        params: FilmParams,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        let printStock = params.printStock
        let snapshot = params.clone()
        let lutSeq = pendingSeq.fetchAdd(1) + 1
        host.cancelSession()
        spawn {
            var lutFrame: Option<RenderedFrame> = None
            synchronized(engineMutex) {
                if (host.hasSession && !snapshot.scanFilm) {
                    let (okLut, _, fOpt) = host.previewStockLut(printStock, "live")
                    if (okLut) {
                        lutFrame = fOpt
                    }
                }
            }
            match (lutFrame) {
                case Some(f) => onRendered(RenderUpdate(f, "lut", lutSeq))
                case None => ()
            }
            scheduleRender(snapshot, "live", 0, onRendered, onError)
        }
    }

    // V3.5 Clean-Room LumenOptics Vulkan 1.3 Compute GPU Live Render (<25ms on Maleoon 920C!)
    public func scheduleLumenRender(
        presetId: String,
        params: FilmParams,
        skyEv: Float32,
        skyHorizon: Float32,
        subjectEv: Float32,
        brushFloats: Array<Float32>,
        brushCount: UInt32,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        let p = params.clone()
        let seq = pendingSeq.fetchAdd(1) + 1
        host.cancelSession()
        spawn {
            if (pendingSeq.load() != seq) {
                return
            }
            var ok = false
            var msg = ""
            var usedGpu = false
            var frameOpt: Option<RenderedFrame> = None
            synchronized(engineMutex) {
                if (pendingSeq.load() != seq) {
                    return
                }
                let (s, m, gpu, f) = host.renderLumenV3(
                    presetId,
                    p.outputColorSpace,
                    Float32(p.exposureCompensationEv),
                    Float32(p.densityCurveGamma),
                    Float32(p.halationAmount),
                    p.halationActive,
                    Float32(p.diffusionStrength),
                    p.diffusionActive,
                    Float32(p.grainAmount),
                    p.grainActive,
                    Float32(p.filmFormatMm),
                    Float32(p.yFilterShift),
                    Float32(p.mFilterShift),
                    Float32(p.printExposure),
                    p.cameraFilter,
                    p.overscanActive,
                    p.overscanFormat,
                    p.dateImprintActive,
                    p.dateImprintText,
                    skyEv,
                    skyHorizon,
                    subjectEv,
                    brushFloats,
                    brushCount
                )
                ok = s
                msg = m
                usedGpu = gpu
                frameOpt = f
            }
            if (pendingSeq.load() != seq) {
                return
            }
            match (frameOpt) {
                case Some(f) => onRendered(RenderUpdate(f, if (usedGpu) { "lumen_gpu" } else { "lumen_cpu" }, seq))
                case None =>
                    if (!ok && !msg.isEmpty()) {
                        onError(msg)
                    }
            }
        }
    }

    public func exportLumenFullToSandboxAsync(
        presetId: String,
        presetName: String,
        params: FilmParams,
        sandboxOutPath: String,
        exifDate: String,
        onProgress: (String, Float64) -> Unit,
        onDone: (Bool, String, UInt32, UInt32, Float64) -> Unit
    ): Unit {
        let p = params.clone()
        spawn {
            onProgress("LumenOptics V3.5 Vulkan GPU 全分辨率 16-bit 物理计算中...", 35.0)
            var res: (Bool, String, UInt32, UInt32, Float64) = (false, "Engine busy", 0, 0, 0.0)
            synchronized(engineMutex) {
                let sw = "SpektraLab LumenOptics V3.5 (${presetName})"
                res = host.exportLumenV3ToPath(
                    presetId,
                    p.outputColorSpace,
                    Float32(p.exposureCompensationEv),
                    Float32(p.densityCurveGamma),
                    Float32(p.halationAmount),
                    p.halationActive,
                    Float32(p.diffusionStrength),
                    p.diffusionActive,
                    Float32(p.grainAmount),
                    p.grainActive,
                    Float32(p.filmFormatMm),
                    Float32(p.yFilterShift),
                    Float32(p.mFilterShift),
                    Float32(p.printExposure),
                    p.cameraFilter,
                    p.overscanActive,
                    p.overscanFormat,
                    p.dateImprintActive,
                    p.dateImprintText,
                    sandboxOutPath,
                    p.exportFormat,
                    p.exportQuality,
                    sw
                )
                if (res[0] && p.exportFormat == "image/jpeg" && p.exportKeepExif) {
                    stampExportJpegExif(sandboxOutPath, sw, exifDate)
                }
            }
            onProgress("LumenOptics V3.5 编码写入完成", 95.0)
            onDone(res[0], res[1], res[2], res[3], res[4])
        }
    }

    // Phase 2.1-B: Clean-Room Linear Pre-Emulsion Physical Dodge & Burn
    // Applies Sky GND + Subject radial + darkroom brush strokes in linear irradiance space
    // BEFORE 81-nm emulsion H&D curves, halation, and grain, then re-renders live tier.
    public func applyLocalExposureAsync(
        params: FilmParams,
        skyEv: Float32,
        skyHorizon: Float32,
        subjectEv: Float32,
        subjectCx: Float32,
        subjectCy: Float32,
        brushFloats: Array<Float32>,
        brushCount: UInt32,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        let renderParams = params.clone()
        let wireJson = renderParams.toWireJson(forceStripedOnMobile)
        let outCs = renderParams.outputColorSpace
        lastOutputColorSpace = outCs
        let seq = pendingSeq.fetchAdd(1) + 1
        host.cancelSession()
        spawn {
            // Brief coalescing check if user is rapidly dragging a local-exposure slider
            if (pendingSeq.load() != seq) {
                return
            }
            var okReopen = false
            var reopenMsg = ""
            var frameOpt: Option<RenderedFrame> = None
            synchronized(engineMutex) {
                if (pendingSeq.load() != seq) {
                    return
                }
                let (s, m) = host.reopenWithLocalExposure(
                    wireJson,
                    skyEv,
                    skyHorizon,
                    subjectEv,
                    subjectCx,
                    subjectCy,
                    brushFloats,
                    brushCount
                )
                okReopen = s
                reopenMsg = m
                if (okReopen) {
                    lastRenderedShootSig = ""
                    lastRenderedTier = ""
                    Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Pre-emulsion local exposure applied: sky=${skyEv}EV subj=${subjectEv}EV brushes=${brushCount}"])
                    let (rok, rerr, f) = host.renderTier("live", preferReprint: false, outputColorSpace: outCs)
                    if (rok) {
                        frameOpt = f
                    } else if (rerr != "CANCELLED") {
                        reopenMsg = rerr
                    }
                }
            }
            if (pendingSeq.load() != seq) {
                return
            }
            match (frameOpt) {
                case Some(f) =>
                    onRendered(RenderUpdate(f, "live", seq))
                case None =>
                    if (!okReopen && !reopenMsg.isEmpty() && reopenMsg != "CANCELLED") {
                        onError(reopenMsg)
                    }
            }
        }
    }

    // RFC-023 Scene Latitude: measure real dynamic range & auto-apply physical highlight/shadow roll-off
    public func applyAutoSceneLatitudeAsync(
        enable: Bool,
        onDone: (Bool, String) -> Unit,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        let seq = pendingSeq.fetchAdd(1) + 1
        host.cancelSession()
        spawn {
            if (!enable) {
                var okOff = false
                var frameOpt: Option<RenderedFrame> = None
                synchronized(engineMutex) {
                    let (s, _) = host.setParams("{\"scene_latitude_active\":false}")
                    okOff = s
                    if (s) {
                        let (rok, _, f) = host.renderTier("live", outputColorSpace: lastOutputColorSpace)
                        if (rok) {
                            frameOpt = f
                        }
                    }
                }
                onDone(okOff, if (okOff) { "已关闭宽容度压缩" } else { "关闭失败" })
                match (frameOpt) {
                    case Some(f) => onRendered(RenderUpdate(f, "live", seq))
                    case None => ()
                }
                return
            }

            var ok = false
            var summary = ""
            var frameOpt: Option<RenderedFrame> = None
            synchronized(engineMutex) {
                let (s, reply) = host.measureSceneLatitude("{}")
                if (!s) {
                    summary = reply
                } else {
                    let deltaOpt = extractJsonObjectField(reply, "params_delta")
                    match (deltaOpt) {
                        case Some(deltaJson) =>
                            let (okSet, errSet) = host.setParams(deltaJson)
                            if (okSet) {
                                ok = true
                                summary = "已按当前胶片特性曲线完成高光/暗部物理宽容度保护"
                                let (rok, _, f) = host.renderTier("live", outputColorSpace: lastOutputColorSpace)
                                if (rok) {
                                    frameOpt = f
                                }
                            } else {
                                summary = errSet
                            }
                        case None =>
                            ok = true
                            summary = "当前画面反差已在胶片安全宽容度内，无需压缩"
                    }
                }
            }
            onDone(ok, summary)
            match (frameOpt) {
                case Some(f) => onRendered(RenderUpdate(f, "live", seq))
                case None =>
                    if (!ok) {
                        onError(summary)
                    }
            }
        }
    }

    private static func extractJsonObjectField(json: String, fieldName: String): Option<String> {
        let needle = "\"${fieldName}\""
        let idxOpt = json.indexOf(needle)
        match (idxOpt) {
            case None => return None
            case Some(startIdx) =>
                let bytes = json.toArray()
                var i = startIdx + needle.size
                while (i < bytes.size && bytes[i] != UInt8(b'{')) {
                    if (bytes[i] == UInt8(b'n') && i + 3 < bytes.size && bytes[i + 1] == UInt8(b'u')) {
                        return None
                    }
                    i += 1
                }
                if (i >= bytes.size) {
                    return None
                }
                let objStart = i
                var depth: Int64 = 0
                var inStr = false
                var escaped = false
                while (i < bytes.size) {
                    let ch = bytes[i]
                    if (inStr) {
                        if (escaped) {
                            escaped = false
                        } else if (ch == UInt8(b'\\')) {
                            escaped = true
                        } else if (ch == UInt8(b'"')) {
                            inStr = false
                        }
                    } else {
                        if (ch == UInt8(b'"')) {
                            inStr = true
                        } else if (ch == UInt8(b'{')) {
                            depth += 1
                        } else if (ch == UInt8(b'}')) {
                            depth -= 1
                            if (depth == 0) {
                                return Some(String.fromUtf8(bytes[objStart..(i + 1)]))
                            }
                        }
                    }
                    i += 1
                }
                return None
        }
    }

    public func solveAutoAsync(
        target: String,
        onSolved: (Bool, String) -> Unit,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        let seq = pendingSeq.fetchAdd(1) + 1
        host.cancelSession()
        spawn {
            var ok = false
            var reply = ""
            var frameOpt: Option<RenderedFrame> = None
            synchronized(engineMutex) {
                let (s, r) = host.solve(target)
                ok = s
                reply = r
                if (ok) {
                    let (rok, _, f) = host.renderTier("live", preferReprint: true, outputColorSpace: lastOutputColorSpace)
                    if (rok) {
                        frameOpt = f
                    }
                }
            }
            onSolved(ok, reply)
            match (frameOpt) {
                case Some(f) => onRendered(RenderUpdate(f, "live", seq))
                case None =>
                    if (!ok) {
                        onError(reply)
                    }
            }
        }
    }

    public static func formatEngineStage(rawStage: String): String {
        if (rawStage.isEmpty()) { return "81 波长 Vulkan 光谱计算中..." }
        if (rawStage.contains("film") || rawStage.contains("exposure")) { return "底片乳剂光谱曝光与显影..." }
        if (rawStage.contains("halation") || rawStage.contains("diffusion") || rawStage.contains("blur")) { return "物理光晕与光学扩散模拟..." }
        if (rawStage.contains("grain")) { return "银盐微粒统计物理合成..." }
        if (rawStage.contains("print") || rawStage.contains("enlarger")) { return "暗房放大机相纸光学印相..." }
        if (rawStage.contains("scan") || rawStage.contains("glare")) { return "底片扫描仪与广色域映射..." }
        if (rawStage.contains("overscan") || rawStage.contains("edge")) { return "胶片片边齿孔与日期曝光..." }
        return "81 波长暗房冲印 (${rawStage})..."
    }

    public func cancelActiveExport(): Unit {
        exportCancelled.store(true)
        host.cancelSession()
    }

    public func exportFullToSandboxAsync(
        params: FilmParams,
        outPath: String,
        exifDate: String,
        filmDisplayName: String,
        onProgress: (String, Float64) -> Unit,
        onDone: (Bool, String, UInt32, UInt32, Float64) -> Unit
    ): Unit {
        let fullJson = params.toWireJson(true)
        let mime = params.exportFormat
        let quality = params.exportQuality
        let outCs = params.outputColorSpace
        let keepExif = params.exportKeepExif
        exportCancelled.store(false)
        exportActive.store(true)
        host.cancelSession()

        // Background progress poller via upstream spk_progress()
        spawn {
            while (exportActive.load()) {
                let (st, pct) = host.queryProgress()
                let clamped = if (pct < 2.0) { 2.0 } else if (pct > 96.0) { 96.0 } else { pct }
                onProgress(formatEngineStage(st), clamped)
                sleep(Duration.millisecond * 140)
            }
        }

        spawn {
            var result = (false, "Engine busy", UInt32(0), UInt32(0), 0.0)
            synchronized(engineMutex) {
                if (exportCancelled.load()) {
                    result = (false, "已取消导出", UInt32(0), UInt32(0), 0.0)
                } else {
                    let (okSet, errSet) = host.setParams(fullJson)
                    if (!okSet) {
                        result = (false, errSet, UInt32(0), UInt32(0), 0.0)
                    } else if (mime == "image/tiff") {
                        onProgress("正在写入 16-bit 无损 TIFF 归档...", 92.0)
                        result = host.exportFullToTiffPath(
                            outPath,
                            "SpektraLab Harmony - ${filmDisplayName} (16-bit)",
                            outCs
                        )
                    } else {
                        result = host.exportFullToPath(outPath, mime, quality, outCs)
                    }
                }
            }
            exportActive.store(false)
            if (result[0] && keepExif && mime == "image/jpeg") {
                // Stamp SpektraLab film metadata into Software tag ONLY (strict 7-bit ASCII for EXIF 0x0131;
                // do NOT backdate DateTimeOriginal so Huawei Gallery keeps the export at the top!)
                stampExportJpegExif(outPath, "SpektraLab Harmony - ${filmDisplayName}", "")
            }
            if (result[0]) {
                onProgress("冲印完成 · 正在保存...", 100.0)
            }
            onDone(result[0], result[1], result[2], result[3], result[4])
        }
    }

    // Batch develop & export an entire Film Roll at full resolution with live progress + cancellation!
    public func exportRollBatchToSandboxAsync(
        items: Array<PhotoRollItem>,
        outDir: String,
        isPng: Bool,
        onProgress: (String, Float64) -> Unit,
        onDone: (Bool, String, Array<String>) -> Unit
    ): Unit {
        let total = items.size
        if (total == 0) {
            onDone(false, "胶卷卷轴为空", Array<String>())
            return
        }
        exportCancelled.store(false)
        exportActive.store(true)
        host.cancelSession()

        let ext = if (isPng) { "png" } else { "jpg" }
        let mime = if (isPng) { "image/png" } else { "image/jpeg" }

        spawn {
            let exportedPaths = ArrayList<String>()
            var failReason = ""
            for (i in 0..total) {
                if (exportCancelled.load()) {
                    failReason = "已取消整卷冲印（已完成 ${exportedPaths.size}/${total} 张）"
                    break
                }
                let item = items[i]
                let frameParams = item.params.clone()
                let basePct = (Float64(i) / Float64(total)) * 100.0
                onProgress("整卷冲印 ${i + 1}/${total} · 正在解码 ${item.title}...", basePct + 3.0)

                let outPath = "${outDir}/roll_export_${i + 1}.${ext}"
                var frameOk = false
                synchronized(engineMutex) {
                    var opened: DecodedPhotoResult = DecodedPhotoResult.fail("解码失败")
                    let dstIsP3 = (frameParams.outputColorSpace == "Display P3")
                    if (item.isDemo) {
                        opened = host.openSampleImage(1280, 800, dstIsP3, { inCs: String, isLin: Bool =>
                            frameParams.inputColorSpace = inCs
                            frameParams.inputCctfDecoding = !isLin
                            return frameParams.toWireJson(true)
                        })
                    } else {
                        let decodeCap: UInt32 = if (vulkanInfo.deviceLocalMemoryMB > 0 && vulkanInfo.deviceLocalMemoryMB < 3072) {
                            3200
                        } else {
                            4096
                        }
                        match (MediaBridge.withReadOnlyFd<DecodedPhotoResult>(item.uri, { fd: Int32 =>
                            return host.openImageFromFd(fd, decodeCap, dstIsP3, { inCs: String, isLin: Bool =>
                                frameParams.inputColorSpace = inCs
                                frameParams.inputCctfDecoding = !isLin
                                return frameParams.toWireJson(true)
                            })
                        })) {
                            case Some(r) => opened = r
                            case None => ()
                        }
                    }
                    if (!opened.ok) {
                        failReason = "${item.title} 解码失败: ${opened.message}"
                    } else {
                        frameParams.inputColorSpace = opened.inputColorSpace
                        frameParams.inputCctfDecoding = !opened.inputIsLinear
                        if (frameParams.overscanActive) {
                            frameParams.applyOverscanGateCrop(frameParams.overscanFormat, opened.width, opened.height)
                        } else if (frameParams.cropPreset != "原比例") {
                            frameParams.applyCropAspect(frameParams.cropPreset, opened.width, opened.height)
                        }
                        if (!opened.exifDate.isEmpty()) {
                            frameParams.dateImprintText = FilmParams.formatExifDateToQuartz(opened.exifDate)
                        }
                        let (okSet, errSet) = host.setParams(frameParams.toWireJson(true))
                        if (!okSet) {
                            failReason = "${item.title} 参数失败: ${errSet}"
                        } else {
                            let midPct = ((Float64(i) + 0.5) / Float64(total)) * 100.0
                            onProgress("整卷冲印 ${i + 1}/${total} · 81 波长显影 ${item.title}...", midPct)
                            let (okExp, msgExp, _, _, _) = host.exportFullToPath(
                                outPath, mime, frameParams.exportQuality, frameParams.outputColorSpace
                            )
                            if (okExp) {
                                frameOk = true
                                if (!isPng && frameParams.exportKeepExif) {
                                    let stockName = match (StockCatalog.findFilm(frameParams.filmStock)) {
                                        case Some(s) => s.displayName
                                        case None => frameParams.filmStock
                                    }
                                    stampExportJpegExif(outPath, "SpektraLab Harmony - ${stockName}", "")
                                }
                            } else {
                                failReason = if (exportCancelled.load()) {
                                    "已取消整卷冲印（已完成 ${exportedPaths.size}/${total} 张）"
                                } else {
                                    "${item.title} 冲印失败: ${msgExp}"
                                }
                            }
                        }
                    }
                }
                if (frameOk) {
                    exportedPaths.add(outPath)
                } else {
                    break
                }
            }
            exportActive.store(false)
            if (exportedPaths.size == total) {
                onProgress("整卷 ${total} 张冲印完成 · 正在入库...", 100.0)
                onDone(true, "整卷 ${total} 张冲印完成", exportedPaths.toArray())
            } else if (exportedPaths.size > 0 && exportCancelled.load()) {
                onDone(false, failReason, exportedPaths.toArray())
            } else {
                onDone(false, if (failReason.isEmpty()) { "整卷冲印失败" } else { failReason }, exportedPaths.toArray())
            }
        }
    }

    public func trimGpuMemory(): UInt64 {
        synchronized(engineMutex) {
            return host.trimPool(0)
        }
    }

    public func shutdown(): Unit {
        host.cancelSession()
        synchronized(engineMutex) {
            host.destroy()
        }
    }

    private func drainQueue(
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        while (true) {
            var json = ""
            var shootSig = ""
            var tier = "live"
            var outCs = "sRGB"
            var allowReprint = false
            var coalesceMs: Int64 = 0
            var seq: Int64 = 0
            synchronized(queueMutex) {
                if (!hasPendingWork) {
                    workerRunning = false
                    return
                }
                json = pendingParamsJson
                shootSig = pendingShootSig
                tier = pendingTier
                outCs = pendingOutputColorSpace
                allowReprint = pendingPreferReprint
                coalesceMs = pendingCoalesceMs
                seq = pendingSeq.load()
                hasPendingWork = false
            }

            // Brief coalescing window during continuous slider drags to skip intermediate throws
            if (coalesceMs > 0) {
                sleep(Duration.millisecond * coalesceMs)
                if (pendingSeq.load() != seq) {
                    continue
                }
            }

            var renderOk = false
            var errMsg = ""
            var frameOpt: Option<RenderedFrame> = None

            synchronized(engineMutex) {
                if (host.hasSession) {
                    let (okSet, msgSet) = host.setParams(json)
                    if (!okSet) {
                        errMsg = msgSet
                    } else {
                        let canFastReprint = allowReprint && !lastRenderedShootSig.isEmpty() &&
                            (shootSig == lastRenderedShootSig) && (tier == lastRenderedTier)
                        let (okR, msgR, fOpt) = host.renderTier(tier, preferReprint: canFastReprint, outputColorSpace: outCs)
                        renderOk = okR
                        errMsg = msgR
                        frameOpt = fOpt
                        if (renderOk) {
                            lastRenderedShootSig = shootSig
                            lastRenderedTier = tier
                            lastOutputColorSpace = outCs
                        }
                    }
                }
            }

            if (renderOk) {
                match (frameOpt) {
                    case Some(frame) =>
                        onRendered(RenderUpdate(frame, tier, seq))
                    case None => ()
                }
            } else if (errMsg == "CANCELLED") {
                // Intentionally cancelled by a newer user edit; loop immediately to pick up latest work
                continue
            } else if (!errMsg.isEmpty()) {
                Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["Render failed: ${errMsg}"])
                onError(errMsg)
            }
        }
    }
}
