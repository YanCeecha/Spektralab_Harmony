package ohos_app_cangjie_entry.core

import std.collection.HashMap
import std.time.DateTime
import kit.AbilityKit.UIAbilityContext
import kit.AbilityKit.Want
import kit.AbilityKit.WantValueType
import kit.AbilityKit.AbilityResult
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
import ohos.business_exception.BusinessException
import ohos.callback_invoke.Callback1Argument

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
        try {
            let srcFile = FileIo.open(srcSandboxPath, mode: OpenMode.READ_ONLY)
            let dstFile = FileIo.open(dstUri, mode: OpenMode.READ_WRITE | OpenMode.CREATE)
            try {
                FileIo.copyFile(srcFile.fd, dstFile.fd)
            } finally {
                FileIo.close(srcFile)
                FileIo.close(dstFile)
            }
            onDone(true, "已保存至系统相册")
        } catch (e: Exception) {
            onDone(false, "写入相册失败: ${e.message}")
        }
    }
}

public class MediaBridge {
    // Convert RGBA8888 buffer into an ArkUI-displayable PixelMap
    public static func createDisplayPixelMap(rgba8: Array<UInt8>, width: UInt32, height: UInt32): Option<PixelMap> {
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
                action: "ohos.want.action.photoPicker",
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
}
