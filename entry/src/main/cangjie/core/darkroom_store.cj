package ohos_app_cangjie_entry.core

import std.collection.ArrayList
import kit.AbilityKit.UIAbilityContext
import kit.PerformanceAnalysisKit.Hilog
import ohos.data.preferences.Preferences
import ohos.data.preferences.PreferencesValueType

// Undo / Redo snapshot stack for non-destructive darkroom edits (up to 30 states)
public class HistoryStack {
    private let undoList = ArrayList<FilmParams>()
    private let redoList = ArrayList<FilmParams>()
    private let maxEntries: Int64 = 30

    public prop canUndo: Bool {
        get() { undoList.size > 0 }
    }

    public prop canRedo: Bool {
        get() { redoList.size > 0 }
    }

    public prop undoCount: Int64 {
        get() { undoList.size }
    }

    public prop redoCount: Int64 {
        get() { redoList.size }
    }

    public func pushUndoSnapshot(beforeState: FilmParams): Unit {
        undoList.add(beforeState.clone())
        if (undoList.size > maxEntries) {
            undoList.remove(at: 0)
        }
        redoList.clear()
    }

    public func undo(currentState: FilmParams): Option<FilmParams> {
        if (undoList.size == 0) {
            return None
        }
        let lastIdx = undoList.size - 1
        let prev = undoList[lastIdx]
        undoList.remove(at: lastIdx)
        redoList.add(currentState.clone())
        return Some(prev)
    }

    public func redo(currentState: FilmParams): Option<FilmParams> {
        if (redoList.size == 0) {
            return None
        }
        let lastIdx = redoList.size - 1
        let next = redoList[lastIdx]
        redoList.remove(at: lastIdx)
        undoList.add(currentState.clone())
        return Some(next)
    }

    public func clear(): Unit {
        undoList.clear()
        redoList.clear()
    }
}

public struct FilmRecipe {
    public let id: String
    public let name: String
    public let subtitle: String
    public let accentColor: UInt32
    public let payload: String
    public let isBuiltIn: Bool
    public let isSynced: Bool

    public init(
        id: String,
        name: String,
        subtitle: String,
        accentColor: UInt32,
        payload: String,
        isBuiltIn: Bool,
        isSynced: Bool
    ) {
        this.id = id
        this.name = name
        this.subtitle = subtitle
        this.accentColor = accentColor
        this.payload = payload
        this.isBuiltIn = isBuiltIn
        this.isSynced = isSynced
    }
}

public class PhotoRollItem {
    public let id: String
    public let uri: String
    public let isDemo: Bool
    public var title: String
    public var params: FilmParams

    public init(id: String, uri: String, isDemo: Bool, title: String, params: FilmParams) {
        this.id = id
        this.uri = uri
        this.isDemo = isDemo
        this.title = title
        this.params = params.clone()
    }
}

public class DarkroomStore {
    private static const PREF_NAME: String = "spektralab_darkroom_prefs"
    private static const KEY_LAST_PARAMS: String = "last_params_v2"
    private static const KEY_CUSTOM_RECIPES: String = "custom_recipes_v2"
    private static const KEY_FAVORITE_FILMS: String = "favorite_films_v2"

    public static func getBuiltInRecipes(): Array<FilmRecipe> {
        let r1 = FilmParams()
        r1.filmStock = "kodak_portra_400"
        r1.printStock = "kodak_portra_endura"
        r1.exposureCompensationEv = 0.35
        r1.yFilterShift = -0.10
        r1.halationAmount = 1.15
        r1.diffusionActive = true
        r1.diffusionFamily = "black_pro_mist"
        r1.diffusionStrength = 0.35

        let r2 = FilmParams()
        r2.filmStock = "cinestill_800t"
        r2.printStock = "kodak_2383"
        r2.exposureCompensationEv = 0.20
        r2.halationAmount = 1.85
        r2.yFilterShift = 0.14
        r2.mFilterShift = -0.06
        r2.diffusionActive = true
        r2.diffusionFamily = "cinebloom"
        r2.diffusionStrength = 0.45

        let r3 = FilmParams()
        r3.filmStock = "fujifilm_velvia_50"
        r3.scanFilm = true
        r3.densityCurveGamma = 1.12
        r3.grainAmount = 0.75
        r3.halationAmount = 0.60

        let r4 = FilmParams()
        r4.filmStock = "kodak_tri_x_400"
        r4.printStock = "ilford_multigrade_iv_rc"
        r4.cameraFilter = "w25"
        r4.densityCurveGamma = 1.25
        r4.grainAmount = 1.35
        r4.contrastMaskActive = true
        r4.contrastMaskShadows = 0.35

        let r5 = FilmParams()
        r5.filmStock = "fujifilm_pro_400h"
        r5.printStock = "fujifilm_crystal_archive_typeii"
        r5.exposureCompensationEv = 0.60
        r5.preflashExposure = 0.06
        r5.yFilterShift = 0.08
        r5.mFilterShift = 0.06
        r5.dateImprintActive = true
        r5.dateImprintStyle = "lcd"

        let r6 = FilmParams()
        r6.filmStock = "kodak_vision3_500t"
        r6.printStock = "kodak_2383"
        r6.cropPreset = "65:24 XPAN"
        r6.filmFormatMm = 70.0
        r6.halationAmount = 1.35
        r6.yFilterShift = 0.10

        return [
            FilmRecipe("builtin_golden", "Portra 黄金时刻", "Portra 400 · 黑柔 1/4", 0xE59A3C, r1.serializeRecipe(), true, false),
            FilmRecipe("builtin_neon", "霓虹赛博 800T", "CineStill 800T · 2383", 0xEF4444, r2.serializeRecipe(), true, false),
            FilmRecipe("builtin_velvia", "富士反转风光", "Velvia 50 · 直扫高彩", 0xD946EF, r3.serializeRecipe(), true, false),
            FilmRecipe("builtin_street_bw", "街头硬派红滤镜", "Tri-X 400 · W25 红镜", 0xCBD5E1, r4.serializeRecipe(), true, false),
            FilmRecipe("builtin_jp_fresh", "日系过曝清新", "Pro 400H · +0.6EV · 日期印", 0x2FA36B, r5.serializeRecipe(), true, false),
            FilmRecipe("builtin_xpan", "XPAN 电影宽幅", "Vision3 500T · 65:24", 0x38BDF8, r6.serializeRecipe(), true, false)
        ]
    }

    public static func saveLastParams(ctx: UIAbilityContext, params: FilmParams): Unit {
        try {
            let prefs = Preferences.getPreferences(ctx, PREF_NAME)
            prefs.put(KEY_LAST_PARAMS, PreferencesValueType.StringData(params.serializeRecipe()))
            prefs.flush()
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["Preferences saveLastParams failed: ${e.message}"])
        }
    }

    public static func loadLastParams(ctx: UIAbilityContext): Option<FilmParams> {
        try {
            let prefs = Preferences.getPreferences(ctx, PREF_NAME)
            let raw = prefs.get(KEY_LAST_PARAMS, PreferencesValueType.StringData(""))
            match (raw) {
                case PreferencesValueType.StringData(s) =>
                    if (!s.isEmpty()) {
                        return Some(FilmParams.deserializeRecipe(s))
                    }
                case _ => ()
            }
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["Preferences loadLastParams failed: ${e.message}"])
        }
        return None
    }

    // Encode/decode user recipes as simple delimiter-separated blocks (zero JSON library risk)
    public static func saveCustomRecipesLocal(ctx: UIAbilityContext, recipes: Array<FilmRecipe>): Unit {
        try {
            var encoded = ""
            for (r in recipes) {
                if (r.isBuiltIn) {
                    continue
                }
                if (!encoded.isEmpty()) {
                    encoded += "\u{001E}"
                }
                encoded += "${r.id}\u{001F}${r.name}\u{001F}${r.subtitle}\u{001F}${r.payload}"
            }
            let prefs = Preferences.getPreferences(ctx, PREF_NAME)
            prefs.put(KEY_CUSTOM_RECIPES, PreferencesValueType.StringData(encoded))
            prefs.flush()
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["saveCustomRecipesLocal failed: ${e.message}"])
        }
    }

    public static func loadCustomRecipesLocal(ctx: UIAbilityContext): Array<FilmRecipe> {
        let result = ArrayList<FilmRecipe>()
        try {
            let prefs = Preferences.getPreferences(ctx, PREF_NAME)
            let raw = prefs.get(KEY_CUSTOM_RECIPES, PreferencesValueType.StringData(""))
            match (raw) {
                case PreferencesValueType.StringData(s) =>
                    if (!s.isEmpty()) {
                        for (block in s.split("\u{001E}")) {
                            let fields = block.split("\u{001F}", 4)
                            if (fields.size == 4) {
                                result.add(FilmRecipe(fields[0], fields[1], fields[2], 0xE59A3C, fields[3], false, false))
                            }
                        }
                    }
                case _ => ()
            }
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["loadCustomRecipesLocal failed: ${e.message}"])
        }
        return result.toArray()
    }

    public static func saveFavoriteFilms(ctx: UIAbilityContext, favIds: Array<String>): Unit {
        try {
            var encoded = ""
            for (id in favIds) {
                if (id.isEmpty()) {
                    continue
                }
                if (!encoded.isEmpty()) {
                    encoded += "\n"
                }
                encoded += id
            }
            let prefs = Preferences.getPreferences(ctx, PREF_NAME)
            prefs.put(KEY_FAVORITE_FILMS, PreferencesValueType.StringData(encoded))
            prefs.flush()
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["saveFavoriteFilms failed: ${e.message}"])
        }
    }

    public static func loadFavoriteFilms(ctx: UIAbilityContext): Array<String> {
        let result = ArrayList<String>()
        try {
            let prefs = Preferences.getPreferences(ctx, PREF_NAME)
            let raw = prefs.get(KEY_FAVORITE_FILMS, PreferencesValueType.StringData(""))
            match (raw) {
                case PreferencesValueType.StringData(s) =>
                    if (!s.isEmpty()) {
                        for (line in s.split("\n")) {
                            let trimmed = line.trimAscii()
                            if (!trimmed.isEmpty()) {
                                result.add(trimmed)
                            }
                        }
                    }
                case _ => ()
            }
        } catch (e: Exception) {
            Hilog.error(0xD0059E0, "SpektraLab", "%{public}s", ["loadFavoriteFilms failed: ${e.message}"])
        }
        return result.toArray()
    }
}
