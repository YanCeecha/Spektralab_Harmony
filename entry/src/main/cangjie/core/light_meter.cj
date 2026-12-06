package ohos_app_cangjie_entry.core

import std.math.log2
import std.math.pow
import std.math.round
import kit.PerformanceAnalysisKit.Hilog
import ohos.business_exception.BusinessException
import ohos.callback_invoke.Callback1Argument
import ohos.sensor.LightResponse
import ohos.sensor.SensorId
import ohos.sensor.on
import ohos.sensor.off

public struct LightMeterReading {
    public let lux: Float64
    public let ev100: Float64
    public let kelvin: Float64
    public let shutterF28: String
    public let shutterF56: String
    public let recommendedFilmId: String
    public let recommendedFilmLabel: String

    public init(
        lux: Float64,
        ev100: Float64,
        kelvin: Float64,
        shutterF28: String,
        shutterF56: String,
        recommendedFilmId: String,
        recommendedFilmLabel: String
    ) {
        this.lux = lux
        this.ev100 = ev100
        this.kelvin = kelvin
        this.shutterF28 = shutterF28
        this.shutterF56 = shutterF56
        this.recommendedFilmId = recommendedFilmId
        this.recommendedFilmLabel = recommendedFilmLabel
    }
}

class AmbientLightCallback <: Callback1Argument<LightResponse> {
    private let isoProvider: () -> Float64
    private let onReading: (LightMeterReading) -> Unit

    public init(isoProvider: () -> Float64, onReading: (LightMeterReading) -> Unit) {
        this.isoProvider = isoProvider
        this.onReading = onReading
    }

    public func invoke(err: Option<BusinessException>, data: LightResponse): Unit {
        match (err) {
            case Some(_) => return
            case None => ()
        }
        let rawLux = Float64(data.intensity)
        let lux = if (rawLux < 0.5) { 0.5 } else { rawLux }
        // Standard ISO 2720 incident light meter equation: EV_100 = log2(Lux / 2.5)
        let ev100 = log2(lux / 2.5)
        let iso = isoProvider()
        let evIso = ev100 + log2(iso / 100.0)
        let kelvin: Float64 = match (data.colorTemperature) {
            case Some(k) => Float64(k)
            case None => 0.0
        }

        let s28 = HardwareLightMeter.formatShutter(evIso, 2.8)
        let s56 = HardwareLightMeter.formatShutter(evIso, 5.6)

        // Smart analog film stock recommendation based on real ambient Lux & Kelvin
        let (recId, recLabel) = if ((kelvin > 1000.0 && kelvin < 3800.0) || lux < 35.0) {
            ("cinestill_800t", "CineStill 800T (低光/钨丝灯)")
        } else if (lux > 12000.0) {
            ("kodak_ektar_100", "Kodak Ektar 100 (强日光)")
        } else if (lux > 2500.0) {
            ("kodak_gold_200", "Kodak Gold 200 (晴天暖调)")
        } else {
            ("kodak_portra_400", "Kodak Portra 400 (全天候宽容)")
        }

        onReading(LightMeterReading(lux, ev100, kelvin, s28, s56, recId, recLabel))
    }
}

// HarmonyOS Native Hardware Incident Light Meter using ohos.sensor.SensorId.AmbientLight
public class HardwareLightMeter {
    private var active: Bool = false
    private var activeCallback: Option<AmbientLightCallback> = None

    public prop isRunning: Bool {
        get() { active }
    }

    public func start(isoProvider: () -> Float64, onReading: (LightMeterReading) -> Unit): Bool {
        if (active) {
            return true
        }
        try {
            let cb = AmbientLightCallback(isoProvider, onReading)
            on(SensorId.AmbientLight, cb)
            activeCallback = Some(cb)
            active = true
            Hilog.info(0xD0059E0, "SpektraLab", "%{public}s", ["Hardware AmbientLight meter started"])
            return true
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["AmbientLight sensor start failed: ${e.message}"])
            active = false
            return false
        }
    }

    public func stop(): Unit {
        if (!active) {
            return
        }
        try {
            match (activeCallback) {
                case Some(cb) => off(SensorId.AmbientLight, callback: cb)
                case None => off(SensorId.AmbientLight)
            }
        } catch (_: Exception) {}
        activeCallback = None
        active = false
    }

    public static func parseFilmIso(isoLabel: String): Float64 {
        if (isoLabel.contains("800")) { return 800.0 }
        if (isoLabel.contains("500")) { return 500.0 }
        if (isoLabel.contains("400")) { return 400.0 }
        if (isoLabel.contains("250")) { return 250.0 }
        if (isoLabel.contains("200")) { return 200.0 }
        if (isoLabel.contains("160")) { return 160.0 }
        if (isoLabel.contains("125")) { return 125.0 }
        if (isoLabel.contains("64")) { return 64.0 }
        if (isoLabel.contains("50")) { return 50.0 }
        return 100.0
    }

    public static func formatShutter(evAtIso: Float64, fNumber: Float64): String {
        // t = N^2 / 2^EV
        let t = (fNumber * fNumber) / pow(2.0, evAtIso)
        if (t >= 1.0) {
            let secs = Int64(round(t))
            return "${secs}s"
        }
        let inv = Int64(round(1.0 / t))
        if (inv >= 4000) { return "1/4000s" }
        if (inv >= 2000) { return "1/2000s" }
        if (inv >= 1000) { return "1/1000s" }
        if (inv >= 500) { return "1/500s" }
        if (inv >= 250) { return "1/250s" }
        if (inv >= 125) { return "1/125s" }
        if (inv >= 60) { return "1/60s" }
        if (inv >= 30) { return "1/30s" }
        if (inv >= 15) { return "1/15s" }
        if (inv >= 8) { return "1/8s" }
        if (inv >= 4) { return "1/4s" }
        return "1/2s"
    }
}
