package ohos_app_cangjie_entry.core

import std.convert.Parsable
import std.fs.Directory
import std.fs.File
import std.fs.Path
import std.fs.exists
import std.sync.Mutex
import kit.AbilityKit.UIAbilityContext
import kit.CoreFileKit.FileIo
import kit.CoreFileKit.OpenMode
import kit.CoreFileKit.getUriFromPath
import kit.PerformanceAnalysisKit.Hilog
import ohos_app_cangjie_entry.ffi.copyFdToFd

public struct ContinuationSnapshot {
    public let recipeText: String
    public let activeTab: Int64
    public let localSkyEv: Float64
    public let localSkyHorizon: Float64
    public let localSubjectEv: Float64
    public let sourceUri: String
    public let isDemo: Bool

    public init(
        recipeText: String,
        activeTab: Int64,
        localSkyEv: Float64,
        localSkyHorizon: Float64,
        localSubjectEv: Float64,
        sourceUri: String,
        isDemo: Bool
    ) {
        this.recipeText = recipeText
        this.activeTab = activeTab
        this.localSkyEv = localSkyEv
        this.localSkyHorizon = localSkyHorizon
        this.localSubjectEv = localSubjectEv
        this.sourceUri = sourceUri
        this.isDemo = isDemo
    }
}

public class AppContextHolder {
    private static let CONTINUE_STATE_FILE: String = "spektralab_continue_state.txt"
    private static let CONTINUE_PHOTO_FILE: String = "spektralab_continue_src.img"

    private static let lock = Mutex()
    private static var abilityCtx: Option<UIAbilityContext> = None
    private static var topInsetVp: Float64 = 38.0
    private static var bottomInsetVp: Float64 = 16.0
    private static var wideGamutActive: Bool = false
    private static var pendingIncomingUri: Option<String> = None
    private static var incomingListener: Option<(String) -> Unit> = None
    private static var pendingQuickAction: Option<(String, String)> = None
    private static var quickActionListener: Option<(String, String) -> Unit> = None
    private static var continuationProvider: Option<() -> ContinuationSnapshot> = None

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

    public static func deliverQuickAction(action: String, arg: String): Unit {
        if (action.isEmpty()) {
            return
        }
        var listenerOpt: Option<(String, String) -> Unit> = None
        synchronized(lock) {
            listenerOpt = quickActionListener
            if (listenerOpt.isNone()) {
                pendingQuickAction = Some((action, arg))
            }
        }
        match (listenerOpt) {
            case Some(cb) => cb(action, arg)
            case None => ()
        }
    }

    public static func consumePendingQuickAction(): Option<(String, String)> {
        synchronized(lock) {
            let cur = pendingQuickAction
            pendingQuickAction = None
            return cur
        }
    }

    public static func setQuickActionListener(listener: Option<(String, String) -> Unit>): Unit {
        synchronized(lock) {
            quickActionListener = listener
        }
    }

    public static func setContinuationProvider(provider: Option<() -> ContinuationSnapshot>): Unit {
        synchronized(lock) {
            continuationProvider = provider
        }
    }

    private static func resolveContinuationDir(ctx: UIAbilityContext): String {
        let distDir = "/data/storage/el2/distributedfiles"
        try {
            let p = Path(distDir)
            if (exists(p)) {
                return distDir
            }
        } catch (_: Exception) {}
        return ctx.filesDir
    }

    public static func saveContinuationSnapshot(ctx: UIAbilityContext): (Bool, String) {
        var providerOpt: Option<() -> ContinuationSnapshot> = None
        synchronized(lock) {
            providerOpt = continuationProvider
        }
        let snap = match (providerOpt) {
            case Some(fn) => fn()
            case None => return (false, "暗房尚未就绪")
        }
        let baseDir = resolveContinuationDir(ctx)
        let statePath = "${baseDir}/${CONTINUE_STATE_FILE}"
        let photoPath = "${baseDir}/${CONTINUE_PHOTO_FILE}"

        var copiedPhoto = false
        if (!snap.isDemo && !snap.sourceUri.isEmpty()) {
            try {
                let srcFile = FileIo.open(snap.sourceUri, mode: OpenMode.READ_ONLY)
                let dstFile = FileIo.open(photoPath, mode: OpenMode.CREATE | OpenMode.READ_WRITE | OpenMode.TRUNC)
                try {
                    let (okCopy, _, _) = copyFdToFd(srcFile.fd, dstFile.fd)
                    copiedPhoto = okCopy
                } finally {
                    FileIo.close(srcFile)
                    FileIo.close(dstFile)
                }
            } catch (e: Exception) {
                Hilog.warn(0xD0059E0, "SpektraLab", "%{public}s", ["Continuation photo copy warn: ${e.message}"])
            }
        }

        let payload = "SPEKTRALAB_CONTINUE_V1\n" +
            "active_tab=${snap.activeTab}\n" +
            "local_sky_ev=${snap.localSkyEv}\n" +
            "local_sky_horizon=${snap.localSkyHorizon}\n" +
            "local_subject_ev=${snap.localSubjectEv}\n" +
            "has_photo=${if (copiedPhoto) { "1" } else { "0" }}\n" +
            "is_demo=${if (snap.isDemo || !copiedPhoto) { "1" } else { "0" }}\n" +
            "---RECIPE---\n" +
            snap.recipeText
        try {
            File.writeTo(Path(statePath), payload.toArray())
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Saved Ability Continuation bundle -> ${statePath} (photo=${copiedPhoto})"])
            return (true, statePath)
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["saveContinuationSnapshot failed: ${e.message}"])
            return (false, e.message)
        }
    }

    public static func loadContinuationSnapshot(ctx: UIAbilityContext): Option<ContinuationSnapshot> {
        let baseDir = resolveContinuationDir(ctx)
        let statePath = "${baseDir}/${CONTINUE_STATE_FILE}"
        let photoPath = "${baseDir}/${CONTINUE_PHOTO_FILE}"
        if (!exists(Path(statePath))) {
            return None
        }
        try {
            let text = String.fromUtf8(File.readFrom(Path(statePath)))
            if (!text.startsWith("SPEKTRALAB_CONTINUE_V1")) {
                return None
            }
            var activeTab: Int64 = 0
            var skyEv: Float64 = 0.0
            var skyH: Float64 = 0.48
            var subjEv: Float64 = 0.0
            var hasPhoto: Bool = false
            var isDemo: Bool = true
            var inRecipe: Bool = false
            var recipeText: String = ""

            for (rawLine in text.split("\n")) {
                let line = rawLine.trimAscii()
                if (inRecipe) {
                    if (!line.isEmpty()) {
                        recipeText += "${line}\n"
                    }
                    continue
                }
                if (line == "---RECIPE---") {
                    inRecipe = true
                    continue
                }
                if (line.startsWith("active_tab=")) {
                    activeTab = Int64.tryParse(line[11..line.size]) ?? 0
                } else if (line.startsWith("local_sky_ev=")) {
                    skyEv = Float64.tryParse(line[13..line.size]) ?? 0.0
                } else if (line.startsWith("local_sky_horizon=")) {
                    skyH = Float64.tryParse(line[18..line.size]) ?? 0.48
                } else if (line.startsWith("local_subject_ev=")) {
                    subjEv = Float64.tryParse(line[17..line.size]) ?? 0.0
                } else if (line.startsWith("has_photo=")) {
                    hasPhoto = (line[10..line.size] == "1")
                } else if (line.startsWith("is_demo=")) {
                    isDemo = (line[8..line.size] == "1")
                }
            }
            let srcUri = if (hasPhoto && exists(Path(photoPath))) {
                getUriFromPath(photoPath)
            } else {
                ""
            }
            return Some(ContinuationSnapshot(recipeText, activeTab, skyEv, skyH, subjEv, srcUri, isDemo || srcUri.isEmpty()))
        } catch (e: Exception) {
            Hilog.warn(0xD0059E0, "SpektraLab", "%{public}s", ["loadContinuationSnapshot warn: ${e.message}"])
            return None
        }
    }
}
