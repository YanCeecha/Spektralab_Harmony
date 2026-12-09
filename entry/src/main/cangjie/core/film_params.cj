package ohos_app_cangjie_entry.core

import std.convert.Parsable

// Strongly-typed darkroom parameter model aligned 1:1 with upstream engine/src/core/params.cpp JSON wire schema.
public class FilmParams {
    // Film & Exposure (SHOOT layer)
    public var filmStock: String = "kodak_portra_400"
    public var filmFormatMm: Float64 = 36.0
    public var autoExposure: Bool = true
    public var exposureCompensationEv: Float64 = 0.0
    public var densityCurveGamma: Float64 = 1.0

    // Geometry: Crop, Straighten, Quarter Turns & Mirror (SHOOT layer)
    public var cropPreset: String = "原比例"
    public var geometryCropX: Float64 = 0.0
    public var geometryCropY: Float64 = 0.0
    public var geometryCropW: Float64 = 1.0
    public var geometryCropH: Float64 = 1.0
    public var geometryRotationDeg: Float64 = 0.0
    public var geometryQuarterTurns: Int64 = 0
    public var geometryFlipH: Bool = false
    public var geometryFlipV: Bool = false

    // Camera Wratten Filter & Optical Diffusion Filter (SHOOT layer)
    public var cameraFilter: String = ""
    public var diffusionActive: Bool = false
    public var diffusionFamily: String = "black_pro_mist"
    public var diffusionStrength: Float64 = 0.5

    // Develop & Optical (SHOOT layer)
    public var grainActive: Bool = true
    public var grainAmount: Float64 = 1.0
    public var grainSoftnessUm: Float64 = 1.0
    public var halationActive: Bool = true
    public var halationAmount: Float64 = 1.0
    public var dirCouplersActive: Bool = true
    public var dirCouplersAmount: Float64 = 1.0
    public var lensBlurUm: Float64 = 0.0

    // 90s Quartz Date Back & Film Border Overscan / Light Leaks (SHOOT layer)
    public var overscanActive: Bool = false
    public var overscanFormat: String = "135"
    public var overscanLeaks: Float64 = 0.0
    public var leakKind: String = "off"
    public var dateImprintActive: Bool = false
    public var dateImprintText: String = "'26 12 07"
    public var dateImprintStyle: String = "lcd"
    public var dateImprintCorner: String = "br"
    public var dateImprintEv: Float64 = 5.5

    // Print & Scan (PRINT layer - fast reprint reuses cached negative!)
    public var printStock: String = "kodak_portra_endura"
    public var scanFilm: Bool = false
    public var printExposure: Float64 = 1.0
    public var yFilterShift: Float64 = 0.0
    public var mFilterShift: Float64 = 0.0
    public var filterShiftScale: Float64 = 20.0
    public var preflashExposure: Float64 = 0.0
    public var glareActive: Bool = false
    public var glareAmount: Float64 = 1.0
    public var scannerWhiteCorrection: Bool = true
    public var scannerBlackCorrection: Bool = true
    public var contrastMaskActive: Bool = false
    public var contrastMaskHighlights: Float64 = 0.0
    public var contrastMaskShadows: Float64 = 0.0

    // Color Management (SHOOT input / PRINT output)
    public var inputColorSpace: String = "sRGB"
    public var inputCctfDecoding: Bool = true
    public var outputColorSpace: String = "sRGB"

    // Mobile Vulkan execution guardrails
    // Mobile interactive canvas long edge (default 1120px = crisp 1:1 on phone display, ~7x faster than 3400px desktop preview)
    public var previewLongEdge: Int64 = 1120
    public var striped: Bool = false
    public var stripRows: Int64 = 0

    // Export preferences (UI-side, not wire fields)
    public var exportFormat: String = "image/jpeg"
    public var exportQuality: UInt8 = 96
    public var exportKeepExif: Bool = true

    public func clone(): FilmParams {
        let p = FilmParams()
        p.filmStock = this.filmStock
        p.filmFormatMm = this.filmFormatMm
        p.autoExposure = this.autoExposure
        p.exposureCompensationEv = this.exposureCompensationEv
        p.densityCurveGamma = this.densityCurveGamma
        p.cropPreset = this.cropPreset
        p.geometryCropX = this.geometryCropX
        p.geometryCropY = this.geometryCropY
        p.geometryCropW = this.geometryCropW
        p.geometryCropH = this.geometryCropH
        p.geometryRotationDeg = this.geometryRotationDeg
        p.geometryQuarterTurns = this.geometryQuarterTurns
        p.geometryFlipH = this.geometryFlipH
        p.geometryFlipV = this.geometryFlipV
        p.cameraFilter = this.cameraFilter
        p.diffusionActive = this.diffusionActive
        p.diffusionFamily = this.diffusionFamily
        p.diffusionStrength = this.diffusionStrength
        p.grainActive = this.grainActive
        p.grainAmount = this.grainAmount
        p.grainSoftnessUm = this.grainSoftnessUm
        p.halationActive = this.halationActive
        p.halationAmount = this.halationAmount
        p.dirCouplersActive = this.dirCouplersActive
        p.dirCouplersAmount = this.dirCouplersAmount
        p.lensBlurUm = this.lensBlurUm
        p.overscanActive = this.overscanActive
        p.overscanFormat = this.overscanFormat
        p.overscanLeaks = this.overscanLeaks
        p.leakKind = this.leakKind
        p.dateImprintActive = this.dateImprintActive
        p.dateImprintText = this.dateImprintText
        p.dateImprintStyle = this.dateImprintStyle
        p.dateImprintCorner = this.dateImprintCorner
        p.dateImprintEv = this.dateImprintEv
        p.printStock = this.printStock
        p.scanFilm = this.scanFilm
        p.printExposure = this.printExposure
        p.yFilterShift = this.yFilterShift
        p.mFilterShift = this.mFilterShift
        p.filterShiftScale = this.filterShiftScale
        p.preflashExposure = this.preflashExposure
        p.glareActive = this.glareActive
        p.glareAmount = this.glareAmount
        p.scannerWhiteCorrection = this.scannerWhiteCorrection
        p.scannerBlackCorrection = this.scannerBlackCorrection
        p.contrastMaskActive = this.contrastMaskActive
        p.contrastMaskHighlights = this.contrastMaskHighlights
        p.contrastMaskShadows = this.contrastMaskShadows
        p.inputColorSpace = this.inputColorSpace
        p.inputCctfDecoding = this.inputCctfDecoding
        p.outputColorSpace = this.outputColorSpace
        p.previewLongEdge = this.previewLongEdge
        p.striped = this.striped
        p.stripRows = this.stripRows
        p.exportFormat = this.exportFormat
        p.exportQuality = this.exportQuality
        p.exportKeepExif = this.exportKeepExif
        return p
    }

    public func applyCropAspect(preset: String, imgW: UInt32, imgH: UInt32): Unit {
        this.cropPreset = preset
        if (preset == "原比例" || imgW == 0 || imgH == 0) {
            this.geometryCropX = 0.0
            this.geometryCropY = 0.0
            this.geometryCropW = 1.0
            this.geometryCropH = 1.0
            return
        }
        let targetRatio: Float64 = if (preset == "3:2") {
            1.5
        } else if (preset == "4:3") {
            4.0 / 3.0
        } else if (preset == "4:5") {
            0.8
        } else if (preset == "1:1") {
            1.0
        } else if (preset == "16:9") {
            16.0 / 9.0
        } else if (preset == "65:24 XPAN") {
            65.0 / 24.0
        } else {
            Float64(imgW) / Float64(imgH)
        }
        let curRatio = Float64(imgW) / Float64(imgH)
        if (curRatio > targetRatio) {
            let newW = targetRatio / curRatio
            this.geometryCropW = newW
            this.geometryCropH = 1.0
            this.geometryCropX = (1.0 - newW) * 0.5
            this.geometryCropY = 0.0
        } else {
            let newH = curRatio / targetRatio
            this.geometryCropW = 1.0
            this.geometryCropH = newH
            this.geometryCropX = 0.0
            this.geometryCropY = (1.0 - newH) * 0.5
        }
    }

    public func applyOverscanGateCrop(format: String, imgW: UInt32, imgH: UInt32): Unit {
        if (imgW == 0 || imgH == 0) {
            return
        }
        let landscapeGate: Float64 = if (format == "135") {
            36.25 / 24.3
        } else if (format == "135_xpan") {
            65.0 / 24.0
        } else if (format == "135_sprocket") {
            72.0 / 36.0
        } else if (format == "135_half") {
            24.0 / 18.0
        } else if (format == "120_645") {
            56.0 / 41.5
        } else if (format == "120_6x6") {
            1.0
        } else if (format == "120_6x7") {
            69.5 / 56.0
        } else {
            36.25 / 24.3
        }
        let isPortrait = imgH > imgW
        let targetRatio = if (format == "120_6x6") {
            1.0
        } else if (format == "135_half") {
            if (isPortrait) { 18.0 / 24.0 } else { 24.0 / 18.0 }
        } else if (isPortrait) {
            1.0 / landscapeGate
        } else {
            landscapeGate
        }
        let curRatio = Float64(imgW) / Float64(imgH)
        if (curRatio > targetRatio) {
            let newW = targetRatio / curRatio
            this.geometryCropW = newW
            this.geometryCropH = 1.0
            this.geometryCropX = (1.0 - newW) * 0.5
            this.geometryCropY = 0.0
        } else {
            let newH = curRatio / targetRatio
            this.geometryCropW = 1.0
            this.geometryCropH = newH
            this.geometryCropX = 0.0
            this.geometryCropY = (1.0 - newH) * 0.5
        }
        this.cropPreset = format
    }

    public static func formatExifDateToQuartz(exifDate: String): String {
        // Converts "2026:12:07 17:45:00" -> "'26 12 07"
        if (exifDate.size >= 10) {
            let yy = exifDate[2..4]
            let mm = exifDate[5..7]
            let dd = exifDate[8..10]
            return "'${yy} ${mm} ${dd}"
        }
        return "'26 12 07"
    }

    public func resetAdjustments(): Unit {
        this.exposureCompensationEv = 0.0
        this.densityCurveGamma = 1.0
        this.cropPreset = "原比例"
        this.geometryCropX = 0.0
        this.geometryCropY = 0.0
        this.geometryCropW = 1.0
        this.geometryCropH = 1.0
        this.geometryRotationDeg = 0.0
        this.geometryQuarterTurns = 0
        this.geometryFlipH = false
        this.geometryFlipV = false
        this.cameraFilter = ""
        this.diffusionActive = false
        this.diffusionFamily = "black_pro_mist"
        this.diffusionStrength = 0.5
        this.grainActive = true
        this.grainAmount = 1.0
        this.grainSoftnessUm = 1.0
        this.halationActive = true
        this.halationAmount = 1.0
        this.dirCouplersActive = true
        this.dirCouplersAmount = 1.0
        this.lensBlurUm = 0.0
        this.overscanActive = false
        this.overscanFormat = "135"
        this.overscanLeaks = 0.0
        this.leakKind = "off"
        this.dateImprintActive = false
        this.printExposure = 1.0
        this.yFilterShift = 0.0
        this.mFilterShift = 0.0
        this.preflashExposure = 0.0
        this.glareActive = false
        this.glareAmount = 1.0
        this.contrastMaskActive = false
        this.contrastMaskHighlights = 0.0
        this.contrastMaskShadows = 0.0
    }

    public func selectFilm(stock: StockOption): Unit {
        this.filmStock = stock.id
        if (stock.isSlide) {
            this.scanFilm = true
            // Upstream native engine refuses black/white correction on directly scanned positive (slide) film
            this.scannerWhiteCorrection = false
            this.scannerBlackCorrection = false
        } else {
            this.scanFilm = false
            this.printStock = stock.defaultPrint
            this.scannerWhiteCorrection = true
            this.scannerBlackCorrection = true
        }
        this.printExposure = 1.0
        this.yFilterShift = 0.0
        this.mFilterShift = 0.0
    }

    // Fingerprint of SHOOT-layer parameters; if unchanged, upstream spk_reprint can reuse cached negative!
    public func shootLayerSignature(forceStriped: Bool): String {
        let useStriped = (this.striped || forceStriped) && !this.overscanActive
        return "${this.filmStock}|${this.filmFormatMm}|${this.autoExposure}|${this.exposureCompensationEv}|" +
            "${this.densityCurveGamma}|${this.inputColorSpace}|${this.inputCctfDecoding}|${this.geometryCropX}|${this.geometryCropY}|${this.geometryCropW}|" +
            "${this.geometryCropH}|${this.geometryRotationDeg}|${this.geometryQuarterTurns}|" +
            "${this.geometryFlipH}|${this.geometryFlipV}|${this.cameraFilter}|${this.diffusionActive}|" +
            "${this.diffusionFamily}|${this.diffusionStrength}|${this.grainActive}|${this.grainAmount}|" +
            "${this.grainSoftnessUm}|${this.halationActive}|${this.halationAmount}|${this.dirCouplersActive}|" +
            "${this.dirCouplersAmount}|${this.lensBlurUm}|${this.overscanActive}|${this.overscanFormat}|" +
            "${this.overscanLeaks}|${this.leakKind}|${this.dateImprintActive}|${this.dateImprintText}|" +
            "${this.dateImprintStyle}|${this.dateImprintCorner}|${this.dateImprintEv}|${useStriped}|${this.stripRows}"
    }

    private static func escapeJsonStr(s: String): String {
        var out = ""
        for (ch in s.toRuneArray()) {
            if (ch == r'\\') {
                out += "\\\\"
            } else if (ch == r'"') {
                out += "\\\""
            } else {
                out += "${ch}"
            }
        }
        return out
    }

    public func toWireJson(forceStriped: Bool): String {
        // Upstream overscan.cpp refuses striped=true; disable striped when overscan border is active
        let useStriped = (this.striped || forceStriped) && !this.overscanActive
        // Upstream pipeline.cpp refuses scanner B/W correction on directly scanned positive/slide films
        let isPositiveDirectScan = StockCatalog.isSlideFilm(this.filmStock) && this.scanFilm
        let effWhiteCorr = if (isPositiveDirectScan) { false } else { this.scannerWhiteCorrection }
        let effBlackCorr = if (isPositiveDirectScan) { false } else { this.scannerBlackCorrection }
        let boolStr = { b: Bool => if (b) { "true" } else { "false" } }
        let safeDate = escapeJsonStr(this.dateImprintText)
        let safeInCs = escapeJsonStr(this.inputColorSpace)
        let safeOutCs = escapeJsonStr(this.outputColorSpace)
        return "{" +
            "\"film_stock\":\"${this.filmStock}\"," +
            "\"print_stock\":\"${this.printStock}\"," +
            "\"input_color_space\":\"${safeInCs}\"," +
            "\"input_cctf_decoding\":${boolStr(this.inputCctfDecoding)}," +
            "\"output_color_space\":\"${safeOutCs}\"," +
            "\"output_cctf_encoding\":true," +
            "\"auto_exposure\":${boolStr(this.autoExposure)}," +
            "\"exposure_compensation_ev\":${this.exposureCompensationEv}," +
            "\"film_format_mm\":${this.filmFormatMm}," +
            "\"density_curve_gamma\":${this.densityCurveGamma}," +
            "\"geometry_crop_x\":${this.geometryCropX}," +
            "\"geometry_crop_y\":${this.geometryCropY}," +
            "\"geometry_crop_w\":${this.geometryCropW}," +
            "\"geometry_crop_h\":${this.geometryCropH}," +
            "\"geometry_rotation_deg\":${this.geometryRotationDeg}," +
            "\"geometry_quarter_turns\":${this.geometryQuarterTurns}," +
            "\"geometry_flip_h\":${boolStr(this.geometryFlipH)}," +
            "\"geometry_flip_v\":${boolStr(this.geometryFlipV)}," +
            "\"camera_filter\":\"${this.cameraFilter}\"," +
            "\"diffusion_filter_active\":${boolStr(this.diffusionActive)}," +
            "\"diffusion_filter_family\":\"${this.diffusionFamily}\"," +
            "\"diffusion_filter_strength\":${this.diffusionStrength}," +
            "\"grain_active\":${boolStr(this.grainActive)}," +
            "\"grain_amount\":${this.grainAmount}," +
            "\"grain_softness_um\":${this.grainSoftnessUm}," +
            "\"halation_active\":${boolStr(this.halationActive)}," +
            "\"halation_amount\":${this.halationAmount}," +
            "\"dir_couplers_active\":${boolStr(this.dirCouplersActive)}," +
            "\"dir_couplers_amount\":${this.dirCouplersAmount}," +
            "\"lens_blur_um\":${this.lensBlurUm}," +
            "\"overscan_active\":${boolStr(this.overscanActive)}," +
            "\"overscan_format\":\"${this.overscanFormat}\"," +
            "\"overscan_leaks\":${this.overscanLeaks}," +
            "\"leak_kind\":\"${this.leakKind}\"," +
            "\"date_imprint_active\":${boolStr(this.dateImprintActive)}," +
            "\"date_imprint_text\":\"${safeDate}\"," +
            "\"date_imprint_style\":\"${this.dateImprintStyle}\"," +
            "\"date_imprint_corner\":\"${this.dateImprintCorner}\"," +
            "\"date_imprint_ev\":${this.dateImprintEv}," +
            "\"scan_film\":${boolStr(this.scanFilm)}," +
            "\"print_exposure\":${this.printExposure}," +
            "\"y_filter_shift\":${this.yFilterShift}," +
            "\"m_filter_shift\":${this.mFilterShift}," +
            "\"filter_shift_scale\":${this.filterShiftScale}," +
            "\"preflash_exposure\":${this.preflashExposure}," +
            "\"glare_active\":${boolStr(this.glareActive)}," +
            "\"glare_amount\":${this.glareAmount}," +
            "\"scanner_white_correction\":${boolStr(effWhiteCorr)}," +
            "\"scanner_black_correction\":${boolStr(effBlackCorr)}," +
            "\"contrast_mask_active\":${boolStr(this.contrastMaskActive)}," +
            "\"contrast_mask_highlights\":${this.contrastMaskHighlights}," +
            "\"contrast_mask_shadows\":${this.contrastMaskShadows}," +
            "\"preview_long_edge\":${this.previewLongEdge}," +
            "\"striped\":${boolStr(useStriped)}," +
            "\"strip_rows\":${this.stripRows}" +
            "}"
    }

    // Compact key=value serialization for Preferences, Recipes, and HarmonyOS Distributed KV Sync
    public func serializeRecipe(): String {
        let b = { v: Bool => if (v) { "1" } else { "0" } }
        return "film=${this.filmStock}\n" +
            "fmt=${this.filmFormatMm}\n" +
            "ae=${b(this.autoExposure)}\n" +
            "ev=${this.exposureCompensationEv}\n" +
            "gam=${this.densityCurveGamma}\n" +
            "crop=${this.cropPreset}\n" +
            "cf=${this.cameraFilter}\n" +
            "diffA=${b(this.diffusionActive)}\n" +
            "diffF=${this.diffusionFamily}\n" +
            "diffS=${this.diffusionStrength}\n" +
            "grA=${b(this.grainActive)}\n" +
            "grAmt=${this.grainAmount}\n" +
            "grSoft=${this.grainSoftnessUm}\n" +
            "halA=${b(this.halationActive)}\n" +
            "halAmt=${this.halationAmount}\n" +
            "dirA=${b(this.dirCouplersActive)}\n" +
            "dirAmt=${this.dirCouplersAmount}\n" +
            "blur=${this.lensBlurUm}\n" +
            "ovA=${b(this.overscanActive)}\n" +
            "ovF=${this.overscanFormat}\n" +
            "ovL=${this.overscanLeaks}\n" +
            "lkK=${this.leakKind}\n" +
            "dtA=${b(this.dateImprintActive)}\n" +
            "dtS=${this.dateImprintStyle}\n" +
            "dtC=${this.dateImprintCorner}\n" +
            "pr=${this.printStock}\n" +
            "scan=${b(this.scanFilm)}\n" +
            "pExp=${this.printExposure}\n" +
            "ySh=${this.yFilterShift}\n" +
            "mSh=${this.mFilterShift}\n" +
            "pre=${this.preflashExposure}\n" +
            "cmA=${b(this.contrastMaskActive)}\n" +
            "cmH=${this.contrastMaskHighlights}\n" +
            "cmS=${this.contrastMaskShadows}"
    }

    private static func parseF64(s: String, fallback: Float64): Float64 {
        try {
            return Float64.parse(s)
        } catch (_: Exception) {
            return fallback
        }
    }

    public static func deserializeRecipe(payload: String): FilmParams {
        let p = FilmParams()
        for (line in payload.split("\n")) {
            let trimmed = line.trimAscii()
            if (trimmed.isEmpty()) {
                continue
            }
            let parts = trimmed.split("=", 2)
            if (parts.size < 2) {
                continue
            }
            let k = parts[0]
            let v = parts[1]
            if (k == "film") { p.filmStock = v }
            else if (k == "fmt") { p.filmFormatMm = parseF64(v, 36.0) }
            else if (k == "ae") { p.autoExposure = (v == "1") }
            else if (k == "ev") { p.exposureCompensationEv = parseF64(v, 0.0) }
            else if (k == "gam") { p.densityCurveGamma = parseF64(v, 1.0) }
            else if (k == "crop") { p.cropPreset = v }
            else if (k == "cf") { p.cameraFilter = v }
            else if (k == "diffA") { p.diffusionActive = (v == "1") }
            else if (k == "diffF") { p.diffusionFamily = v }
            else if (k == "diffS") { p.diffusionStrength = parseF64(v, 0.5) }
            else if (k == "grA") { p.grainActive = (v == "1") }
            else if (k == "grAmt") { p.grainAmount = parseF64(v, 1.0) }
            else if (k == "grSoft") { p.grainSoftnessUm = parseF64(v, 1.0) }
            else if (k == "halA") { p.halationActive = (v == "1") }
            else if (k == "halAmt") { p.halationAmount = parseF64(v, 1.0) }
            else if (k == "dirA") { p.dirCouplersActive = (v == "1") }
            else if (k == "dirAmt") { p.dirCouplersAmount = parseF64(v, 1.0) }
            else if (k == "blur") { p.lensBlurUm = parseF64(v, 0.0) }
            else if (k == "ovA") { p.overscanActive = (v == "1") }
            else if (k == "ovF") { p.overscanFormat = v }
            else if (k == "ovL") { p.overscanLeaks = parseF64(v, 0.0) }
            else if (k == "lkK") { p.leakKind = v }
            else if (k == "dtA") { p.dateImprintActive = (v == "1") }
            else if (k == "dtS") { p.dateImprintStyle = v }
            else if (k == "dtC") { p.dateImprintCorner = v }
            else if (k == "pr") { p.printStock = v }
            else if (k == "scan") { p.scanFilm = (v == "1") }
            else if (k == "pExp") { p.printExposure = parseF64(v, 1.0) }
            else if (k == "ySh") { p.yFilterShift = parseF64(v, 0.0) }
            else if (k == "mSh") { p.mFilterShift = parseF64(v, 0.0) }
            else if (k == "pre") { p.preflashExposure = parseF64(v, 0.0) }
            else if (k == "cmA") { p.contrastMaskActive = (v == "1") }
            else if (k == "cmH") { p.contrastMaskHighlights = parseF64(v, 0.0) }
            else if (k == "cmS") { p.contrastMaskShadows = parseF64(v, 0.0) }
        }
        return p
    }
}
