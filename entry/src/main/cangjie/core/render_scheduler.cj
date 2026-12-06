package ohos_app_cangjie_entry.core

import std.sync.Mutex
import std.sync.AtomicInt64
import kit.PerformanceAnalysisKit.Hilog
import ohos_app_cangjie_entry.ffi.NativeEngineHost
import ohos_app_cangjie_entry.ffi.RenderedFrame
import ohos_app_cangjie_entry.ffi.VulkanDiagnostics
import ohos_app_cangjie_entry.ffi.probeVulkanDevice
import ohos_app_cangjie_entry.ffi.runEngineSmokeTest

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
    private var pendingTier: String = "live"
    private var hasPendingWork: Bool = false
    private var workerRunning: Bool = false
    private var resourcesDir: String = ""
    private var vulkanInfo: VulkanDiagnostics = probeVulkanDevice()
    private var forceStripedOnMobile: Bool = false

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
                let (s, m) = host.initialize(resDir)
                ok = s
                msg = m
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
        onOpened: (Bool, String, Array<UInt8>, UInt32, UInt32) -> Unit,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        let json = params.toWireJson(forceStripedOnMobile)
        let seq = pendingSeq.fetchAdd(1) + 1
        spawn {
            var ok = false
            var msg = ""
            var origRgba = Array<UInt8>()
            var w: UInt32 = 0
            var h: UInt32 = 0
            synchronized(engineMutex) {
                let r = host.openSampleImage(1280, 800, json)
                ok = r[0]
                msg = r[1]
                origRgba = r[2]
                w = r[3]
                h = r[4]
            }
            onOpened(ok, msg, origRgba, w, h)
            if (ok) {
                scheduleRender(params, "live", onRendered, onError)
            } else {
                onError(msg)
            }
        }
    }

    public func openGalleryUriAsync(
        uri: String,
        params: FilmParams,
        onOpened: (Bool, String, Array<UInt8>, UInt32, UInt32) -> Unit,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        let json = params.toWireJson(forceStripedOnMobile)
        pendingSeq.fetchAdd(1)
        spawn {
            // Decode cap: 4096px long edge for mobile RAM safety while preserving rich ~12-16MP detail
            let decodeCap: UInt32 = if (vulkanInfo.deviceLocalMemoryMB > 0 && vulkanInfo.deviceLocalMemoryMB < 3072) {
                3200
            } else {
                4096
            }
            let openedOpt = MediaBridge.withReadOnlyFd(uri, { fd: Int32 =>
                synchronized(engineMutex) {
                    return host.openImageFromFd(fd, decodeCap, json)
                }
            })
            match (openedOpt) {
                case Some(r) =>
                    onOpened(r[0], r[1], r[2], r[3], r[4])
                    if (r[0]) {
                        scheduleRender(params, "live", onRendered, onError)
                    } else {
                        onError(r[1])
                    }
                case None =>
                    onOpened(false, "无法打开所选相册文件", Array<UInt8>(), 0, 0)
                    onError("无法打开所选相册文件")
            }
        }
    }

    // Latest-Wins coalescing render scheduler: slider drags never pile up stale Vulkan dispatches
    public func scheduleRender(
        params: FilmParams,
        tier: String,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        let json = params.toWireJson(forceStripedOnMobile)
        let seq = pendingSeq.fetchAdd(1) + 1
        var shouldStartWorker = false

        synchronized(queueMutex) {
            pendingParamsJson = json
            pendingTier = tier
            hasPendingWork = true
            if (!workerRunning) {
                workerRunning = true
                shouldStartWorker = true
            }
        }

        if (shouldStartWorker) {
            spawn {
                drainQueue(onRendered, onError)
            }
        }
    }

    // Auto-upgrade to high-resolution preview (3400px) after user pauses slider interaction
    public func schedulePreviewUpgrade(
        params: FilmParams,
        delayMs: Int64,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        let capturedSeq = pendingSeq.load()
        let snapshot = params.clone()
        spawn {
            sleep(Duration.millisecond * delayMs)
            if (pendingSeq.load() == capturedSeq) {
                scheduleRender(snapshot, "preview", onRendered, onError)
            }
        }
    }

    public func solveAutoAsync(
        target: String,
        onSolved: (Bool, String) -> Unit,
        onRendered: (RenderUpdate) -> Unit,
        onError: (String) -> Unit
    ): Unit {
        spawn {
            var ok = false
            var reply = ""
            var frameOpt: Option<RenderedFrame> = None
            synchronized(engineMutex) {
                let (s, r) = host.solve(target)
                ok = s
                reply = r
                if (ok) {
                    let (rok, _, f) = host.renderTier("preview")
                    if (rok) {
                        frameOpt = f
                    }
                }
            }
            onSolved(ok, reply)
            match (frameOpt) {
                case Some(f) => onRendered(RenderUpdate(f, "preview", pendingSeq.fetchAdd(1) + 1))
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
        onDone: (Bool, String, UInt32, UInt32, Float64) -> Unit
    ): Unit {
        // Force striped mode on full-resolution mobile export to respect maxStorageBufferRange
        let fullJson = params.toWireJson(true)
        let mime = params.exportFormat
        let quality = params.exportQuality
        spawn {
            var result = (false, "Engine busy", UInt32(0), UInt32(0), 0.0)
            synchronized(engineMutex) {
                let (okSet, errSet) = host.setParams(fullJson)
                if (!okSet) {
                    result = (false, errSet, UInt32(0), UInt32(0), 0.0)
                } else {
                    result = host.exportFullToPath(outPath, mime, quality)
                }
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
            var tier = "live"
            var seq: Int64 = 0
            synchronized(queueMutex) {
                if (!hasPendingWork) {
                    workerRunning = false
                    return
                }
                json = pendingParamsJson
                tier = pendingTier
                seq = pendingSeq.load()
                hasPendingWork = false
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
                        let (okR, msgR, fOpt) = host.renderTier(tier)
                        renderOk = okR
                        errMsg = msgR
                        frameOpt = fOpt
                    }
                }
            }

            if (renderOk) {
                match (frameOpt) {
                    case Some(frame) =>
                        onRendered(RenderUpdate(frame, tier, seq))
                    case None => ()
                }
            } else if (!errMsg.isEmpty()) {
                Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["Render failed: ${errMsg}"])
                onError(errMsg)
            }
        }
    }
}
