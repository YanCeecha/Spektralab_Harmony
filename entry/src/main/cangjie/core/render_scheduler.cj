package ohos_app_cangjie_entry.core

import std.sync.Mutex
import std.sync.AtomicInt64
import kit.PerformanceAnalysisKit.Hilog
import ohos_app_cangjie_entry.ffi.DecodedPhotoResult
import ohos_app_cangjie_entry.ffi.NativeEngineHost
import ohos_app_cangjie_entry.ffi.RenderedFrame
import ohos_app_cangjie_entry.ffi.VulkanDiagnostics
import ohos_app_cangjie_entry.ffi.probeVulkanDevice
import ohos_app_cangjie_entry.ffi.runEngineSmokeTest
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

    public func openSampleAsync(
        params: FilmParams,
        onOpened: (DecodedPhotoResult) -> Unit,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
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
                scheduleRender(renderParams, "live", 0, onRendered, onError)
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
        onError: (String) -> Unit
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
                        scheduleRender(renderParams, "live", 0, onRendered, onError)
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

    public func exportFullToSandboxAsync(
        params: FilmParams,
        outPath: String,
        exifDate: String,
        filmDisplayName: String,
        onDone: (Bool, String, UInt32, UInt32, Float64) -> Unit
    ): Unit {
        let fullJson = params.toWireJson(true)
        let mime = params.exportFormat
        let quality = params.exportQuality
        let outCs = params.outputColorSpace
        let keepExif = params.exportKeepExif
        host.cancelSession()
        spawn {
            var result = (false, "Engine busy", UInt32(0), UInt32(0), 0.0)
            synchronized(engineMutex) {
                let (okSet, errSet) = host.setParams(fullJson)
                if (!okSet) {
                    result = (false, errSet, UInt32(0), UInt32(0), 0.0)
                } else {
                    result = host.exportFullToPath(outPath, mime, quality, outCs)
                }
            }
            if (result[0] && keepExif && mime == "image/jpeg") {
                // Stamp SpektraLab film metadata into Software tag ONLY (strict 7-bit ASCII for EXIF 0x0131;
                // do NOT backdate DateTimeOriginal so Huawei Gallery keeps the export at the top!)
                stampExportJpegExif(outPath, "SpektraLab Harmony - ${filmDisplayName}", "")
            }
            onDone(result[0], result[1], result[2], result[3], result[4])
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
