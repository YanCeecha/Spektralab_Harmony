package ohos_app_cangjie_entry.core

import std.sync.AtomicBool
import std.sync.AtomicInt32
import std.time.DateTime
import kit.AbilityKit.UIAbilityContext
import kit.CameraKit.CameraDevice
import kit.CameraKit.CameraFormat
import kit.CameraKit.CameraInput
import kit.CameraKit.CameraPosition
import kit.CameraKit.ExposureMode
import kit.CameraKit.FocusMode
import kit.CameraKit.PhotoSession
import kit.CameraKit.PreviewOutput
import kit.CameraKit.Profile
import kit.CameraKit.SceneMode
import kit.CameraKit.getCameraManager
import kit.CoreFileKit.FileIo
import kit.CoreFileKit.getUriFromPath
import kit.ImageKit.PixelMap
import kit.PerformanceAnalysisKit.Hilog
import ohos.ability_access_ctrl.AbilityAccessCtrl
import ohos.business_exception.BusinessException
import ohos.security.permission_request_result.PermissionRequestResult
import ohos_app_cangjie_entry.ffi.camReceiverPollCapture
import ohos_app_cangjie_entry.ffi.camReceiverPollPreview
import ohos_app_cangjie_entry.ffi.camReceiverRequestCapture
import ohos_app_cangjie_entry.ffi.camReceiverStart
import ohos_app_cangjie_entry.ffi.camReceiverStop
import ohos_app_cangjie_entry.ffi.camReceiverUpdateConfig

// 100% Pure Cangjie Dual-Track Physical Film Rangefinder Camera:
// - Camera control via kit.CameraKit (CameraInput / PreviewOutput / PhotoSession / AF / AE / Zoom)
// - Zero-copy DMA preview & full-res shutter via OH_ImageReceiverNative C FFI (zero SurfaceBuffer leaks, zero GC churn)
// - Shutter captures full-res neutral Display P3 frame -> 81-nm Vulkan spectral darkroom!
public class RangefinderFilmCamera {
    private var camInput: Option<CameraInput> = None
    private var previewOut: Option<PreviewOutput> = None
    private var session: Option<PhotoSession> = None

    private let active = AtomicBool(false)
    private let sessionEpoch = AtomicInt32(0)
    private let filmStyleCode = AtomicInt32(1)
    private var sensorRotation: Int32 = 90
    private var isFrontCamera: Bool = false
    private var captureDirPath: String = ""
    private var currentZoom: Float64 = 1.0

    public prop isRunning: Bool {
        get() { active.load() }
    }

    public prop usingFrontCamera: Bool {
        get() { isFrontCamera }
    }

    public static func filmStyleForStock(filmId: String): Int32 {
        match (StockCatalog.findFilm(filmId)) {
            case Some(s) =>
                if (s.category == "黑白 B&W") {
                    return 6
                }
                if (s.isSlide) {
                    return 5
                }
            case None => ()
        }
        if (filmId.contains("800t") || filmId.contains("500t") || filmId.contains("cinestill") || filmId.contains("tungsten")) {
            return 3
        }
        if (filmId.contains("fuji") || filmId.contains("superia") || filmId.contains("pro_400h")) {
            return 4
        }
        if (filmId.contains("gold") || filmId.contains("ultramax") || filmId.contains("colorplus") || filmId.contains("ektar")) {
            return 2
        }
        if (filmId.contains("portra")) {
            return 1
        }
        return 1
    }

    public func setFilmStock(filmId: String): Unit {
        let style = filmStyleForStock(filmId)
        filmStyleCode.store(style)
        if (active.load()) {
            camReceiverUpdateConfig(this.sensorRotation, this.isFrontCamera, style)
        }
    }

    public func requestCameraPermissionAndStart(
        ctx: UIAbilityContext,
        front: Bool,
        filmId: String,
        onFrame: (PixelMap) -> Unit,
        onCaptured: (String) -> Unit,
        onState: (Bool, String) -> Unit
    ): Unit {
        setFilmStock(filmId)
        try {
            let atMgr = AbilityAccessCtrl.createAtManager()
            atMgr.requestPermissionsFromUser(
                ctx,
                ["ohos.permission.CAMERA"],
                { err: Option<BusinessException>, res: Option<PermissionRequestResult> =>
                    match (err) {
                        case Some(e) =>
                            onState(false, "相机权限申请失败: ${e.message}")
                            return
                        case None => ()
                    }
                    var granted = false
                    match (res) {
                        case Some(r) =>
                            if (r.authResults.size > 0 && r.authResults[0] == 0) {
                                granted = true
                            }
                        case None => ()
                    }
                    if (!granted) {
                        onState(false, "需要授予相机权限才能开启旁轴胶片取景器（也可点击 XMAGE 免权限快拍）")
                        return
                    }
                    startInternal(ctx, front, onFrame, onCaptured, onState)
                }
            )
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["requestCameraPermission failed: ${e.message}"])
            onState(false, "无法申请相机权限: ${e.message}")
        }
    }

    private func pickBestPreviewProfile(profiles: Array<Profile>): Option<Profile> {
        var bestOpt: Option<Profile> = None
        var bestScore: Int64 = 1000000000
        for (p in profiles) {
            if (p.format != CameraFormat.CameraFormatYuv420Sp) {
                continue
            }
            let w = Int64(p.size.width)
            let h = Int64(p.size.height)
            if (w < 480 || h < 360 || w > 1920 || h > 1440) {
                continue
            }
            // Prefer 4:3 near 1280x960 for crisp viewfinder + fast full-res capture
            let aspectPenalty = if (w * 3 == h * 4) { 0 } else { 400 }
            let diff = if (w >= 1280) { w - 1280 } else { 1280 - w }
            let score = diff + aspectPenalty
            if (score < bestScore) {
                bestScore = score
                bestOpt = Some(p)
            }
        }
        match (bestOpt) {
            case Some(_) => return bestOpt
            case None =>
                for (p in profiles) {
                    if (p.format == CameraFormat.CameraFormatYuv420Sp) {
                        return Some(p)
                    }
                }
                return if (profiles.size > 0) { Some(profiles[0]) } else { None }
        }
    }

    private func startInternal(
        ctx: UIAbilityContext,
        front: Bool,
        onFrame: (PixelMap) -> Unit,
        onCaptured: (String) -> Unit,
        onState: (Bool, String) -> Unit
    ): Unit {
        stop()
        this.isFrontCamera = front
        this.currentZoom = 1.0
        this.captureDirPath = "${ctx.filesDir}/camera_shots"
        try {
            if (!FileIo.access(this.captureDirPath)) {
                FileIo.mkdir(this.captureDirPath)
            }
        } catch (_: Exception) {}

        try {
            let mgr = getCameraManager(ctx)
            let cameras = mgr.getSupportedCameras()
            if (cameras.size == 0) {
                onState(false, "未检测到可用摄像头")
                return
            }

            let targetPos = if (front) { CameraPosition.CameraPositionFront } else { CameraPosition.CameraPositionBack }
            var selectedCam: CameraDevice = cameras[0]
            for (c in cameras) {
                if (c.cameraPosition == targetPos) {
                    selectedCam = c
                    break
                }
            }
            this.sensorRotation = Int32(selectedCam.cameraOrientation)
            if (this.sensorRotation == 0) {
                this.sensorRotation = if (front) { 270 } else { 90 }
            }

            let cap = mgr.getSupportedOutputCapability(selectedCam, SceneMode.NormalPhoto)
            let profOpt = pickBestPreviewProfile(cap.previewProfiles)
            let prof = match (profOpt) {
                case Some(p) => p
                case None =>
                    onState(false, "摄像头无可用 YUV 预览配置")
                    return
            }

            let profW = UInt32(prof.size.width)
            let profH = UInt32(prof.size.height)
            let rot = this.sensorRotation
            let style = this.filmStyleCode.load()

            let (okRec, surfaceIdOrErr) = camReceiverStart(profW, profH, rot, front, style)
            if (!okRec || surfaceIdOrErr.isEmpty()) {
                onState(false, "原生相机接收器创建失败: ${surfaceIdOrErr}")
                return
            }

            let input = mgr.createCameraInput(selectedCam)
            input.open()
            let preview = mgr.createPreviewOutput(prof, surfaceIdOrErr)

            let rawSess = mgr.createSession(SceneMode.NormalPhoto)
            let photoSess = match (rawSess as PhotoSession) {
                case Some(ps) => ps
                case None =>
                    input.close()
                    camReceiverStop()
                    onState(false, "无法创建 PhotoSession")
                    return
            }

            photoSess.beginConfig()
            photoSess.addInput(input)
            photoSess.addOutput(preview)
            photoSess.commitConfig()

            try {
                photoSess.setFocusMode(FocusMode.FocusModeContinuousAuto)
            } catch (_: Exception) {}
            try {
                photoSess.setExposureMode(ExposureMode.ExposureModeContinuousAuto)
            } catch (_: Exception) {}

            this.camInput = Some(input)
            this.previewOut = Some(preview)
            this.session = Some(photoSess)
            let myEpoch = this.sessionEpoch.fetchAdd(1) + 1
            this.active.store(true)

            photoSess.start()
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s",
                ["Rangefinder camera started (NDK zero-copy): ${profW}x${profH} rot=${rot} front=${front} sid=${surfaceIdOrErr}"])
            onState(true, "${profW}×${profH} · 实时胶片取景")

            // Lightweight preview/capture polling loop reusing a single RGBA8888 buffer (zero GC churn)
            let rnorm = ((rot % 360) + 360) % 360
            let estW = if (rnorm == 90 || rnorm == 270) { profH / 2 } else { profW / 2 }
            let estH = if (rnorm == 90 || rnorm == 270) { profW / 2 } else { profH / 2 }
            let bufSize = Int64(estW) * Int64(estH) * 4

            spawn {
                let previewBuf = Array<UInt8>(if (bufSize > 0) { bufSize } else { 480 * 640 * 4 }, repeat: 0)
                var lastSeq: UInt64 = 0
                while (this.active.load() && this.sessionEpoch.load() == myEpoch) {
                    // 1. Check if shutter capture finished
                    let (capState, capMsg) = camReceiverPollCapture()
                    if (capState == 1 && !capMsg.isEmpty()) {
                        let uri = getUriFromPath(capMsg)
                        onCaptured(uri)
                        break
                    } else if (capState < 0) {
                        Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["Shutter capture failed: ${capMsg}"])
                        onState(true, "快门捕获失败: ${capMsg}")
                    }

                    // 2. Poll latest live film-LUT preview frame
                    let (newSeq, pw, ph) = camReceiverPollPreview(lastSeq, previewBuf)
                    if (newSeq > 0 && pw > 0 && ph > 0) {
                        lastSeq = newSeq
                        let exactBytes = Int64(pw) * Int64(ph) * 4
                        let frameData = if (exactBytes == previewBuf.size) {
                            previewBuf
                        } else {
                            previewBuf.slice(0, exactBytes)
                        }
                        match (MediaBridge.createDisplayPixelMap(frameData, pw, ph, isDisplayP3: false, skipColorSpace: true)) {
                            case Some(pm) => onFrame(pm)
                            case None => ()
                        }
                    }

                    sleep(Duration.millisecond * 10)
                }
            }
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["Rangefinder start failed: ${e.message}"])
            stop()
            onState(false, "旁轴相机启动失败: ${e.message}")
        }
    }

    public func triggerShutter(framelineMode!: Int32 = 0): Unit {
        if (active.load() && !this.captureDirPath.isEmpty()) {
            let ts = DateTime.now().toUnixTimeStamp().toMilliseconds()
            let outPath = "${this.captureDirPath}/rangefinder_${ts}.jpg"
            camReceiverRequestCapture(outPath, framelineMode)
        }
    }

    public func setZoomRatio(ratio: Float64): Float64 {
        match (this.session) {
            case Some(s) =>
                try {
                    let rng = s.getZoomRatioRange()
                    var clamped = ratio
                    if (rng.size >= 2) {
                        if (clamped < rng[0]) { clamped = rng[0] }
                        if (clamped > rng[1]) { clamped = rng[1] }
                    }
                    s.setZoomRatio(clamped)
                    this.currentZoom = clamped
                    return clamped
                } catch (_: Exception) {
                    return this.currentZoom
                }
            case None => return 1.0
        }
    }

    public func stop(): Unit {
        active.store(false)
        this.sessionEpoch.fetchAdd(1)
        match (this.session) {
            case Some(s) =>
                try { s.stop() } catch (_: Exception) {}
                try { s.release() } catch (_: Exception) {}
            case None => ()
        }
        this.session = None
        match (this.previewOut) {
            case Some(p) =>
                try { p.release() } catch (_: Exception) {}
            case None => ()
        }
        this.previewOut = None
        match (this.camInput) {
            case Some(inp) =>
                try { inp.close() } catch (_: Exception) {}
            case None => ()
        }
        this.camInput = None
        camReceiverStop()
    }
}
