package ohos_app_cangjie_entry.core

import std.collection.ArrayList
import std.collection.HashMap
import std.sync.AtomicBool
import std.sync.AtomicInt32
import std.time.DateTime
import kit.AbilityKit.UIAbilityContext
import kit.AbilityKit.Want
import kit.AbilityKit.WantValueType
import kit.AbilityKit.AbilityResult
import ohos.app.ability.ui_ability.Context
import ohos.app.ability.ui_ability.SystemObjectInteropTypeToJS
import kit.CoreFileKit.FileIo
import kit.CoreFileKit.OpenMode
import kit.CoreFileKit.getUriFromPath
import kit.ImageKit.PixelMap
import kit.ImageKit.Size
import kit.ImageKit.AlphaType
import kit.ImageKit.PixelMapFormat
import kit.ImageKit.ScaleMode
import kit.ImageKit.InitializationOptions
import kit.ImageKit.createPixelMap
import kit.MediaLibraryKit.getPhotoAccessHelper
import kit.MediaLibraryKit.PhotoCreationConfig
import kit.MediaLibraryKit.PhotoType
import kit.MediaLibraryKit.PhotoSubtype
import kit.PerformanceAnalysisKit.Hilog
import ohos.ark_interop.JSCallInfo
import ohos.ark_interop.JSContext
import ohos.ark_interop.JSRuntime
import ohos.ark_interop.JSValue
import ohos.business_exception.BusinessException
import ohos.callback_invoke.Callback1Argument
import ohos.graphics.color_space_manager.ColorSpace as GraphicsColorSpace
import ohos.graphics.color_space_manager.create as createColorSpace
import ohos_app_cangjie_entry.ffi.copyFdToFd

class AssetsCreationCallback <: Callback1Argument<Array<String>> {
    private let srcSandboxPath: String
    private let onDone: (Bool, String) -> Unit

    public init(srcSandboxPath: String, onDone: (Bool, String) -> Unit) {
        this.srcSandboxPath = srcSandboxPath
        this.onDone = onDone
    }

    public func invoke(err: Option<BusinessException>, uris: Array<String>): Unit {
        match (err) {
            case Some(e) =>
                onDone(false, "相册授权取消或失败: ${e.message}")
                return
            case None => ()
        }
        if (uris.size == 0 || uris[0].isEmpty()) {
            onDone(false, "用户取消保存到相册")
            return
        }
        let dstUri = uris[0]
        Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Gallery dialog granted uri=${dstUri}, src=${srcSandboxPath}"])
        try {
            let srcFile = FileIo.open(srcSandboxPath, mode: OpenMode.READ_ONLY)
            // MediaLibrary asset URI returned by showAssetsCreationDialog already exists;
            // MUST open without OpenMode.CREATE (O_CREAT causes EPERM on file://media/Photo/...).
            let dstFile = try {
                FileIo.open(dstUri, mode: OpenMode.READ_WRITE)
            } catch (_: Exception) {
                FileIo.open(dstUri, mode: OpenMode.WRITE_ONLY)
            }
            var copiedBytes: Int64 = 0
            try {
                let (copiedOk, bytes, copyErr) = copyFdToFd(srcFile.fd, dstFile.fd)
                copiedBytes = bytes
                if (!copiedOk) {
                    onDone(false, "写入相册失败: ${copyErr}")
                    return
                }
            } finally {
                FileIo.close(srcFile)
                FileIo.close(dstFile)
            }
            let mbTenth = (copiedBytes * 10) / (1024 * 1024)
            let sizeStr = if (mbTenth >= 10) {
                "${mbTenth / 10}.${mbTenth % 10} MB"
            } else {
                "${copiedBytes / 1024} KB"
            }
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Gallery asset written OK: ${copiedBytes} bytes -> ${dstUri}"])
            onDone(true, "已保存至系统相册 (${sizeStr})")
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["Gallery write failed uri=${dstUri}: ${e.message}"])
            onDone(false, "写入相册失败: ${e.message}")
        }
    }
}

class BatchAssetsCreationCallback <: Callback1Argument<Array<String>> {
    private let srcSandboxPaths: Array<String>
    private let onDone: (Bool, String) -> Unit

    public init(srcSandboxPaths: Array<String>, onDone: (Bool, String) -> Unit) {
        this.srcSandboxPaths = srcSandboxPaths
        this.onDone = onDone
    }

    public func invoke(err: Option<BusinessException>, uris: Array<String>): Unit {
        match (err) {
            case Some(e) =>
                onDone(false, "批量相册授权取消或失败: ${e.message}")
                return
            case None => ()
        }
        if (uris.size == 0) {
            onDone(false, "用户取消整卷保存到相册")
            return
        }
        let n = if (uris.size < srcSandboxPaths.size) { uris.size } else { srcSandboxPaths.size }
        var savedCount: Int64 = 0
        var totalBytes: Int64 = 0
        for (i in 0..n) {
            let srcPath = srcSandboxPaths[i]
            let dstUri = uris[i]
            if (dstUri.isEmpty()) {
                continue
            }
            try {
                let srcFile = FileIo.open(srcPath, mode: OpenMode.READ_ONLY)
                let dstFile = try {
                    FileIo.open(dstUri, mode: OpenMode.READ_WRITE)
                } catch (_: Exception) {
                    FileIo.open(dstUri, mode: OpenMode.WRITE_ONLY)
                }
                try {
                    let (okCopy, bytes, _) = copyFdToFd(srcFile.fd, dstFile.fd)
                    if (okCopy) {
                        savedCount += 1
                        totalBytes += bytes
                    }
                } finally {
                    FileIo.close(srcFile)
                    FileIo.close(dstFile)
                }
            } catch (e: Exception) {
                Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["Batch gallery write #${i} failed: ${e.message}"])
            }
        }
        if (savedCount == 0) {
            onDone(false, "整卷写入相册失败")
            return
        }
        let mbTenth = (totalBytes * 10) / (1024 * 1024)
        let sizeStr = if (mbTenth >= 10) {
            "${mbTenth / 10}.${mbTenth % 10} MB"
        } else {
            "${totalBytes / 1024} KB"
        }
        onDone(true, "整卷 ${savedCount} 张全分辨率成片已保存至系统相册 (${sizeStr})")
    }
}

public class MediaBridge {
    private static var sharedJsRuntime: Option<JSRuntime> = None
    private static var pendingXmageSavePath: String = ""
    private static var pendingXmageSaveUri: String = ""
    private static var pendingXmageCallback: Option<(Option<String>, String) -> Unit> = None
    private static let pendingXmageDelivered = AtomicBool(true)
    private static let pendingXmageEpoch = AtomicInt32(0)

    private static func fileHasImageData(path: String): Bool {
        if (path.isEmpty()) {
            return false
        }
        try {
            if (!FileIo.access(path)) {
                return false
            }
            let f = FileIo.open(path, mode: OpenMode.READ_ONLY)
            try {
                let hdr = Array<UInt8>(32, repeat: 0)
                let n = FileIo.read(f.fd, hdr)
                return n >= 16
            } finally {
                FileIo.close(f)
            }
        } catch (_: Exception) {
            return false
        }
    }

    // Called from MainAbility.onForeground() when returning from HarmonyOS system XMAGE camera picker.
    // Because standalone ark_interop JSRuntime may not pump UIAbility ActivityResult Promises,
    // checking the pre-created savePath on foreground guarantees 100% reliable zero-permission XMAGE import!
    public static func notifyAppForeground(): Unit {
        if (pendingXmageDelivered.load()) {
            return
        }
        let epoch = pendingXmageEpoch.load()
        let path = pendingXmageSavePath
        let uri = pendingXmageSaveUri
        let cbOpt = pendingXmageCallback
        if (path.isEmpty() || uri.isEmpty()) {
            return
        }
        spawn {
            // Poll briefly (up to 600ms) in case CameraPicker is finishing final file flush
            for (_ in 0..6) {
                if (pendingXmageDelivered.load() || pendingXmageEpoch.load() != epoch) {
                    return
                }
                if (fileHasImageData(path)) {
                    if (pendingXmageDelivered.compareAndSwap(false, true)) {
                        pendingXmageCallback = None
                        Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["XMAGE photo detected on foreground: ${uri}"])
                        match (cbOpt) {
                            case Some(cb) => cb(Some(uri), "")
                            case None => ()
                        }
                    }
                    return
                }
                sleep(Duration.millisecond * 100)
            }
            // User likely cancelled XMAGE without taking a photo
            if (pendingXmageEpoch.load() == epoch && pendingXmageDelivered.compareAndSwap(false, true)) {
                pendingXmageCallback = None
                Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["XMAGE returned to foreground with empty savePath (cancelled)"])
                match (cbOpt) {
                    case Some(cb) => cb(None, "已取消拍摄")
                    case None => ()
                }
            }
        }
    }

    public static func getSharedJsContext(): JSContext {
        match (sharedJsRuntime) {
            case Some(rt) => return rt.mainContext
            case None =>
                let rt = JSRuntime()
                let jsCtx = rt.mainContext
                // System JS modules like @ohos.file.picker / ShareKit / cameraPicker call console.info/error;
                // provide a lightweight console shim on globalThis for standalone JSRuntime.
                jsCtx.postJSTask({ =>
                    try {
                        let globalObj = jsCtx.global
                        if (globalObj.getProperty("console").isUndefined()) {
                            let consoleObj = jsCtx.object()
                            let logFn = jsCtx.function({ _: JSContext, info: JSCallInfo =>
                                if (info.count > 0) {
                                    Hilog.info(0xD0059E0, "SpektraLabJS", "%{public}s", [info[0].toString()])
                                }
                                return jsCtx.undefined().toJSValue()
                            })
                            consoleObj.setProperty("log", logFn.toJSValue())
                            consoleObj.setProperty("info", logFn.toJSValue())
                            consoleObj.setProperty("debug", logFn.toJSValue())
                            consoleObj.setProperty("warn", logFn.toJSValue())
                            consoleObj.setProperty("error", logFn.toJSValue())
                            globalObj.setProperty("console", consoleObj.toJSValue())
                        }
                    } catch (_: Exception) {}
                })
                sharedJsRuntime = Some(rt)
                return jsCtx
        }
    }

    // Convert RGBA8888 buffer into a color-managed ArkUI-displayable PixelMap (Display P3 or sRGB)
    public static func createDisplayPixelMap(
        rgba8: Array<UInt8>,
        width: UInt32,
        height: UInt32,
        isDisplayP3!: Bool = false,
        skipColorSpace!: Bool = false
    ): Option<PixelMap> {
        if (rgba8.size == 0 || width == 0 || height == 0) {
            return None
        }
        try {
            let opts = InitializationOptions(
                Size(Int32(height), Int32(width)),
                alphaType: AlphaType.Opaque,
                editable: false,
                pixelFormat: PixelMapFormat.Rgba8888,
                srcPixelFormat: PixelMapFormat.Rgba8888,
                scaleMode: ScaleMode.FitTargetSize
            )
            let pm = createPixelMap(rgba8, opts)
            if (!skipColorSpace) {
                try {
                    let targetCs = if (isDisplayP3) { GraphicsColorSpace.DisplayP3 } else { GraphicsColorSpace.Srgb }
                    pm.setColorSpace(createColorSpace(targetCs))
                } catch (csErr: Exception) {
                    Hilog.warn(0xD0059E0, "SpektraLab", "%{public}s", ["PixelMap.setColorSpace skipped: ${csErr.message}"])
                }
            }
            return Some(pm)
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["createPixelMap failed: ${e.message}"])
            return None
        }
    }

    // Open HarmonyOS System Photo Picker with zero runtime permissions via Want action
    public static func pickPhotoFromGallery(
        ctx: UIAbilityContext,
        onResult: (Option<String>, String) -> Unit
    ): Unit {
        try {
            let params = HashMap<String, WantValueType>()
            params["uri"] = WantValueType.StringValue("singleselect")
            params["maxSelectCount"] = WantValueType.Int64Value(1)
            params["filterMediaType"] = WantValueType.StringValue("FILTER_MEDIA_TYPE_IMAGE")

            let want = Want(
                bundleName: "com.huawei.hmos.photos",
                abilityName: "com.huawei.hmos.photos.MainAbility",
                parameters: params
            )
            ctx.startAbilityForResult(want, { err: Option<BusinessException>, data: Option<AbilityResult> =>
                match (err) {
                    case Some(e) =>
                        Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["PhotoPicker error: ${e.message}"])
                        onResult(None, "相册选择失败: ${e.message}")
                        return
                    case None => ()
                }
                match (data) {
                    case Some(res) =>
                        let retParams = res.want.parameters
                        if (retParams.contains("select-item-list")) {
                            match (retParams["select-item-list"]) {
                                case WantValueType.ArrayValue(items) =>
                                    if (items.size > 0) {
                                        match (items[0]) {
                                            case WantValueType.StringValue(uri) =>
                                                onResult(Some(uri), "")
                                                return
                                            case _ => ()
                                        }
                                    }
                                case WantValueType.StringValue(uri) =>
                                    if (!uri.isEmpty()) {
                                        onResult(Some(uri), "")
                                        return
                                    }
                                case _ => ()
                            }
                        }
                        onResult(None, "未选择图片")
                    case None =>
                        onResult(None, "未选择图片")
                }
            })
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["startAbilityForResult photoPicker failed: ${e.message}"])
            onResult(None, "无法拉起系统相册: ${e.message}")
        }
    }

    // Open HarmonyOS System Photo Picker for multi-photo film roll import (up to maxCount photos)
    public static func pickPhotosBatchFromGallery(
        ctx: UIAbilityContext,
        maxCount: Int64,
        onResult: (Array<String>, String) -> Unit
    ): Unit {
        try {
            let params = HashMap<String, WantValueType>()
            params["uri"] = WantValueType.StringValue("multipleselect")
            params["maxSelectCount"] = WantValueType.Int64Value(maxCount)
            params["filterMediaType"] = WantValueType.StringValue("FILTER_MEDIA_TYPE_IMAGE")

            let want = Want(
                bundleName: "com.huawei.hmos.photos",
                abilityName: "com.huawei.hmos.photos.MainAbility",
                parameters: params
            )
            ctx.startAbilityForResult(want, { err: Option<BusinessException>, data: Option<AbilityResult> =>
                match (err) {
                    case Some(e) =>
                        Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["Batch PhotoPicker error: ${e.message}"])
                        onResult(Array<String>(), "批量选图失败: ${e.message}")
                        return
                    case None => ()
                }
                match (data) {
                    case Some(res) =>
                        let retParams = res.want.parameters
                        let uris = ArrayList<String>()
                        if (retParams.contains("select-item-list")) {
                            match (retParams["select-item-list"]) {
                                case WantValueType.ArrayValue(items) =>
                                    for (item in items) {
                                        match (item) {
                                            case WantValueType.StringValue(u) =>
                                                if (!u.isEmpty()) {
                                                    uris.add(u)
                                                }
                                            case _ => ()
                                        }
                                    }
                                case WantValueType.StringValue(u) =>
                                    if (!u.isEmpty()) {
                                        uris.add(u)
                                    }
                                case _ => ()
                            }
                        }
                        onResult(uris.toArray(), if (uris.size == 0) { "未选择图片" } else { "" })
                    case None =>
                        onResult(Array<String>(), "未选择图片")
                }
            })
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["pickPhotosBatchFromGallery failed: ${e.message}"])
            onResult(Array<String>(), "无法拉起批量选图: ${e.message}")
        }
    }

    // Open official HarmonyOS DocumentViewPicker (@ohos.file.picker) via pure Cangjie ohos.ark_interop
    // so users can pick camera RAW / DNG / ARW / NEF / CR2 / CR3 / RAF files directly from Huawei Files.
    public static func pickRawFile(
        ctx: UIAbilityContext,
        onResult: (Option<String>, String) -> Unit
    ): Unit {
        try {
            let jsCtx = getSharedJsContext()
            jsCtx.postJSTask({ =>
                try {
                    let modVal = jsCtx.requireSystemNativeModule("file.picker")
                    if (modVal.isUndefined() || modVal.isNull()) {
                        onResult(None, "系统文件选择器模块不可用")
                        return
                    }
                    let pickerMod = modVal.asObject()
                    let docPickerCtor = pickerMod.getProperty("DocumentViewPicker").asClass()
                    let baseCtx: Context = ctx
                    let jsAbilityCtx = baseCtx.toJSValue(jsCtx)
                    let docPicker = docPickerCtor.new(jsAbilityCtx).asObject()

                    let opts = jsCtx.object()
                    opts.setProperty("maxSelectNumber", jsCtx.number(Int32(1)).toJSValue())
                    let suffixes = jsCtx.array([
                        jsCtx.string("RAW|.dng,.arw,.nef,.cr2,.cr3,.raf,.orf,.rw2,.pef,.srw,.raw").toJSValue(),
                        jsCtx.string("Film Canister|.spkfilm").toJSValue(),
                        jsCtx.string("Images|.jpg,.jpeg,.png,.heic,.heif").toJSValue()
                    ])
                    opts.setProperty("fileSuffixFilters", suffixes.toJSValue())

                    let promiseVal = docPicker.callMethod("select", [opts.toJSValue()])
                    let promise = promiseVal.asPromise()
                    let onOk = jsCtx.function({ _: JSContext, info: JSCallInfo =>
                        if (info.count > 0 && info[0].isArray()) {
                            let arr = info[0].asArray()
                            if (arr.size > 0) {
                                let uri = arr[0].toString()
                                if (!uri.isEmpty()) {
                                    Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["DocumentViewPicker selected RAW uri=${uri}"])
                                    onResult(Some(uri), "")
                                    return jsCtx.undefined().toJSValue()
                                }
                            }
                        }
                        onResult(None, "未选择 RAW 文件")
                        return jsCtx.undefined().toJSValue()
                    })
                    let onErr = jsCtx.function({ _: JSContext, info: JSCallInfo =>
                        let msg = if (info.count > 0) { info[0].toString() } else { "用户取消" }
                        Hilog.warn(0xD0059E0, "SpektraLab", "%{public}s", ["DocumentViewPicker rejected: ${msg}"])
                        onResult(None, "文件选择失败: ${msg}")
                        return jsCtx.undefined().toJSValue()
                    })
                    promise.then(onOk, onRejected: Some(onErr))
                } catch (e: Exception) {
                    Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["DocumentViewPicker JS interop failed: ${e.message}"])
                    onResult(None, "无法拉起系统文件选择器: ${e.message}")
                }
            })
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["pickRawFile init JSRuntime failed: ${e.message}"])
            onResult(None, "无法拉起系统文件选择器: ${e.message}")
        }
    }

    // Launch HarmonyOS XMAGE native system camera picker (@ohos.multimedia.cameraPicker) with zero permissions
    // and route the full-resolution captured photo straight into our 81-nm Vulkan spectral darkroom!
    public static func captureWithXmageCamera(
        ctx: UIAbilityContext,
        onResult: (Option<String>, String) -> Unit
    ): Unit {
        try {
            let captureDir = "${ctx.filesDir}/camera_shots"
            try {
                if (!FileIo.access(captureDir)) {
                    FileIo.mkdir(captureDir)
                }
            } catch (_: Exception) {}
            let ts = DateTime.now().toUnixTimeStamp().toMilliseconds()
            let savePath = "${captureDir}/xmage_${ts}.jpg"
            // Pre-create writable file as required by @ohos.multimedia.cameraPicker.PickerProfile.saveUri
            let f = FileIo.open(savePath, mode: OpenMode.READ_WRITE | OpenMode.CREATE | OpenMode.TRUNC)
            FileIo.close(f)
            let saveUri = getUriFromPath(savePath)
            let myEpoch = pendingXmageEpoch.fetchAdd(1) + 1
            pendingXmageSavePath = savePath
            pendingXmageSaveUri = saveUri
            pendingXmageCallback = Some(onResult)
            pendingXmageDelivered.store(false)

            let deliverOnce: (Option<String>, String) -> Unit = { uriOpt: Option<String>, msg: String =>
                if (pendingXmageEpoch.load() == myEpoch && pendingXmageDelivered.compareAndSwap(false, true)) {
                    pendingXmageCallback = None
                    onResult(uriOpt, msg)
                }
            }

            let jsCtx = getSharedJsContext()
            jsCtx.postJSTask({ =>
                try {
                    let modVal = jsCtx.requireSystemNativeModule("multimedia.cameraPicker")
                    if (modVal.isUndefined() || modVal.isNull()) {
                        deliverOnce(None, "系统 XMAGE 相机模块不可用")
                        return
                    }
                    let pickerMod = modVal.asObject()
                    let baseCtx: Context = ctx
                    let jsCtxObj = baseCtx.toJSValue(jsCtx)

                    let mediaTypes = jsCtx.array([jsCtx.string("photo").toJSValue()])
                    let profile = jsCtx.object()
                    // CameraPosition.CAMERA_POSITION_BACK = 1
                    profile.setProperty("cameraPosition", jsCtx.number(Int32(1)).toJSValue())
                    profile.setProperty("saveUri", jsCtx.string(saveUri).toJSValue())

                    let promiseVal = pickerMod.callMethod("pick", [jsCtxObj, mediaTypes.toJSValue(), profile.toJSValue()])
                    let promise = promiseVal.asPromise()
                    let onOk = jsCtx.function({ _: JSContext, info: JSCallInfo =>
                        if (info.count > 0 && !info[0].isNull() && !info[0].isUndefined()) {
                            let resObj = info[0].asObject()
                            let resCode = resObj.getProperty("resultCode")
                            let uriVal = resObj.getProperty("resultUri")
                            let uriStr = if (uriVal.isUndefined() || uriVal.isNull()) { "" } else { uriVal.toString() }
                            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["cameraPicker result code=${resCode.toString()} uri=${uriStr}"])
                            if (!uriStr.isEmpty()) {
                                deliverOnce(Some(uriStr), "")
                                return jsCtx.undefined().toJSValue()
                            }
                        }
                        if (fileHasImageData(savePath)) {
                            deliverOnce(Some(saveUri), "")
                        } else {
                            deliverOnce(None, "已取消拍摄")
                        }
                        return jsCtx.undefined().toJSValue()
                    })
                    let onErr = jsCtx.function({ _: JSContext, info: JSCallInfo =>
                        let msg = if (info.count > 0) { info[0].toString() } else { "拍摄失败" }
                        deliverOnce(None, "XMAGE 相机调用失败: ${msg}")
                        return jsCtx.undefined().toJSValue()
                    })
                    promise.then(onOk, onRejected: Some(onErr))
                } catch (e: Exception) {
                    Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["cameraPicker JS interop failed: ${e.message}"])
                    deliverOnce(None, "无法拉起 XMAGE 相机: ${e.message}")
                }
            })
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["captureWithXmageCamera failed: ${e.message}"])
            onResult(None, "XMAGE 相机初始化失败: ${e.message}")
        }
    }

    // Open a picked photo URI for reading and invoke native decoder callback with its fd
    public static func withReadOnlyFd<T>(uri: String, body: (Int32) -> T): Option<T> {
        try {
            let f = FileIo.open(uri, mode: OpenMode.READ_ONLY)
            try {
                return Some(body(f.fd))
            } finally {
                FileIo.close(f)
            }
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["FileIo.open(${uri}) failed: ${e.message}"])
            return None
        }
    }

    // Save a rendered sandbox file into system Gallery via official zero-permission creation dialog
    public static func saveSandboxImageToGallery(
        ctx: UIAbilityContext,
        sandboxPath: String,
        isPng: Bool,
        onDone: (Bool, String) -> Unit
    ): Unit {
        try {
            let helper = getPhotoAccessHelper(ctx)
            let srcUri = getUriFromPath(sandboxPath)
            let ext = if (isPng) { "png" } else { "jpg" }
            let ts = DateTime.now().toUnixTimeStamp().toSeconds()
            let title = "SpektraLab_${ts}"
            let cfg = PhotoCreationConfig(
                ext,
                PhotoType.Image,
                title: title,
                subtype: PhotoSubtype.Default
            )
            helper.showAssetsCreationDialog(
                [srcUri],
                [cfg],
                AssetsCreationCallback(sandboxPath, onDone)
            )
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["showAssetsCreationDialog failed: ${e.message}"])
            onDone(false, "保存弹窗调用失败: ${e.message}")
        }
    }

    // Save multiple rendered film-roll sandbox photos in ONE system gallery confirmation dialog
    public static func saveSandboxImagesBatchToGallery(
        ctx: UIAbilityContext,
        sandboxPaths: Array<String>,
        isPng: Bool,
        onDone: (Bool, String) -> Unit
    ): Unit {
        if (sandboxPaths.size == 0) {
            onDone(false, "没有可保存的成片")
            return
        }
        try {
            let helper = getPhotoAccessHelper(ctx)
            let ext = if (isPng) { "png" } else { "jpg" }
            let ts = DateTime.now().toUnixTimeStamp().toSeconds()
            let srcUris = ArrayList<String>()
            let cfgs = ArrayList<PhotoCreationConfig>()
            for (i in 0..sandboxPaths.size) {
                srcUris.add(getUriFromPath(sandboxPaths[i]))
                let title = "SpektraLab_Roll_${ts}_${i + 1}"
                cfgs.add(PhotoCreationConfig(
                    ext,
                    PhotoType.Image,
                    title: title,
                    subtype: PhotoSubtype.Default
                ))
            }
            helper.showAssetsCreationDialog(
                srcUris.toArray(),
                cfgs.toArray(),
                BatchAssetsCreationCallback(sandboxPaths, onDone)
            )
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["Batch showAssetsCreationDialog failed: ${e.message}"])
            onDone(false, "整卷保存弹窗调用失败: ${e.message}")
        }
    }

    // Save a 16-bit lossless TIFF archive via official @ohos.file.picker.DocumentViewPicker.save (zero storage perms!)
    public static func saveSandboxFileViaDocumentPicker(
        ctx: UIAbilityContext,
        sandboxPath: String,
        suggestedFileName: String,
        onDone: (Bool, String) -> Unit
    ): Unit {
        try {
            let jsCtx = getSharedJsContext()
            jsCtx.postJSTask({ =>
                try {
                    let modVal = jsCtx.requireSystemNativeModule("file.picker")
                    if (modVal.isUndefined() || modVal.isNull()) {
                        onDone(false, "系统文件保存选择器不可用")
                        return
                    }
                    let pickerMod = modVal.asObject()
                    let docPickerCtor = pickerMod.getProperty("DocumentViewPicker").asClass()
                    let baseCtx: Context = ctx
                    let jsAbilityCtx = baseCtx.toJSValue(jsCtx)
                    let docPicker = docPickerCtor.new(jsAbilityCtx).asObject()

                    let opts = jsCtx.object()
                    let names = jsCtx.array([jsCtx.string(suggestedFileName).toJSValue()])
                    opts.setProperty("newFileNames", names.toJSValue())

                    let promiseVal = docPicker.callMethod("save", [opts.toJSValue()])
                    let promise = promiseVal.asPromise()
                    let onOk = jsCtx.function({ _: JSContext, info: JSCallInfo =>
                        if (info.count > 0 && info[0].isArray()) {
                            let arr = info[0].asArray()
                            if (arr.size > 0) {
                                let dstUri = arr[0].toString()
                                if (!dstUri.isEmpty()) {
                                    spawn {
                                        try {
                                            let srcFile = FileIo.open(sandboxPath, mode: OpenMode.READ_ONLY)
                                            let dstFile = try {
                                                FileIo.open(dstUri, mode: OpenMode.READ_WRITE | OpenMode.TRUNC)
                                            } catch (_: Exception) {
                                                FileIo.open(dstUri, mode: OpenMode.READ_WRITE)
                                            }
                                            var copiedBytes: Int64 = 0
                                            try {
                                                let (okCopy, bytes, errCopy) = copyFdToFd(srcFile.fd, dstFile.fd)
                                                copiedBytes = bytes
                                                if (!okCopy) {
                                                    onDone(false, "16-bit 归档写入失败: ${errCopy}")
                                                    return
                                                }
                                            } finally {
                                                FileIo.close(srcFile)
                                                FileIo.close(dstFile)
                                            }
                                            let mbTenth = (copiedBytes * 10) / (1024 * 1024)
                                            let sizeStr = if (mbTenth >= 10) {
                                                "${mbTenth / 10}.${mbTenth % 10} MB"
                                            } else {
                                                "${copiedBytes / 1024} KB"
                                            }
                                            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["16-bit TIFF saved OK: ${copiedBytes} bytes -> ${dstUri}"])
                                            onDone(true, "已导出 16-bit 无损 TIFF 归档 (${sizeStr})")
                                        } catch (e: Exception) {
                                            onDone(false, "16-bit 归档写入失败: ${e.message}")
                                        }
                                    }
                                    return jsCtx.undefined().toJSValue()
                                }
                            }
                        }
                        onDone(false, "已取消保存 16-bit 归档")
                        return jsCtx.undefined().toJSValue()
                    })
                    let onErr = jsCtx.function({ _: JSContext, info: JSCallInfo =>
                        let msg = if (info.count > 0) { info[0].toString() } else { "用户取消" }
                        onDone(false, "保存 16-bit 归档取消: ${msg}")
                        return jsCtx.undefined().toJSValue()
                    })
                    promise.then(onOk, onRejected: Some(onErr))
                } catch (e: Exception) {
                    onDone(false, "无法拉起系统文件保存: ${e.message}")
                }
            })
        } catch (e: Exception) {
            onDone(false, "文件保存模块初始化失败: ${e.message}")
        }
    }
}
