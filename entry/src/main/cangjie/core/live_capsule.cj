package ohos_app_cangjie_entry.core

import std.sync.AtomicInt64
import kit.PerformanceAnalysisKit.Hilog
import ohos.ark_interop.JSCallInfo
import ohos.ark_interop.JSContext
import ohos.ark_interop.JSObject
import ohos.ark_interop.JSValue

// HarmonyOS LiveViewKit ("暗房显影罐"实况窗) + NotificationKit dual-track progress capsule.
// 100% pure Cangjie via ohos.ark_interop (zero ArkTS files).
// Automatically uses LiveViewKit when enabled/entitled on device, and falls back gracefully
// to system NotificationKit developing progress alerts when commercial LiveView entitlement is absent.
public class DarkroomLiveCapsule {
    private static let LIVE_VIEW_ID: Int64 = 2026081
    private static let NOTIFY_ID: Int64 = 2026082
    private var seqCounter: AtomicInt64 = AtomicInt64(1)
    private var liveViewAvailable: Bool = false
    private var liveViewActive: Bool = false
    private var notifyAvailable: Bool = false
    private var statusText: String = "正在检测鸿蒙实况窗通道..."

    public prop statusSummary: String {
        get() { statusText }
    }

    public prop isLiveViewReady: Bool {
        get() { liveViewAvailable }
    }

    private static func loadLiveViewModule(jsCtx: JSContext): Option<JSValue> {
        for (p in [Some("hms"), Option<String>.None]) {
            try {
                let v = jsCtx.requireSystemNativeModule("core.liveview.liveViewManager", prefix: p)
                if (!v.isUndefined() && !v.isNull()) {
                    return Some(v)
                }
            } catch (_: Exception) {}
        }
        return None
    }

    private static func loadNotificationModule(jsCtx: JSContext): Option<JSValue> {
        try {
            let v = jsCtx.requireSystemNativeModule("notificationManager", prefix: Option<String>.None)
            if (!v.isUndefined() && !v.isNull()) {
                return Some(v)
            }
        } catch (_: Exception) {}
        return None
    }

    private static func attachQuietHandlers(jsCtx: JSContext, maybePromise: JSValue, onOk: () -> Unit, onErr: (String) -> Unit): Unit {
        if (maybePromise.isNull() || maybePromise.isUndefined() || !maybePromise.isObject()) {
            return
        }
        try {
            let pObj = maybePromise.asObject()
            let thenFn = pObj.getProperty("then")
            if (thenFn.isFunction()) {
                let okCb = jsCtx.function({ _: JSContext, _: JSCallInfo =>
                    onOk()
                    return jsCtx.undefined().toJSValue()
                })
                let errCb = jsCtx.function({ _: JSContext, info: JSCallInfo =>
                    var msg = "rejected"
                    if (info.count > 0 && !info[0].isNull() && !info[0].isUndefined()) {
                        try {
                            let eObj = info[0].asObject()
                            let codeVal = eObj.getProperty("code")
                            let msgVal = eObj.getProperty("message")
                            msg = "code=${codeVal.toString()} ${msgVal.toString()}"
                        } catch (_: Exception) {
                            msg = info[0].toString()
                        }
                    }
                    onErr(msg)
                    return jsCtx.undefined().toJSValue()
                })
                pObj.callMethod("then", [okCb.toJSValue(), errCb.toJSValue()])
            }
        } catch (_: Exception) {}
    }

    public func probeCapabilities(onStatus: (String) -> Unit): Unit {
        let jsCtx = MediaBridge.getSharedJsContext()
        jsCtx.postJSTask({ =>
            let hasLv = match (loadLiveViewModule(jsCtx)) {
                case Some(_) => true
                case None => false
            }
            let hasNm = match (loadNotificationModule(jsCtx)) {
                case Some(_) => true
                case None => false
            }
            this.liveViewAvailable = hasLv
            this.notifyAvailable = hasNm
            if (hasLv && hasNm) {
                this.statusText = "LiveViewKit 实况窗 + 系统通知双通道已就绪"
            } else if (hasLv) {
                this.statusText = "LiveViewKit 暗房实况窗已就绪"
            } else if (hasNm) {
                this.statusText = "系统显影通知通道已就绪"
            } else {
                this.statusText = "暗房内联显影进度胶囊已就绪"
            }
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["DarkroomLiveCapsule probe: liveView=${hasLv} notify=${hasNm}"])
            onStatus(this.statusText)
        })
    }

    private static func buildLiveViewPayload(
        jsCtx: JSContext,
        seq: Int64,
        title: String,
        detail: String,
        progressPct: Int64
    ): JSValue {
        let pct = if (progressPct < 0) { 0 } else if (progressPct > 100) { 100 } else { progressPct }

        let layoutData = jsCtx.object()
        layoutData.setProperty("layoutType", jsCtx.number(4.0).toJSValue()) // LAYOUT_TYPE_PROGRESS
        layoutData.setProperty("progress", jsCtx.number(Float64(pct)).toJSValue())
        layoutData.setProperty("color", jsCtx.string("#FFE59A3C").toJSValue())
        layoutData.setProperty("backgroundColor", jsCtx.string("#FF232732").toJSValue())
        layoutData.setProperty("lineType", jsCtx.number(0.0).toJSValue())

        let primary = jsCtx.object()
        primary.setProperty("title", jsCtx.string(title).toJSValue())
        primary.setProperty("content", jsCtx.array([
            makeTextSpan(jsCtx, detail)
        ]).toJSValue())
        primary.setProperty("keepTime", jsCtx.number(15.0).toJSValue())
        primary.setProperty("layoutData", layoutData.toJSValue())

        let capsule = jsCtx.object()
        capsule.setProperty("type", jsCtx.number(1.0).toJSValue()) // CAPSULE_TYPE_TEXT
        capsule.setProperty("status", jsCtx.number(1.0).toJSValue())
        capsule.setProperty("title", jsCtx.string("显影 ${pct}%").toJSValue())
        capsule.setProperty("content", jsCtx.string(title).toJSValue())
        capsule.setProperty("backgroundColor", jsCtx.string("#FF181A20").toJSValue())

        let lvData = jsCtx.object()
        lvData.setProperty("primary", primary.toJSValue())
        lvData.setProperty("capsule", capsule.toJSValue())

        let lv = jsCtx.object()
        lv.setProperty("id", jsCtx.number(Float64(LIVE_VIEW_ID)).toJSValue())
        lv.setProperty("event", jsCtx.string("DELIVERY").toJSValue())
        lv.setProperty("sequence", jsCtx.number(Float64(seq)).toJSValue())
        lv.setProperty("liveViewData", lvData.toJSValue())
        return lv.toJSValue()
    }

    private static func makeTextSpan(jsCtx: JSContext, text: String): JSValue {
        let obj = jsCtx.object()
        obj.setProperty("text", jsCtx.string(text).toJSValue())
        obj.setProperty("textColor", jsCtx.string("#FFF3F4F6").toJSValue())
        return obj.toJSValue()
    }

    private static func publishFallbackNotification(
        jsCtx: JSContext,
        nmVal: JSValue,
        title: String,
        detail: String
    ): Unit {
        try {
            let nmObj = nmVal.asObject()
            let normal = jsCtx.object()
            normal.setProperty("title", jsCtx.string(title).toJSValue())
            normal.setProperty("text", jsCtx.string(detail).toJSValue())

            let content = jsCtx.object()
            content.setProperty("notificationContentType", jsCtx.number(0.0).toJSValue())
            content.setProperty("normal", normal.toJSValue())

            let req = jsCtx.object()
            req.setProperty("id", jsCtx.number(Float64(NOTIFY_ID)).toJSValue())
            req.setProperty("content", content.toJSValue())

            let p = nmObj.callMethod("publish", [req.toJSValue()])
            attachQuietHandlers(jsCtx, p, { => () }, { err: String =>
                Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Notification fallback skipped: ${err}"])
            })
        } catch (_: Exception) {}
    }

    public func startDeveloping(title: String, detail: String, progressPct: Int64): Unit {
        let seq = seqCounter.fetchAdd(1)
        let jsCtx = MediaBridge.getSharedJsContext()
        jsCtx.postJSTask({ =>
            match (loadLiveViewModule(jsCtx)) {
                case Some(lvMod) =>
                    try {
                        let lvObj = lvMod.asObject()
                        let payload = buildLiveViewPayload(jsCtx, seq, title, detail, progressPct)
                        let p = lvObj.callMethod("startLiveView", [payload])
                        attachQuietHandlers(jsCtx, p, { =>
                            this.liveViewActive = true
                            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["LiveViewKit developing capsule started (${progressPct}%)"])
                        }, { err: String =>
                            this.liveViewActive = false
                            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["LiveViewKit start fallback (${err}) -> NotificationKit"])
                            match (loadNotificationModule(jsCtx)) {
                                case Some(nm) => publishFallbackNotification(jsCtx, nm, title, "${detail} (${progressPct}%)")
                                case None => ()
                            }
                        })
                    } catch (_: Exception) {}
                case None =>
                    match (loadNotificationModule(jsCtx)) {
                        case Some(nm) => publishFallbackNotification(jsCtx, nm, title, "${detail} (${progressPct}%)")
                        case None => ()
                    }
            }
        })
    }

    public func updateDeveloping(title: String, detail: String, progressPct: Int64): Unit {
        let seq = seqCounter.fetchAdd(1)
        let jsCtx = MediaBridge.getSharedJsContext()
        jsCtx.postJSTask({ =>
            if (!this.liveViewActive) {
                return
            }
            match (loadLiveViewModule(jsCtx)) {
                case Some(lvMod) =>
                    try {
                        let lvObj = lvMod.asObject()
                        let payload = buildLiveViewPayload(jsCtx, seq, title, detail, progressPct)
                        let p = lvObj.callMethod("updateLiveView", [payload])
                        attachQuietHandlers(jsCtx, p, { => () }, { _: String => () })
                    } catch (_: Exception) {}
                case None => ()
            }
        })
    }

    public func finishDeveloping(title: String, detail: String): Unit {
        let seq = seqCounter.fetchAdd(1)
        let jsCtx = MediaBridge.getSharedJsContext()
        jsCtx.postJSTask({ =>
            if (this.liveViewActive) {
                match (loadLiveViewModule(jsCtx)) {
                    case Some(lvMod) =>
                        try {
                            let lvObj = lvMod.asObject()
                            let payload = buildLiveViewPayload(jsCtx, seq, title, detail, 100)
                            let p = lvObj.callMethod("stopLiveView", [payload])
                            attachQuietHandlers(jsCtx, p, { =>
                                this.liveViewActive = false
                                Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["LiveViewKit developing capsule completed"])
                            }, { _: String =>
                                this.liveViewActive = false
                            })
                        } catch (_: Exception) {}
                    case None => ()
                }
            } else {
                match (loadNotificationModule(jsCtx)) {
                    case Some(nm) => publishFallbackNotification(jsCtx, nm, title, detail)
                    case None => ()
                }
            }
        })
    }
}
