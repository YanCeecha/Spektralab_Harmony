package ohos_app_cangjie_entry.core

public struct StockOption {
    public let id: String
    public let displayName: String
    public let category: String
    public let isSlide: Bool
    public let isBw: Bool
    public let defaultPrint: String
    public let accentColor: UInt32
    public let isoLabel: String

    public init(
        id: String,
        displayName: String,
        category: String,
        isSlide: Bool,
        isBw: Bool,
        defaultPrint: String,
        accentColor: UInt32,
        isoLabel: String
    ) {
        this.id = id
        this.displayName = displayName
        this.category = category
        this.isSlide = isSlide
        this.isBw = isBw
        this.defaultPrint = defaultPrint
        this.accentColor = accentColor
        this.isoLabel = isoLabel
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
            StockOption("kodak_portra_400", "Kodak Portra 400", "彩负 C-41", false, false, "kodak_portra_endura", 0xE59A3C, "ISO 400"),
            StockOption("kodak_portra_160", "Kodak Portra 160", "彩负 C-41", false, false, "kodak_portra_endura", 0xDFAA64, "ISO 160"),
            StockOption("kodak_portra_800", "Kodak Portra 800", "彩负 C-41", false, false, "kodak_portra_endura", 0xD97724, "ISO 800"),
            StockOption("kodak_portra_400nc", "Kodak Portra 400NC", "彩负 C-41", false, false, "kodak_portra_endura", 0xC99E67, "ISO 400"),
            StockOption("kodak_portra_400vc", "Kodak Portra 400VC", "彩负 C-41", false, false, "kodak_portra_endura", 0xEB8C28, "ISO 400"),
            StockOption("kodak_gold_200", "Kodak Gold 200", "彩负 C-41", false, false, "kodak_ektacolor_edge", 0xF5B82E, "ISO 200"),
            StockOption("kodak_ektar_100", "Kodak Ektar 100", "彩负 C-41", false, false, "kodak_endura_premier", 0xE63946, "ISO 100"),
            StockOption("kodak_pro_image_100", "Kodak Pro Image 100", "彩负 C-41", false, false, "kodak_portra_endura", 0xF4A261, "ISO 100"),
            StockOption("fujifilm_pro_400h", "Fujifilm Pro 400H", "彩负 C-41", false, false, "fujifilm_crystal_archive_typeii", 0x2FA36B, "ISO 400"),
            StockOption("fujifilm_c200", "Fujifilm C200", "彩负 C-41", false, false, "fujifilm_crystal_archive_typeii", 0x22C55E, "ISO 200"),
            StockOption("fujifilm_xtra_400", "Fujifilm Superia X-TRA", "彩负 C-41", false, false, "fujifilm_crystal_archive_typeii", 0x16A34A, "ISO 400"),
            StockOption("fujifilm_superia_reala", "Fujifilm Superia Reala", "彩负 C-41", false, false, "fujifilm_crystal_archive_typeii", 0x10B981, "ISO 100"),
            StockOption("fujifilm_pro_160s", "Fujifilm Pro 160S", "彩负 C-41", false, false, "fujifilm_crystal_archive_typeii", 0x34D399, "ISO 160"),

            // Cinema / ECN-2
            StockOption("cinestill_800t", "CineStill 800T", "电影卷 ECN-2", false, false, "kodak_2383", 0xEF4444, "800T"),
            StockOption("kodak_vision3_500t", "Kodak Vision3 500T", "电影卷 ECN-2", false, false, "kodak_2383", 0x38BDF8, "500T"),
            StockOption("kodak_vision3_250d", "Kodak Vision3 250D", "电影卷 ECN-2", false, false, "kodak_2383", 0xF59E0B, "250D"),
            StockOption("kodak_vision3_50d", "Kodak Vision3 50D", "电影卷 ECN-2", false, false, "kodak_2383", 0xFBBF24, "50D"),
            StockOption("fujifilm_eterna_250d", "Fujifilm Eterna 250D", "电影卷 ECN-2", false, false, "kodak_2383", 0x14B8A6, "250D"),
            StockOption("fujifilm_eterna_vivid_160", "Fujifilm Eterna Vivid", "电影卷 ECN-2", false, false, "kodak_2383", 0x06B6D4, "160T"),

            // Slide / Reversal (E-6 / K-14)
            StockOption("kodak_ektachrome_100", "Kodak Ektachrome E100", "反转片 E-6", true, false, "kodak_portra_endura", 0x3B82F6, "E100"),
            StockOption("kodak_kodachrome_64", "Kodak Kodachrome 64", "反转片 E-6", true, false, "kodak_portra_endura", 0xDC2626, "KR 64"),
            StockOption("fujifilm_provia_100f", "Fujifilm Provia 100F", "反转片 E-6", true, false, "fujifilm_crystal_archive_typeii", 0x60A5FA, "RDP III"),
            StockOption("fujifilm_velvia_50", "Fujifilm Velvia 50", "反转片 E-6", true, false, "fujifilm_crystal_archive_typeii", 0xD946EF, "RVP 50"),
            StockOption("fujifilm_velvia_100", "Fujifilm Velvia 100", "反转片 E-6", true, false, "fujifilm_crystal_archive_typeii", 0xC026D3, "RVP 100"),
            StockOption("fujifilm_astia_100f", "Fujifilm Astia 100F", "反转片 E-6", true, false, "fujifilm_crystal_archive_typeii", 0xA78BFA, "RAP 100"),

            // Black & White
            StockOption("kodak_tri_x_400", "Kodak Tri-X 400", "黑白 B&W", false, true, "ilford_multigrade_iv_rc", 0xD4D4D8, "TX 400"),
            StockOption("kodak_tmax_100", "Kodak T-Max 100", "黑白 B&W", false, true, "ilford_multigrade_iv_rc", 0xA1A1AA, "TMX 100"),
            StockOption("kodak_tmax_400", "Kodak T-Max 400", "黑白 B&W", false, true, "ilford_multigrade_iv_rc", 0x71717A, "TMY 400"),
            StockOption("kodak_double_x_5222", "Kodak Double-X 5222", "黑白 B&W", false, true, "ilford_multigrade_iv_rc", 0x94A3B8, "5222"),
            StockOption("ilford_hp5_plus_400", "Ilford HP5 Plus 400", "黑白 B&W", false, true, "ilford_multigrade_iv_rc", 0xE4E4E7, "HP5+"),
            StockOption("ilford_fp4_plus_125", "Ilford FP4 Plus 125", "黑白 B&W", false, true, "ilford_multigrade_iv_rc", 0xCBD5E1, "FP4+"),
            StockOption("ilford_delta_100", "Ilford Delta 100", "黑白 B&W", false, true, "ilford_multigrade_iv_rc", 0x9CA3AF, "D100"),
            StockOption("ilford_delta_400", "Ilford Delta 400", "黑白 B&W", false, true, "ilford_multigrade_iv_rc", 0x6B7280, "D400"),
            StockOption("fujifilm_neopan_acros_100_ii", "Fujifilm Acros 100 II", "黑白 B&W", false, true, "ilford_multigrade_iv_rc", 0xE2E8F0, "ACROS II")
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

    public static func isSlideFilm(id: String): Bool {
        match (findFilm(id)) {
            case Some(s) => return s.isSlide
            case None => return false
        }
    }
}
