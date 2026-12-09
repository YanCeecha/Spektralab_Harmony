package ohos_app_cangjie_entry.core

import std.collection.ArrayList
import std.time.DateTime
import kit.AbilityKit.UIAbilityContext
import kit.CoreFileKit.FileIo
import kit.CoreFileKit.OpenMode
import kit.CoreFileKit.getUriFromPath
import kit.PerformanceAnalysisKit.Hilog
import ohos.app.ability.ui_ability.Context
import ohos.app.ability.ui_ability.SystemObjectInteropTypeToJS
import ohos.ark_interop.JSCallInfo
import ohos.ark_interop.JSContext
import ohos.ark_interop.JSValue
import ohos_app_cangjie_entry.ffi.packRgba8ToJpegPath

public struct FilmCanisterPayload {
    public let title: String
    public let subtitle: String
    public let params: FilmParams

    public init(title: String, subtitle: String, params: FilmParams) {
        this.title = title
        this.subtitle = subtitle
        this.params = params
    }
}

// HarmonyOS ShareKit bridge (100% pure Cangjie via ohos.ark_interop):
// 1. Knock-to-Share ("碰一碰"递胶卷): harmonyShare.on('knockShare', ...)
// 2. System Share Sheet ("递胶卷卡片"): systemShare.ShareController.show(...)
// 3. Portable .spkfilm Film Canister serialization & one-tap receive/load
public class FilmShareBridge {
    private static let CANISTER_MAGIC: String = "SPEKTRALAB_FILM_CANISTER_V2"
    private var knockArmed: Bool = false
    private var statusText: String = "碰一碰递胶卷待命"

    public prop isKnockArmed: Bool {
        get() { knockArmed }
    }

    public prop statusSummary: String {
        get() { statusText }
    }

    public static func encodeCanister(title: String, subtitle: String, params: FilmParams): String {
        return "${CANISTER_MAGIC}\n" +
            "title=${title}\n" +
            "subtitle=${subtitle}\n" +
            params.serializeRecipe() + "\n"
    }

    public static func tryParseCanisterText(text: String): Option<FilmCanisterPayload> {
        let trimmed = text.trimAscii()
        if (!trimmed.startsWith(CANISTER_MAGIC)) {
            return None
        }
        var title = "好友胶卷配方"
        var subtitle = "碰一碰递来的暗房配方"
        let recipeLines = ArrayList<String>()
        var first = true
        for (line in trimmed.split("\n")) {
            let l = line.trimAscii()
            if (first) {
                first = false
                continue
            }
            if (l.isEmpty()) {
                continue
            }
            if (l.startsWith("title=")) {
                title = l[6..l.size]
            } else if (l.startsWith("subtitle=")) {
                subtitle = l[9..l.size]
            } else {
                recipeLines.add(l)
            }
        }
        var recipeBody = ""
        for (rl in recipeLines) {
            recipeBody += "${rl}\n"
        }
        let parsed = FilmParams.deserializeRecipe(recipeBody)
        return Some(FilmCanisterPayload(title, subtitle, parsed))
    }

    public static func tryReadCanisterFromUri(uri: String): Option<FilmCanisterPayload> {
        if (uri.isEmpty()) {
            return None
        }
        let lower = uri.toAsciiLower()
        // Fast reject known image extensions unless .spkfilm or .txt
        if (lower.endsWith(".jpg") || lower.endsWith(".jpeg") || lower.endsWith(".png") ||
            lower.endsWith(".heic") || lower.endsWith(".heif") || lower.endsWith(".dng") ||
            lower.endsWith(".arw") || lower.endsWith(".nef") || lower.endsWith(".cr2") ||
            lower.endsWith(".cr3") || lower.endsWith(".raf") || lower.endsWith(".orf") ||
            lower.endsWith(".rw2") || lower.endsWith(".webp")) {
            return None
        }
        try {
            let f = FileIo.open(uri, mode: OpenMode.READ_ONLY)
            try {
                let buf = Array<UInt8>(4096, repeat: 0)
                let readN = FileIo.read(f.fd, buf)
                if (readN <= 0) {
                    return None
                }
                let text = String.fromUtf8(buf[0..readN])
                return tryParseCanisterText(text)
            } finally {
                FileIo.close(f)
            }
        } catch (_: Exception) {
            return None
        }
    }

    private static func writeCanisterFiles(
        ctx: UIAbilityContext,
        title: String,
        subtitle: String,
        params: FilmParams,
        thumbRgba: Array<UInt8>,
        thumbW: UInt32,
        thumbH: UInt32,
        isP3: Bool
    ): (String, String, String) {
        let shareDir = "${ctx.filesDir}/film_share"
        try {
            if (!FileIo.access(shareDir)) {
                FileIo.mkdir(shareDir)
            }
        } catch (_: Exception) {}

        let ts = DateTime.now().toUnixTimeStamp().toSeconds()
        let canisterPath = "${shareDir}/${params.filmStock}_${ts}.spkfilm"
        let canisterContent = encodeCanister(title, subtitle, params)
        let bytes = canisterContent.toArray()
        let f = FileIo.open(canisterPath, mode: OpenMode.READ_WRITE | OpenMode.CREATE | OpenMode.TRUNC)
        try {
            FileIo.write(f.fd, bytes)
        } finally {
            FileIo.close(f)
        }
        let canisterUri = getUriFromPath(canisterPath)

        var thumbUri = ""
        if (thumbRgba.size > 0 && thumbW > 0 && thumbH > 0) {
            let thumbPath = "${shareDir}/canister_preview.jpg"
            let (okPack, _) = packRgba8ToJpegPath(thumbRgba, thumbW, thumbH, thumbPath, UInt8(82), isP3)
            if (okPack) {
                thumbUri = getUriFromPath(thumbPath)
            }
        }
        return (canisterUri, thumbUri, canisterContent)
    }

    private static func loadSystemShareModule(jsCtx: JSContext): Option<JSValue> {
        // Pure Cangjie HAP has no .abc pandafile; ONLY use requireSystemNativeModule (never requireArkModule)!
        for (p in [Some("hms"), Option<String>.None]) {
            try {
                let v = jsCtx.requireSystemNativeModule("collaboration.systemShare", prefix: p)
                if (!v.isUndefined() && !v.isNull()) {
                    Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Loaded systemShare native module OK"])
                    return Some(v)
                }
            } catch (_: Exception) {}
        }
        return None
    }

    private static func loadHarmonyShareModule(jsCtx: JSContext): Option<JSValue> {
        for (p in [Some("hms"), Option<String>.None]) {
            try {
                let v = jsCtx.requireSystemNativeModule("collaboration.harmonyShare", prefix: p)
                if (!v.isUndefined() && !v.isNull()) {
                    Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Loaded harmonyShare native module OK"])
                    return Some(v)
                }
            } catch (_: Exception) {}
        }
        return None
    }

    private static func buildSharedData(
        jsCtx: JSContext,
        sysShareMod: JSValue,
        title: String,
        subtitle: String,
        canisterUri: String,
        thumbUri: String
    ): JSValue {
        let modObj = sysShareMod.asObject()
        let sharedDataCtor = modObj.getProperty("SharedData").asClass()
        let record = jsCtx.object()
        record.setProperty("utd", jsCtx.string("general.plain-text").toJSValue())
        record.setProperty("uri", jsCtx.string(canisterUri).toJSValue())
        record.setProperty("title", jsCtx.string("胶卷配方 · ${title}").toJSValue())
        record.setProperty("description", jsCtx.string("SpektraLab 81波长物理暗房 · ${subtitle}").toJSValue())
        if (!thumbUri.isEmpty()) {
            record.setProperty("thumbnailUri", jsCtx.string(thumbUri).toJSValue())
        }
        return sharedDataCtor.new(record.toJSValue())
    }

    // Arm HarmonyOS Knock-to-Share ("碰一碰"递胶卷) while Darkroom is in foreground
    public func armKnockToShare(
        ctx: UIAbilityContext,
        getSnapshot: () -> (String, String, FilmParams, Array<UInt8>, UInt32, UInt32, Bool),
        onStatus: (Bool, String) -> Unit
    ): Unit {
        let jsCtx = MediaBridge.getSharedJsContext()
        jsCtx.postJSTask({ =>
            match (loadHarmonyShareModule(jsCtx)) {
                case Some(hsMod) =>
                    match (loadSystemShareModule(jsCtx)) {
                        case Some(ssMod) =>
                            try {
                                let hsObj = hsMod.asObject()
                                let knockCb = jsCtx.function({ _: JSContext, info: JSCallInfo =>
                                    if (info.count > 0 && !info[0].isNull() && !info[0].isUndefined()) {
                                        try {
                                            let (title, sub, p, rgba, w, h, isP3) = getSnapshot()
                                            let (canisterUri, thumbUri, _) = writeCanisterFiles(ctx, title, sub, p, rgba, w, h, isP3)
                                            let dataVal = buildSharedData(jsCtx, ssMod, title, sub, canisterUri, thumbUri)
                                            let target = info[0].asObject()
                                            target.callMethod("share", [dataVal])
                                            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Knock-to-Share sent film canister: ${title}"])
                                        } catch (se: Exception) {
                                            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["Knock-to-Share callback failed: ${se.message}"])
                                        }
                                    }
                                    return jsCtx.undefined().toJSValue()
                                })
                                hsObj.callMethod("on", [jsCtx.string("knockShare").toJSValue(), knockCb.toJSValue()])
                                this.knockArmed = true
                                this.statusText = "鸿蒙碰一碰已就绪 · 轻碰手机顶递胶卷"
                                Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["HarmonyShare knockShare listener armed!"])
                                onStatus(true, this.statusText)
                            } catch (e: Exception) {
                                this.knockArmed = false
                                this.statusText = "碰一碰暂不可用 (${e.message})"
                                Hilog.warn(0xD0059E0, "SpektraLab", "%{public}s", ["armKnockToShare error: ${e.message}"])
                                onStatus(false, this.statusText)
                            }
                        case None =>
                            this.knockArmed = false
                            this.statusText = "系统 ShareKit 模块未导出"
                            onStatus(false, this.statusText)
                    }
                case None =>
                    this.knockArmed = false
                    this.statusText = "系统 HarmonyShare 模块未导出"
                    onStatus(false, this.statusText)
            }
        })
    }

    public func disarmKnockToShare(): Unit {
        if (!this.knockArmed) {
            return
        }
        this.knockArmed = false
        let jsCtx = MediaBridge.getSharedJsContext()
        jsCtx.postJSTask({ =>
            match (loadHarmonyShareModule(jsCtx)) {
                case Some(hsMod) =>
                    try {
                        hsMod.asObject().callMethod("off", [jsCtx.string("knockShare").toJSValue()])
                    } catch (_: Exception) {}
                case None => ()
            }
        })
    }

    // Open official HarmonyOS System Share Panel ("递胶卷卡片" -> 华为分享 / 碰一碰 / 好友)
    public func openSystemShareSheet(
        ctx: UIAbilityContext,
        title: String,
        subtitle: String,
        params: FilmParams,
        thumbRgba: Array<UInt8>,
        thumbW: UInt32,
        thumbH: UInt32,
        isP3: Bool,
        onDone: (Bool, String) -> Unit
    ): Unit {
        try {
            let (canisterUri, thumbUri, _) = writeCanisterFiles(ctx, title, subtitle, params, thumbRgba, thumbW, thumbH, isP3)
            let jsCtx = MediaBridge.getSharedJsContext()
            jsCtx.postJSTask({ =>
                match (loadSystemShareModule(jsCtx)) {
                    case Some(ssMod) =>
                        try {
                            let dataVal = buildSharedData(jsCtx, ssMod, title, subtitle, canisterUri, thumbUri)
                            let ctrlCtor = ssMod.asObject().getProperty("ShareController").asClass()
                            let controller = ctrlCtor.new(dataVal).asObject()
                            let baseCtx: Context = ctx
                            let jsAbilityCtx = baseCtx.toJSValue(jsCtx)
                            let opts = jsCtx.object()
                            // SharePreviewMode.DEFAULT = 0 (card), SelectionMode.SINGLE = 0
                            opts.setProperty("previewMode", jsCtx.number(Int32(0)).toJSValue())
                            opts.setProperty("selectionMode", jsCtx.number(Int32(0)).toJSValue())
                            let promiseVal = controller.callMethod("show", [jsAbilityCtx, opts.toJSValue()])
                            let promise = promiseVal.asPromise()
                            let onOk = jsCtx.function({ _: JSContext, _: JSCallInfo =>
                                onDone(true, "已拉起鸿蒙分享卡片 · 传递「${title}」胶卷")
                                return jsCtx.undefined().toJSValue()
                            })
                            let onErr = jsCtx.function({ _: JSContext, info: JSCallInfo =>
                                let msg = if (info.count > 0) { info[0].toString() } else { "分享取消" }
                                onDone(false, "系统分享失败: ${msg}")
                                return jsCtx.undefined().toJSValue()
                            })
                            promise.then(onOk, onRejected: Some(onErr))
                        } catch (e: Exception) {
                            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["ShareController.show failed: ${e.message}"])
                            onDone(false, "拉起分享面板失败: ${e.message}")
                        }
                    case None =>
                        onDone(false, "当前系统未找到 ShareKit 模块")
                }
            })
        } catch (e: Exception) {
            onDone(false, "打包胶卷配方失败: ${e.message}")
        }
    }
}
