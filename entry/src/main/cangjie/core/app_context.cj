package ohos_app_cangjie_entry.core

import std.sync.Mutex
import kit.AbilityKit.UIAbilityContext

public class AppContextHolder {
    private static let lock = Mutex()
    private static var abilityCtx: Option<UIAbilityContext> = None
    private static var topInsetVp: Float64 = 38.0
    private static var bottomInsetVp: Float64 = 16.0
    private static var wideGamutActive: Bool = false
    private static var pendingIncomingUri: Option<String> = None
    private static var incomingListener: Option<(String) -> Unit> = None

    public static func setContext(ctx: UIAbilityContext): Unit {
        synchronized(lock) {
            abilityCtx = Some(ctx)
        }
    }

    public static func getContext(): Option<UIAbilityContext> {
        synchronized(lock) {
            return abilityCtx
        }
    }

    public static func setSafeAreaInsets(topVp: Float64, bottomVp: Float64): Unit {
        synchronized(lock) {
            topInsetVp = topVp
            bottomInsetVp = bottomVp
        }
    }

    public static func getTopInsetVp(): Float64 {
        synchronized(lock) {
            return topInsetVp
        }
    }

    public static func getBottomInsetVp(): Float64 {
        synchronized(lock) {
            return bottomInsetVp
        }
    }

    public static func setWideGamutActive(enabled: Bool): Unit {
        synchronized(lock) {
            wideGamutActive = enabled
        }
    }

    public static func isWideGamutActive(): Bool {
        synchronized(lock) {
            return wideGamutActive
        }
    }

    public static func deliverIncomingPhotoUri(uri: String): Unit {
        if (uri.isEmpty()) {
            return
        }
        var listenerOpt: Option<(String) -> Unit> = None
        synchronized(lock) {
            listenerOpt = incomingListener
            if (listenerOpt.isNone()) {
                pendingIncomingUri = Some(uri)
            }
        }
        match (listenerOpt) {
            case Some(cb) => cb(uri)
            case None => ()
        }
    }

    public static func consumePendingIncomingPhotoUri(): Option<String> {
        synchronized(lock) {
            let cur = pendingIncomingUri
            pendingIncomingUri = None
            return cur
        }
    }

    public static func setIncomingPhotoListener(listener: Option<(String) -> Unit>): Unit {
        synchronized(lock) {
            incomingListener = listener
        }
    }
}
