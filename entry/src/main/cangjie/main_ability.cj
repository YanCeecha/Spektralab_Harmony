package ohos_app_cangjie_entry

import kit.PerformanceAnalysisKit.Hilog
import kit.AbilityKit.Want
import kit.AbilityKit.UIAbility
import kit.AbilityKit.LaunchParam
import kit.AbilityKit.LaunchReason
import kit.ArkUI.WindowStage
import ohos.window.AvoidAreaType
import ohos.window.SystemBarProperties
import ohos.window.ColorSpace as WindowColorSpace
import ohos.display.getDefaultDisplaySync
import ohos_app_cangjie_entry.core.AppContextHolder

class MainAbility <: UIAbility {
    public init() {
        super()
        registerSelf()
    }

    private func handleIncomingWant(want: Want): Unit {
        let uri = want.uri
        if (!uri.isEmpty()) {
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Incoming photo URI from system: ${uri}"])
            AppContextHolder.deliverIncomingPhotoUri(uri)
        }
    }

    public override func onCreate(want: Want, launchParam: LaunchParam): Unit {
        AppContextHolder.setContext(this.context)
        Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["MainAbility onCreate: ${want.abilityName}"])
        match (launchParam.launchReason) {
            case LaunchReason.StartAbility => Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["START_ABILITY"])
            case _ => ()
        }
        handleIncomingWant(want)
    }

    public override func onNewWant(want: Want, _: LaunchParam): Unit {
        Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["MainAbility onNewWant action=${want.action}"])
        handleIncomingWant(want)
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
