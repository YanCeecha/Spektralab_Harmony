package ohos_app_cangjie_entry.core

// Strongly-typed darkroom parameter model aligned 1:1 with upstream engine/src/core/params.cpp JSON wire schema.
public class FilmParams {
    // Film & Exposure (SHOOT layer)
    public var filmStock: String = "kodak_portra_400"
    public var filmFormatMm: Float64 = 36.0
    public var autoExposure: Bool = true
    public var exposureCompensationEv: Float64 = 0.0
    public var densityCurveGamma: Float64 = 1.0

    // Develop & Optical (SHOOT layer)
    public var grainActive: Bool = true
    public var grainAmount: Float64 = 1.0
    public var grainSoftnessUm: Float64 = 1.0
    public var halationActive: Bool = true
    public var halationAmount: Float64 = 1.0
    public var dirCouplersActive: Bool = true
    public var dirCouplersAmount: Float64 = 1.0
    public var lensBlurUm: Float64 = 0.0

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

    // Mobile Vulkan execution guardrails
    public var striped: Bool = false
    public var stripRows: Int64 = 0

    // Export preferences (UI-side, not wire fields)
    public var exportFormat: String = "image/jpeg"
    public var exportQuality: UInt8 = 96

    public func clone(): FilmParams {
        let p = FilmParams()
        p.filmStock = this.filmStock
        p.filmFormatMm = this.filmFormatMm
        p.autoExposure = this.autoExposure
        p.exposureCompensationEv = this.exposureCompensationEv
        p.densityCurveGamma = this.densityCurveGamma
        p.grainActive = this.grainActive
        p.grainAmount = this.grainAmount
        p.grainSoftnessUm = this.grainSoftnessUm
        p.halationActive = this.halationActive
        p.halationAmount = this.halationAmount
        p.dirCouplersActive = this.dirCouplersActive
        p.dirCouplersAmount = this.dirCouplersAmount
        p.lensBlurUm = this.lensBlurUm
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
        p.striped = this.striped
        p.stripRows = this.stripRows
        p.exportFormat = this.exportFormat
        p.exportQuality = this.exportQuality
        return p
    }

    public func resetAdjustments(): Unit {
        this.exposureCompensationEv = 0.0
        this.densityCurveGamma = 1.0
        this.grainActive = true
        this.grainAmount = 1.0
        this.grainSoftnessUm = 1.0
        this.halationActive = true
        this.halationAmount = 1.0
        this.dirCouplersActive = true
        this.dirCouplersAmount = 1.0
        this.lensBlurUm = 0.0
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
        } else {
            this.scanFilm = false
            this.printStock = stock.defaultPrint
        }
        // Reset enlarger shifts when switching stock so neutral filter pack applies cleanly
        this.printExposure = 1.0
        this.yFilterShift = 0.0
        this.mFilterShift = 0.0
    }

    public func toWireJson(forceStriped: Bool): String {
        let useStriped = this.striped || forceStriped
        let boolStr = { b: Bool => if (b) { "true" } else { "false" } }
        return "{" +
            "\"film_stock\":\"${this.filmStock}\"," +
            "\"print_stock\":\"${this.printStock}\"," +
            "\"input_color_space\":\"sRGB\"," +
            "\"input_cctf_decoding\":true," +
            "\"output_color_space\":\"sRGB\"," +
            "\"output_cctf_encoding\":true," +
            "\"auto_exposure\":${boolStr(this.autoExposure)}," +
            "\"exposure_compensation_ev\":${this.exposureCompensationEv}," +
            "\"film_format_mm\":${this.filmFormatMm}," +
            "\"density_curve_gamma\":${this.densityCurveGamma}," +
            "\"grain_active\":${boolStr(this.grainActive)}," +
            "\"grain_amount\":${this.grainAmount}," +
            "\"grain_softness_um\":${this.grainSoftnessUm}," +
            "\"halation_active\":${boolStr(this.halationActive)}," +
            "\"halation_amount\":${this.halationAmount}," +
            "\"dir_couplers_active\":${boolStr(this.dirCouplersActive)}," +
            "\"dir_couplers_amount\":${this.dirCouplersAmount}," +
            "\"lens_blur_um\":${this.lensBlurUm}," +
            "\"scan_film\":${boolStr(this.scanFilm)}," +
            "\"print_exposure\":${this.printExposure}," +
            "\"y_filter_shift\":${this.yFilterShift}," +
            "\"m_filter_shift\":${this.mFilterShift}," +
            "\"filter_shift_scale\":${this.filterShiftScale}," +
            "\"preflash_exposure\":${this.preflashExposure}," +
            "\"glare_active\":${boolStr(this.glareActive)}," +
            "\"glare_amount\":${this.glareAmount}," +
            "\"scanner_white_correction\":${boolStr(this.scannerWhiteCorrection)}," +
            "\"scanner_black_correction\":${boolStr(this.scannerBlackCorrection)}," +
            "\"contrast_mask_active\":${boolStr(this.contrastMaskActive)}," +
            "\"contrast_mask_highlights\":${this.contrastMaskHighlights}," +
            "\"contrast_mask_shadows\":${this.contrastMaskShadows}," +
            "\"striped\":${boolStr(useStriped)}," +
            "\"strip_rows\":${this.stripRows}" +
            "}"
    }
}
