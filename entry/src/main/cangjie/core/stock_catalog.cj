package ohos_app_cangjie_entry.core

public struct StockOption {
    public let id: String
    public let displayName: String
    public let category: String
    public let isSlide: Bool
    public let isBw: Bool
    public let defaultPrint: String

    public init(
        id: String,
        displayName: String,
        category: String,
        isSlide: Bool,
        isBw: Bool,
        defaultPrint: String
    ) {
        this.id = id
        this.displayName = displayName
        this.category = category
        this.isSlide = isSlide
        this.isBw = isBw
        this.defaultPrint = defaultPrint
    }
}

public struct PrintOption {
    public let id: String
    public let displayName: String
    public let isBwPaper: Bool

    public init(id: String, displayName: String, isBwPaper: Bool) {
        this.id = id
        this.displayName = displayName
        this.isBwPaper = isBwPaper
    }
}

public struct FormatOption {
    public let label: String
    public let formatMm: Float64

    public init(label: String, formatMm: Float64) {
        this.label = label
        this.formatMm = formatMm
    }
}

public class StockCatalog {
    // Curated selection of upstream SpektraLab measured film profiles (from engine/resources & engine/resources_product)
    public static func getFilmStocks(): Array<StockOption> {
        return [
            // Color Negative (C-41)
            StockOption("kodak_portra_400", "Kodak Portra 400", "彩负 C-41", false, false, "kodak_portra_endura"),
            StockOption("kodak_portra_160", "Kodak Portra 160", "彩负 C-41", false, false, "kodak_portra_endura"),
            StockOption("kodak_portra_800", "Kodak Portra 800", "彩负 C-41", false, false, "kodak_portra_endura"),
            StockOption("kodak_portra_400nc", "Kodak Portra 400NC", "彩负 C-41", false, false, "kodak_portra_endura"),
            StockOption("kodak_portra_400vc", "Kodak Portra 400VC", "彩负 C-41", false, false, "kodak_portra_endura"),
            StockOption("kodak_gold_200", "Kodak Gold 200", "彩负 C-41", false, false, "kodak_ektacolor_edge"),
            StockOption("kodak_ektar_100", "Kodak Ektar 100", "彩负 C-41", false, false, "kodak_endura_premier"),
            StockOption("kodak_pro_image_100", "Kodak Pro Image 100", "彩负 C-41", false, false, "kodak_portra_endura"),
            StockOption("fujifilm_pro_400h", "Fujifilm Pro 400H", "彩负 C-41", false, false, "fujifilm_crystal_archive_typeii"),
            StockOption("fujifilm_c200", "Fujifilm C200", "彩负 C-41", false, false, "fujifilm_crystal_archive_typeii"),
            StockOption("fujifilm_xtra_400", "Fujifilm Superia X-TRA 400", "彩负 C-41", false, false, "fujifilm_crystal_archive_typeii"),
            StockOption("fujifilm_superia_reala", "Fujifilm Superia Reala", "彩负 C-41", false, false, "fujifilm_crystal_archive_typeii"),
            StockOption("fujifilm_pro_160s", "Fujifilm Pro 160S", "彩负 C-41", false, false, "fujifilm_crystal_archive_typeii"),

            // Cinema / ECN-2
            StockOption("cinestill_800t", "CineStill 800T", "电影卷 ECN-2", false, false, "kodak_2383"),
            StockOption("kodak_vision3_500t", "Kodak Vision3 500T", "电影卷 ECN-2", false, false, "kodak_2383"),
            StockOption("kodak_vision3_250d", "Kodak Vision3 250D", "电影卷 ECN-2", false, false, "kodak_2383"),
            StockOption("kodak_vision3_50d", "Kodak Vision3 50D", "电影卷 ECN-2", false, false, "kodak_2383"),
            StockOption("fujifilm_eterna_250d", "Fujifilm Eterna 250D", "电影卷 ECN-2", false, false, "kodak_2383"),
            StockOption("fujifilm_eterna_vivid_160", "Fujifilm Eterna Vivid 160", "电影卷 ECN-2", false, false, "kodak_2383"),

            // Slide / Reversal (E-6 / K-14)
            StockOption("kodak_ektachrome_100", "Kodak Ektachrome E100", "反转片 E-6", true, false, "kodak_portra_endura"),
            StockOption("kodak_kodachrome_64", "Kodak Kodachrome 64", "反转片 E-6", true, false, "kodak_portra_endura"),
            StockOption("fujifilm_provia_100f", "Fujifilm Provia 100F", "反转片 E-6", true, false, "fujifilm_crystal_archive_typeii"),
            StockOption("fujifilm_velvia_50", "Fujifilm Velvia 50", "反转片 E-6", true, false, "fujifilm_crystal_archive_typeii"),
            StockOption("fujifilm_velvia_100", "Fujifilm Velvia 100", "反转片 E-6", true, false, "fujifilm_crystal_archive_typeii"),
            StockOption("fujifilm_astia_100f", "Fujifilm Astia 100F", "反转片 E-6", true, false, "fujifilm_crystal_archive_typeii"),

            // Black & White
            StockOption("kodak_tri_x_400", "Kodak Tri-X 400", "黑白 B&W", false, true, "ilford_multigrade_iv_rc"),
            StockOption("kodak_tmax_100", "Kodak T-Max 100", "黑白 B&W", false, true, "ilford_multigrade_iv_rc"),
            StockOption("kodak_tmax_400", "Kodak T-Max 400", "黑白 B&W", false, true, "ilford_multigrade_iv_rc"),
            StockOption("kodak_double_x_5222", "Kodak Double-X 5222", "黑白 B&W", false, true, "ilford_multigrade_iv_rc"),
            StockOption("ilford_hp5_plus_400", "Ilford HP5 Plus 400", "黑白 B&W", false, true, "ilford_multigrade_iv_rc"),
            StockOption("ilford_fp4_plus_125", "Ilford FP4 Plus 125", "黑白 B&W", false, true, "ilford_multigrade_iv_rc"),
            StockOption("ilford_delta_100", "Ilford Delta 100", "黑白 B&W", false, true, "ilford_multigrade_iv_rc"),
            StockOption("ilford_delta_400", "Ilford Delta 400", "黑白 B&W", false, true, "ilford_multigrade_iv_rc"),
            StockOption("fujifilm_neopan_acros_100_ii", "Fujifilm Acros 100 II", "黑白 B&W", false, true, "ilford_multigrade_iv_rc")
        ]
    }

    public static func getPrintStocks(): Array<PrintOption> {
        return [
            PrintOption("kodak_portra_endura", "Kodak Portra Endura", false),
            PrintOption("kodak_endura_premier", "Kodak Endura Premier", false),
            PrintOption("kodak_ektacolor_edge", "Kodak Ektacolor Edge", false),
            PrintOption("fujifilm_crystal_archive_typeii", "Fujifilm Crystal Archive II", false),
            PrintOption("kodak_2383", "Kodak Vision 2383 (Cine)", false),
            PrintOption("kodak_2393", "Kodak Vision 2393 (Cine)", false),
            PrintOption("ilford_multigrade_iv_rc", "Ilford Multigrade IV RC (B&W)", true)
        ]
    }

    public static func getFormatOptions(): Array<FormatOption> {
        return [
            FormatOption("135 (36mm)", 36.0),
            FormatOption("Half (24mm)", 24.0),
            FormatOption("120 6x6 (56mm)", 56.0),
            FormatOption("120 6x7 (70mm)", 70.0),
            FormatOption("4x5 (120mm)", 120.0)
        ]
    }

    public static func getCategories(): Array<String> {
        return ["全部", "彩负 C-41", "电影卷 ECN-2", "反转片 E-6", "黑白 B&W"]
    }

    public static func findFilm(id: String): Option<StockOption> {
        for (s in getFilmStocks()) {
            if (s.id == id) {
                return Some(s)
            }
        }
        return None
    }
}
