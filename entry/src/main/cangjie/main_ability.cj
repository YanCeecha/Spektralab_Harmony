package ohos_app_cangjie_entry

import kit.PerformanceAnalysisKit.Hilog
import kit.AbilityKit.Want
import kit.AbilityKit.WantValueType
import kit.AbilityKit.UIAbility
import kit.AbilityKit.LaunchParam
import kit.AbilityKit.LaunchReason
import kit.ArkUI.WindowStage
import ohos.window.AvoidAreaType
import ohos.window.SystemBarProperties
import ohos.window.ColorSpace as WindowColorSpace
import ohos.display.getDefaultDisplaySync
import ohos_app_cangjie_entry.core.AppContextHolder
import ohos_app_cangjie_entry.core.MediaBridge

class MainAbility <: UIAbility {
    public init() {
        super()
        registerSelf()
    }

    private func extractWantStringParam(want: Want, key: String): String {
        match (want.parameters.get(key)) {
            case Some(v) =>
                match (v) {
                    case WantValueType.StringValue(s) => return s
                    case _ => return ""
                }
            case None => return ""
        }
    }

    private func handleIncomingWant(want: Want, isContinuation: Bool): Unit {
        if (isContinuation) {
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Ability Continuation triggered: scheduling distributed darkroom restore"])
            AppContextHolder.deliverQuickAction("continue_restore", "")
            return
        }
        let spkAction = extractWantStringParam(want, "spk_action")
        let spkFilm = extractWantStringParam(want, "spk_film")
        if (!spkAction.isEmpty()) {
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Quick Shortcut / Intent action=${spkAction} arg=${spkFilm}"])
            AppContextHolder.deliverQuickAction(spkAction, spkFilm)
        } else if (want.action == "spektralab.action.CAMERA") {
            AppContextHolder.deliverQuickAction("camera", "")
        } else if (want.action == "spektralab.action.PORTRA") {
            AppContextHolder.deliverQuickAction("film", "kodak_portra_400")
        } else if (want.action == "spektralab.action.IMPORT_RAW") {
            AppContextHolder.deliverQuickAction("import_raw", "")
        }
        let uri = want.uri
        if (!uri.isEmpty()) {
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Incoming photo URI from system: ${uri}"])
            AppContextHolder.deliverIncomingPhotoUri(uri)
        }
    }

    public override func onForeground(): Unit {
        MediaBridge.notifyAppForeground()
    }

    public override func onBackground(): Unit {
        // Automatically persist latest darkroom state to distributedfiles on background
        // so HarmonyOS Ability Continuation (Phone <-> MatePad / PC) always has a fresh snapshot.
        let (ok, info) = AppContextHolder.saveContinuationSnapshot(this.context)
        if (ok) {
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Auto-saved distributed darkroom snapshot on background: ${info}"])
        }
    }

    public override func onCreate(want: Want, launchParam: LaunchParam): Unit {
        AppContextHolder.setContext(this.context)
        Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["MainAbility onCreate: ${want.abilityName}"])
        var isCont = false
        match (launchParam.launchReason) {
            case LaunchReason.StartAbility => Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["LaunchReason: START_ABILITY"])
            case LaunchReason.Continuation =>
                Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["LaunchReason: CONTINUATION"])
                isCont = true
            case _ => ()
        }
        handleIncomingWant(want, isCont)
    }

    public override func onNewWant(want: Want, launchParam: LaunchParam): Unit {
        Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["MainAbility onNewWant action=${want.action}"])
        var isCont = false
        match (launchParam.launchReason) {
            case LaunchReason.Continuation => isCont = true
            case _ => ()
        }
        handleIncomingWant(want, isCont)
    }

    public override func onWindowStageCreate(windowStage: WindowStage): Unit {
        Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["MainAbility onWindowStageCreate"])
        let mainWindow = windowStage.getMainWindow()
        try {
            mainWindow.setWindowLayoutFullScreen(true)
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["setWindowLayoutFullScreen warn: ${e.message}"])
        }

        try {
            let barProps = SystemBarProperties(
                statusBarColor: "#00000000",
                isStatusBarLightIcon: true,
                statusBarContentColor: "#F3F4F6",
                navigationBarColor: "#00000000",
                isNavigationBarLightIcon: true,
                navigationBarContentColor: "#F3F4F6",
                enableStatusBarAnimation: true,
                enableNavigationBarAnimation: true
            )
            mainWindow.setWindowSystemBarProperties(barProps)
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["setWindowSystemBarProperties warn: ${e.message}"])
        }

        try {
            if (mainWindow.isWideGamutSupported()) {
                mainWindow.setWindowColorSpace(WindowColorSpace.WideGamut)
                AppContextHolder.setWideGamutActive(true)
            }
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["setWindowColorSpace warn: ${e.message}"])
        }

        // Compute status bar & gesture navigation safe area insets in vp
        var density: Float64 = 3.0
        try {
            let disp = getDefaultDisplaySync()
            let dp = Float64(disp.densityPixels)
            if (dp > 0.5) {
                density = dp
            }
        } catch (_: Exception) {}

        var topVp: Float64 = 38.0
        var bottomVp: Float64 = 16.0
        try {
            let sysArea = mainWindow.getWindowAvoidArea(AvoidAreaType.TypeSystem)
            let topPx = Float64(sysArea.topRect.height)
            if (topPx > 0.0) {
                topVp = topPx / density
            }
            let navArea = mainWindow.getWindowAvoidArea(AvoidAreaType.TypeNavigationIndicator)
            let botPx = Float64(navArea.bottomRect.height)
            if (botPx > 0.0) {
                bottomVp = botPx / density
            } else {
                let sysBotPx = Float64(sysArea.bottomRect.height)
                if (sysBotPx > 0.0) {
                    bottomVp = sysBotPx / density
                }
            }
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["getWindowAvoidArea warning: ${e.message}"])
        }
        AppContextHolder.setSafeAreaInsets(topVp, bottomVp)
        Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Immersive window configured: topInset=${topVp}vp bottomInset=${bottomVp}vp wideGamut=${AppContextHolder.isWideGamutActive()}"])

        windowStage.loadContent("EntryView")
        try {
            mainWindow.setWindowBackgroundColor("#07080A")
        } catch (_: Exception) {}
    }
}
