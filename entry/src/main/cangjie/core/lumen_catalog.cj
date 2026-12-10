package ohos_app_cangjie_entry.core

import std.collection.ArrayList
import std.convert.Parsable
import ohos_app_cangjie_entry.ffi.listLumenPresetsTsv

public struct LumenPresetOption {
    public let id: String
    public let name: String
    public let category: String
    public let isoLabel: String
    public let accentColor: UInt32
    public let isOriginal: Bool

    public init(
        id: String,
        name: String,
        category: String,
        isoLabel: String,
        accentColor: UInt32,
        isOriginal: Bool
    ) {
        this.id = id
        this.name = name
        this.category = category
        this.isoLabel = isoLabel
        this.accentColor = accentColor
        this.isOriginal = isOriginal
    }
}

public class LumenCatalog {
    private static var cached: Array<LumenPresetOption> = Array<LumenPresetOption>()

    public static func loadPresets(): Array<LumenPresetOption> {
        if (cached.size > 0) {
            return cached
        }
        let tsv = listLumenPresetsTsv()
        let out = ArrayList<LumenPresetOption>()
        if (!tsv.isEmpty()) {
            for (rawLine in tsv.split("\n", removeEmpty: true)) {
                let cols = rawLine.trimAscii().split("\t")
                if (cols.size >= 6) {
                    let accent = UInt32.tryParse(cols[4]) ?? 0xFFE59A3C
                    let isOrig = (cols[5] == "1")
                    out.add(LumenPresetOption(cols[0], cols[1], cols[2], cols[3], accent, isOrig))
                }
            }
        }
        if (out.size == 0) {
            out.add(LumenPresetOption("celadon_mist", "东方青瓷 · 烟雨", "自研原创", "ISO 160", 0xFF2FA36B, true))
            out.add(LumenPresetOption("amber_portrait", "晨光暖调人像", "自研原创", "ISO 200", 0xFFE59A3C, true))
            out.add(LumenPresetOption("chromatic_halation", "赛博霓虹光晕", "自研原创", "ISO 800T", 0xFFE11D48, true))
        }
        cached = out.toArray()
        return cached
    }

    public static func getCategories(): Array<String> {
        return ["全部", "自研原创", "经典彩负", "电影宽银幕", "风光反转", "银盐黑白", "实验与拍立得"]
    }

    public static func filterPresets(category: String, query: String): Array<LumenPresetOption> {
        let q = query.trimAscii().toAsciiLower()
        let out = ArrayList<LumenPresetOption>()
        for (p in loadPresets()) {
            let catOk = (category == "全部" || p.category == category)
            if (!catOk) {
                continue
            }
            if (!q.isEmpty()) {
                let hay = "${p.name} ${p.id} ${p.category} ${p.isoLabel}".toAsciiLower()
                if (!hay.contains(q)) {
                    continue
                }
            }
            out.add(p)
        }
        return out.toArray()
    }

    public static func findPreset(id: String): Option<LumenPresetOption> {
        for (p in loadPresets()) {
            if (p.id == id) {
                return Some(p)
            }
        }
        return None
    }
}
